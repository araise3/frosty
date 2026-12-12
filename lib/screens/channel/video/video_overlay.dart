import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:frosty/constants.dart';
import 'package:frosty/screens/channel/chat/details/chat_users_list.dart';
import 'package:frosty/screens/channel/chat/stores/chat_store.dart';
import 'package:frosty/screens/channel/video/native_video_store.dart';
import 'package:frosty/screens/channel/video/quality_menu.dart';
import 'package:frosty/screens/channel/video/stream_info_bar.dart';
import 'package:frosty/screens/channel/video/video_player_interface.dart';
import 'package:frosty/screens/channel/vods/vod_list.dart';
import 'package:frosty/screens/settings/stores/settings_store.dart';
import 'package:frosty/theme.dart';
import 'package:frosty/utils.dart';
import 'package:frosty/utils/context_extensions.dart';
import 'package:frosty/utils/modal_bottom_sheet.dart';
import 'package:frosty/widgets/live_indicator.dart';
import 'package:frosty/widgets/uptime.dart';
import 'package:intl/intl.dart';
import 'package:native_device_orientation/native_device_orientation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Creates a widget containing controls which enable interactions with an underlying [Video] widget.
class VideoOverlay extends StatelessWidget {
  final VideoPlayerInterface videoStore;
  final ChatStore chatStore;
  final SettingsStore settingsStore;

  /// Fork: Stream Rewind. Goes back in the stream; null hides the button
  /// (no recording to rewind into).
  final VoidCallback? onRewind;

  /// Fork: Stream Rewind's timeline bar, under the bottom row.
  final Widget? timeline;

  const VideoOverlay({
    super.key,
    required this.videoStore,
    required this.chatStore,
    required this.settingsStore,
    this.onRewind,
    this.timeline,
  });

