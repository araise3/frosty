import 'package:flutter_test/flutter_test.dart';
import 'package:frosty/models/video.dart';
import 'package:frosty/utils/vod_discovery.dart';

import '../fixtures/api_responses.dart';

void main() {
  group('vodCdnPath', () {
    test('matches the hash verified against the live CDN', () {
      // Live-verified: this path serves the playlist on
      // d3fi1amfgojobc.cloudfront.net while every other host 403s.
      expect(
        vodCdnPath(
          login: 'eliasn97',
          broadcastId: '319596021349',
          startTs: 1796320893,
        ),
        '3630a2db4ad61b80c2ba_eliasn97_319596021349_1796320893',
      );
    });

    test('hashes the login, broadcast ID and start timestamp', () {
      final path = vodCdnPath(
        login: 'testuser',
        broadcastId: '319561218279',
        startTs: 1796923881,
      );

      expect(path, endsWith('_testuser_319561218279_1796923881'));
      expect(path.split('_').first, hasLength(20));
    });
  });

  group('vodCdnPlaylistUrl', () {
    test('builds the chunked DVR playlist URL', () {
      expect(
        vodCdnPlaylistUrl(host: 'host.cloudfront.net', path: 'abc_def'),
        'https://host.cloudfront.net/abc_def/chunked/index-dvr.m3u8',
      );
    });
  });

  group('vodCdnHosts', () {
    test('is the stable five-host CloudFront pool', () {
      expect(vodCdnHosts, hasLength(5));
      expect(
        vodCdnHosts,
        containsAll(<String>[
          'd1m7jfoe9zdc1j.cloudfront.net',
          'd2nvs31859zcd8.cloudfront.net',
          'd2vi6trrdongqn.cloudfront.net',
          'd3fi1amfgojobc.cloudfront.net',
          'dgeft87wbj63p.cloudfront.net',
        ]),
      );
    });
  });

  group('hidden video IDs', () {
    test('round-trip through the synthesized ID', () {
      final json = Map<String, dynamic>.from(
        (twitchVideosResponse['data'] as List).single as Map,
      );
      json['id'] = hiddenVideoId('319561218279');
      final video = VideoTwitch.fromJson(json);

      expect(isHiddenVideo(video), isTrue);
      expect(hiddenBroadcastIdOf(video), '319561218279');
    });

    test('Helix videos are never hidden', () {
      final video = VideosTwitch.fromJson(twitchVideosResponse).data.single;

      expect(isHiddenVideo(video), isFalse);
      expect(hiddenBroadcastIdOf(video), isNull);
    });
  });

  group('cdnProbeTimestamps', () {
    test('uses the exact start timestamp when known', () {
      expect(
        cdnProbeTimestamps(startTs: 1796923881, createdAt: null),
        <int>[1796923881],
      );
    });

    test('probes the window below createdAt when it is unknown', () {
      // The CDN timestamp runs a few seconds ahead of Helix's createdAt.
      final createdAt = DateTime.parse('2026-12-06T14:22:32Z');
      final base = createdAt.toUtc().millisecondsSinceEpoch ~/ 1000;

      expect(cdnProbeTimestamps(startTs: null, createdAt: createdAt), <int>[
        base - 4,
        base - 5,
        base - 6,
        base - 7,
        base - 8,
      ]);
    });

    test('has no candidates without either timestamp', () {
      expect(cdnProbeTimestamps(startTs: null, createdAt: null), isEmpty);
    });
  });

  group('formatHelixDuration', () {
    test('formats like Helix', () {
      expect(formatHelixDuration(const Duration(hours: 3, minutes: 8, seconds: 33)), '3h8m33s');
      expect(formatHelixDuration(const Duration(minutes: 45, seconds: 2)), '45m2s');
      expect(formatHelixDuration(const Duration(seconds: 12)), '12s');
    });
  });

  group('epochToIsoUtc', () {
    test('matches the vodvod StartTime of a known broadcast', () {
      // Live-verified pair: eliasn97's 2026-12-08 stream.
      expect(epochToIsoUtc(1796752848), '2026-12-08T18:00:48Z');
    });

    test('round-trips with DateTime parsing', () {
      final iso = epochToIsoUtc(1796923881);

      expect(iso, '2026-12-10T17:31:21Z');
      expect(
        DateTime.parse(iso).toUtc().millisecondsSinceEpoch ~/ 1000,
        1796923881,
      );
    });
  });

  group('liveCdnProbeTimestamps', () {
    test("tries GQL's start second first, then a few either side", () {
      // Measured: kaicenat's 2026-12-11 broadcast, createdAt 14:55:50Z,
      // was served at exactly that second.
      final timestamps = liveCdnProbeTimestamps(
        DateTime.parse('2026-12-11T14:55:50Z'),
      );

      expect(timestamps.first, 1797000950);
      expect(timestamps, hasLength(9));
      expect(timestamps.toSet(), {
        for (var delta = -4; delta <= 4; delta++) 1797000950 + delta,
      });
    });
  });

  group('startTsOfCdnUrl', () {
    test('reads the start second back out of a playlist URL', () {
      final path = vodCdnPath(
        login: 'some_user_name',
        broadcastId: '321853908448',
        startTs: 1797000950,
      );
      final url = vodCdnPlaylistUrl(
        host: 'd2vi6trrdongqn.cloudfront.net',
        path: path,
      );

      expect(startTsOfCdnUrl(url), 1797000950);
    });

    test('is null for a URL of another shape', () {
      expect(startTsOfCdnUrl('https://example.com/'), isNull);
      expect(startTsOfCdnUrl('https://example.com/abc/index.m3u8'), isNull);
    });
  });
}
