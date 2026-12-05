import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:frosty/utils/diagnostics.dart';
import 'package:frosty/utils/fork_update.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Fork: uploads this launch's [Diagnostics] log to a private GitHub
/// repository, so it can be read on a computer without copying it off the
/// phone. One file per app launch:
/// `logs/<yyyy-mm-dd>/<HHmmss>-<build>.log`, overwritten as the log grows.
///
/// Needs a fine-grained personal access token limited to that repository
/// with "Contents: read and write". The token is kept in the keychain and
/// entered on the Diagnostics page; it is never part of the build.
class DiagnosticsUpload {
  DiagnosticsUpload._();

  static final instance = DiagnosticsUpload._();

  static const _tokenKey = 'diagnostics_github_token';
  static const _repoKey = 'diagnostics_github_repo';
  static const _autoKey = 'diagnostics_auto_upload';
  static const interval = Duration(minutes: 5);

  final _storage = const FlutterSecureStorage();
  Dio _dio = Dio();

  /// `owner/name` of the log repository.
  final repo = ValueNotifier<String>('');
  final autoUpload = ValueNotifier<bool>(false);
  final hasToken = ValueNotifier<bool>(false);

  /// Last upload result, for the Diagnostics page.
  final status = ValueNotifier<String?>(null);

  String? _token;
  String? _sha;
  int _uploadedLines = -1;
  Future<void>? _inFlight;
  Timer? _timer;
  AppLifecycleListener? _lifecycle;
  late final String _path = diagnosticsLogPath(
    Diagnostics.instance.launchTime,
    Diagnostics.instance.header,
  );

  /// Loads settings and starts automatic uploads if enabled. Never throws.
  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      repo.value =
          prefs.getString(_repoKey) ??
          defaultDiagnosticsRepo(forkUpdateSourceUrl) ??
          '';
      autoUpload.value = prefs.getBool(_autoKey) ?? false;
      _token = await _storage.read(key: _tokenKey);
      hasToken.value = _token?.isNotEmpty ?? false;
    } catch (e) {
      debugPrint('Diagnostics upload: init failed: $e');
    }
    // Upload when leaving the app (iOS gives a few seconds) and
    // periodically while new lines arrive.
    _lifecycle ??= AppLifecycleListener(onHide: _autoUploadIfNew);
    _timer ??= Timer.periodic(interval, (_) => _autoUploadIfNew());
  }

  Future<void> setRepo(String value) async {
    repo.value = value.trim();
    _sha = null;
    _uploadedLines = -1;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_repoKey, repo.value);
  }

  Future<void> setToken(String? value) async {
    final token = value?.trim();
    if (token == null || token.isEmpty) {
      _token = null;
      await _storage.delete(key: _tokenKey);
    } else {
      _token = token;
      await _storage.write(key: _tokenKey, value: token);
    }
    hasToken.value = _token != null;
  }

  Future<void> setAutoUpload(bool value) async {
    autoUpload.value = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoKey, value);
    if (value) _autoUploadIfNew();
  }

  @visibleForTesting
  set dio(Dio dio) => _dio = dio;

  void _autoUploadIfNew() {
    if (!autoUpload.value) return;
    if (Diagnostics.instance.launchLineCount == _uploadedLines) return;
    unawaited(upload());
  }

  /// Uploads this launch's log now. Returns an error message, or null.
  Future<String?> upload() async {
    final token = _token;
    if (token == null || token.isEmpty) return 'Set an access token first';
    if (!RegExp(r'^[\w.-]+/[\w.-]+$').hasMatch(repo.value)) {
      return 'Set the repository as owner/name';
    }
    // One upload at a time; a second request waits and then re-uploads.
    while (_inFlight != null) {
      await _inFlight;
    }
    final completer = Completer<void>();
    _inFlight = completer.future;
    final lines = Diagnostics.instance.launchLineCount;
    try {
      _sha = await putGitHubFile(
        dio: _dio,
        repo: repo.value,
        token: token,
        path: _path,
        content: Diagnostics.instance.exportLaunch(),
        sha: _sha,
      );
      _uploadedLines = lines;
      status.value = 'Uploaded ${_timeOfDay(DateTime.now())} → $_path';
      return null;
    } catch (e) {
      final message = describeUploadError(e);
      status.value = 'Upload failed: $message';
      // Not via debugPrint/diag on success, or every upload would create
      // a new line to upload. Failures are worth keeping.
      diag('upload', 'failed: $message');
      return message;
    } finally {
      _inFlight = null;
      completer.complete();
    }
  }

  static String _timeOfDay(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}';
}

/// `logs/2026-12-05/183012-9.log` for a launch at 18:30:12 of build 9.
@visibleForTesting
String diagnosticsLogPath(DateTime launch, String header) {
  String two(int v) => v.toString().padLeft(2, '0');
  final build = RegExp(r'\((\d+)\)').firstMatch(header)?.group(1) ?? 'dev';
  return 'logs/${launch.year}-${two(launch.month)}-${two(launch.day)}/'
      '${two(launch.hour)}${two(launch.minute)}${two(launch.second)}'
      '-$build.log';
}

/// `<owner>/frosty-diagnostics` for a feed at
/// `https://raw.githubusercontent.com/<owner>/...`, else null.
@visibleForTesting
String? defaultDiagnosticsRepo(String sourceUrl) {
  final uri = Uri.tryParse(sourceUrl);
  if (uri == null || uri.host != 'raw.githubusercontent.com') return null;
  if (uri.pathSegments.isEmpty) return null;
  return '${uri.pathSegments.first}/frosty-diagnostics';
}

/// Creates or replaces [path] in [repo] via the GitHub contents API and
/// returns the new blob SHA. [sha] is the previous upload's SHA; if it's
/// unknown or stale, the current one is fetched and the write retried.
@visibleForTesting
Future<String> putGitHubFile({
  required Dio dio,
  required String repo,
  required String token,
  required String path,
  required String content,
  String? sha,
}) async {
  final url = 'https://api.github.com/repos/$repo/contents/$path';
  final options = Options(
    headers: {
      'Authorization': 'Bearer $token',
      'Accept': 'application/vnd.github+json',
      'X-GitHub-Api-Version': '2022-11-28',
    },
  );

  Future<String> put(String? currentSha) async {
    final response = await dio.put<Map<String, dynamic>>(
      url,
      data: {
        'message': 'Diagnostics $path',
        'content': base64Encode(utf8.encode(content)),
        'sha': ?currentSha,
      },
      options: options,
    );
    return (response.data!['content'] as Map)['sha'] as String;
  }

  try {
    return await put(sha);
  } on DioException catch (e) {
    final code = e.response?.statusCode;
    // 409/422: the file exists and our SHA is missing or stale.
    if (code != 409 && code != 422) rethrow;
    final existing = await dio.get<Map<String, dynamic>>(url, options: options);
    return put(existing.data!['sha'] as String);
  }
}

/// Short, token-free description of an upload failure.
@visibleForTesting
String describeUploadError(Object error) {
  if (error is DioException) {
    final code = error.response?.statusCode;
    return switch (code) {
      401 => 'token rejected (401)',
      403 => 'token lacks access to the repository (403)',
      404 => 'repository not found or token lacks access (404)',
      null => error.message ?? error.type.name,
      _ => 'GitHub returned $code',
    };
  }
  return error.toString();
}