  static BoxDecoration _overlayGradient({required bool fromTop}) =>
      BoxDecoration(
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
    final surfaceColor = context.frostyColors.overlayOnSurface;

    final backButton = IconButton(
      tooltip: 'Back',
      icon: Icon(
        Icons.adaptive.arrow_back_rounded,
        color: surfaceColor,
        shadows: kOverlayShadow,
      ),
      onPressed: Navigator.of(context).pop,
    );

    final chatOverlayButton = Observer(
      builder: (_) => IconButton(
        tooltip: videoStore.settingsStore.fullScreenChatOverlay
            ? 'Hide chat overlay'
            : 'Show chat overlay',
        onPressed: () => videoStore.settingsStore.fullScreenChatOverlay =
            !videoStore.settingsStore.fullScreenChatOverlay,
        icon: videoStore.settingsStore.fullScreenChatOverlay
            ? Icon(Icons.chat_rounded, shadows: kOverlayShadow)
            : Icon(Icons.chat_outlined, shadows: kOverlayShadow),
        color: surfaceColor,
      ),
    );

    final videoSettingsButton = IconButton(
      icon: Icon(Icons.settings, shadows: kOverlayShadow),
      color: surfaceColor,
      onPressed: () {
        videoStore.updateStreamQualities();
        showQualityMenu(
          context: context,
          qualities: () => videoStore.availableStreamQualities,
          selected: () => videoStore.streamQuality,
          restricted: () => videoStore.restrictedStreamQualities,
          onSelected: (quality) {
            videoStore.setStreamQuality(quality);
            SharedPreferences.getInstance().then(
              (prefs) => prefs.setString(
                lastStreamQualityKey(videoStore.userLogin),
                quality,
              ),
            );
          },
        );
      },
    );

    final refreshButton = Tooltip(
      message: 'Refresh',
      preferBelow: false,
      child: IconButton(
        icon: Icon(
          Icons.refresh_rounded,
          color: surfaceColor,
          shadows: kOverlayShadow,
        ),
        onPressed: videoStore.handleRefresh,
      ),
    );

    final fullScreenButton = Observer(
      builder: (_) => Tooltip(
        message: videoStore.settingsStore.fullScreen
            ? 'Exit fullscreen mode'
            : 'Enter fullscreen mode',
        preferBelow: false,
        child: IconButton(
          icon: Icon(
            videoStore.settingsStore.fullScreen
                ? Icons.fullscreen_exit_rounded
                : Icons.fullscreen_rounded,
            color: surfaceColor,
            shadows: kOverlayShadow,
          ),
          onPressed: () => videoStore.settingsStore.fullScreen =
              !videoStore.settingsStore.fullScreen,
        ),
      ),
    );

    final rotateButton = Tooltip(
      message: context.isPortrait
          ? 'Enter landscape mode'
          : 'Exit landscape mode',
      preferBelow: false,
      child: IconButton(
        icon: Icon(
          Icons.screen_rotation_rounded,
          color: surfaceColor,
          shadows: kOverlayShadow,
        ),
        onPressed: () async {
          if (context.isPortrait) {
            // Detect physical device tilt to rotate to optimal orientation
            final physicalOrientation =
                await NativeDeviceOrientationCommunicator().orientation(
                  useSensor: true,
                );

            // Map native orientation to Flutter's DeviceOrientation
            // iOS: native landscapeLeft = notch left, needs swap to Flutter's landscapeRight
            // Android: direct mapping works correctly
            final needsSwap = Platform.isIOS;

            if (physicalOrientation == NativeDeviceOrientation.landscapeLeft) {
              SystemChrome.setPreferredOrientations([
                needsSwap
                    ? DeviceOrientation.landscapeRight
                    : DeviceOrientation.landscapeLeft,
              ]);
            } else if (physicalOrientation ==
                NativeDeviceOrientation.landscapeRight) {
              SystemChrome.setPreferredOrientations([
                needsSwap
                    ? DeviceOrientation.landscapeLeft
                    : DeviceOrientation.landscapeRight,
              ]);
            } else {
              // Not tilted to landscape yet, allow both
              SystemChrome.setPreferredOrientations([
                DeviceOrientation.landscapeLeft,
                DeviceOrientation.landscapeRight,
              ]);
            }
          } else {
            SystemChrome.setPreferredOrientations([
              DeviceOrientation.portraitUp,
            ]);
            SystemChrome.setPreferredOrientations([]);
          }
        },
      ),
    );

    return Observer(
      builder: (context) {
        final streamInfo = videoStore.streamInfo;
        final offlineChannelInfo = videoStore.offlineChannelInfo;

        final topGradient = _overlayGradient(fromTop: true);
        final bottomGradient = _overlayGradient(fromTop: false);

        if (streamInfo == null) {
          return Stack(
            children: [
              // Top gradient behind top cluster
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 100, // Covers top area around controls (extended)
                child: Container(decoration: topGradient),
              ),
              // Bottom gradient behind bottom cluster
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                height: 80, // Covers bottom area around controls
                child: Container(decoration: bottomGradient),
              ),
              // Content
              Stack(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: [
                              backButton,
                              if (offlineChannelInfo != null)
                                Flexible(
                                  child: StreamInfoBar(
                                    offlineChannelInfo: offlineChannelInfo,
                                    displayName: chatStore.displayName,
                                    showUptime: false,
                                    showViewerCount: false,
                                    textColor: surfaceColor,
                                    isOffline: true,
                                    isInSharedChatMode:
                                        chatStore.isInSharedChatMode,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      if (videoStore.settingsStore.fullScreen &&
                          context.isLandscape)
                        chatOverlayButton,
                    ],
                  ),
                  Align(
                    alignment: Alignment.bottomRight,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        refreshButton,
                        // On iPad, hide the rotate button on the overlay
                        // Flutter doesn't allow programmatic rotation on iPad unless multitasking is disabled.
                        if (!isIPad()) rotateButton,
                        if (context.isLandscape) fullScreenButton,
                      ],
                    ),
                  ),
                ],
              ),
              // Offline: offer the channel's past broadcasts, below the
              // player's centered offline icon.
              Align(
                alignment: const Alignment(0, 0.5),
                child: TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: surfaceColor),
                  icon: const Icon(Icons.video_library_rounded),
                  label: const Text('Past broadcasts'),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      settings: const RouteSettings(name: VodList.routeName),
                      builder: (context) => VodList(
                        userId: videoStore.userId,
                        login: videoStore.userLogin,
                        displayName:
                            offlineChannelInfo?.broadcasterName ??
                            videoStore.userLogin,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        }

        return Stack(
          children: [
            // Top gradient behind top cluster
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 100, // Covers top area around controls (extended)
              child: Container(decoration: topGradient),
            ),
            // Bottom gradient behind bottom cluster
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              // Fork: taller under Stream Rewind's timeline bar.
              height: timeline == null ? 80 : 110, // Covers bottom area around controls
              child: Container(decoration: bottomGradient),
            ),
            // Content
            Stack(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          children: [
                            backButton,
                            Flexible(
                              child: Observer(
                                builder: (context) => StreamInfoBar(
                                  streamInfo: streamInfo,
                                  showUptime: false,
                                  showViewerCount: false,
                                  textColor: surfaceColor,
                                  isInSharedChatMode:
                                      chatStore.isInSharedChatMode,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (videoStore.settingsStore.fullScreen &&
                        context.isLandscape)
                      chatOverlayButton,
                    if (!Platform.isIOS ||
                        isIPad() ||
                        videoStore is NativeVideoStore)
                      videoSettingsButton,
                  ],
                ),
                if (!videoStore.loading)
                  Center(
                    child: Tooltip(
                      message: videoStore.paused ? 'Play' : 'Pause',
                      preferBelow: false,
                      child: IconButton(
                        iconSize: 56,
                        icon: Icon(
                          videoStore.paused
                              ? Icons.play_arrow_rounded
                              : Icons.pause_rounded,
                          color: surfaceColor,
                          shadows: [
                            Shadow(
                              offset: const Offset(0, 3),
                              blurRadius: 8,
                              color: Colors.black.withValues(alpha: 0.6),
                            ),
                          ],
                        ),
                        onPressed: videoStore.handlePausePlay,
                      ),
                    ),
                  ),
                Align(
                  alignment: Alignment.bottomLeft,
                  // Fork: Column for Stream Rewind's timeline bar.
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Row(
                            spacing: 8,
                            children: [
                              Tooltip(
                                message: 'Stream uptime',
                                preferBelow: false,
                                triggerMode: TooltipTriggerMode.tap,
                                child: Row(
                                  spacing: 6,
                                  children: [
                                    const LiveIndicator(),
                                    Uptime(
                                      startTime: streamInfo.startedAt,
                                      style: TextStyle(
                                        color: surfaceColor,
                                        fontWeight: FontWeight.w500,
                                        shadows: kOverlayShadow,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Tooltip(
                                message: 'Viewer count',
                                preferBelow: false,
                                child: GestureDetector(
                                  onTap: () =>
                                      showModalBottomSheetWithProperFocus(
                                        isScrollControlled: true,
                                        context: context,
                                        builder: (context) => GestureDetector(
                                          onTap: FocusScope.of(context).unfocus,
                                          child: ChattersList(
                                            chatDetailsStore:
                                                chatStore.chatDetailsStore,
                                            chatStore: chatStore,
                                            userLogin: streamInfo.userLogin,
                                          ),
                                        ),
                                      ),
                                  child: Row(
                                    spacing: 4,
                                    children: [
                                      Icon(
                                        Icons.visibility,
                                        size: 14,
                                        shadows: kOverlayShadow,
                                        color: surfaceColor,
                                      ),
                                      Text(
                                        NumberFormat().format(
                                          videoStore.streamInfo?.viewerCount,
                                        ),
                                        style: TextStyle(
                                          color: surfaceColor,
                                          fontWeight: FontWeight.w500,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                          shadows: kOverlayShadow,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              if (settingsStore.showLatency)
                                Tooltip(
                                  message: 'Latency to broadcaster',
                                  preferBelow: false,
                                  triggerMode: TooltipTriggerMode.tap,
                                  child: Row(
                                    spacing: 4,
                                    children: [
                                      Icon(
                                        Icons.speed_rounded,
                                        size: 14,
                                        color: surfaceColor,
                                        shadows: kOverlayShadow,
                                      ),
                                      Observer(
                                        builder: (context) => Text(
                                          videoStore.latency ?? '—',
                                          style: TextStyle(
                                            color: surfaceColor,
                                            fontWeight: FontWeight.w500,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                            shadows: kOverlayShadow,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      // Fork: Stream Rewind.
                      if (onRewind case final rewind?)
                        Tooltip(
                          message: 'Rewind 30 seconds',
                          preferBelow: false,
                          child: IconButton(
                            icon: Icon(
                              Icons.replay_30_rounded,
                              color: surfaceColor,
                              shadows: kOverlayShadow,
                            ),
                            onPressed: rewind,
                          ),
                        ),
                      Builder(
                        builder: (_) {
                          // On iOS, show toggle behavior. On Android, always show enter PiP.
                          final isIOS = Platform.isIOS;
                          final showExitState = isIOS && videoStore.isInPipMode;

                          return Tooltip(
                            message: showExitState
                                ? 'Exit picture-in-picture'
                                : 'Enter picture-in-picture',
                            preferBelow: false,
                            child: IconButton(
                              icon: Icon(
                                showExitState
                                    ? Icons.picture_in_picture_alt_outlined
                                    : Icons.picture_in_picture_alt_rounded,
                                color: surfaceColor,
                                shadows: kOverlayShadow,
                              ),
                              onPressed: videoStore.togglePictureInPicture,
                            ),
                          );
                        },
                      ),
                      refreshButton,
                      // On iPad, hide the rotate button on the overlay
                      // Flutter doesn't allow programmatic rotation on iPad unless multitasking is disabled.
                      if (!isIPad()) rotateButton,
                      if (context.isLandscape) fullScreenButton,
                    ],
                  ),
                  ?timeline,
                    ],
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
