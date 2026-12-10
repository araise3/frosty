import 'package:flutter_test/flutter_test.dart';
import 'package:frosty/models/video.dart';

import '../fixtures/api_responses.dart';

void main() {
  Map<String, dynamic> videoJson([
    Map<String, dynamic> overrides = const {},
  ]) => {
    ...((twitchVideosResponse['data']! as List).first as Map<String, dynamic>),
    ...overrides,
  };

  group('VideosTwitch.fromJson', () {
    test('parses videos and cursor', () {
      final videos = VideosTwitch.fromJson(twitchVideosResponse);

      expect(videos.data, hasLength(1));
      expect(videos.cursor, 'next_cursor');

      final video = videos.data.single;
      expect(video.id, '2300000001');
      expect(video.streamId, '319636964965');
      expect(video.userLogin, 'testuser');
      expect(video.title, 'Test Broadcast');
      expect(video.viewCount, 91785);
      expect(video.type, 'archive');
      expect(video.isPrivate, isFalse);
      expect(video.length, const Duration(hours: 7, minutes: 31, seconds: 1));
    });

    test('has no cursor on the last page', () {
      final videos = VideosTwitch.fromJson({
        'data': <dynamic>[],
        'pagination': <String, String>{},
      });

      expect(videos.cursor, isNull);
    });

    test('accepts a null stream_id (uploads, highlights)', () {
      final video = VideoTwitch.fromJson(videoJson({'stream_id': null}));

      expect(video.streamId, isNull);
    });
  });

  group('VideoTwitch', () {
    test('parseHelixDuration handles partial and invalid values', () {
      expect(
        VideoTwitch.parseHelixDuration('3h8m33s'),
        const Duration(hours: 3, minutes: 8, seconds: 33),
      );
      expect(
        VideoTwitch.parseHelixDuration('45m2s'),
        const Duration(minutes: 45, seconds: 2),
      );
      expect(
        VideoTwitch.parseHelixDuration('12s'),
        const Duration(seconds: 12),
      );
      expect(VideoTwitch.parseHelixDuration('2h'), const Duration(hours: 2));
      expect(VideoTwitch.parseHelixDuration(''), Duration.zero);
      expect(VideoTwitch.parseHelixDuration('1:02:03'), Duration.zero);
    });

    test('isPrivate for anything but public', () {
      expect(
        VideoTwitch.fromJson(videoJson({'viewable': 'private'})).isPrivate,
        isTrue,
      );
    });

    test('thumbnail fills in the size, null while still recording', () {
      final video = VideoTwitch.fromJson(videoJson());
      expect(
        video.thumbnail(width: 640, height: 360),
        'https://static-cdn.jtvnw.net/cf_vods/abc/thumb/thumb0-640x360.jpg',
      );

      final live = VideoTwitch.fromJson(videoJson({'thumbnail_url': ''}));
      expect(live.thumbnail(), isNull);
    });
  });
}
