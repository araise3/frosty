import 'package:flutter_test/flutter_test.dart';
import 'package:frosty/screens/channel/rewind/rewind_store.dart';

void main() {
  const startTs = 1797000950; // 2026-12-11T14:55:50Z

  group('RewindStore.rewindTarget', () {
    test('lands the given time behind the live point', () {
      final target = RewindStore.rewindTarget(
        startTs: startTs,
        now: DateTime.utc(2026, 12, 11, 16, 55, 50),
        behind: const Duration(seconds: 30),
      );

      expect(target, const Duration(hours: 1, minutes: 59, seconds: 30));
    });

    test('never goes before the start of the broadcast', () {
      final target = RewindStore.rewindTarget(
        startTs: startTs,
        now: DateTime.utc(2026, 12, 11, 14, 56),
        behind: const Duration(seconds: 30),
      );

      expect(target, Duration.zero);
    });

    test('works from a local-time clock', () {
      final now = DateTime.utc(2026, 12, 11, 15, 55, 50).toLocal();

      expect(
        RewindStore.rewindTarget(
          startTs: startTs,
          now: now,
          behind: const Duration(minutes: 5),
        ),
        const Duration(minutes: 55),
      );
    });
  });

  group('LiveRecording', () {
    test('starts at its start second', () {
      const recording = LiveRecording(
        playlistUrl: 'https://example.cloudfront.net/x/chunked/index-dvr.m3u8',
        broadcastId: '321853908448',
        startTs: startTs,
      );

      expect(recording.startedAt, DateTime.utc(2026, 12, 11, 14, 55, 50));
    });
  });

  group('RewindStore.parseLatency', () {
    test("reads the live player's latency reading", () {
      expect(RewindStore.parseLatency('3s'), const Duration(seconds: 3));
      expect(
        RewindStore.parseLatency('1.5s'),
        const Duration(milliseconds: 1500),
      );
    });

    test('is zero when unknown', () {
      expect(RewindStore.parseLatency(null), Duration.zero);
      expect(RewindStore.parseLatency(''), Duration.zero);
      expect(RewindStore.parseLatency('n/a'), Duration.zero);
    });
  });

  group('RewindStore.timelineBehind', () {
    const elapsed = Duration(hours: 2);

    test('rewinds as far back as the bar was let go', () {
      expect(
        RewindStore.timelineBehind(
          elapsed: elapsed,
          picked: const Duration(hours: 1, minutes: 30),
        ),
        const Duration(minutes: 30),
      );
      expect(
        RewindStore.timelineBehind(elapsed: elapsed, picked: Duration.zero),
        elapsed,
      );
    });

    test('stays live when let go at the live end', () {
      expect(
        RewindStore.timelineBehind(elapsed: elapsed, picked: elapsed),
        isNull,
      );
      expect(
        RewindStore.timelineBehind(
          elapsed: elapsed,
          picked: elapsed - const Duration(seconds: 9),
        ),
        isNull,
      );
    });
  });
}
