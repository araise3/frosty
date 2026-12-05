import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frosty/utils/diagnostics.dart';

void main() {
  group('redactDiagnostics', () {
    test('drops URL query strings (tokens, signatures)', () {
      expect(
        redactDiagnostics(
          'GET https://usher.ttvnw.net/api/v2/channel/hls/x.m3u8'
          '?sig=abc&token=%7B%22user%22%7D failed',
        ),
        'GET https://usher.ttvnw.net/api/v2/channel/hls/x.m3u8?… failed',
      );
    });

    test('masks proxy passwords', () {
      expect(
        redactDiagnostics('configured user:secret@host.example:6691'),
        'configured user:••••@host.example:6691',
      );
    });

    test('leaves ordinary text alone', () {
      const text = 'latency to live 3.4 s at 18:23:01 (quality 1080p60)';
      expect(redactDiagnostics(text), text);
    });
  });

  group('Diagnostics', () {
    final diagnostics = Diagnostics.instance;

    test('records one redacted line per entry', () {
      diag('proxy', 'first\nsecond https://a.b/c?token=x');
      final last = diagnostics.entries.last;
      expect(last, contains('[proxy] first | second https://a.b/c?…'));
      expect(last, isNot(contains('token=x')));
    });

    test('mirrors captured debugPrint prefixes only', () {
      final original = debugPrint;
      addTearDown(() => debugPrint = original);
      debugPrint = (message, {wrapWidth}) {};
      diagnostics.captureDebugPrint();

      final before = diagnostics.entries.length;
      debugPrint('PlaylistProxy: ad detected in 720p30');
      debugPrint('Something else entirely');
      expect(diagnostics.entries.length, before + 1);
      expect(
        diagnostics.entries.last,
        contains('[debug] PlaylistProxy: ad detected in 720p30'),
      );
    });

    test('export starts with a header and ends with the newest line', () {
      diag('player', 'newest');
      final lines = diagnostics.export().split('\n');
      expect(lines.first, startsWith('# '));
      expect(lines.last, contains('[player] newest'));
    });
  });
}
