import 'dart:async';
import 'dart:io';

import 'package:better_native_video_player/better_native_video_player.dart';
import 'package:flutter/foundation.dart';
import 'package:frosty/apis/base_api_client.dart';
import 'package:frosty/apis/twitch_gql_api.dart';
import 'package:frosty/constants.dart';
import 'package:frosty/models/playback_access_token.dart';
import 'package:frosty/models/video.dart';
import 'package:frosty/screens/channel/video/quality_menu.dart';
import 'package:frosty/screens/settings/stores/auth_store.dart';
import 'package:frosty/screens/settings/stores/settings_store.dart';
import 'package:frosty/utils/diagnostics.dart';
import 'package:frosty/utils/vod_discovery.dart';
import 'package:mobx/mobx.dart';
import 'package:shared_preferences/shared_preferences.dart';

part 'vod_player_store.g.dart';

class VodPlayerStore = VodPlayerStoreBase with _$VodPlayerStore;

/// Plays one Twitch VOD in the native player (with its own controls),
/// lets the viewer pick a quality and remembers where they stopped.
abstract class VodPlayerStoreBase with Store {
  static int _nextId = 100000;

  /// Label of the adaptive quality, first in [availableQualities].
  static const autoQuality = 'Auto';

  /// Positions closer than this to the start aren't worth resuming from.
  static const minResumePosition = Duration(seconds: 30);

  /// Within this of the end the video counts as watched; its saved position
  /// is cleared so it starts over next time.
  static const finishedMargin = Duration(seconds: 60);

  /// How long a seek queued for a quality switch waits for playback to
  /// restart before it's dropped (so a later resume can't jump back).
  static const _pendingSeekTimeout = Duration(seconds: 15);

  final VideoTwitch video;
  final TwitchGqlApi twitchGqlApi;
  final AuthStore authStore;
  final SettingsStore settingsStore;

  /// Start here instead of the saved position (e.g. from a `?t=` link).
  final Duration? startAt;

  @readonly
  NativeVideoPlayerController? _controller;

  @readonly
  var _loading = true;

  @readonly
  String? _error;

  /// `Auto`, then the video's qualities, highest first.
  @readonly
  var _availableQualities = <String>[autoQuality];

  /// Qualities that exist for this video but require a subscription.
  @readonly
  var _restrictedQualities = <String>[];

  @readonly
  var _quality = autoQuality;

  List<NativeVideoPlayerQuality> _qualityObjects = [];
  StreamSubscription<List<NativeVideoPlayerQuality>>? _qualitiesSub;

  /// Quality to switch to once the video first plays (the live player waits
  /// for that too before switching).
  String? _initialQuality;
  var _hasPlayedOnce = false;

  StreamSubscription<Duration>? _positionSub;
  Duration? _pendingSeek;
  Timer? _pendingSeekTimer;
  Duration _lastPosition = Duration.zero;
  DateTime _lastSaved = DateTime.fromMillisecondsSinceEpoch(0);
  var _disposed = false;

  VodPlayerStoreBase({
    required this.video,
    required this.twitchGqlApi,
    required this.authStore,
    required this.settingsStore,
    this.startAt,
  }) {
    _controller = NativeVideoPlayerController(
      id: _nextId++,
      autoPlay: true,
      // Default true: the platform controls give seek, PiP and fullscreen.
      mediaInfo: NativeVideoPlayerMediaInfo(
        title: video.title,
        subtitle: video.userName,
        artworkUrl: video.thumbnail(width: 640, height: 360),
      ),
    )..addActivityListener(_onActivity);
    load();
  }

  static String positionKey(String videoId) => 'vod_position_$videoId';

  /// Where to start a video of [length] given the [saved] position: null
  /// (from the beginning) when nothing useful was saved.
  static Duration? resumePosition(Duration? saved, Duration length) {
    if (saved == null || saved < minResumePosition) return null;
    if (length > Duration.zero && saved > length - finishedMargin) return null;
    return saved;
  }

  /// The quality to start on, like the live player: the highest when
  /// [preferHighest] is set, otherwise the channel's last-picked quality
  /// if this video has it. Null means stay on Auto.
  static String? startingQuality(
    List<String> available, {
    required bool preferHighest,
    String? lastPicked,
  }) {
    final fixed = available.where((q) => q != autoQuality).toList();
    if (fixed.isEmpty) return null;
    if (preferHighest) return fixed.first;
    if (lastPicked != null && lastPicked != autoQuality) {
      return fixed.contains(lastPicked) ? lastPicked : null;
    }
    return null;
  }

