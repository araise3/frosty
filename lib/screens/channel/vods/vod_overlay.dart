import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:frosty/screens/channel/vods/stores/vod_player_store.dart';
import 'package:frosty/theme.dart';
import 'package:frosty/utils.dart';
import 'package:frosty/utils/context_extensions.dart';
import 'package:native_device_orientation/native_device_orientation.dart';

/// Frosty's controls over a VOD, styled like the live player's overlay
/// (`video_overlay.dart`): back, title and quality on top, play/pause with
/// 10-second skips in the middle, and the time, a seek bar,
/// picture-in-picture, AirPlay and rotate at the bottom.
///
/// Shows the error, with a retry, in place of the playback controls.
///
/// For Stream Rewind ([onGoLive] set) the time shows how far behind live
/// the viewer is, next to a LIVE button that returns to the live stream.
class VodOverlay extends StatelessWidget {
  final VodPlayerStore store;

  /// Opens the quality menu.
  final VoidCallback onQualityPressed;

  /// Returns to the live stream (Stream Rewind).
  final VoidCallback? onGoLive;

  /// More buttons for the bottom bar, before rotate.
  final List<Widget> extraActions;

  const VodOverlay({
    super.key,
    required this.store,
    required this.onQualityPressed,
    this.onGoLive,
    this.extraActions = const [],
  });

  // Same as the live overlay's.
  static BoxDecoration _gradient({required bool fromTop}) => BoxDecoration(
    gradient: LinearGradient(
      begin: fromTop ? Alignment.topCenter : Alignment.bottomCenter,
      end: fromTop ? Alignment.bottomCenter : Alignment.topCenter,
      colors: const [
        Colors.black,
        Color.fromRGBO(0, 0, 0, 0.78),
        Color.fromRGBO(0, 0, 0, 0.48),
        Color.fromRGBO(0, 0, 0, 0.12),
        Colors.transparent,
      ],
      stops: const [0.0, 0.25, 0.5, 0.8, 1.0],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final color = context.frostyColors.overlayOnSurface;

    return Observer(
      builder: (context) {
        final error = store.error;

        return Stack(
          children: [
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 100,
              child: DecoratedBox(decoration: _gradient(fromTop: true)),
            ),
            if (error == null)
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                height: 110,
                child: DecoratedBox(decoration: _gradient(fromTop: false)),
              ),
            Align(
              alignment: Alignment.topCenter,
              child: _TopBar(
                store: store,
                color: color,
                showQuality: error == null,
                onQualityPressed: onQualityPressed,
              ),
            ),
            if (error != null)
              Center(
                child: _ErrorMessage(
                  store: store,
                  message: error,
                  onGoLive: onGoLive,
                ),
              )
            else ...[
              if (!store.loading)
                Center(
                  child: _CenterControls(store: store, color: color),
                ),
              Align(
                alignment: Alignment.bottomCenter,
                child: _BottomBar(
                  store: store,
                  color: color,
                  onGoLive: onGoLive,
                  extraActions: extraActions,
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _TopBar extends StatelessWidget {
  final VodPlayerStore store;
  final Color color;
  final bool showQuality;
  final VoidCallback onQualityPressed;

  const _TopBar({
    required this.store,
    required this.color,
    required this.showQuality,
    required this.onQualityPressed,
  });

  @override
  Widget build(BuildContext context) {
    final video = store.video;
    final title = video.title.trim();

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back',
            icon: Icon(
              Icons.adaptive.arrow_back_rounded,
              color: color,
              shadows: kOverlayShadow,
            ),
            onPressed: Navigator.of(context).pop,
          ),
          // In portrait the title is right below the player.
          Expanded(
            child: context.isLandscape
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title.isEmpty ? 'Untitled' : title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: color,
                          fontWeight: FontWeight.w600,
                          shadows: kOverlayShadow,
                        ),
                      ),
                      Text(
                        video.userName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: color.withValues(alpha: 0.7),
                          fontSize: 12,
                          shadows: kOverlayShadow,
                        ),
                      ),
                    ],
                  )
                : const SizedBox.shrink(),
          ),
          if (showQuality)
            Observer(
              builder: (_) => IconButton(
                tooltip: 'Quality: ${store.quality}',
                icon: Icon(Icons.settings, shadows: kOverlayShadow),
                color: color,
                onPressed: onQualityPressed,
              ),
            ),
        ],
      ),
    );
  }
}

