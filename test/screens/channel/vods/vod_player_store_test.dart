import 'package:flutter_test/flutter_test.dart';
import 'package:frosty/apis/twitch_gql_api.dart';
import 'package:frosty/models/video.dart';
import 'package:frosty/screens/channel/vods/stores/vod_player_store.dart';
import 'package:frosty/screens/settings/stores/auth_store.dart';
import 'package:frosty/screens/settings/stores/settings_store.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../fixtures/api_responses.dart';

class MockTwitchGqlApi extends Mock implements TwitchGqlApi {}

class MockAuthStore extends Mock implements AuthStore {}

class MockSettingsStore extends Mock implements SettingsStore {}

void main() {
  group('VodPlayerStoreBase.resumePosition', () {
    const length = Duration(hours: 2);

    test('starts from the beginning without a saved position', () {
      expect(VodPlayerStoreBase.resumePosition(null, length), isNull);
    });

    test('ignores positions near the start', () {
      expect(
        VodPlayerStoreBase.resumePosition(const Duration(seconds: 10), length),
        isNull,
      );
    });

    test('resumes from a position in the middle', () {
      const saved = Duration(minutes: 42);
      expect(VodPlayerStoreBase.resumePosition(saved, length), saved);
    });

    test('starts over when the video was watched to the end', () {
      expect(
        VodPlayerStoreBase.resumePosition(
          length - const Duration(seconds: 20),
          length,
        ),
        isNull,
      );
    });

    test('resumes when the length is unknown', () {
      const saved = Duration(minutes: 5);
      expect(VodPlayerStoreBase.resumePosition(saved, Duration.zero), saved);
    });
  });

  group('VodPlayerStoreBase.startingQuality', () {
    const available = ['Auto', '1080p60', '720p60', '160p30'];

    test('picks the highest when preferred', () {
      expect(
        VodPlayerStoreBase.startingQuality(
          available,
          preferHighest: true,
          lastPicked: '720p60',
        ),
        '1080p60',
      );
    });

    test("uses the channel's last pick when the video has it", () {
      expect(
        VodPlayerStoreBase.startingQuality(
          available,
          preferHighest: false,
          lastPicked: '720p60',
        ),
        '720p60',
      );
    });

    test('stays on Auto without a usable last pick', () {
      for (final lastPicked in [null, 'Auto', '936p60']) {
        expect(
          VodPlayerStoreBase.startingQuality(
            available,
            preferHighest: false,
            lastPicked: lastPicked,
          ),
          isNull,
          reason: 'lastPicked=$lastPicked',
        );
      }
    });

    test('stays on Auto before the qualities are known', () {
      expect(
        VodPlayerStoreBase.startingQuality(['Auto'], preferHighest: true),
        isNull,
      );
    });
  });

  group('VodPlayerStoreBase.formatPlaybackTime', () {
    String format(Duration time, Duration total) =>
        VodPlayerStoreBase.formatPlaybackTime(time, total: total);

    test('uses m:ss for videos under an hour', () {
      const total = Duration(minutes: 45);
      expect(format(Duration.zero, total), '0:00');
      expect(format(const Duration(seconds: 7), total), '0:07');
      expect(format(const Duration(minutes: 12, seconds: 5), total), '12:05');
    });

    test('uses h:mm:ss for videos of an hour or longer', () {
      const total = Duration(hours: 3, minutes: 8, seconds: 33);
      expect(format(const Duration(minutes: 2, seconds: 3), total), '0:02:03');
      expect(format(total, total), '3:08:33');
    });

    test('shows hours once the position passes an hour', () {
      expect(
        format(const Duration(hours: 1, seconds: 1), Duration.zero),
        '1:00:01',
      );
    });

    test('never shows a negative time', () {
      expect(
        format(const Duration(seconds: -5), const Duration(minutes: 1)),
        '0:00',
      );
    });
  });

  group('VodPlayerStoreBase.clampSeek', () {
    const length = Duration(minutes: 10);

    test('keeps a seek inside the video', () {
      const target = Duration(minutes: 4);
      expect(VodPlayerStoreBase.clampSeek(target, length), target);
    });

    test('stops at the start', () {
      expect(
        VodPlayerStoreBase.clampSeek(const Duration(seconds: -10), length),
        Duration.zero,
      );
    });

    test('stops at the end', () {
      expect(
        VodPlayerStoreBase.clampSeek(const Duration(minutes: 11), length),
        length,
      );
    });

    test('allows any forward seek while the length is unknown', () {
      const target = Duration(hours: 2);
      expect(VodPlayerStoreBase.clampSeek(target, Duration.zero), target);
    });
  });

  group('VodPlayerStore.resolveCdnUrl', () {
    late MockTwitchGqlApi gqlApi;

    setUp(() {
      // The store constructor kicks off load(), which reads the saved
      // position before it waits for the platform view.
      SharedPreferences.setMockInitialValues({});
      gqlApi = MockTwitchGqlApi();
    });

    VodPlayerStore storeFor(VideoTwitch video) => VodPlayerStore(
      video: video,
      twitchGqlApi: gqlApi,
      authStore: MockAuthStore(),
      settingsStore: MockSettingsStore(),
    );

    VideoTwitch fixtureVideo({int? startTs}) {
      final video = VideosTwitch.fromJson(twitchVideosResponse).data.single;
      return startTs == null ? video : video.withStartTs(startTs);
    }

    test('uses the exact start timestamp when the index provides one', () async {
      when(
        () => gqlApi.resolveVodCdnUrl(
          login: 'testuser',
          broadcastId: '319636964965',
          startTimestamps: [1796566947],
        ),
      ).thenAnswer(
        (_) async => 'https://d1m7jfoe9zdc1j.cloudfront.net/'
            'p/chunked/index-dvr.m3u8',
      );

      final store = storeFor(fixtureVideo(startTs: 1796566947));
      expect(
        await store.resolveCdnUrl(),
        'https://d1m7jfoe9zdc1j.cloudfront.net/p/chunked/index-dvr.m3u8',
      );
    });

    test('probes the createdAt window when no exact timestamp is known', () async {
      // The CDN timestamp runs a few seconds ahead of Helix's createdAt
      // (measured: 4-8s), so the window is probed newest-first.
      when(
        () => gqlApi.resolveVodCdnUrl(
          login: 'testuser',
          broadcastId: '319636964965',
          startTimestamps: [
            1796566948,
            1796566947,
            1796566946,
            1796566945,
            1796566944,
          ],
        ),
      ).thenAnswer(
        (_) async => 'https://dgeft87wbj63p.cloudfront.net/'
            'p/chunked/index-dvr.m3u8',
      );

      final store = storeFor(fixtureVideo());
      expect(
        await store.resolveCdnUrl(),
        'https://dgeft87wbj63p.cloudfront.net/p/chunked/index-dvr.m3u8',
      );
    });

    test('never probes for uploads, which have no broadcast to hash', () async {
      final upload = VideoTwitch.fromJson(
        Map<String, dynamic>.from(
          (twitchVideosResponse['data'] as List).single as Map,
        )..['stream_id'] = null,
      );

      final store = storeFor(upload);
      expect(await store.resolveCdnUrl(), isNull);
      verifyZeroInteractions(gqlApi);
    });

    test('returns null when no host serves the playlist', () async {
      when(
        () => gqlApi.resolveVodCdnUrl(
          login: 'testuser',
          broadcastId: '319636964965',
          startTimestamps: [1796566947],
        ),
      ).thenAnswer((_) async => null);

      final store = storeFor(fixtureVideo(startTs: 1796566947));
      expect(await store.resolveCdnUrl(), isNull);
    });
  });

  group('VodPlayerStoreBase.formatBehindLive', () {
    test('shows how far behind live the viewer is', () {
      expect(
        VodPlayerStoreBase.formatBehindLive(const Duration(seconds: 42)),
        '-0:42',
      );
      expect(
        VodPlayerStoreBase.formatBehindLive(
          const Duration(hours: 1, minutes: 2, seconds: 3),
        ),
        '-1:02:03',
      );
    });

    test('says caught up within a few seconds of the live point', () {
      expect(VodPlayerStoreBase.formatBehindLive(Duration.zero), 'Caught up');
      expect(
        VodPlayerStoreBase.formatBehindLive(const Duration(seconds: 3)),
        'Caught up',
      );
    });
  });
}
