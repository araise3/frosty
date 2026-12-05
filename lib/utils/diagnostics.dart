import 'dart:async';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

/// Fork: on-device playback diagnostics (ad proxy, low latency, quality
/// switches, stalls), kept in a ring buffer and mirrored to
/// `Documents/frosty-diagnostics.log`. On iOS that file is visible in the
/// Files app (On My iPhone → Frosty) and in iTunes/Finder file sharing, so it
/// can be copied to a computer. Settings → Diagnostics shows and copies it.
///
/// Besides explicit [log] calls, [captureDebugPrint] mirrors the player
/// and proxy `debugPrint` output that upstream already emits.
///
/// Every line is passed through [redactDiagnostics]: URL query strings
/// (playback tokens, signatures) and proxy passwords never reach the log.
class Diagnostics {
  Diagnostics._();

  static final instance = Diagnostics._();

  static const fileName = 'frosty-diagnostics.log';
  static const maxEntries = 4000;

  /// `debugPrint` prefixes worth keeping (upstream's player/stream logs and
  /// this fork's proxy).
  static const capturedPrefixes = [
    'NativeVideoStore',
    'PlaylistProxy',
    'ChatLatencySync',
    'StreamInfoPoller',
    'VideoStore',
  ];

  final _entries = <String>[];

  /// Lines logged since this app launch (for uploads, one file per launch).
  final _launchEntries = <String>[];
  final launchTime = DateTime.now();

  /// Lines logged since launch, including ones trimmed from the buffers.
  /// Increases monotonically, so uploaders can tell when there's news.
  int get launchLineCount => _launchLineCount;
  var _launchLineCount = 0;

  /// Bumped on every change, for UIs listening to the log.
  final changes = ValueNotifier<int>(0);

  File? _file;
  Timer? _flushTimer;
  AppLifecycleListener? _lifecycle;
  String _header = '';

  List<String> get entries => List.unmodifiable(_entries);

  /// Build and device, e.g. `Frosty 5.2.9 (9) on iPhone15,2, iOS 18.1`.
  String get header => _header;

  /// Loads the previous log and records an app-start line with the build
  /// and device. Never throws.
  Future<void> init() async {
    // Write out pending lines when the app leaves the foreground, so a
    // later kill doesn't lose them.
    _lifecycle ??= AppLifecycleListener(onInactive: flush, onHide: flush);
    try {
      final info = await PackageInfo.fromPlatform();
      var device = Platform.operatingSystem;
      if (Platform.isIOS) {
        final ios = await DeviceInfoPlugin().iosInfo;
        device = '${ios.utsname.machine}, iOS ${ios.systemVersion}';
      } else if (Platform.isAndroid) {
        final android = await DeviceInfoPlugin().androidInfo;
        device = '${android.model}, Android ${android.version.release}';
      }
      _header = 'Frosty ${info.version} (${info.buildNumber}) on $device';

      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/$fileName');
      _file = file;
      if (await file.exists()) {
        final previous = await file.readAsLines();
        _entries.insertAll(0, previous.where((l) => l.isNotEmpty));
        _trim();
      }
    } catch (e) {
      debugPrint('Diagnostics: init failed: $e');
    }
    log('app', 'start: $_header');
  }

  /// Records [message] under [category] (e.g. `proxy`, `player`).
  void log(String category, String message) {
    // One entry per line, so the log file round-trips through readAsLines.
    final text = redactDiagnostics(message).trim().replaceAll('\n', ' | ');
    final line = '${_timestamp(DateTime.now())} [$category] $text';
    _entries.add(line);
    _launchEntries.add(line);
    _launchLineCount++;
    _trim();
    changes.value++;
    _scheduleFlush();
  }

  /// Wraps the current [debugPrint] so lines starting with one of
  /// [capturedPrefixes] are also recorded.
  void captureDebugPrint() {
    final original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      original(message, wrapWidth: wrapWidth);
      if (message == null) return;
      for (final prefix in capturedPrefixes) {
        if (message.startsWith(prefix)) {
          log('debug', message);
          return;
        }
      }
    };
  }

  /// Also records uncaught Flutter and async errors (first lines of the
  /// stack), keeping the existing handlers.
  void captureErrors() {
    final flutterHandler = FlutterError.onError;
    FlutterError.onError = (details) {
      log(
        'error',
        '${details.exceptionAsString()} | ${_stackHead(details.stack)}',
      );
      flutterHandler?.call(details);
    };
    final asyncHandler = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      log('error', '$error | ${_stackHead(stack)}');
      return asyncHandler?.call(error, stack) ?? false;
    };
  }

  /// First stack frames on one line, so each log entry stays one line.
  static String _stackHead(StackTrace? stack) => (stack?.toString() ?? '')
      .split('\n')
      .where((l) => l.trim().isNotEmpty)
      .take(6)
      .map((l) => l.trim())
      .join(' | ');

  /// This launch's lines, newest last, with the build/device header.
  String exportLaunch() => [
    '# $_header',
    '# launched ${_timestamp(launchTime)}',
    ..._launchEntries,
  ].join('\n');

  /// The whole log, newest last, with the build/device header.
  String export() => [
    '# $_header',
    '# exported ${_timestamp(DateTime.now())}',
    ..._entries,
  ].join('\n');

  Future<void> clear() async {
    _entries.clear();
    changes.value++;
    log('app', 'log cleared: $_header');
    await flush();
  }

  Future<void> flush() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    final file = _file;
    if (file == null) return;
    try {
      await file.writeAsString('${_entries.join('\n')}\n', flush: true);
    } catch (e) {
      // Not via debugPrint: that would log the failure into the log.
      if (kDebugMode) print('Diagnostics: write failed: $e');
    }
  }

  void _scheduleFlush() {
    _flushTimer ??= Timer(const Duration(seconds: 2), flush);
  }

  void _trim() {
    if (_entries.length > maxEntries) {
      _entries.removeRange(0, _entries.length - maxEntries);
    }
    if (_launchEntries.length > maxEntries) {
      _launchEntries.removeRange(0, _launchEntries.length - maxEntries);
    }
  }

  static String _timestamp(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    final ms = t.millisecond.toString().padLeft(3, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}:${two(t.second)}.$ms';
  }
}

/// Shorthand for [Diagnostics.log].
void diag(String category, String message) =>
    Diagnostics.instance.log(category, message);

final _urlQueryRe = RegExp(r'''(https?://[^\s?'"]+)\?[^\s'"]*''');
final _credentialsRe = RegExp(r'''([A-Za-z0-9._%+-]+):([^\s@:/'"]+)@''');

/// Removes URL query strings (Usher tokens and signatures) and masks
/// `user:password@` credentials.
@visibleForTesting
String redactDiagnostics(String message) => message
    .replaceAllMapped(_urlQueryRe, (m) => '${m.group(1)}?…')
    .replaceAllMapped(_credentialsRe, (m) => '${m.group(1)}:••••@');
