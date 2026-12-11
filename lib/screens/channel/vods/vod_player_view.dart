import 'package:better_native_video_player/better_native_video_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:frosty/screens/channel/video/quality_menu.dart';
import 'package:frosty/screens/channel/vods/stores/vod_player_store.dart';
import 'package:frosty/screens/channel/vods/vod_overlay.dart';

/// The native player of a [VodPlayerStore] under Frosty's controls
/// ([VodOverlay]), on black, filling its parent.
///
/// Used by the VOD screen and by Stream Rewind on the channel screen,
/// which passes [onGoLive].
class VodPlayerView extends StatelessWidget {
  final VodPlayerStore store;

  /// Returns to the live stream (Stream Rewind); shows a LIVE button.
  final VoidCallback? onGoLive;

  const VodPlayerView({super.key, required this.store, this.onGoLive});

  void _showQualityMenu(BuildContext context) => showQualityMenu(
    context: context,
    qualities: () => store.availableQualities,
    selected: () => store.quality,
    restricted: () => store.restrictedQualities,
    onSelected: store.setQuality,
  );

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
                // Covers whatever the failed player left on screen; the
                // overlay shows the message.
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
          GestureDetector(
            onTap: store.handleTap,
            child: Observer(
              builder: (context) {
                final visible = store.overlayVisible;
                return AnimatedOpacity(
                  opacity: visible ? 1.0 : 0.0,
                  curve: Curves.ease,
                  duration: const Duration(milliseconds: 200),
                  // Transparent but hit-testable, so a tap on the hidden
                  // overlay still reaches the GestureDetector.
                  child: ColoredBox(
                    color: Colors.transparent,
                    child: IgnorePointer(
                      ignoring: !visible,
                      child: VodOverlay(
                        store: store,
                        onQualityPressed: () => _showQualityMenu(context),
                        onGoLive: onGoLive,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
