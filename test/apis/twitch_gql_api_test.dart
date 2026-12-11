import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frosty/apis/twitch_gql_api.dart';
import 'package:frosty/models/playback_access_token.dart';
import 'package:frosty/utils/vod_discovery.dart';
import 'package:http_mock_adapter/http_mock_adapter.dart';

void main() {
  late Dio dio;
  late DioAdapter dioAdapter;
  late TwitchGqlApi api;

  setUp(() {
    dio = Dio(BaseOptions());
    dioAdapter = DioAdapter(dio: dio);
    api = TwitchGqlApi(dio);
  });

  Map<String, dynamic> persistedQuery(Map<String, Object> variables) => {
    'operationName': 'PlaybackAccessToken',
    'extensions': {
      'persistedQuery': {
        'version': 1,
        'sha256Hash':
            'ed230aa1e33e07eebb8928504583da78a5173989fadfb1ac94be06a04f3cdbe9',
      },
    },
    'variables': variables,
  };

  const vodVariables = <String, Object>{
    'isLive': false,
    'login': '',
    'isVod': true,
    'vodID': '2300000001',
    'playerType': 'site',
    'platform': 'web',
  };

  group('getVodPlaybackAccessToken', () {
    test('requests a video token and parses it', () async {
      dioAdapter.onPost(
        'https://gql.twitch.tv/gql',
        (server) => server.reply(200, {
          'data': {
            'videoPlaybackAccessToken': {
              'value': '{"chansub":{"restricted_bitrates":[]}}',
              'signature': 'vodsig',
            },
          },
        }),
        data: persistedQuery(vodVariables),
      );

      final token = await api.getVodPlaybackAccessToken(videoId: '2300000001');

      expect(token.signature, 'vodsig');
      expect(token.restrictedQualities, isEmpty);
    });

    test('falls back to the inline template when the hash is unknown', () {
      dioAdapter
        ..onPost(
          'https://gql.twitch.tv/gql',
          (server) => server.reply(200, {
            'errors': [
              {'message': 'PersistedQueryNotFound'},
            ],
          }),
          data: persistedQuery(vodVariables),
        )
        ..onPost(
          'https://gql.twitch.tv/gql',
          (server) => server.reply(200, {
            'data': {
              'videoPlaybackAccessToken': {
                'value': '{}',
                'signature': 'templatesig',
              },
            },
          }),
          data: Matchers.any,
        );

      expect(
        api.getVodPlaybackAccessToken(videoId: '2300000001'),
        completion(
          isA<PlaybackAccessToken>().having(
            (t) => t.signature,
            'signature',
            'templatesig',
          ),
        ),
      );
    });
  });

  group('buildVodHlsUrl', () {
    test('builds the Usher VOD playlist URL with the token', () {
      const token = PlaybackAccessToken(value: '{"a":1}', signature: 'sig');

      final uri = Uri.parse(
        api.buildVodHlsUrl(videoId: '2300000001', token: token),
      );

      expect(uri.host, 'usher.ttvnw.net');
      expect(uri.path, '/vod/2300000001.m3u8');
      expect(uri.queryParameters['sig'], 'sig');
      expect(uri.queryParameters['token'], '{"a":1}');
      expect(uri.queryParameters['allow_source'], 'true');
      expect(uri.queryParameters['play_session_id'], hasLength(32));
    });
  });

  group('resolveVodCdnUrl', () {
    const login = 'testuser';
    const broadcastId = '319561218279';
    const startTs = 1796923881;
    const playlistHead = '#EXTM3U\n#EXT-X-VERSION:3\n#EXTINF:6.0,\nseg0.ts\n';
    const m3u8Type = 'application/vnd.apple.mpegurl';

    // Probing every host in parallel means unstubbed hosts answer with an
    // error, which counts as a miss — like a real 403 from the CDN.
    String urlFor(String host, int ts) =>
        'https://$host/${vodCdnPath(login: login, broadcastId: broadcastId, startTs: ts)}/chunked/index-dvr.m3u8';

    test('returns the URL of the host that serves the playlist', () async {
      const serving = 'd3fi1amfgojobc.cloudfront.net';
      dioAdapter.onGet(
        urlFor(serving, startTs),
        (server) => server.reply(
          206,
          playlistHead,
          headers: {Headers.contentTypeHeader: [m3u8Type]},
        ),
        headers: {'Range': 'bytes=0-63'},
      );

      final url = await api.resolveVodCdnUrl(
        login: login,
        broadcastId: broadcastId,
        startTimestamps: const [startTs],
      );

      expect(url, urlFor(serving, startTs));
    });

    test('returns null when every host misses', () async {
      // No stubs: every probe fails like a 403 from the CDN.
      final url = await api.resolveVodCdnUrl(
        login: login,
        broadcastId: broadcastId,
        startTimestamps: const [startTs],
      );

      expect(url, isNull);
    });

    test('tries the next timestamp when the first candidate misses', () async {
      const fallbackTs = 1796923877;
      const serving = 'dgeft87wbj63p.cloudfront.net';
      dioAdapter.onGet(
        urlFor(serving, fallbackTs),
        (server) => server.reply(
          206,
          playlistHead,
          headers: {Headers.contentTypeHeader: [m3u8Type]},
        ),
      );

      final url = await api.resolveVodCdnUrl(
        login: login,
        broadcastId: broadcastId,
        startTimestamps: const [startTs, fallbackTs],
      );

      expect(url, urlFor(serving, fallbackTs));
    });

    test('treats a body that is not a playlist as a miss', () async {
      dioAdapter.onGet(
        urlFor('d1m7jfoe9zdc1j.cloudfront.net', startTs),
        (server) => server.reply(
          200,
          '<html>error</html>',
          headers: {Headers.contentTypeHeader: ['text/html']},
        ),
      );

      final url = await api.resolveVodCdnUrl(
        login: login,
        broadcastId: broadcastId,
        startTimestamps: const [startTs],
      );

      expect(url, isNull);
    });
  });

  group('getLiveBroadcast', () {
    Map<String, dynamic> body(String login) => {
      'query':
          r'query($login: String!) { user(login: $login) { stream { id createdAt } } }',
      'variables': {'login': login},
    };

    test('returns the live broadcast', () async {
      dioAdapter.onPost(
        'https://gql.twitch.tv/gql',
        (server) => server.reply(200, {
          'data': {
            'user': {
              'stream': {
                'id': '321853908448',
                'createdAt': '2026-12-11T14:55:50Z',
              },
            },
          },
        }),
        data: body('kaicenat'),
      );

      final broadcast = await api.getLiveBroadcast(login: 'kaicenat');

      expect(broadcast?.id, '321853908448');
      expect(broadcast?.startedAt, DateTime.utc(2026, 12, 11, 14, 55, 50));
    });

    test('returns null when the channel is offline', () async {
      dioAdapter.onPost(
        'https://gql.twitch.tv/gql',
        (server) => server.reply(200, {
          'data': {
            'user': {'stream': null},
          },
        }),
        data: body('offline_channel'),
      );

      expect(await api.getLiveBroadcast(login: 'offline_channel'), isNull);
    });
  });
}