class _CenterControls extends StatelessWidget {
  final VodPlayerStore store;
  final Color color;

  const _CenterControls({required this.store, required this.color});

  @override
  Widget build(BuildContext context) {
    const step = VodPlayerStoreBase.skipStep;

    return Observer(
      builder: (_) => Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 24,
        children: [
          IconButton(
            tooltip: 'Back ${step.inSeconds} seconds',
            iconSize: 36,
            icon: Icon(
              Icons.replay_10_rounded,
              color: color,
              shadows: kOverlayShadow,
            ),
            onPressed: () => store.skip(-step),
          ),
          IconButton(
            tooltip: store.paused ? 'Play' : 'Pause',
            iconSize: 56,
            icon: Icon(
              store.paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
              color: color,
              shadows: [
                Shadow(
                  offset: const Offset(0, 3),
                  blurRadius: 8,
                  color: Colors.black.withValues(alpha: 0.6),
                ),
              ],
            ),
            onPressed: store.togglePlayPause,
          ),
          IconButton(
            tooltip: 'Forward ${step.inSeconds} seconds',
            iconSize: 36,
            icon: Icon(
              Icons.forward_10_rounded,
              color: color,
              shadows: kOverlayShadow,
            ),
            onPressed: () => store.skip(step),
          ),
        ],
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  final VodPlayerStore store;
  final Color color;
  final VoidCallback? onGoLive;
  final List<Widget> extraActions;

  const _BottomBar({
    required this.store,
    required this.color,
    this.onGoLive,
    this.extraActions = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Observer(
      builder: (context) {
        final duration = store.duration;
        final position = store.position;
        final max = duration.inMilliseconds.toDouble();
        final hasLength = max > 0;

        String format(Duration time) =>
            VodPlayerStoreBase.formatPlaybackTime(time, total: duration);

        Duration toDuration(double value) =>
            Duration(milliseconds: value.round());

        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 4, 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Text(
                    onGoLive != null
                        ? VodPlayerStoreBase.formatBehindLive(
                            duration - position,
                          )
                        : hasLength
                        ? '${format(position)} / ${format(duration)}'
                        : format(position),
                    style: TextStyle(
                      color: color,
                      fontWeight: FontWeight.w500,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      shadows: kOverlayShadow,
                    ),
                  ),
                  const Spacer(),
                  if (onGoLive case final goLive?)
                    _LiveButton(color: color, onPressed: goLive),
                  if (Platform.isIOS && store.airPlayAvailable)
                    IconButton(
                      tooltip: 'AirPlay',
                      icon: Icon(
                        Icons.airplay_rounded,
                        color: color,
                        shadows: kOverlayShadow,
                      ),
                      onPressed: store.showAirPlayPicker,
                    ),
                  if (Platform.isIOS)
                    IconButton(
                      tooltip: store.isInPipMode
                          ? 'Exit picture-in-picture'
                          : 'Enter picture-in-picture',
                      icon: Icon(
                        store.isInPipMode
                            ? Icons.picture_in_picture_alt_outlined
                            : Icons.picture_in_picture_alt_rounded,
                        color: color,
                        shadows: kOverlayShadow,
                      ),
                      onPressed: store.togglePictureInPicture,
                    ),
                  ...extraActions,
                  // Flutter can't rotate an iPad programmatically unless
                  // multitasking is off (same as the live overlay).
                  if (!isIPad())
                    IconButton(
                      tooltip: context.isPortrait
                          ? 'Enter landscape mode'
                          : 'Exit landscape mode',
                      icon: Icon(
                        Icons.screen_rotation_rounded,
                        color: color,
                        shadows: kOverlayShadow,
                      ),
                      onPressed: () => _toggleOrientation(context),
                    ),
                ],
              ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  activeTrackColor: color,
                  secondaryActiveTrackColor: color.withValues(alpha: 0.45),
                  inactiveTrackColor: color.withValues(alpha: 0.2),
                  thumbColor: color,
                  overlayColor: color.withValues(alpha: 0.15),
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 6,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 14,
                  ),
                ),
                child: Slider(
                  value: hasLength
                      ? position.inMilliseconds.toDouble().clamp(0.0, max)
                      : 0.0,
                  secondaryTrackValue: hasLength
                      ? store.buffered.inMilliseconds.toDouble().clamp(
                          0.0,
                          max,
                        )
                      : null,
                  max: hasLength ? max : 1.0,
                  onChangeStart: hasLength
                      ? (value) => store.startScrub(toDuration(value))
                      : null,
                  onChanged: hasLength
                      ? (value) => store.updateScrub(toDuration(value))
                      : null,
                  onChangeEnd: hasLength
                      ? (value) => store.endScrub(toDuration(value))
                      : null,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ErrorMessage extends StatelessWidget {
  final VodPlayerStore store;
  final String message;
  final VoidCallback? onGoLive;

  const _ErrorMessage({
    required this.store,
    required this.message,
    this.onGoLive,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            store.video.isPrivate
                ? Icons.lock_rounded
                : Icons.error_outline_rounded,
            color: Colors.amber.withValues(alpha: 0.7),
            size: 32,
          ),
          const SizedBox(height: 10),
          Text(
            message,
            style: const TextStyle(
              color: Colors.white60,
              fontSize: 13,
              height: 1.4,
            ),
            textAlign: TextAlign.center,
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                onPressed: store.load,
                child: const Text('Try again'),
              ),
              if (onGoLive case final goLive?)
                TextButton(
                  onPressed: goLive,
                  child: const Text('Back to live'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Returns from a rewind to the live stream: a red dot and LIVE, like the
/// live overlay's indicator, as a button.
class _LiveButton extends StatelessWidget {
  final Color color;
  final VoidCallback onPressed;

  const _LiveButton({required this.color, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Back to live',
      child: TextButton.icon(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: color,
          padding: const EdgeInsets.symmetric(horizontal: 10),
        ),
        icon: Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: Colors.red.withValues(alpha: 0.85),
            shape: BoxShape.circle,
          ),
        ),
        label: Text(
          'LIVE',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            letterSpacing: 0.5,
            shadows: kOverlayShadow,
          ),
        ),
      ),
    );
  }
}

/// Rotates to landscape (towards the way the device is tilted) or back to
/// portrait. Same as the live overlay's rotate button.
Future<void> _toggleOrientation(BuildContext context) async {
  if (!context.isPortrait) {
    await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    await SystemChrome.setPreferredOrientations([]);
    return;
  }

  final physical = await NativeDeviceOrientationCommunicator().orientation(
    useSensor: true,
  );

  // iOS reports landscapeLeft with the notch on the left, which is
  // Flutter's landscapeRight; Android maps directly.
  final swap = Platform.isIOS;
  if (physical == NativeDeviceOrientation.landscapeLeft) {
    await SystemChrome.setPreferredOrientations([
      swap ? DeviceOrientation.landscapeRight : DeviceOrientation.landscapeLeft,
    ]);
  } else if (physical == NativeDeviceOrientation.landscapeRight) {
    await SystemChrome.setPreferredOrientations([
      swap ? DeviceOrientation.landscapeLeft : DeviceOrientation.landscapeRight,
    ]);
  } else {
    // Not tilted yet: allow either landscape.
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }
}
