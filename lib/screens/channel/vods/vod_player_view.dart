import 'package:better_native_video_player/better_native_video_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:frosty/screens/channel/video/quality_menu.dart';
import 'package:frosty/screens/channel/vods/stores/vod_player_store.dart';
import 'package:frosty/screens/channel/vods/vod_overlay.dart';

/// The native player of a [VodPlayerStore] under Frosty's controls, on
/// black, filling its parent: [VodVideoSurface] under [VodOverlayLayer],
/// with a tap toggling the controls.
class VodPlayerView extends StatelessWidget {
  final VodPlayerStore store;

  const VodPlayerView({super.key, required this.store});

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        VodVideoSurface(store: store),
        GestureDetector(
          onTap: store.handleTap,
          // Transparent but hit-testable, so a tap on the hidden overlay
          // still reaches the GestureDetector.
          child: ColoredBox(
            color: Colors.transparent,
            child: VodOverlayLayer(store: store),
          ),
        ),
      ],
    );
  }
}

/// The video of a [VodPlayerStore] with its loading spinner, on black.
/// Covers the player with black once it fails; [VodOverlay] shows why.
class VodVideoSurface extends StatelessWidget {
  final VodPlayerStore store;

  const VodVideoSurface({super.key, required this.store});

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Observer(
            builder: (_) {
              final controller = store.controller;
              if (controller == null) return const SizedBox.shrink();
              return NativeVideoPlayer(
                key: ObjectKey(controller),
                controller: controller,
              );
            },
          ),
          Observer(
            builder: (_) {
              if (store.error != null) {
                return const ColoredBox(color: Colors.black);
              }
              if (!store.loading) return const SizedBox.shrink();
              return const IgnorePointer(
                child: Center(
                  child: CircularProgressIndicator(
                    color: Colors.white38,
                    strokeWidth: 2,
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// [VodOverlay], fading in and out with the store's overlay visibility.
/// Taps aren't handled here: the parent decides what a tap does.
class VodOverlayLayer extends StatelessWidget {
  final VodPlayerStore store;

  /// Returns to the live stream (Stream Rewind); shows a LIVE button.
  final VoidCallback? onGoLive;

  /// More buttons for the bottom bar, before rotate.
  final List<Widget> extraActions;

  const VodOverlayLayer({
    super.key,
    required this.store,
    this.onGoLive,
    this.extraActions = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Observer(
      builder: (context) {
        final visible = store.overlayVisible;
        return AnimatedOpacity(
          opacity: visible ? 1.0 : 0.0,
          curve: Curves.ease,
          duration: const Duration(milliseconds: 200),
          child: IgnorePointer(
            ignoring: !visible,
            child: VodOverlay(
              store: store,
              onQualityPressed: () => showQualityMenu(
                context: context,
                qualities: () => store.availableQualities,
                selected: () => store.quality,
                restricted: () => store.restrictedQualities,
                onSelected: store.setQuality,
              ),
              onGoLive: onGoLive,
              extraActions: extraActions,
            ),
          ),
        );
      },
    );
  }
}
