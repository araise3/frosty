import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:frosty/apis/dio_client.dart';
import 'package:frosty/apis/twitch_gql_api.dart';
import 'package:frosty/utils/diagnostics.dart';

/// Returns a fresh Usher URL (new playback access token) for the channel.
typedef UsherUrlProvider = Future<String> Function();

/// TTV LOL PRO-style ad avoidance for the native player.
///
/// Twitch decides whether to stitch ads into a live stream based on where the
/// Usher (multivariant playlist) and Video Weaver (media playlist) requests
/// come from. TTV LOL PRO routes exactly those requests through a proxy in an
/// ad-free country and leaves the heavy video segments on a direct
/// connection. A browser extension can do that with a PAC script; the native
/// players (ExoPlayer / AVPlayer) can't be pointed at a per-host proxy, so
/// this runs a tiny loopback HTTP server instead:
///
/// * The player loads `http://127.0.0.1:<port>/<session>/master.m3u8`.
/// * The Usher playlist is fetched through the proxy and its variant URLs are
///   rewritten to point back at this server.
/// * Each Video Weaver playlist is fetched through the proxy (first request
///   per URL in optimized mode, every request in full mode) and returned with
///   segment URLs untouched, so segments stream directly from Twitch's CDN.
/// * Optimized mode mirrors TTV LOL PRO's ad replacement: if a Weaver
///   playlist still contains `stitched-ad`, a new token + Usher playlist is
///   fetched once and the replacement Weaver URLs are served instead.
///
/// Sessions can also skip the proxy entirely and only use the loopback
/// server for low latency: AVPlayer ignores Twitch's
/// `#EXT-X-TWITCH-PREFETCH` segments, so [promoteTwitchPrefetch] rewrites
/// them into normal segments (as the player plugin does on Android).
class PlaylistProxy {
  PlaylistProxy._();

  static final instance = PlaylistProxy._();

  /// TTV LOL PRO's default (community-run) optimized proxy.
  static const defaultProxies = ['chromium.api.cdn-perfprod.com:2023'];

  static const _timeout = Duration(seconds: 15);
  static const _playlistContentType = 'application/vnd.apple.mpegurl';

  HttpServer? _server;
  Future<HttpServer>? _starting;
  final _sessions = <String, _ProxySession>{};
  final _random = Random.secure();

  final HttpClient _direct = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..findProxy = (_) => 'DIRECT';
  HttpClient? _proxied;
  String? _proxyConfig;
  var _fullMode = false;

  /// Country Twitch saw for the most recent proxied stream (from Usher's
  /// `USER-COUNTRY`). If it's your own country, the proxy isn't working.
  final lastUserCountry = ValueNotifier<String?>(null);

  TwitchGqlApi? _proxiedGqlApi;

