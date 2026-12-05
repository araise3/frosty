import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

/// AltStore/SideStore source feed this build was published to. Set by the
/// SideStore workflow (`--dart-define=UPDATE_SOURCE_URL=...`); empty for
/// local builds, which disables the update check.
const forkUpdateSourceUrl = String.fromEnvironment('UPDATE_SOURCE_URL');

/// A newer build listed in the source feed.
typedef ForkUpdate = ({String version, int build});

/// Returns the newest build in an AltStore source [feed] if it is newer than
/// [currentBuild] (CFBundleVersion), otherwise null.
@visibleForTesting
ForkUpdate? newerBuildInSource(Object? feed, int currentBuild) {
  if (feed is! Map) return null;
  final apps = feed['apps'];
  if (apps is! List || apps.isEmpty || apps.first is! Map) return null;
  final versions = (apps.first as Map)['versions'];
  if (versions is! List) return null;

  ForkUpdate? newest;
  for (final entry in versions) {
    if (entry is! Map) continue;
    final build = int.tryParse('${entry['buildVersion']}');
    final version = entry['version'];
    if (build == null || version is! String) continue;
    if (build > (newest?.build ?? currentBuild)) {
      newest = (version: version, build: build);
    }
  }
  return newest;
}

/// Fetches the source feed and returns a newer build, if any. Never throws.
Future<ForkUpdate?> checkForForkUpdate({
  required String currentBuild,
  Dio? dio,
}) async {
  final build = int.tryParse(currentBuild);
  if (forkUpdateSourceUrl.isEmpty || build == null) return null;
  try {
    final response = await (dio ?? Dio()).get<Object?>(
      forkUpdateSourceUrl,
      options: Options(
        responseType: ResponseType.json,
        receiveTimeout: const Duration(seconds: 10),
      ),
    );
    return newerBuildInSource(response.data, build);
  } catch (e) {
    debugPrint('Fork update check failed: $e');
    return null;
  }
}

/// SideStore/AltStore add a `sidestore-<bundle id>` / `altstore-<bundle id>`
/// URL scheme to sideloaded apps and open it after installing or refreshing
/// them. Those launches aren't Twitch links.
bool isSideloadStoreCallback(Uri uri) {
  final scheme = uri.scheme.toLowerCase();
  return scheme.startsWith('sidestore-') || scheme.startsWith('altstore-');
}

/// Opens SideStore, falling back to AltStore, so the user can install the
/// update. Returns false if neither app is installed.
Future<bool> openSideloadStore() async {
  for (final scheme in ['sidestore://', 'altstore://']) {
    try {
      if (await launchUrl(Uri.parse(scheme))) return true;
    } catch (_) {
      // Not installed; try the next one.
    }
  }
  return false;
}
