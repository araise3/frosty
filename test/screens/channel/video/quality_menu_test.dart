import 'package:better_native_video_player/better_native_video_player.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frosty/screens/channel/video/quality_menu.dart';

NativeVideoPlayerQuality q(String label, {bool isAuto = false}) =>
    NativeVideoPlayerQuality(label: label, url: 'u/$label', isAuto: isAuto);

List<String> labels(List<NativeVideoPlayerQuality> qualities) =>
    qualities.map((q) => q.label).toList();

void main() {
  group('menuQualities', () {
    test('drops Auto, keeps the rest highest first', () {
      final result = menuQualities([
        q('Auto', isAuto: true),
        q('160p30'),
        q('480p30'),
        q('1080p60'),
      ]);

      expect(labels(result), ['1080p60', '480p30', '160p30']);
    });

    test('removes duplicate labels', () {
      final result = menuQualities([q('720p60'), q('720p60'), q('360p30')]);

      expect(labels(result), ['360p30', '720p60']);
    });

    test('drops a bare height when an fps variant exists', () {
      final result = menuQualities([q('160p'), q('160p30'), q('360p')]);

      // 360p has no fps-suffixed twin, so it stays.
      expect(labels(result), ['360p', '160p30']);
    });

    test('keeps audio_only', () {
      final result = menuQualities([q('audio_only'), q('720p30')]);

      expect(labels(result), ['720p30', 'audio_only']);
    });
  });
}
