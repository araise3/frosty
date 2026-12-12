import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:frosty/apis/twitch_gql_api.dart';
import 'package:frosty/models/video.dart';
import 'package:frosty/screens/channel/video/native_video_store.dart';
import 'package:frosty/screens/channel/vods/stores/vod_player_store.dart';
import 'package:frosty/screens/settings/stores/auth_store.dart';
import 'package:frosty/screens/settings/stores/settings_store.dart';
import 'package:frosty/utils/diagnostics.dart';
import 'package:frosty/utils/vod_discovery.dart';
import 'package:mobx/mobx.dart';

/// The recording Twitch writes of a broadcast while it's live: an HLS
/// playlist on the VOD CDN that grows as the stream goes on.
@immutable
class LiveRecording {
  final String playlistUrl;
  final String broadcastId;

  /// The epoch second the CDN path was built from: when the broadcast
  /// started, and position zero of the recording.
  final int startTs;

  const LiveRecording({
    required this.playlistUrl,
    required this.broadcastId,
    required this.startTs,
  });

  DateTime get startedAt =>
      DateTime.fromMillisecondsSinceEpoch(startTs * 1000, isUtc: true);
}

/// Stream Rewind: lets the viewer go back in a live stream while chat stays
/// live, by playing the broadcast's growing recording in place of the live
/// player, under the VOD controls plus a LIVE button.
///
/// Finds the recording once per broadcast; [available] says whether there
/// is one (channels that don't save past broadcasts have none). iOS only:
/// the player's DVR mode, which a growing recording needs, is iOS-only.
class RewindStore {
  /// How far the live overlay's rewind button goes back.
  static const step = Duration(seconds: 30);

  /// A broadcast that just started may not have its recording yet, so a
  /// miss is retried once after this.
  static const retryDelay = Duration(minutes: 2);

  final NativeVideoStore liveStore;
  final TwitchGqlApi twitchGqlApi;
  final AuthStore authStore;
  final SettingsStore settingsStore;

  /// The clock, for tests.
  final DateTime Function() now;

  final _recording = Observable<LiveRecording?>(null);
  final _player = Observable<VodPlayerStore?>(null);

  ReactionDisposer? _disposeStreamReaction;
  ReactionDisposer? _disposeReadyReaction;
  Timer? _retryTimer;

  /// The `startedAt` of the broadcast last looked up, so each broadcast is
  /// looked up once.
  String? _lookedUpFor;
  var _disposed = false;

  RewindStore({
    required this.liveStore,
    required this.twitchGqlApi,
    required this.authStore,
    required this.settingsStore,
    @visibleForTesting DateTime Function()? now,
  }) : now = now ?? DateTime.now {
    _disposeStreamReaction = reaction(
      (_) => liveStore.streamInfo?.startedAt,
      _onBroadcast,
      fireImmediately: true,
    );
  }

  /// The live broadcast's recording, once found.
  LiveRecording? get recording => _recording.value;

  /// Whether the viewer can rewind this broadcast.
  bool get available => _recording.value != null;

  /// The player of the recording from the rewind tap on (it loads hidden
  /// until [shownPlayer] is set), null while live.
  VodPlayerStore? get player => _player.value;

  /// The recording's player once it's swapped in for the live one: at the
  /// point the viewer rewound to, or failed. Null while live and while
  /// the recording still loads behind the live stream.
  VodPlayerStore? get shownPlayer {
    final player = _player.value;
    return player != null && player.ready ? player : null;
  }

  /// Whether the viewer chose to watch behind live (the recording may
  /// still be loading).
  bool get rewinding => _player.value != null;

  /// The live player's delay behind real time, from its latency reading
  /// (`"3s"`), or zero when unknown.
  @visibleForTesting
  static Duration parseLatency(String? latency) {
    final seconds = double.tryParse(latency?.replaceAll('s', '') ?? '');
    if (seconds == null || seconds.isNegative) return Duration.zero;
    return Duration(milliseconds: (seconds * 1000).round());
  }

  /// Where in the recording to start to be [behind] the live point.
  @visibleForTesting
  static Duration rewindTarget({
    required int startTs,
    required DateTime now,
    required Duration behind,
  }) {
    final elapsed = now.toUtc().difference(
      DateTime.fromMillisecondsSinceEpoch(startTs * 1000, isUtc: true),
    );
    final target = elapsed - behind;
    return target.isNegative ? Duration.zero : target;
  }

  /// The timeline bar's live end is this close: a release within it stays
  /// live instead of rewinding a few seconds.
  static const timelineLiveMargin = Duration(seconds: 10);

