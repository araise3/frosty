import 'package:flutter_test/flutter_test.dart';
import 'package:frosty/screens/channel/vods/stores/vod_player_store.dart';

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
}