  /// Fetches a VOD token and loads the playlist into the player.
  @action
  Future<void> load() async {
    _loading = true;
    _error = null;
    try {
      final controller = _controller!;
      final resumeFuture = _resumeTarget();
      await controller.initialize();
      _qualitiesSub ??= controller.qualitiesStream.listen(_onQualities);
      _pendingSeek = await resumeFuture;
      if (_disposed) return;

      // Prefer the direct CloudFront playlist: it needs no token and is
      // the only source for hidden and sub-only VODs. It's a single
      // quality (Source); anything the CDN can't serve falls back to the
      // Usher token below.
      final cdnUrl = await resolveCdnUrl();
      if (_disposed) return;
      if (cdnUrl != null) {
        diag('player', 'loading VOD ${video.id} from CDN');
        await controller.loadUrl(
          url: cdnUrl,
          headers: TwitchGqlApi.playbackHttpHeaders,
        );
      } else {
        final token = await _fetchToken();
        if (_disposed) return;
        runInAction(() => _restrictedQualities = token.restrictedQualities);

        diag('player', 'loading VOD ${video.id}');
        await controller.loadUrl(
          url: twitchGqlApi.buildVodHlsUrl(videoId: video.id, token: token),
          headers: TwitchGqlApi.playbackHttpHeaders,
        );
      }
      if (_disposed) return;

      _positionSub ??= controller.positionStream.listen(_onPosition);
    } catch (e) {
      if (_disposed) return;
      debugPrint('VodPlayerStore: load failed: $e');
      runInAction(() {
        _loading = false;
        _error = _errorMessage(e);
      });
    }
  }

  /// Switches to [quality] (a label from [availableQualities]) and
  /// remembers it for the channel, like the live player's menu.
  @action
  Future<void> setQuality(String quality) async {
    if (!_availableQualities.contains(quality)) return;
    SharedPreferences.getInstance()
        .then(
          (prefs) =>
              prefs.setString(lastStreamQualityKey(video.userLogin), quality),
        )
        .catchError((Object e) {
          debugPrint('VodPlayerStore: failed to save quality: $e');
          return false;
        });
    await _applyQuality(quality);
  }

  void _onQualities(List<NativeVideoPlayerQuality> qualities) {
    if (_disposed || qualities.isEmpty) return;
    final firstList = _qualityObjects.isEmpty;
    runInAction(() {
      _qualityObjects = menuQualities(qualities);
      _availableQualities = [
        autoQuality,
        ..._qualityObjects.map((q) => q.label),
      ];
    });
    if (firstList) _chooseInitialQuality();
  }

  Future<void> _chooseInitialQuality() async {
    String? lastPicked;
    if (!settingsStore.defaultToHighestQuality) {
      try {
        final prefs = await SharedPreferences.getInstance();
        lastPicked = prefs.getString(lastStreamQualityKey(video.userLogin));
      } catch (e) {
        debugPrint('VodPlayerStore: failed to read last quality: $e');
      }
    }
    if (_disposed) return;
    final initial = startingQuality(
      _availableQualities,
      preferHighest: settingsStore.defaultToHighestQuality,
      lastPicked: lastPicked,
    );
    if (initial == null) return;
    if (_hasPlayedOnce) {
      unawaited(_applyQuality(initial));
    } else {
      _initialQuality = initial;
    }
  }

  /// Selects [quality] in the player. The iOS player loads a fixed quality
  /// as a new item, which starts at 0, so playback is put back where it was
  /// (or at [restoreTo]) once the new item plays. Android switches in place.
  Future<void> _applyQuality(String quality, {Duration? restoreTo}) async {
    final controller = _controller;
    if (controller == null || _disposed) return;
    if (quality == _quality) {
      if (restoreTo != null) await controller.seekTo(restoreTo);
      return;
    }

    final target = quality == autoQuality
        ? NativeVideoPlayerQuality.auto()
        : _qualityObjects.where((q) => q.label == quality).firstOrNull;
    if (target == null) return;

    runInAction(() => _quality = quality);
    diag('player', 'VOD quality → $quality');

    if (Platform.isIOS) {
      final position = restoreTo ?? controller.currentPosition;
      if (position > Duration.zero) _queueSeek(position);
    } else if (restoreTo != null) {
      await controller.seekTo(restoreTo);
    }
    await controller.setQuality(target);
  }

