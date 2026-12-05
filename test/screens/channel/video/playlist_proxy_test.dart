import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:frosty/screens/channel/video/playlist_proxy.dart';

const _master = '''
#EXTM3U
#EXT-X-SESSION-DATA:DATA-ID="NODE",VALUE="video-edge-1"
#EXT-X-STREAM-INF:BANDWIDTH=8000000,RESOLUTION=1920x1080,CODECS="avc1.64002A,mp4a.40.2",FRAME-RATE=60.000,VIDEO="chunked"
https://weaver.example/v1/playlist/source.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1280x720,CODECS="avc1.4D401F,mp4a.40.2",FRAME-RATE=30.000,VIDEO="720p30"
720p30.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=160000,CODECS="mp4a.40.2",VIDEO="audio_only"
https://weaver.example/v1/playlist/audio.m3u8
''';

void main() {
  group('buildFindProxyString', () {
    test('formats entries and appends DIRECT', () {
      expect(
        buildFindProxyString([
          'chromium.api.cdn-perfprod.com:2023',
          'http://user:pass@1.2.3.4:8080/',
          'example.org',
          'socks://5.6.7.8:1080',
          '  ',
        ]),
        'PROXY chromium.api.cdn-perfprod.com:2023; '
        'PROXY user:pass@1.2.3.4:8080; '
        'PROXY example.org:3128; '
        'DIRECT',
      );
    });

    test('empty list is DIRECT only', () {
      expect(buildFindProxyString([]), 'DIRECT');
    });
  });

  group('normalizeProxyEntry', () {
    test('normalizes valid entries', () {
      expect(normalizeProxyEntry(' example.org '), 'example.org:3128');
      expect(normalizeProxyEntry('HTTP://a.b:80/'), 'a.b:80');
      expect(normalizeProxyEntry('u:p@1.2.3.4:8080'), 'u:p@1.2.3.4:8080');
      expect(normalizeProxyEntry('[::1]:9000'), '[::1]:9000');
    });

    test('rejects invalid entries with a message', () {
      expect(proxyEntryError(''), 'Enter a proxy address');
      expect(
        proxyEntryError('socks5://a:1'),
        'Only HTTP proxies are supported',
      );
      expect(proxyEntryError('user@a:1'), 'Credentials must be user:password');
      expect(proxyEntryError('bad host:1'), 'Invalid host');
      expect(proxyEntryError('a:70000'), 'Invalid port');
      expect(proxyEntryError('a:2023'), isNull);
    });
  });

  group('proxy credentials', () {
    test('rejects spaces and semicolons in credentials', () {
      expect(
        proxyEntryError('u:p ss@a:1'),
        'Credentials cannot contain spaces or semicolons',
      );
      expect(
        proxyEntryError('u:p;ss@a:1'),
        'Credentials cannot contain spaces or semicolons',
      );
      expect(proxyEntryError('u:p@ss:w@a:1'), isNull);
    });

    test('maskProxyEntry hides the password', () {
      expect(
        maskProxyEntry('user:secret@a.example:6691'),
        'user:••••@a.example:6691',
      );
      expect(maskProxyEntry('a.example:6691'), 'a.example:6691');
    });

    test('withProxyCredentials adds credentials once', () {
      expect(
        withProxyCredentials('a.example:6691', 'user', 'secret'),
        'user:secret@a.example:6691',
      );
      expect(
        withProxyCredentials('x:y@a.example:6691', 'user', 'secret'),
        'x:y@a.example:6691',
      );
      expect(withProxyCredentials('a.example:6691', '', ''), 'a.example:6691');
    });
  });

  group('parsePacProxies', () {
    test('extracts unique PROXY entries from a TTV LOL PRO PAC', () {
      const pac = r'''
function FindProxyForURL(url, host) {
    // old video-weaver server
    if (shExpMatch(host, "video-weaver\.*\.hls\.ttvnw\.net")) {
      return "PROXY eu.example-proxy.com:6691";
    }
    // usher request proxying / twitch cdn assignment
    if (shExpMatch(host, "usher.ttvnw.net")) {
      return "PROXY eu.example-proxy.com:6691";
    }
    // proxy will return an error, so this will act as a "dns blackhole"
    return "DIRECT";
  }
''';
      final parsed = parsePacProxies(pac);
      expect(parsed.proxies, ['eu.example-proxy.com:6691']);
      expect(parsed.unsupported, 0);
    });

    test('keeps order and counts unsupported entries', () {
      const pac = '''
function FindProxyForURL(url, host) {
  /* return "PROXY commented.out:1"; */
  return "HTTPS secure.example:443; PROXY a.example:1; SOCKS5 s.example:1080; PROXY b.example:2; DIRECT";
}
''';
      final parsed = parsePacProxies(pac);
      expect(parsed.proxies, ['a.example:1', 'b.example:2']);
      expect(parsed.unsupported, 2);
    });
  });

  test('parseUserCountry reads v1 and v2 Usher formats', () {
    expect(
      parseUserCountry('#EXT-X-SESSION-DATA:DATA-ID="USER-COUNTRY",VALUE="RU"'),
      'RU',
    );
    expect(parseUserCountry('#EXT-X-TWITCH-INFO:USER-COUNTRY="DE"'), 'DE');
    expect(parseUserCountry('#EXTM3U'), isNull);
  });

  group('parseMultivariantPlaylist', () {
    test('keys variants by quality and resolves URLs', () {
      final parsed = parseMultivariantPlaylist(
        _master,
        Uri.parse('https://usher.ttvnw.net/api/v2/channel/hls/foo.m3u8'),
      );
      expect(parsed.keys, ['1080p60', '720p30', 'audio_only']);
      expect(
        parsed.urls['720p30'],
        'https://usher.ttvnw.net/api/v2/channel/hls/720p30.m3u8',
      );
    });

    test('dedupes identical quality keys', () {
      const body = '''
#EXTM3U
#EXT-X-STREAM-INF:RESOLUTION=1280x720,FRAME-RATE=30
https://a/1.m3u8
#EXT-X-STREAM-INF:RESOLUTION=1280x720,FRAME-RATE=30
https://a/2.m3u8
''';
      expect(parseMultivariantPlaylist(body, Uri.parse('https://a/')).keys, [
        '720p30',
        '720p30_1',
      ]);
    });
  });

  test('rewriteMultivariantPlaylist swaps only variant URIs', () {
    var i = 0;
    final out = rewriteMultivariantPlaylist(
      _master,
      Uri.parse('https://usher.ttvnw.net/x.m3u8'),
      (_) => 'http://local/${i++}.m3u8',
    );
    expect(out, contains('http://local/0.m3u8'));
    expect(out, contains('http://local/2.m3u8'));
    expect(out, isNot(contains('weaver.example')));
    expect(out, contains('#EXT-X-SESSION-DATA'));
  });

  test('absolutizeMediaPlaylist resolves segments and URI attributes', () {
    const body = '''
#EXTM3U
#EXT-X-MAP:URI="init.mp4"
#EXTINF:2.000,live
seg1.ts
https://cdn.example/seg2.ts
''';
    final out = absolutizeMediaPlaylist(
      body,
      Uri.parse('https://weaver.example/v1/playlist/a.m3u8'),
    );
    expect(out, contains('URI="https://weaver.example/v1/playlist/init.mp4"'));
    expect(out, contains('https://weaver.example/v1/playlist/seg1.ts'));
    expect(out, contains('https://cdn.example/seg2.ts'));
  });

  group('promoteTwitchPrefetch', () {
    const playlist =
        '#EXTM3U\n'
        '#EXT-X-VERSION:3\n'
        '#EXT-X-TARGETDURATION:5\n'
        '#EXT-X-MEDIA-SEQUENCE:100\n'
        '#EXTINF:2.002,live\n'
        'https://cdn/100.ts\n'
        '#EXTINF:2.002,live\n'
        'https://cdn/101.ts\n'
        '#EXT-X-TWITCH-PREFETCH:https://cdn/102.ts\n'
        '#EXT-X-TWITCH-PREFETCH:https://cdn/103.ts\n';

    test('promotes the first prefetch segment and drops the rest', () {
      final out = promoteTwitchPrefetch(playlist);
      expect(out, contains('#EXTINF:2.002,\nhttps://cdn/102.ts\n'));
      expect(out, isNot(contains('103.ts')));
      expect(out, isNot(contains('#EXT-X-TWITCH-PREFETCH')));
      expect(out.indexOf('101.ts'), lessThan(out.indexOf('102.ts')));
    });

    test('lowers the target duration to the real segment length', () {
      final out = promoteTwitchPrefetch(playlist);
      expect(out, contains('#EXT-X-TARGETDURATION:3\n'));
      expect(out, isNot(contains('#EXT-X-TARGETDURATION:5')));
    });

    test('can promote more than one segment', () {
      final out = promoteTwitchPrefetch(playlist, maxPromoted: 2);
      expect(out, contains('102.ts'));
      expect(out, contains('103.ts'));
    });

    test('falls back to 2 s when no segment has a duration', () {
      final out = promoteTwitchPrefetch(
        '#EXTM3U\n#EXT-X-TARGETDURATION:5\n'
        '#EXT-X-TWITCH-PREFETCH:https://cdn/1.ts\n',
      );
      expect(out, contains('#EXTINF:2.000,\nhttps://cdn/1.ts'));
      expect(out, contains('#EXT-X-TARGETDURATION:2\n'));
    });

    test('leaves playlists without prefetch segments unchanged', () {
      const plain = '#EXTM3U\n#EXT-X-TARGETDURATION:5\n#EXTINF:2.0,\na.ts\n';
      expect(promoteTwitchPrefetch(plain), plain);
    });
  });

  group('PlaylistProxy server', () {
    late HttpServer upstream;
    late String base;
    final hits = <String>[];

    setUp(() async {
      hits.clear();
      upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${upstream.port}';
      upstream.listen((req) {
        hits.add(req.uri.path);
        final body = switch (req.uri.path) {
          '/usher1.m3u8' =>
            '#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=1280x720,FRAME-RATE=30\n'
                '$base/weaver1.m3u8\n',
          '/usher2.m3u8' =>
            '#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=1280x720,FRAME-RATE=30\n'
                '$base/weaver2.m3u8\n',
          '/weaver1.m3u8' =>
            '#EXTM3U\n#EXT-X-DATERANGE:ID="a",CLASS="twitch-stitched-ad"\n'
                '#EXTINF:2.0,\nad.ts\n',
          '/weaver2.m3u8' => '#EXTM3U\n#EXTINF:2.0,live\nlive.ts\n',
          '/usher3.m3u8' =>
            '#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=1280x720,FRAME-RATE=30\n'
                '$base/weaver3.m3u8\n',
          '/weaver3.m3u8' =>
            '#EXTM3U\n#EXT-X-TARGETDURATION:5\n#EXTINF:2.000,live\n'
                'live.ts\n#EXT-X-TWITCH-PREFETCH:next.ts\n',
          _ => null,
        };
        req.response.statusCode = body == null ? 404 : 200;
        if (body != null) req.response.write(body);
        req.response.close();
      });
      PlaylistProxy.instance.configure(proxies: [], fullMode: false);
    });

    tearDown(() => upstream.close(force: true));

    Future<String> get(String url) async {
      final client = HttpClient();
      final res = await (await client.getUrl(Uri.parse(url))).close();
      final body = await res.transform(utf8.decoder).join();
      client.close();
      return body;
    }

    test('rewrites master and replaces ad playlists', () async {
      final session = await PlaylistProxy.instance.register(
        usherUrl: '$base/usher1.m3u8',
        refreshUsherUrl: () async => '$base/usher2.m3u8',
      );
      final master = await get(session.url);
      final variantUrl = master
          .split('\n')
          .firstWhere((l) => l.startsWith('http://127.0.0.1'));
      expect(variantUrl, endsWith('/v/0.m3u8'));

      final media = await get(variantUrl);
      expect(media, contains('$base/live.ts'));
      expect(media, isNot(contains('stitched-ad')));
      expect(hits, [
        '/usher1.m3u8',
        '/weaver1.m3u8',
        '/usher2.m3u8',
        '/weaver2.m3u8',
      ]);

      PlaylistProxy.instance.unregister(session.id);
      final client = HttpClient();
      final res = await (await client.getUrl(Uri.parse(session.url))).close();
      expect(res.statusCode, 404);
      client.close();
    });

    test('low-latency sessions promote prefetch segments', () async {
      final session = await PlaylistProxy.instance.register(
        usherUrl: '$base/usher3.m3u8',
        proxied: false,
        lowLatency: true,
      );
      final master = await get(session.url);
      final variantUrl = master
          .split('\n')
          .firstWhere((l) => l.startsWith('http://127.0.0.1'));
      final media = await get(variantUrl);
      expect(media, contains('#EXTINF:2.000,\n$base/next.ts'));
      expect(media, contains('#EXT-X-TARGETDURATION:2'));
      expect(hits, ['/usher3.m3u8', '/weaver3.m3u8']);
      PlaylistProxy.instance.unregister(session.id);
    });

    test('unproxied sessions leave ad playlists alone', () async {
      final session = await PlaylistProxy.instance.register(
        usherUrl: '$base/usher1.m3u8',
        refreshUsherUrl: () async => '$base/usher2.m3u8',
        proxied: false,
      );
      final master = await get(session.url);
      final variantUrl = master
          .split('\n')
          .firstWhere((l) => l.startsWith('http://127.0.0.1'));
      final media = await get(variantUrl);
      expect(media, contains('stitched-ad'));
      expect(hits, ['/usher1.m3u8', '/weaver1.m3u8']);
      PlaylistProxy.instance.unregister(session.id);
    });
  });

  group('LowLatencyMonitor', () {
    String playlist(int sequence, List<String> segments, {String? prefetch}) {
      final b = StringBuffer()
        ..writeln('#EXTM3U')
        ..writeln('#EXT-X-MEDIA-SEQUENCE:$sequence');
      for (final s in segments) {
        b
          ..writeln('#EXTINF:2.000,live')
          ..writeln(s);
      }
      if (prefetch != null) b.writeln('#EXT-X-TWITCH-PREFETCH:$prefetch');
      return b.toString();
    }

    test('steady stream has no anomalies', () {
      final m = LowLatencyMonitor();
      expect(m.check(playlist(10, ['a', 'b'], prefetch: 'c')), isEmpty);
      // Same playlist again before a new segment exists.
      expect(m.check(playlist(10, ['a', 'b'], prefetch: 'c')), isEmpty);
      expect(m.check(playlist(11, ['b', 'c'], prefetch: 'd')), isEmpty);
      expect(m.anomalies, 0);
      expect(m.reloads, 3);
    });

    test('reports the media sequence going back', () {
      final m = LowLatencyMonitor()..check(playlist(10, ['a'], prefetch: 'b'));
      expect(m.check(playlist(8, ['x'])), [contains('went back from 10 to 8')]);
      expect(m.withoutPrefetch, 1);
    });

    test('reports the promoted segment replaced or moved', () {
      final m = LowLatencyMonitor()
        ..check(playlist(10, ['a', 'b'], prefetch: 'c'));
      expect(m.check(playlist(11, ['b', 'z'], prefetch: 'd')), [
        contains('#12 was replaced'),
      ]);

      final moved = LowLatencyMonitor()
        ..check(playlist(10, ['a', 'b'], prefetch: 'c'));
      expect(moved.check(playlist(11, ['b', 'z', 'c'])), [
        contains('arrived as #13, was played as #12'),
      ]);
    });
  });

  group('PrefetchPinner', () {
    String playlist(
      int sequence,
      List<String> segments,
      List<String> prefetch,
    ) {
      final b = StringBuffer()
        ..writeln('#EXTM3U')
        ..writeln('#EXT-X-MEDIA-SEQUENCE:$sequence');
      for (final s in segments) {
        b
          ..writeln('#EXTINF:2.000,live')
          ..writeln(s);
      }
      for (final p in prefetch) {
        b.writeln('#EXT-X-TWITCH-PREFETCH:$p');
      }
      return b.toString();
    }

    test('keeps the prefetch URL once the segment gets its final URL', () {
      final pinner = PrefetchPinner();
      pinner.apply(playlist(10, ['a', 'b'], ['pre-c', 'pre-d']));
      // #12 is complete and listed as 'c'; the player already has 'pre-c'.
      final next = pinner.apply(playlist(11, ['b', 'c'], ['pre-d', 'pre-e']));
      expect(next, contains('\npre-c\n'));
      expect(next, isNot(contains('\nc\n')));

      final monitor = LowLatencyMonitor()
        ..check(pinner.apply(playlist(11, ['b', 'c'], ['pre-d', 'pre-e'])));
      expect(
        monitor.check(pinner.apply(playlist(12, ['c', 'd'], ['pre-e']))),
        isEmpty,
      );
    });

    test('pins only the promoted prefetch line', () {
      final pinner = PrefetchPinner();
      pinner.apply(playlist(10, ['a'], ['pre-b', 'pre-c']));
      final next = pinner.apply(playlist(10, ['a', 'b', 'c'], []));
      expect(next, contains('\npre-b\n'));
      expect(next, contains('\nc\n'));
    });

    test('drops pins when the sequence restarts', () {
      final pinner = PrefetchPinner();
      pinner.apply(playlist(10, ['a'], ['pre-b']));
      final restarted = pinner.apply(playlist(0, ['x', 'y'], []));
      expect(restarted, contains('\ny\n'));
      expect(restarted, isNot(contains('pre-b')));
    });

    test('leaves playlists without a media sequence alone', () {
      const plain = '#EXTM3U\n#EXTINF:2.000,\na\n';
      expect(PrefetchPinner().apply(plain), plain);
    });
  });
}
