import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:frosty/models/video.dart';

/// The CloudFront hosts that serve Twitch VOD playlists.
///
/// Twitch pins every VOD path to exactly one host in this pool; the
/// others answer 403. The pool has been stable for years (streamlink and
/// the web player rely on the same mechanism).
const vodCdnHosts = <String>[
  'd1m7jfoe9zdc1j.cloudfront.net',
  'd2nvs31859zcd8.cloudfront.net',
  'd2vi6trrdongqn.cloudfront.net',
  'd3fi1amfgojobc.cloudfront.net',
  'dgeft87wbj63p.cloudfront.net',
];

/// Prefix of the synthesized IDs of videos built from the vodvod index.
///
/// Hidden broadcasts have no VOD ID of their own, so they get a synthetic
/// one; Helix IDs are numeric, so this can't collide.
const hiddenVideoIdPrefix = 'hidden_';

/// The synthesized video ID for the broadcast [broadcastId].
String hiddenVideoId(String broadcastId) =>
    '$hiddenVideoIdPrefix$broadcastId';

/// The broadcast ID behind [video]'s synthesized ID, or null when the
/// video came from Helix.
String? hiddenBroadcastIdOf(VideoTwitch video) {
  final id = video.id;
  return id.startsWith(hiddenVideoIdPrefix)
      ? id.substring(hiddenVideoIdPrefix.length)
      : null;
}

/// Whether [video] was synthesized from the vodvod index rather than
/// listed by Helix.
bool isHiddenVideo(VideoTwitch video) => hiddenBroadcastIdOf(video) != null;

/// Builds the deterministic CDN path prefix for a VOD.
///
/// Twitch derives the path from the first 20 hex chars of the SHA-1 of
/// `<login>_<broadcastId>_<startTs>`, where [startTs] is the exact epoch
/// second the stream started; the full path is `<prefix>/chunked/...`.
String vodCdnPath({
  required String login,
  required String broadcastId,
  required int startTs,
}) {
  final hash = sha1.convert(utf8.encode('${login}_${broadcastId}_$startTs'));
  return '${hash.toString().substring(0, 20)}_${login}_${broadcastId}_$startTs';
}

/// The DVR playlist URL for a [path] served by [host]. This one needs no
/// auth token; every other playlist shape (master.m3u8, the root
/// index-dvr.m3u8, …) answers 403.
String vodCdnPlaylistUrl({required String host, required String path}) =>
    'https://$host/$path/chunked/index-dvr.m3u8';

/// The start timestamps to probe for a VOD, in order.
///
/// The exact [startTs] (from the vodvod index) is the only one that
/// matters when known. Otherwise the CDN timestamp runs a few seconds
/// ahead of Helix's `createdAt` (measured: 4–8s), so that window is
/// tried instead.
List<int> cdnProbeTimestamps({
  required int? startTs,
  required DateTime? createdAt,
}) {
  if (startTs != null) return [startTs];
  if (createdAt == null) return const [];
  final base = createdAt.toUtc().millisecondsSinceEpoch ~/ 1000;
  return [for (var delta = 4; delta <= 8; delta++) base - delta];
}

/// The start timestamps to probe for the recording of a broadcast that's
/// live right now, in order.
///
/// For a live stream the CDN path uses the same second as GQL's
/// `stream.createdAt` (measured on several channels), so that comes first;
/// a few seconds either side cover clock rounding.
List<int> liveCdnProbeTimestamps(DateTime startedAt) {
  final base = startedAt.toUtc().millisecondsSinceEpoch ~/ 1000;
  return [base, for (var delta = 1; delta <= 4; delta++) ...[base - delta, base + delta]];
}

/// The start timestamp in a CDN playlist URL built by [vodCdnPath] (its
/// last `_`-separated part), or null when [url] isn't shaped like one.
int? startTsOfCdnUrl(String url) {
  final segments = Uri.tryParse(url)?.pathSegments;
  if (segments == null || segments.isEmpty) return null;
  return int.tryParse(segments.first.split('_').last);
}

/// Formats [duration] the way Helix does (`3h8m33s`, `45m2s`, `12s`).
String formatHelixDuration(Duration duration) {
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60);
  final seconds = duration.inSeconds.remainder(60);
  if (hours > 0) return '${hours}h${minutes}m${seconds}s';
  if (minutes > 0) return '${minutes}m${seconds}s';
  return '${seconds}s';
}

/// [epochSeconds] as an ISO-8601 UTC string shaped like Helix's
/// `createdAt` (`2026-12-08T19:28:36Z`), so synthesized videos sort and
/// display like real ones.
String epochToIsoUtc(int epochSeconds) {
  final dt = DateTime.fromMillisecondsSinceEpoch(
    epochSeconds * 1000,
    isUtc: true,
  );
  String two(int value) => value.toString().padLeft(2, '0');
  final year = dt.year.toString().padLeft(4, '0');
  return '$year-${two(dt.month)}-${two(dt.day)}'
      'T${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)}Z';
}