  void _queueSeek(Duration position) {
    _pendingSeek = position;
    _pendingSeekTimer?.cancel();
    _pendingSeekTimer = Timer(_pendingSeekTimeout, () => _pendingSeek = null);
  }

  /// The direct CloudFront playlist URL for this video, or null when it
  /// can't play from the CDN: uploads and highlights have no broadcast to
  /// build a path from, and neither the exact start timestamp nor a
  /// probe window may resolve.
  @visibleForTesting
  Future<String?> resolveCdnUrl() async {
    final broadcastId = video.streamId;
    final login = video.userLogin;
    if (broadcastId == null || login.isEmpty) return null;
    final timestamps = cdnProbeTimestamps(
      startTs: video.startTs,
      createdAt: DateTime.tryParse(video.createdAt),
    );
    if (timestamps.isEmpty) return null;
    return twitchGqlApi.resolveVodCdnUrl(
      login: login,
      broadcastId: broadcastId,
      startTimestamps: timestamps,
    );
  }

  Future<PlaybackAccessToken> _fetchToken() async {
    // The web session token (not the Helix one) lets Twitch apply the
    // viewer's own subscription to sub-only VODs.
    final authToken = authStore.gqlToken;
    try {
      return await twitchGqlApi.getVodPlaybackAccessToken(
        videoId: video.id,
        authToken: authToken,
      );
    } catch (e) {
      if (authToken == null) rethrow;
      if (e is UnauthorizedException) authStore.invalidateGqlToken();
      return twitchGqlApi.getVodPlaybackAccessToken(videoId: video.id);
    }
  }

  Future<Duration?> _resumeTarget() async {
    if (startAt != null) return startAt;
    try {
      final prefs = await SharedPreferences.getInstance();
      final seconds = prefs.getInt(positionKey(video.id));
      return resumePosition(
        seconds == null ? null : Duration(seconds: seconds),
        video.length,
      );
    } catch (e) {
      debugPrint('VodPlayerStore: failed to read position: $e');
      return null;
    }
  }

  String _errorMessage(Object e) {
    if (video.isPrivate) {
      return 'This video is only available to subscribers or other '
          'viewers the channel allows. Link your Twitch web login in '
          'Settings → Account if you are subscribed.';
    }
    return 'Unable to play this video.';
  }

  void _onActivity(PlayerActivityEvent event) {
    if (_disposed) return;
    switch (event.state) {
      case PlayerActivityState.playing:
        final seek = _pendingSeek;
        _pendingSeek = null;
        _pendingSeekTimer?.cancel();
        final initial = _initialQuality;
        _initialQuality = null;
        _hasPlayedOnce = true;
        if (initial != null) {
          // Switch first and land on the resume point in the new item,
          // rather than seeking and then reloading at 0.
          unawaited(_applyQuality(initial, restoreTo: seek));
        } else if (seek != null) {
          _controller?.seekTo(seek);
        }
        runInAction(() => _loading = false);
      case PlayerActivityState.paused:
        runInAction(() => _loading = false);
        _savePosition();
      case PlayerActivityState.completed:
        _clearPosition();
      case PlayerActivityState.error:
        runInAction(() {
          _loading = false;
          _error = _errorMessage(event.data ?? 'error');
        });
      default:
        break;
    }
  }

  void _onPosition(Duration position) {
    // While a seek is queued the player is on a fresh item at ~0; recording
    // that would overwrite the real position.
    if (_pendingSeek != null) return;
    _lastPosition = position;
    final now = DateTime.now();
    if (now.difference(_lastSaved) > const Duration(seconds: 10)) {
      _lastSaved = now;
      _savePosition();
    }
  }

  Future<void> _savePosition() async {
    final position = _lastPosition;
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = positionKey(video.id);
      if (resumePosition(position, video.length) == null) {
        await prefs.remove(key);
      } else {
        await prefs.setInt(key, position.inSeconds);
      }
    } catch (e) {
      debugPrint('VodPlayerStore: failed to save position: $e');
    }
  }

  Future<void> _clearPosition() async {
    _lastPosition = Duration.zero;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(positionKey(video.id));
    } catch (_) {}
  }

  /// Saves the position and releases the player.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_lastPosition > Duration.zero) _savePosition();
    _pendingSeekTimer?.cancel();
    _qualitiesSub?.cancel();
    _positionSub?.cancel();
    _controller?.removeActivityListener(_onActivity);
    _controller?.dispose();
  }
}
