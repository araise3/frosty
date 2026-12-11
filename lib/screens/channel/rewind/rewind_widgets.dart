import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:frosty/screens/channel/rewind/rewind_store.dart';
import 'package:frosty/screens/channel/vods/vod_player_view.dart';
import 'package:frosty/screens/settings/stores/settings_store.dart';
import 'package:frosty/theme.dart';
import 'package:frosty/utils/context_extensions.dart';

/// The recording's video, over the live player in the channel screen's
/// player slot. Invisible while it loads behind the live stream (see
/// [RewindStore.shownPlayer]); empty while live.
class RewindVideo extends StatelessWidget {
  final RewindStore store;

  const RewindVideo({super.key, required this.store});

  @override
  Widget build(BuildContext context) {
    return Observer(
      builder: (_) {
        final player = store.player;
        if (player == null) return const SizedBox.shrink();
        return IgnorePointer(
          child: Opacity(
            opacity: player.ready ? 1.0 : 0.0,
            child: VodVideoSurface(key: ObjectKey(player), store: player),
          ),
        );
      },
    );
  }
}

/// The VOD controls with a LIVE button, in place of the live overlay while
/// the recording is shown. Taps stay with the channel screen, so its
/// gestures (double tap for fullscreen, long press) work as when live.
class RewindOverlay extends StatelessWidget {
  final RewindStore store;
  final SettingsStore settingsStore;

  const RewindOverlay({
    super.key,
    required this.store,
    required this.settingsStore,
  });

  @override
  Widget build(BuildContext context) {
    final color = context.frostyColors.overlayOnSurface;

    return Observer(
      builder: (context) {
        final player = store.shownPlayer;
        if (player == null) return const SizedBox.shrink();
        return VodOverlayLayer(
          key: ObjectKey(player),
          store: player,
          onGoLive: store.goLive,
          extraActions: [
            if (context.isLandscape)
              Observer(
                builder: (_) => IconButton(
                  tooltip: settingsStore.fullScreen
                      ? 'Exit fullscreen mode'
                      : 'Enter fullscreen mode',
                  icon: Icon(
                    settingsStore.fullScreen
                        ? Icons.fullscreen_exit_rounded
                        : Icons.fullscreen_rounded,
                    color: color,
                    shadows: kOverlayShadow,
                  ),
                  onPressed: () =>
                      settingsStore.fullScreen = !settingsStore.fullScreen,
                ),
              ),
          ],
        );
      },
    );
  }
}
