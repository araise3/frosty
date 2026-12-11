import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:frosty/screens/channel/rewind/rewind_store.dart';
import 'package:frosty/screens/channel/vods/vod_player_view.dart';

/// Covers the live player while the viewer is rewound: the broadcast's
/// recording under the VOD controls, with a LIVE button back. Empty while
/// live.
class RewindLayer extends StatelessWidget {
  final RewindStore store;

  const RewindLayer({super.key, required this.store});

  @override
  Widget build(BuildContext context) {
    return Observer(
      builder: (_) {
        final player = store.player;
        if (player == null) return const SizedBox.shrink();
        return VodPlayerView(
          key: ObjectKey(player),
          store: player,
          onGoLive: store.goLive,
        );
      },
    );
  }
}
