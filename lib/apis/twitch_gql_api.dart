import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:frosty/apis/base_api_client.dart';
import 'package:frosty/constants.dart';
import 'package:frosty/models/live_broadcast.dart';
import 'package:frosty/models/playback_access_token.dart';
import 'package:frosty/utils/vod_discovery.dart';

/// Twitch GQL API client for fetching live and VOD playback access tokens.
///
/// Uses the Twitch web client ID (not the app's registered client ID)
/// since the GQL endpoint requires it.
class TwitchGqlApi extends BaseApiClient {
  TwitchGqlApi(Dio dio) : super(dio, 'https://gql.twitch.tv');

  /// Browser-consistent User-Agent for playback-related requests. Twitch has
  /// rejected access-token requests with non-browser UAs before
  /// (streamlink#6574); sending one consistent with the web client ID and
  /// web session token avoids the obvious fingerprint mismatch.
  static const playbackUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36';

  /// Headers for the HLS playlist/segment requests issued by the native
  /// player, mirroring what the web player sends to Usher/weaver.
  static const playbackHttpHeaders = <String, String>{
    'User-Agent': playbackUserAgent,
    'Referer': 'https://player.twitch.tv',
    'Origin': 'https://player.twitch.tv',
  };

  /// Fetches a playback access token for the given channel [login].
  ///
  /// When [authToken] is provided, the request is authenticated which may
  /// grant ad-free playback for subscribers and Turbo users.
  ///
  /// Uses the web client's persisted GQL query (smaller payload, blends in
  /// with regular web traffic); falls back to the inline query template if
  /// Twitch ever rotates the persisted-query hash.
  Future<PlaybackAccessToken> getPlaybackAccessToken({
    required String login,
    String? authToken,
  }) => _playbackAccessToken(
    variables: {
      'isLive': true,
      'login': login,
      'isVod': false,
      'vodID': '',
      'playerType': 'site',
      'platform': 'web',
    },
    field: 'streamPlaybackAccessToken',
    authToken: authToken,
  );

  /// Fetches a playback access token for the VOD [videoId].
  ///
  /// Twitch decides here who may watch the video: with [authToken] (the web
  /// session token) a subscriber gets sub-only VODs, without it only public
  /// ones play.
  Future<PlaybackAccessToken> getVodPlaybackAccessToken({
    required String videoId,
    String? authToken,
  }) => _playbackAccessToken(
    variables: {
      'isLive': false,
      'login': '',
      'isVod': true,
      'vodID': videoId,
      'playerType': 'site',
      'platform': 'web',
    },
    field: 'videoPlaybackAccessToken',
    authToken: authToken,
  );

  Future<PlaybackAccessToken> _playbackAccessToken({
    required Map<String, Object> variables,
    required String field,
    String? authToken,
  }) async {
    final headers = <String, String>{
      'Client-ID': twitchGqlClientId,
      'User-Agent': playbackUserAgent,
      if (authToken != null) 'Authorization': 'OAuth $authToken',
    };

    Future<JsonMap> query(Map<String, Object> body) =>
        post<JsonMap>('/gql', data: body, headers: headers);

    final response = await query({
      'operationName': 'PlaybackAccessToken',
      'extensions': {
        'persistedQuery': {
          'version': 1,
          // Stable for years; used by the web player and streamlink.
          'sha256Hash':
              'ed230aa1e33e07eebb8928504583da78a5173989fadfb1ac94be06a04f3cdbe9',
        },
      },
      'variables': variables,
    });

    // PersistedQueryNotFound (or similar) comes back as a 200 with an
    // errors array — retry once with the inline template before failing.
    if (response['errors'] != null && response['data'] == null) {
      debugPrint(
        'TwitchGqlApi: persisted query failed (${response['errors']}), '
        'falling back to inline template',
      );
      return PlaybackAccessToken.fromGqlResponse(
        await query({
          'operationName': 'PlaybackAccessToken_Template',
          'query':
              'query PlaybackAccessToken_Template(\$login: String!, \$isLive: Boolean!, \$vodID: ID!, \$isVod: Boolean!, \$playerType: String!) { streamPlaybackAccessToken(channelName: \$login, params: {platform: "web", playerBackend: "mediaplayer", playerType: \$playerType}) @include(if: \$isLive) { value signature __typename } videoPlaybackAccessToken(id: \$vodID, params: {platform: "web", playerBackend: "mediaplayer", playerType: \$playerType}) @include(if: \$isVod) { value signature __typename } }',
          'variables': variables,
        }),
        field: field,
      );
    }

    return PlaybackAccessToken.fromGqlResponse(response, field: field);
  }

