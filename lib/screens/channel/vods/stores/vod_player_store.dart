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
import 'package:frosty/screens/channel/video/video_timing_constants.dart';
import 'package:frosty/screens/settings/stores/auth_store.dart';
import 'package:frosty/screens/settings/stores/settings_store.dart';
import 'package:frosty/utils/diagnostics.dart';
import 'package:frosty/utils/vod_discovery.dart';
import 'package:mobx/mobx.dart';
import 'package:shared_preferences/shared_preferences.dart';

part 'vod_player_store.g.dart';

class VodPlayerStore = VodPlayerStoreBase with _$VodPlayerStore;

/// Plays one Twitch VOD in the native player under Frosty's own overlay
/// (see `vod_overlay.dart`), lets the viewer pick a quality and remembers
/// where they stopped.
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

  /// How far the skip buttons jump.
  static const skipStep = Duration(seconds: 10);

  /// Longest a live recording's startup may take before it counts as
  /// done anyway (see [ready]).
  static const startupTimeout = Duration(seconds: 10);

  final VideoTwitch video;
  final TwitchGqlApi twitchGqlApi;
  final AuthStore authStore;
  final SettingsStore settingsStore;

  /// Start here instead of the saved position (e.g. from a `?t=` link).
  final Duration? startAt;

  /// Set for Stream Rewind: the CDN playlist of the broadcast that's live
  /// right now, which keeps growing while it records. It plays in the
  /// player's DVR mode (the length grows with it) and no resume position
  /// is kept.
  final String? liveRecordingUrl;

  /// Whether this plays a broadcast that's still live ([liveRecordingUrl]).
  bool get isLiveRecording => liveRecordingUrl != null;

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

  // Overlay state. Plain observables instead of @observable fields keep
  // the generated part file unchanged.
  final _position = Observable(Duration.zero);
  late final _duration = Observable(video.length);
  final _buffered = Observable(Duration.zero);
  final _paused = Observable(false);
  final _overlayShown = Observable(true);
  final _isInPipMode = Observable(false);
  final _airPlayAvailable = Observable(false);
  final _scrubPosition = Observable<Duration?>(null);
  Timer? _overlayTimer;
  final _playerSubs = <StreamSubscription<Object?>>[];

  // Startup of a live recording (see [ready]).
  final _ready = Observable(false);
  var _awaitingStartSeek = false;
  Timer? _startupTimer;

  /// Whether startup is over: playing at the start point, or failed.
  ///
  /// A live recording (Stream Rewind) loads muted and hidden while the live
  /// stream keeps playing, and is swapped in only once it's at the point
  /// the viewer rewound to, so the switch is one cut instead of a black
  /// gap and a jump from the live edge.
  bool get ready => _ready.value;

  /// The playback position, or where the seek bar is being dragged to.
  Duration get position => _scrubPosition.value ?? _position.value;

  /// The video's length: the player's once it knows, Helix's until then.
  Duration get duration => _duration.value;

  /// How far ahead of the start the player has buffered.
  Duration get buffered => _buffered.value;

  bool get paused => _paused.value;
  bool get isInPipMode => _isInPipMode.value;
  bool get airPlayAvailable => _airPlayAvailable.value;

  /// Whether the seek bar is being dragged.
  bool get scrubbing => _scrubPosition.value != null;

  /// Whether the controls show. They stay up while paused, loading,
  /// failed or scrubbing; otherwise a tap shows them until they auto-hide.
  bool get overlayVisible =>
      _overlayShown.value ||
      _paused.value ||
      _loading ||
      _error != null ||
      scrubbing;

  VodPlayerStoreBase({
    required this.video,
    required this.twitchGqlApi,
    required this.authStore,
    required this.settingsStore,
    this.startAt,
    this.liveRecordingUrl,
  }) {
    _controller = NativeVideoPlayerController(
      id: _nextId++,
      autoPlay: true,
      // Frosty draws its own controls on top (VodOverlay), like the live
      // player, instead of the platform player's.
      showNativeControls: false,
      mediaInfo: NativeVideoPlayerMediaInfo(
        title: video.title,
        subtitle: video.userName,
        artworkUrl: video.thumbnail(width: 640, height: 360),
      ),
    )..addActivityListener(_onActivity)
      ..addControlListener(_onControl);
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

  /// [time] as `m:ss`, or as `h:mm:ss` when the video ([total]) runs an
  /// hour or longer, so the position and the length line up.
  static String formatPlaybackTime(Duration time, {required Duration total}) {
    final t = time.isNegative ? Duration.zero : time;
    final seconds = t.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (total.inHours > 0 || t.inHours > 0) {
      final minutes = t.inMinutes.remainder(60).toString().padLeft(2, '0');
      return '${t.inHours}:$minutes:$seconds';
    }
    return '${t.inMinutes}:$seconds';
  }

  /// How far [behind] the newest recorded point a Stream Rewind viewer is,
  /// as `-m:ss` (`-h:mm:ss` past an hour), or `Caught up` within a few
  /// seconds of it.
  static String formatBehindLive(Duration behind) {
    if (behind <= const Duration(seconds: 3)) return 'Caught up';
    return '-${formatPlaybackTime(behind, total: behind)}';
  }

  /// [target] kept within the video: never before the start, and never
  /// past the end once the [duration] is known.
  static Duration clampSeek(Duration target, Duration duration) {
    if (target.isNegative) return Duration.zero;
    if (duration > Duration.zero && target > duration) return duration;
    return target;
  }

  /// Shows the controls, or hides them when they're showing.
  void handleTap() {
    if (_overlayShown.value) {
      _overlayTimer?.cancel();
      runInAction(() => _overlayShown.value = false);
    } else {
      _showOverlay();
    }
  }

  /// Pauses, or plays: from the start again once the video has ended.
  void togglePlayPause() {
    final controller = _controller;
    if (controller == null) return;
    if (_paused.value) {
      final atEnd =
          _duration.value > Duration.zero &&
          _position.value >= _duration.value - const Duration(seconds: 1);
      // A live recording's end is the live point, not something to restart.
      if (atEnd && !isLiveRecording) seekTo(Duration.zero);
      runInAction(() => _paused.value = false);
      unawaited(controller.play());
    } else {
      runInAction(() => _paused.value = true);
      unawaited(controller.pause());
    }
    _showOverlay();
  }

  /// Jumps [delta] ahead (or back, when negative).
  void skip(Duration delta) => seekTo(_position.value + delta);

  /// Seeks to [target], kept within the video.
  void seekTo(Duration target) {
    final controller = _controller;
    if (controller == null) return;
    final clamped = clampSeek(target, _duration.value);
    // The viewer's seek wins over one still queued for a quality switch.
    _pendingSeek = null;
    _pendingSeekTimer?.cancel();
    runInAction(() => _position.value = clamped);
    unawaited(controller.seekTo(clamped));
    _showOverlay();
  }

  /// The seek bar started moving at [position].
  void startScrub(Duration position) {
    _overlayTimer?.cancel();
    updateScrub(position);
  }

  /// The seek bar is being dragged over [position].
  void updateScrub(Duration position) => runInAction(
    () => _scrubPosition.value = clampSeek(position, _duration.value),
  );

  /// The seek bar was let go at [position].
  void endScrub(Duration position) {
    runInAction(() => _scrubPosition.value = null);
    seekTo(position);
  }

  /// Enters or leaves picture-in-picture. iOS only: on Android the plugin
  /// supports it only from its own fullscreen mode, which isn't used here.
  void togglePictureInPicture() {
    final controller = _controller;
    if (controller == null) return;
    if (_isInPipMode.value) {
      unawaited(controller.exitPictureInPicture());
    } else {
      unawaited(controller.enterPictureInPicture());
    }
  }

  /// Opens the system AirPlay picker (iOS).
  void showAirPlayPicker() => unawaited(_controller?.showAirPlayPicker());

  /// Shows the controls and hides them again after a while.
  void _showOverlay() {
    runInAction(() => _overlayShown.value = true);
    _overlayTimer?.cancel();
    _overlayTimer = Timer(VideoTimingConstants.overlayAutoHide, () {
      if (_disposed) return;
      runInAction(() => _overlayShown.value = false);
    });
  }

  void _listenToPlayer(NativeVideoPlayerController controller) {
    if (_playerSubs.isNotEmpty) return;
    runInAction(
      () => _airPlayAvailable.value = controller.isAirplayAvailable,
    );
    _playerSubs.addAll([
      controller.durationStream.listen((duration) {
        if (duration <= Duration.zero) return;
        runInAction(() => _duration.value = duration);
      }),
      controller.bufferedPositionStream.listen(
        (buffered) => runInAction(() => _buffered.value = buffered),
      ),
      controller.isPipEnabledStream.listen(
        (isPip) => runInAction(() => _isInPipMode.value = isPip),
      ),
      controller.isAirplayAvailableStream.listen(
        (available) => runInAction(() => _airPlayAvailable.value = available),
      ),
    ]);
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
      _listenToPlayer(controller);
      _pendingSeek = await resumeFuture;
      if (_disposed) return;

      // Prefer the direct CloudFront playlist: it needs no token and is
      // the only source for hidden and sub-only VODs. It's a single
      // quality (Source); anything the CDN can't serve falls back to the
      // Usher token below.
      final liveUrl = liveRecordingUrl;
      if (liveUrl != null) {
        // Silent until it's swapped in at the start point (see [ready]).
        _startupTimer ??= Timer(startupTimeout, _finishStartup);
        await controller.setVolume(0);
        if (Platform.isIOS) {
          // Report position and the growing length, and never snap to the
          // live edge: the viewer is here to watch behind live.
          await controller.setDvrPlayback(true);
        }
      }
      final cdnUrl = liveUrl ?? await resolveCdnUrl();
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
      _finishStartup();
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
    if (isLiveRecording) return null;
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
        // A live recording is a single quality; switching would reload it.
        final initial = isLiveRecording ? null : _initialQuality;
        _initialQuality = null;
        // The controls show while the video loads; once it plays they
        // fade out after the usual delay.
        if (!_hasPlayedOnce) _showOverlay();
        _hasPlayedOnce = true;
        if (initial != null) {
          // Switch first and land on the resume point in the new item,
          // rather than seeking and then reloading at 0.
          unawaited(_applyQuality(initial, restoreTo: seek));
        } else if (seek != null) {
          if (!_ready.value) _awaitingStartSeek = true;
          _controller?.seekTo(seek);
        }
        if (!_awaitingStartSeek) _finishStartup();
        runInAction(() {
          _loading = false;
          _paused.value = false;
        });
      case PlayerActivityState.paused:
        runInAction(() {
          _loading = false;
          _paused.value = true;
        });
        _savePosition();
      case PlayerActivityState.completed:
        runInAction(() => _paused.value = true);
        _clearPosition();
      case PlayerActivityState.error:
        runInAction(() {
          _loading = false;
          _error = _errorMessage(event.data ?? 'error');
        });
        _finishStartup();
      default:
        break;
    }
  }

  void _onControl(PlayerControlEvent event) {
    if (_disposed || event.state != PlayerControlState.seeked) return;
    if (_awaitingStartSeek) _finishStartup();
  }

  /// Ends startup (see [ready]): unmutes a live recording.
  void _finishStartup() {
    _awaitingStartSeek = false;
    _startupTimer?.cancel();
    if (_disposed || _ready.value) return;
    runInAction(() => _ready.value = true);
    if (isLiveRecording) unawaited(_controller?.setVolume(1));
  }

  void _onPosition(Duration position) {
    // While a seek is queued the player is on a fresh item at ~0; recording
    // that would overwrite the real position.
    if (_pendingSeek != null) return;
    _lastPosition = position;
    runInAction(() => _position.value = position);
    final now = DateTime.now();
    if (now.difference(_lastSaved) > const Duration(seconds: 10)) {
      _lastSaved = now;
      _savePosition();
    }
  }

  Future<void> _savePosition() async {
    if (isLiveRecording) return;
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
    if (isLiveRecording) return;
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
    _overlayTimer?.cancel();
    _startupTimer?.cancel();
    _qualitiesSub?.cancel();
    _positionSub?.cancel();
    for (final sub in _playerSubs) {
      sub.cancel();
    }
    _controller?.removeActivityListener(_onActivity);
    _controller?.removeControlListener(_onControl);
    _controller?.dispose();
  }
}
