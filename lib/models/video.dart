import 'package:json_annotation/json_annotation.dart';

part 'video.g.dart';

/// The kinds of video Helix `/videos` can filter by.
enum VideoType {
  archive('Past broadcasts'),
  highlight('Highlights'),
  upload('Uploads');

  const VideoType(this.label);

  final String label;
}

/// A Twitch video (past broadcast, highlight or upload) from Helix
/// `GET /videos`.
@JsonSerializable(createToJson: false, fieldRename: FieldRename.snake)
class VideoTwitch {
  final String id;

  /// The live stream this VOD was recorded from; null for uploads and
  /// highlights.
  final String? streamId;
  final String userId;
  final String userLogin;
  final String userName;
  final String title;
  final String createdAt;
  final String thumbnailUrl;

  /// `public` or `private`. Private videos only play for accounts Twitch
  /// grants access to (e.g. sub-only VODs for subscribers).
  final String viewable;
  final int viewCount;
  final String type;

  /// Helix duration string, e.g. `3h8m33s`.
  final String duration;

  const VideoTwitch(
    this.id,
    this.streamId,
    this.userId,
    this.userLogin,
    this.userName,
    this.title,
    this.createdAt,
    this.thumbnailUrl,
    this.viewable,
    this.viewCount,
    this.type,
    this.duration,
  );

  factory VideoTwitch.fromJson(Map<String, dynamic> json) =>
      _$VideoTwitchFromJson(json);

  static final _durationRe = RegExp(r'(?:(\d+)h)?(?:(\d+)m)?(?:(\d+)s)?');

  /// [duration] parsed into a [Duration]; zero if it can't be parsed.
  Duration get length => parseHelixDuration(duration);

  /// Parses a Helix duration string like `3h8m33s`, `45m2s` or `12s`.
  static Duration parseHelixDuration(String value) {
    final match = _durationRe.matchAsPrefix(value);
    if (match == null || match.end != value.length) return Duration.zero;
    int part(int group) => int.tryParse(match.group(group) ?? '') ?? 0;
    return Duration(hours: part(1), minutes: part(2), seconds: part(3));
  }

  /// Whether Twitch restricts who may watch this video.
  bool get isPrivate => viewable != 'public';

  /// Thumbnail URL at the given size. Helix uses `%{width}x%{height}`
  /// placeholders; a live, still-recording VOD has an empty URL.
  String? thumbnail({int width = 320, int height = 180}) {
    if (thumbnailUrl.isEmpty) return null;
    return thumbnailUrl
        .replaceFirst('%{width}', '$width')
        .replaceFirst('%{height}', '$height');
  }
}

@JsonSerializable(createToJson: false, fieldRename: FieldRename.snake)
class VideosTwitch {
  final List<VideoTwitch> data;
  final Map<String, String>? pagination;

  const VideosTwitch(this.data, this.pagination);

  factory VideosTwitch.fromJson(Map<String, dynamic> json) =>
      _$VideosTwitchFromJson(json);

  String? get cursor => pagination?['cursor'];
}
