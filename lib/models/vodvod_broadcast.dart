import 'package:frosty/models/video.dart';
import 'package:frosty/utils/vod_discovery.dart';

/// A broadcast indexed by the vodvod.top indexer.
///
/// vodvod polls Twitch for every channel's streams and keeps the results,
/// which makes broadcasts Twitch no longer lists — hidden or sub-only
/// past broadcasts — discoverable and playable straight from Twitch's VOD
/// CDN. The API wraps nullable fields in Go `sql.Null*`-style objects
/// (`{"Bool": …, "Valid": …}` and friends), so parsing is manual.
class VodvodBroadcast {
  /// The Twitch broadcast ID (`StreamID` in the API); not a VOD ID.
  final String streamId;

  /// When the stream started, epoch seconds — the exact timestamp in the
  /// VOD's CloudFront path. Null when it can't be parsed.
  final int? startTs;

  /// HLS duration in seconds; null when vodvod hasn't measured it yet
  /// (e.g. the stream is still recording).
  final double? durationSeconds;

  /// Whether the broadcast is public; null when vodvod doesn't know.
  final bool? isPublic;

  /// Whether vodvod found the broadcast's HLS bytes on Twitch's CDN.
  /// False means the VOD isn't playable from the CDN; null when unknown.
  final bool? bytesFound;

  final int maxViews;
  final String title;
  final String gameName;
  final String? boxArtUrl;

  const VodvodBroadcast({
    required this.streamId,
    required this.startTs,
    required this.durationSeconds,
    required this.isPublic,
    required this.bytesFound,
    required this.maxViews,
    required this.title,
    required this.gameName,
    required this.boxArtUrl,
  });

  factory VodvodBroadcast.fromJson(Map<String, dynamic> json) {
    final metadata = json['Metadata'];
    final map = metadata is Map
        ? Map<String, dynamic>.from(metadata)
        : const <String, dynamic>{};
    return VodvodBroadcast(
      streamId: '${map['StreamID'] ?? ''}',
      startTs: _epochSeconds(map['StartTime'] as String?),
      durationSeconds: _nullableDouble(map['HlsDurationSeconds']),
      isPublic: _nullableBool(map['Public']),
      bytesFound: _nullableBool(map['BytesFound']),
      maxViews: (map['MaxViews'] as num?)?.toInt() ?? 0,
      title: '${map['TitleAtStart'] ?? ''}',
      gameName: '${map['GameNameAtStart'] ?? ''}',
      boxArtUrl: _nullableString(map['BoxArtUrlAtStart']),
    );
  }

  /// Whether this broadcast can be listed as a hidden VOD: indexed with a
  /// playable start time and duration, and confirmed present on the CDN
  /// (vodvod answers 403 from every host when `bytesFound` is false).
  bool get isSynthesizable =>
      streamId.isNotEmpty &&
      startTs != null &&
      (durationSeconds ?? 0) > 0 &&
      bytesFound == true;

  /// Builds a [VideoTwitch] for the channel ([userId], [userLogin],
  /// [userName]).
  ///
  /// The video gets a synthesized ID (`hidden_<broadcastId>`) because the
  /// broadcast has no VOD ID of its own; playback resolves it through the
  /// CDN instead of Usher. There is no thumbnail — broadcasts Twitch
  /// doesn't list have no `thumbnail_url` anywhere.
  VideoTwitch toVideoTwitch({
    required String userId,
    required String userLogin,
    required String userName,
  }) {
    final start = startTs;
    return VideoTwitch(
      hiddenVideoId(streamId),
      streamId,
      userId,
      userLogin,
      userName,
      title,
      start == null ? '' : epochToIsoUtc(start),
      '',
      isPublic == false ? 'private' : 'public',
      maxViews,
      'archive',
      formatHelixDuration(Duration(seconds: (durationSeconds ?? 0).round())),
      startTs: start,
    );
  }

  static int? _epochSeconds(String? iso) {
    if (iso == null) return null;
    final ms = DateTime.tryParse(iso)?.toUtc().millisecondsSinceEpoch;
    return ms == null ? null : ms ~/ 1000;
  }

  // The API only fills a wrapped value when its `Valid` flag is true;
  // anything else (including a missing field) reads as null.

  static double? _nullableDouble(Object? wrapper) {
    if (wrapper is Map && wrapper['Valid'] == true) {
      final value = wrapper['Float64'];
      if (value is num) return value.toDouble();
    }
    return null;
  }

  static bool? _nullableBool(Object? wrapper) {
    if (wrapper is Map && wrapper['Valid'] == true) {
      final value = wrapper['Bool'];
      if (value is bool) return value;
    }
    return null;
  }

  static String? _nullableString(Object? wrapper) {
    if (wrapper is Map && wrapper['Valid'] == true) {
      final value = wrapper['String'];
      if (value is String && value.isNotEmpty) return value;
    }
    return null;
  }
}