  /// GQL client whose requests go through the configured proxies (falling
  /// back to direct), for the PlaybackAccessToken request. TTV LOL PRO's PAC
  /// files proxy `gql.twitch.tv` too. Reads the current proxy config on
  /// every new connection, so [configure] changes apply without rebuilding.
  TwitchGqlApi get proxiedGqlApi => _proxiedGqlApi ??= TwitchGqlApi(
    DioClient.createClient()
      ..httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () => HttpClient()
          ..connectionTimeout = const Duration(seconds: 10)
          ..findProxy = (_) => _proxyConfig ?? 'DIRECT',
      ),
  );

  /// Downloads a PAC file (e.g. a TTV LOL PRO sponsor PAC) and returns the
  /// HTTP proxies it routes to, in order of appearance.
  static Future<({List<String> proxies, int unsupported})> importPac(
    Uri url,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..findProxy = (_) => 'DIRECT';
    try {
      final request = await client.getUrl(url).timeout(_timeout);
      final response = await request.close().timeout(_timeout);
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw HttpException('PAC server returned ${response.statusCode}');
      }
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(_timeout);
      final parsed = parsePacProxies(body);
      if (parsed.proxies.isEmpty) {
        throw FormatException(
          parsed.unsupported > 0
              ? 'This PAC only uses HTTPS/SOCKS proxies, which are not '
                    'supported'
              : 'No proxies found in this PAC file',
        );
      }
      return parsed;
    } finally {
      client.close(force: true);
    }
  }

  /// Applies proxy settings. [proxies] accepts TTV LOL PRO's format:
  /// `[http://][user:pass@]host[:port]`. Only HTTP proxies are supported
  /// (dart:io has no SOCKS client); other schemes are skipped.
  void configure({required List<String> proxies, required bool fullMode}) {
    _fullMode = fullMode;
    final config = buildFindProxyString(proxies);
    if (config == _proxyConfig) return;
    _proxyConfig = config;
    diag(
      'proxy',
      'configured ${proxies.map(maskProxyEntry).join(', ')} '
          '(${fullMode ? 'full' : 'optimized'} mode)',
    );
    _proxied?.close();
    _proxied = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      // Proxies are tried in order; DIRECT is the final fallback, like the
      // extension's PAC script.
      ..findProxy = (_) => config;
  }

  /// Registers a playback session for [usherUrl] and returns the loopback
  /// URL the player should load. [previousSessionId] is dropped, so callers
  /// can re-register on every (re)load without leaking sessions.
  ///
  /// [proxied] routes playlists through the configured proxies (ad
  /// blocking); [lowLatency] promotes Twitch's prefetch segments.
  Future<({String id, String url})> register({
    required String usherUrl,
    UsherUrlProvider? refreshUsherUrl,
    String? previousSessionId,
    bool proxied = true,
    bool lowLatency = false,
  }) async {
    if (previousSessionId != null) unregister(previousSessionId);
    final server = await _ensureStarted();
    final id = _randomId();
    _sessions[id] = _ProxySession(
      id,
      usherUrl,
      refreshUsherUrl,
      proxied: proxied,
      lowLatency: lowLatency,
    );
    diag(
      'proxy',
      'session $id: ad proxy ${proxied ? 'on' : 'off'}, '
          'low latency ${lowLatency ? 'on' : 'off'}',
    );
    return (
      id: id,
      url: 'http://${server.address.address}:${server.port}/$id/master.m3u8',
    );
  }

  void unregister(String id) => _sessions.remove(id);

  Future<HttpServer> _ensureStarted() {
    final server = _server;
    if (server != null) return Future.value(server);
    return _starting ??= HttpServer.bind(InternetAddress.loopbackIPv4, 0)
        .then((server) {
          _server = server;
          server.listen(
            _handle,
            // The OS can tear down the socket while the app is suspended;
            // forget it so the next registration binds a new one.
            onError: (Object e) {
              debugPrint('PlaylistProxy: server error: $e');
              _server = null;
            },
            onDone: () => _server = null,
            cancelOnError: true,
          );
          return server;
        })
        .whenComplete(() => _starting = null);
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      final segments = request.uri.pathSegments;
      final session = segments.isEmpty ? null : _sessions[segments.first];
      _Upstream? result;
      if (session != null) {
        if (segments.length == 2 && segments[1] == 'master.m3u8') {
          result = await _handleMaster(session);
        } else if (segments.length == 3 && segments[1] == 'v') {
          final index = int.tryParse(segments[2].split('.').first);
          if (index != null && index >= 0 && index < session.keys.length) {
            result = await _handleVariant(session, index);
          }
        }
      }
      if (result == null) {
        response.statusCode = HttpStatus.notFound;
      } else {
        response.statusCode = result.status;
        response.headers
          ..set(HttpHeaders.contentTypeHeader, _playlistContentType)
          ..set(HttpHeaders.cacheControlHeader, 'no-cache');
        if (request.method != 'HEAD') response.write(result.body);
      }
    } catch (e) {
      debugPrint('PlaylistProxy: request failed: $e');
      response.statusCode = HttpStatus.badGateway;
    } finally {
      await response.close().catchError((_) {});
    }
  }

  Future<_Upstream> _handleMaster(_ProxySession session) async {
    final stopwatch = Stopwatch()..start();
    final res = await _fetch(
      Uri.parse(session.usherUrl),
      proxied: session.proxied,
    );
    final via = session.proxied ? 'proxy' : 'direct';
    if (!res.ok) {
      diag(
        'proxy',
        'session ${session.id}: Usher HTTP ${res.status} via $via '
            '(${stopwatch.elapsedMilliseconds} ms)',
      );
      return res;
    }
    final country = parseUserCountry(res.body);
    if (session.proxied) lastUserCountry.value = country;
    final parsed = parseMultivariantPlaylist(res.body, res.uri);
    diag(
      'proxy',
      'session ${session.id}: Usher via $via in '
          '${stopwatch.elapsedMilliseconds} ms, country ${country ?? '?'}, '
          'qualities ${parsed.keys.join(' ')}',
    );
    session
      ..keys = parsed.keys
      ..assigned = parsed.urls
      ..replacement = null
      ..notProxied.clear()
      ..proxiedCount.clear()
      ..consecutiveAdResponses = 0
      ..consecutiveAdCooldown = 0;
    final port = _server!.port;
    var index = 0;
    final body = rewriteMultivariantPlaylist(
      res.body,
      res.uri,
      (_) => 'http://127.0.0.1:$port/${session.id}/v/${index++}.m3u8',
    );
    return _Upstream(res.status, body, res.uri);
  }

  Future<_Upstream> _handleVariant(
    _ProxySession session,
    int index, {
    bool isRetry = false,
  }) async {
    await session.replacing?.catchError((_) {});

    final key = session.keys[index];
    var url = session.assigned[key]!;
    final replacement = session.replacement;
    if (replacement != null && replacement.isNotEmpty) {
      url = replacement[key] ?? replacement.values.first;
    }

    final proxiedCount = session.proxiedCount[url] ?? 0;
    final shouldProxy =
        session.proxied &&
        !session.notProxied.contains(url) &&
        (_fullMode || proxiedCount < 1);
    if (shouldProxy) session.proxiedCount[url] = proxiedCount + 1;

    final stopwatch = Stopwatch()..start();
    final res = await _fetch(Uri.parse(url), proxied: shouldProxy);
    final elapsed = stopwatch.elapsedMilliseconds;
    final via = shouldProxy ? 'proxy' : 'direct';
    if (!res.ok) {
      diag(
        'proxy',
        'session ${session.id}: $key playlist HTTP ${res.status} via $via '
            '($elapsed ms)',
      );
      return res;
    }
    if (session.loggedKeys.add(key)) {
      diag(
        'proxy',
        'session ${session.id}: first $key playlist via $via in $elapsed ms',
      );
    } else if (elapsed > 1500) {
      diag(
        'proxy',
        'session ${session.id}: slow $key playlist via $via ($elapsed ms)',
      );
    }

    // Ad replacement — optimized mode only, as in TTV LOL PRO.
    if (session.proxied && !_fullMode) {
      final hasAd = res.body.toLowerCase().contains('stitched-ad');
      if (hasAd) {
        debugPrint('PlaylistProxy: ad detected in $key');
        session
          ..consecutiveAdResponses += 1
          ..consecutiveAdCooldown = 15;
        if (session.consecutiveAdResponses <= 1 &&
            session.refreshUsherUrl != null &&
            !isRetry) {
          try {
            // If this request was already proxied, try a direct Usher
            // playlist instead: a different USER-IP may not get the ad.
            await _replace(session, proxied: !shouldProxy);
            return await _handleVariant(session, index, isRetry: true);
          } catch (e) {
            debugPrint('PlaylistProxy: ad replacement failed: $e');
          }
        } else if (session.consecutiveAdResponses == 2) {
          debugPrint(
            'PlaylistProxy: both proxied and direct streams contain ads',
          );
          // Prefer the proxied stream from now on.
          if (!shouldProxy) session.replacement = null;
        }
      } else if (session.consecutiveAdCooldown > 0) {
        // Twitch doesn't always send the ad right away.
        session.consecutiveAdCooldown -= 1;
      } else {
        session.consecutiveAdResponses = 0;
      }
    }

    // Low latency: keep promoted segment URLs stable, then promote.
    final pinned = session.lowLatency
        ? session.prefetchPinners
              .putIfAbsent(key, PrefetchPinner.new)
              .apply(res.body)
        : res.body;
    final body = session.lowLatency ? promoteTwitchPrefetch(pinned) : res.body;
    if (session.lowLatency) _checkLowLatency(session, key, pinned);
    if (session.lowLatency && !session.loggedLowLatency) {
      session.loggedLowLatency = true;
      final prefetch = '#EXT-X-TWITCH-PREFETCH:'.allMatches(res.body).length;
      final target = RegExp(
        r'#EXT-X-TARGETDURATION:(\d+)',
      ).firstMatch(body)?.group(1);
      diag(
        'proxy',
        'session ${session.id}: low latency on $key: $prefetch prefetch '
            'segment(s) listed, target duration now ${target ?? '?'} s',
      );
    }
    return _Upstream(
      res.status,
      absolutizeMediaPlaylist(body, res.uri),
      res.uri,
    );
  }

  /// Logs playlist anomalies behind low-latency jumps (first
  /// [_maxAnomalyLines] per session) plus a summary per quality every
  /// minute.
  void _checkLowLatency(_ProxySession session, String key, String raw) {
    final monitor = session.lowLatencyMonitors.putIfAbsent(
      key,
      LowLatencyMonitor.new,
    );
    for (final issue in monitor.check(raw)) {
      if (session.anomalyLines++ < _maxAnomalyLines) {
        diag('lowlatency', 'session ${session.id} $key: $issue');
      }
    }
    final now = DateTime.now();
    final last = session.lowLatencySummaryAt[key];
    if (last == null) {
      session.lowLatencySummaryAt[key] = now;
    } else if (now.difference(last) >= const Duration(minutes: 1)) {
      session.lowLatencySummaryAt[key] = now;
      diag(
        'lowlatency',
        'session ${session.id} $key: ${monitor.reloads} reloads, '
            '${monitor.anomalies} anomalies, ${monitor.withoutPrefetch} '
            'without prefetch',
      );
    }
  }

  static const _maxAnomalyLines = 50;

  Future<void> _replace(_ProxySession session, {required bool proxied}) {
    final completer = Completer<void>();
    session.replacing = completer.future;
    () async {
      try {
        final usherUrl = await session.refreshUsherUrl!();
        final res = await _fetch(Uri.parse(usherUrl), proxied: proxied);
        if (!res.ok) throw HttpException('Usher returned ${res.status}');
        final parsed = parseMultivariantPlaylist(res.body, res.uri);
        if (parsed.urls.isEmpty) throw const FormatException('Empty Usher');
        session.replacement = parsed.urls;
        if (!proxied) session.notProxied.addAll(parsed.urls.values);
        diag(
          'proxy',
          'session ${session.id}: replacement playlists fetched '
              '${proxied ? 'via proxy' : 'directly'}',
        );
        completer.complete();
      } catch (e, st) {
        completer.completeError(e, st);
      } finally {
        session.replacing = null;
      }
    }();
    return completer.future;
  }

  Future<_Upstream> _fetch(Uri uri, {required bool proxied}) async {
    final client = proxied ? (_proxied ?? _direct) : _direct;
    final request = await client.getUrl(uri).timeout(_timeout);
    TwitchGqlApi.playbackHttpHeaders.forEach(request.headers.set);
    final response = await request.close().timeout(_timeout);
    final bytes = await response
        .fold<BytesBuilder>(BytesBuilder(copy: false), (b, d) => b..add(d))
        .timeout(_timeout);
    final finalUri = response.redirects.isEmpty
        ? uri
        : uri.resolveUri(response.redirects.last.location);
    return _Upstream(
      response.statusCode,
      utf8.decode(bytes.takeBytes(), allowMalformed: true),
      finalUri,
    );
  }

  /// Checks that [entry] can tunnel to Usher on its own (no DIRECT
  /// fallback) and measures the round trip.
  static Future<ProxyTestResult> testProxy(String entry) async {
    final String normalized;
    try {
      normalized = normalizeProxyEntry(entry);
    } on FormatException catch (e) {
      return ProxyTestResult.failed(e.message);
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..findProxy = (_) => 'PROXY $normalized';
    final stopwatch = Stopwatch()..start();
    try {
      final request = await client
          .getUrl(Uri.parse('https://usher.ttvnw.net/'))
          .timeout(_timeout);
      TwitchGqlApi.playbackHttpHeaders.forEach(request.headers.set);
      final response = await request.close().timeout(_timeout);
      await response.drain<void>().timeout(_timeout);
      // Any HTTP response from Usher means the tunnel works.
      diag(
        'proxy',
        'test ${maskProxyEntry(normalized)}: OK in '
            '${stopwatch.elapsedMilliseconds} ms',
      );
      return ProxyTestResult.reachable(stopwatch.elapsed);
    } on TimeoutException {
      diag('proxy', 'test ${maskProxyEntry(normalized)}: timed out');
      return const ProxyTestResult.failed('Timed out');
    } catch (e) {
      final message = e is SocketException ? e.message : e.toString();
      diag('proxy', 'test ${maskProxyEntry(normalized)}: $message');
      return ProxyTestResult.failed(
        message.contains('407')
            ? 'Proxy needs credentials (user:pass@host:port)'
            : message,
      );
    } finally {
      client.close(force: true);
    }
  }

  String _randomId() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

class _ProxySession {
  _ProxySession(
    this.id,
    this.usherUrl,
    this.refreshUsherUrl, {
    required this.proxied,
    required this.lowLatency,
  });

  final String id;
  final String usherUrl;
  final UsherUrlProvider? refreshUsherUrl;
  final bool proxied;
  final bool lowLatency;

  /// Diagnostics: qualities already logged, low-latency rewrite logged.
  final loggedKeys = <String>{};
  var loggedLowLatency = false;
  final prefetchPinners = <String, PrefetchPinner>{};
  final lowLatencyMonitors = <String, LowLatencyMonitor>{};
  final lowLatencySummaryAt = <String, DateTime>{};
  var anomalyLines = 0;

  /// Rewritten-master index → quality key.
  List<String> keys = [];

  /// Quality key → Video Weaver URL from the original Usher response.
  Map<String, String> assigned = {};

  /// Quality key → Video Weaver URL from a replacement Usher response.
  Map<String, String>? replacement;

  final notProxied = <String>{};
  final proxiedCount = <String, int>{};
  var consecutiveAdResponses = 0;
  var consecutiveAdCooldown = 0;
  Future<void>? replacing;
}

class _Upstream {
  const _Upstream(this.status, this.body, this.uri);

  final int status;
  final String body;
  final Uri uri;

  bool get ok => status >= 200 && status < 300;
}

/// Result of [PlaylistProxy.testProxy].
class ProxyTestResult {
  const ProxyTestResult.reachable(Duration this.latency) : error = null;
  const ProxyTestResult.failed(String this.error) : latency = null;

  final Duration? latency;
  final String? error;

  bool get ok => error == null;
}

final _hostPortRe = RegExp(
  r'^([A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?|\[[0-9A-Fa-f:.]+\])'
  r'(?::(\d{1,5}))?$',
);

/// Normalizes a TTV LOL PRO-style proxy entry
/// (`[http://][user:pass@]host[:port]`) to `[user:pass@]host:port`.
/// Throws a [FormatException] with a user-facing message when invalid.
String normalizeProxyEntry(String input) {
  var raw = input.trim();
  if (raw.isEmpty) throw const FormatException('Enter a proxy address');
  final schemeEnd = raw.indexOf('://');
  if (schemeEnd != -1) {
    final scheme = raw.substring(0, schemeEnd).toLowerCase();
    if (scheme != 'http') {
      throw const FormatException('Only HTTP proxies are supported');
    }
    raw = raw.substring(schemeEnd + 3);
  }
  raw = raw.replaceAll(RegExp(r'/+$'), '');
  final at = raw.lastIndexOf('@');
  final credentials = at == -1 ? null : raw.substring(0, at);
  if (credentials != null &&
      (!credentials.contains(':') || credentials.startsWith(':'))) {
    throw const FormatException('Credentials must be user:password');
  }
  if (credentials != null && RegExp(r'[\s;]').hasMatch(credentials)) {
    throw const FormatException(
      'Credentials cannot contain spaces or semicolons',
    );
  }
  final match = _hostPortRe.firstMatch(at == -1 ? raw : raw.substring(at + 1));
  if (match == null) throw const FormatException('Invalid host');
  // TTV LOL PRO defaults to 3128 when no port is given.
  final port = int.parse(match.group(2) ?? '3128');
  if (port < 1 || port > 65535) throw const FormatException('Invalid port');
  return '${credentials != null ? '$credentials@' : ''}${match.group(1)}:$port';
}

/// [entry] with its password masked, for display.
String maskProxyEntry(String entry) {
  final at = entry.lastIndexOf('@');
  if (at == -1) return entry;
  final colon = entry.indexOf(':');
  if (colon == -1 || colon > at) return entry;
  return '${entry.substring(0, colon)}:••••${entry.substring(at)}';
}

/// Adds `user:pass@` to [entry] unless it already has credentials.
String withProxyCredentials(String entry, String username, String password) {
  if (username.isEmpty || entry.contains('@')) return entry;
  return normalizeProxyEntry('$username:$password@$entry');
}

/// User-facing validation message for a proxy entry, or null if valid.
String? proxyEntryError(String input) {
  try {
    normalizeProxyEntry(input);
    return null;
  } on FormatException catch (e) {
    return e.message;
  }
}

/// Converts TTV LOL PRO-style proxy entries into a dart:io `findProxy`
/// string, always ending in `DIRECT`. Invalid entries are skipped.
@visibleForTesting
String buildFindProxyString(List<String> proxies) {
  final entries = <String>[];
  for (final raw in proxies) {
    if (raw.trim().isEmpty) continue;
    try {
      entries.add('PROXY ${normalizeProxyEntry(raw)}');
    } on FormatException catch (e) {
      debugPrint('PlaylistProxy: skipping proxy "$raw": ${e.message}');
    }
  }
  entries.add('DIRECT');
  return entries.join('; ');
}

final _pacCommentRe = RegExp(r'/\*[\s\S]*?\*/|//[^\n]*');
final _pacProxyRe = RegExp(r'\b(PROXY|HTTPS|SOCKS[45]?)\s+([^\s;"\x27]+)');

/// Extracts proxy entries from a PAC file's `return "..."` strings. Only
/// `PROXY` (plain HTTP) entries are usable; HTTPS/SOCKS ones are counted in
/// `unsupported`. Duplicates are dropped, order is kept.
@visibleForTesting
({List<String> proxies, int unsupported}) parsePacProxies(String pac) {
  final proxies = <String>[];
  var unsupported = 0;
  final code = pac.replaceAll(_pacCommentRe, '');
  for (final match in _pacProxyRe.allMatches(code)) {
    if (match.group(1) != 'PROXY') {
      unsupported++;
      continue;
    }
    try {
      final entry = normalizeProxyEntry(match.group(2)!);
      if (!proxies.contains(entry)) proxies.add(entry);
    } on FormatException {
      unsupported++;
    }
  }
  return (proxies: proxies, unsupported: unsupported);
}

final _userCountryRe = RegExp(
  r'USER-COUNTRY"?(?:,VALUE)?="([A-Z]{2})"',
  caseSensitive: false,
);

/// The country Twitch attributed an Usher response to (`USER-COUNTRY`).
@visibleForTesting
String? parseUserCountry(String usherBody) =>
    _userCountryRe.firstMatch(usherBody)?.group(1)?.toUpperCase();

/// Parses a Twitch Usher multivariant playlist into quality keys (in playlist
/// order) and key → absolute media playlist URL. Keys match TTV LOL PRO's
/// (`<height>p<fps>`, falling back to the VIDEO/NAME attribute or index) so
/// original and replacement playlists line up by quality.
@visibleForTesting
({List<String> keys, Map<String, String> urls}) parseMultivariantPlaylist(
  String body,
  Uri base,
) {
  final keys = <String>[];
  final urls = <String, String>{};
  final keyCount = <String, int>{};
  Map<String, String>? pendingAttributes;
  for (final rawLine in const LineSplitter().convert(body)) {
    final line = rawLine.trim();
    if (line.startsWith('#EXT-X-STREAM-INF:')) {
      pendingAttributes = _parseAttributes(
        line.substring('#EXT-X-STREAM-INF:'.length),
      );
    } else if (pendingAttributes != null &&
        line.isNotEmpty &&
        !line.startsWith('#')) {
      final key = _qualityKey(pendingAttributes, keys.length);
      final count = keyCount[key] ?? 0;
      keyCount[key] = count + 1;
      final uniqueKey = count == 0 ? key : '${key}_$count';
      keys.add(uniqueKey);
      urls[uniqueKey] = base.resolve(line).toString();
      pendingAttributes = null;
    }
  }
  return (keys: keys, urls: urls);
}

/// Replaces each variant URI with [localUrl] and absolutizes any other
/// `URI="..."` attributes so nothing resolves against the loopback server.
@visibleForTesting
String rewriteMultivariantPlaylist(
  String body,
  Uri base,
  String Function(String upstreamUrl) localUrl,
) {
  final out = StringBuffer();
  var expectVariant = false;
  for (final rawLine in const LineSplitter().convert(body)) {
    final line = rawLine.trim();
    if (line.startsWith('#EXT-X-STREAM-INF:')) {
      expectVariant = true;
      out.writeln(line);
    } else if (expectVariant && line.isNotEmpty && !line.startsWith('#')) {
      out.writeln(localUrl(base.resolve(line).toString()));
      expectVariant = false;
    } else {
      out.writeln(_absolutizeUriAttributes(line, base));
    }
  }
  return out.toString();
}

/// Makes segment and `URI="..."` references absolute so the player fetches
/// them directly from Twitch instead of from the loopback server.
@visibleForTesting
String absolutizeMediaPlaylist(String body, Uri base) {
  final out = StringBuffer();
  for (final rawLine in const LineSplitter().convert(body)) {
    final line = rawLine.trim();
    if (line.isEmpty) {
      out.writeln();
    } else if (line.startsWith('#')) {
      out.writeln(_absolutizeUriAttributes(line, base));
    } else {
      out.writeln(base.resolve(line).toString());
    }
  }
  return out.toString();
}

/// Keeps the URL of a promoted prefetch segment for good.
///
/// Twitch serves a segment that is still being written under a prefetch
/// URL; once it is complete, the playlist lists the same bytes under a new
/// URL at the same media sequence number. After [promoteTwitchPrefetch] has
/// handed the prefetch URL to AVPlayer as segment N, a later playlist
/// naming a different URI for N makes the player jump (a frame from ahead,
/// then back) and rebuffer. This rewrites every playlist so a sequence
/// number keeps the first URL the player was given for it.
///
/// Run it on the raw playlist before [promoteTwitchPrefetch].
@visibleForTesting
class PrefetchPinner {
  PrefetchPinner({this.maxPromoted = 1});

  final int maxPromoted;
  final _pinned = <int, String>{};
  int? _lastSequence;

  String apply(String playlist) {
    final lines = const LineSplitter().convert(playlist);
    final sequence = int.tryParse(
      lines
              .firstWhere(
                (l) => l.startsWith(_mediaSequenceTag),
                orElse: () => '',
              )
              .split(':')
              .skip(1)
              .firstOrNull ??
          '',
    );
    if (sequence == null) return playlist;
    final last = _lastSequence;
    // A restarted sequence (new stream session) invalidates every pin.
    if (last != null && sequence < last) _pinned.clear();
    _lastSequence = sequence;
    _pinned.removeWhere((seq, _) => seq < sequence);

    final out = StringBuffer();
    var index = 0;
    var prefetched = 0;
    var afterExtinf = false;
    for (final line in lines) {
      if (line.startsWith(_extinfTag)) {
        afterExtinf = true;
        out.writeln(line);
      } else if (afterExtinf && line.isNotEmpty && !line.startsWith('#')) {
        afterExtinf = false;
        out.writeln(_pinned[sequence + index] ?? line);
        index++;
      } else if (line.startsWith(_prefetchTag) &&
          prefetched < maxPromoted &&
          line.length > _prefetchTag.length) {
        final url = line.substring(_prefetchTag.length).trim();
        final pinned = _pinned.putIfAbsent(
          sequence + index + prefetched,
          () => url,
        );
        prefetched++;
        out.writeln('$_prefetchTag$pinned');
      } else {
        out.writeln(line);
      }
    }
    return out.toString();
  }
}

const _prefetchTag = '#EXT-X-TWITCH-PREFETCH:';
const _extinfTag = '#EXTINF:';
const _targetDurationTag = '#EXT-X-TARGETDURATION:';

/// Twitch low-latency for AVPlayer, ported from the player plugin's Android
/// `TwitchLowLatencyHlsPlaylistParserFactory`.
///
/// Twitch lists the segments the encoder is still writing as
/// `#EXT-X-TWITCH-PREFETCH:<url>` at the end of each media playlist. The web
/// player plays them to stay near the live edge; AVPlayer drops the unknown
/// tag and stays ~2 segments further back. This rewrites the first
/// [maxPromoted] prefetch lines into normal `#EXTINF` segments (the newer one
/// is still being written, and playing it tends to stall) and drops the rest.
///
/// Twitch also advertises `#EXT-X-TARGETDURATION:5` while emitting ~2 s
/// segments. Players pace playlist reloads and their live-edge offset off
/// the target duration, so it is lowered to the real segment duration
/// (rounded up, which keeps the playlist spec-valid).
@visibleForTesting
String promoteTwitchPrefetch(String playlist, {int maxPromoted = 1}) {
  if (!playlist.contains(_prefetchTag)) return playlist;
  final lines = const LineSplitter().convert(playlist);

  // Reuse the stream's own segment duration.
  var duration = '2.000';
  for (final line in lines.reversed) {
    if (line.startsWith(_extinfTag)) {
      final value = line.substring(_extinfTag.length).split(',').first.trim();
      if (double.tryParse(value) != null) duration = value;
      break;
    }
  }
  final target = max(1, double.parse(duration).ceil());

  final out = StringBuffer();
  var promoted = 0;
  for (final line in lines) {
    if (line.startsWith(_prefetchTag)) {
      final url = line.substring(_prefetchTag.length).trim();
      if (url.isNotEmpty && promoted < maxPromoted) {
        out
          ..writeln('$_extinfTag$duration,')
          ..writeln(url);
        promoted++;
      }
    } else if (line.startsWith(_targetDurationTag)) {
      out.writeln('$_targetDurationTag$target');
    } else {
      out.writeln(line);
    }
  }
  return out.toString();
}

final _attributeRe = RegExp(r'([A-Z0-9-]+)=("[^"]*"|[^,]*)');
final _uriAttributeRe = RegExp(r'URI="([^"]*)"');

Map<String, String> _parseAttributes(String list) => {
  for (final m in _attributeRe.allMatches(list))
    m.group(1)!: m.group(2)!.replaceAll('"', ''),
};

String _qualityKey(Map<String, String> attributes, int index) {
  final resolution = attributes['RESOLUTION'];
  if (resolution != null && resolution.contains('x')) {
    final height = resolution.split('x').last;
    final fps = double.tryParse(attributes['FRAME-RATE'] ?? '');
    return '${height}p${fps != null ? fps.round() : ''}';
  }
  return attributes['VIDEO'] ?? attributes['IVS-NAME'] ?? 'idx_$index';
}

String _absolutizeUriAttributes(String line, Uri base) {
  if (!line.startsWith('#') || !line.contains('URI="')) return line;
  return line.replaceAllMapped(
    _uriAttributeRe,
    (m) => 'URI="${base.resolve(m.group(1)!)}"',
  );
}

/// Fork diagnostics: checks consecutive raw (unrewritten) Twitch media
/// playlists of one quality for things that make low-latency playback jump
/// (a frame from ahead, then back): the media sequence going backwards,
/// the segment we promoted from the prefetch line not showing up where it
/// was promised, or a reload with no prefetch line at all.
@visibleForTesting
class LowLatencyMonitor {
  int? _lastSequence;
  String? _promisedUrl;
  int? _promisedSequence;

  var reloads = 0;
  var anomalies = 0;
  var withoutPrefetch = 0;

  /// Returns a description of each anomaly in [playlist] (empty if none).
  List<String> check(String playlist) {
    reloads++;
    final found = <String>[];
    final lines = const LineSplitter().convert(playlist);
    final sequence = int.tryParse(
      lines
              .firstWhere(
                (l) => l.startsWith(_mediaSequenceTag),
                orElse: () => '',
              )
              .split(':')
              .skip(1)
              .firstOrNull ??
          '',
    );
    final segments = <String>[];
    String? prefetch;
    var afterExtinf = false;
    for (final line in lines) {
      if (line.startsWith(_extinfTag)) {
        afterExtinf = true;
      } else if (afterExtinf && line.isNotEmpty && !line.startsWith('#')) {
        segments.add(line.trim());
        afterExtinf = false;
      } else if (prefetch == null && line.startsWith(_prefetchTag)) {
        prefetch = line.substring(_prefetchTag.length).trim();
      }
    }

    final last = _lastSequence;
    if (sequence != null && last != null && sequence < last) {
      found.add('media sequence went back from $last to $sequence');
    }

    final promisedUrl = _promisedUrl;
    final promisedSequence = _promisedSequence;
    if (promisedUrl != null && promisedSequence != null && sequence != null) {
      final index = segments.indexOf(promisedUrl);
      if (index != -1) {
        final actual = sequence + index;
        if (actual != promisedSequence) {
          found.add(
            'promoted segment arrived as #$actual, was played as '
            '#$promisedSequence',
          );
        }
      } else if (sequence <= promisedSequence &&
          sequence + segments.length > promisedSequence) {
        found.add(
          'promoted segment #$promisedSequence was replaced by a '
          'different segment',
        );
      }
    }

    if (prefetch == null) withoutPrefetch++;
    _lastSequence = sequence;
    _promisedUrl = prefetch;
    _promisedSequence = sequence == null || prefetch == null
        ? null
        : sequence + segments.length;
    anomalies += found.length;
    return found;
  }
}

const _mediaSequenceTag = '#EXT-X-MEDIA-SEQUENCE:';