  /// How far behind live a release of the timeline bar at [picked] (a
  /// position in the broadcast) is, with the live end at [elapsed]; null
  /// when it's at the live end (see [timelineLiveMargin]).
  static Duration? timelineBehind({
    required Duration elapsed,
    required Duration picked,
  }) {
    final behind = elapsed - picked;
    return behind < timelineLiveMargin ? null : behind;
  }

  /// How long the broadcast has run, by the clock: the live end of the
  /// timeline bar. Zero before the recording is found.
  Duration get elapsed {
    final recording = _recording.value;
    if (recording == null) return Duration.zero;
    final elapsed = now().toUtc().difference(recording.startedAt);
    return elapsed.isNegative ? Duration.zero : elapsed;
  }

  /// Switches from the live stream to its recording, [behind] what the
  /// viewer sees now. The live stream keeps playing until the recording is
  /// ready at that point, then pauses as the recording takes its place.
  void rewind([Duration behind = step]) {
    final recording = _recording.value;
    if (recording == null) return;
    rewindTo(
      rewindTarget(
        startTs: recording.startTs,
        now: now(),
        // What the viewer sees is the live delay behind real time already.
        behind: behind + parseLatency(liveStore.latency),
      ),
    );
  }

  /// Like [rewind], but to [position] in the broadcast (the timeline bar).
  void rewindTo(Duration position) {
    final recording = _recording.value;
    if (_disposed || recording == null || rewinding) return;

    final current = now();
    final elapsed = current.toUtc().difference(recording.startedAt);
    final info = liveStore.streamInfo;
    final video = VideoTwitch(
      hiddenVideoId(recording.broadcastId),
      recording.broadcastId,
      liveStore.userId,
      liveStore.userLogin,
      info?.userName ?? liveStore.displayName,
      info?.title ?? '',
      epochToIsoUtc(recording.startTs),
      '',
      'public',
      info?.viewerCount ?? 0,
      'archive',
      formatHelixDuration(elapsed.isNegative ? Duration.zero : elapsed),
      startTs: recording.startTs,
    );

    diag('player', 'rewind to ${position.inSeconds}s');
    final player = VodPlayerStore(
      video: video,
      twitchGqlApi: twitchGqlApi,
      authStore: authStore,
      settingsStore: settingsStore,
      startAt: position.isNegative ? Duration.zero : position,
      liveRecordingUrl: recording.playlistUrl,
    );
    runInAction(() => _player.value = player);
    _disposeReadyReaction?.call();
    _disposeReadyReaction = when(
      (_) => player.ready,
      () {
        if (_player.value != player) return;
        if (!liveStore.paused) liveStore.handlePausePlay();
      },
    );
  }

  /// Back to the live stream: drops the recording's player and reloads the
  /// live one at the live edge.
  void goLive() {
    final player = _player.value;
    if (player == null) return;
    final wasShown = player.ready;
    _disposeReadyReaction?.call();
    _disposeReadyReaction = null;
    runInAction(() => _player.value = null);
    player.dispose();
    diag('player', 'rewind: back to live');
    // Still loading: the live stream never stopped.
    if (wasShown) unawaited(liveStore.handleRefresh());
  }

  void _onBroadcast(String? startedAt) {
    // Offline (null) keeps what was found: the recording stays playable
    // after the stream ends.
    if (startedAt == null || startedAt == _lookedUpFor) return;
    _lookedUpFor = startedAt;
    _retryTimer?.cancel();
    if (!rewinding) runInAction(() => _recording.value = null);
    unawaited(_lookUp(startedAt, retry: true));
  }

  Future<void> _lookUp(String startedAt, {required bool retry}) async {
    final login = liveStore.userLogin;
    LiveRecording? found;
    try {
      final broadcast = await twitchGqlApi.getLiveBroadcast(login: login);
      if (_disposed || startedAt != _lookedUpFor) return;
      if (broadcast != null) {
        final url = await twitchGqlApi.resolveVodCdnUrl(
          login: login,
          broadcastId: broadcast.id,
          startTimestamps: liveCdnProbeTimestamps(broadcast.startedAt),
        );
        final startTs = url == null ? null : startTsOfCdnUrl(url);
        if (url != null && startTs != null) {
          found = LiveRecording(
            playlistUrl: url,
            broadcastId: broadcast.id,
            startTs: startTs,
          );
        }
      }
    } catch (e) {
      debugPrint('RewindStore: lookup failed: $e');
    }
    if (_disposed || startedAt != _lookedUpFor) return;

    if (found != null) {
      diag('player', 'rewind available');
      runInAction(() => _recording.value = found);
    } else if (retry) {
      _retryTimer = Timer(
        retryDelay,
        () => unawaited(_lookUp(startedAt, retry: false)),
      );
    } else {
      diag('player', 'rewind unavailable (no recording found)');
    }
  }

  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    _disposeStreamReaction?.call();
    _disposeReadyReaction?.call();
    _player.value?.dispose();
  }
}