  /// Builds the HLS stream URL for the given channel [login] and [token].
  String buildHlsUrl({
    required String login,
    required PlaybackAccessToken token,
  }) {
    final random = Random().nextInt(999999);
    final encodedToken = Uri.encodeComponent(token.value);

    // Usher v2 — what the web player and streamlink use today. Same query
    // params and token; the multivariant playlist is standards-compliant
    // (EXT-X-SESSION-DATA + STREAM-INF only, no EXT-X-MEDIA/TWITCH-INFO).
    return 'https://usher.ttvnw.net/api/v2/channel/hls/$login.m3u8'
        '?sig=${token.signature}'
        '&token=$encodedToken'
        '&allow_source=true'
        '&allow_audio_only=true'
        '&fast_bread=true'
        '&supported_codecs=av1,h265,h264'
        '&reassignments_supported=true'
        '&platform=web'
        '&player_backend=mediaplayer'
        '&play_session_id=${_randomSessionId()}'
        '&playlist_include_framerate=true'
        '&p=$random';
  }

  /// Builds the HLS playlist URL for the VOD [videoId] and its [token].
  String buildVodHlsUrl({
    required String videoId,
    required PlaybackAccessToken token,
  }) {
    final random = Random().nextInt(999999);
    final encodedToken = Uri.encodeComponent(token.value);

    return 'https://usher.ttvnw.net/vod/$videoId.m3u8'
        '?sig=${token.signature}'
        '&token=$encodedToken'
        '&allow_source=true'
        '&allow_audio_only=true'
        '&supported_codecs=av1,h265,h264'
        '&platform=web'
        '&player_backend=mediaplayer'
        '&play_session_id=${_randomSessionId()}'
        '&playlist_include_framerate=true'
        '&p=$random';
  }

  /// Resolves a direct CloudFront playlist URL for the VOD recorded from
  /// broadcast [broadcastId] on channel [login].
  ///
  /// Twitch pins every VOD path to exactly one host in a small pool; the
  /// others answer 403. Each candidate in [startTimestamps] is probed
  /// against all hosts in parallel with a 64-byte range request (a hit
  /// answers 206 with the playlist head, a miss 403); candidates are
  /// tried in order and the first hit wins. Returns null when no host
  /// serves any candidate — the caller falls back to the Usher token.
  Future<String?> resolveVodCdnUrl({
    required String login,
    required String broadcastId,
    required Iterable<int> startTimestamps,
  }) async {
    for (final startTs in startTimestamps) {
      final path = vodCdnPath(
        login: login,
        broadcastId: broadcastId,
        startTs: startTs,
      );
      final hits = await Future.wait(
        vodCdnHosts.map((host) => _probeVodCdnHost(host, path)),
      );
      for (final hit in hits) {
        if (hit != null) {
          debugPrint('TwitchGqlApi: VOD playlist served by $hit');
          return hit;
        }
      }
    }
    return null;
  }

  /// The broadcast live on channel [login] right now, or null when the
  /// channel is offline. Public data: no token needed.
  ///
  /// Helix's stream object doesn't carry the broadcast ID the CDN path is
  /// built from, so Stream Rewind asks GQL.
  Future<LiveBroadcast?> getLiveBroadcast({required String login}) async {
    final response = await post<JsonMap>(
      '/gql',
      data: {
        'query':
            r'query($login: String!) { user(login: $login) { stream { id createdAt } } }',
        'variables': {'login': login},
      },
      headers: {
        'Client-ID': twitchGqlClientId,
        'User-Agent': playbackUserAgent,
      },
    );
    return LiveBroadcast.fromGqlResponse(response);
  }

  /// Returns the playlist URL when [host] serves [path], null otherwise.
  ///
  /// Only the first 64 bytes are fetched; a wrong host answers 403 and
  /// anything unexpected (timeout, offline, non-playlist body) counts as
  /// a miss too.
  Future<String?> _probeVodCdnHost(String host, String path) async {
    final url = vodCdnPlaylistUrl(host: host, path: path);
    try {
      final data = await get<String>(url, headers: {'Range': 'bytes=0-63'});
      if (data.startsWith('#EXTM3U')) return url;
      return null;
    } catch (e) {
      return null;
    }
  }

  /// 32-char hex play-session id, matching the web client and streamlink. Sent
  /// to Usher to identify the playback session; Usher tolerates its absence
  /// today but has historically tightened required params.
  String _randomSessionId() {
    final random = Random();
    final buffer = StringBuffer();
    for (var i = 0; i < 32; i++) {
      buffer.write(random.nextInt(16).toRadixString(16));
    }
    return buffer.toString();
  }
}
