import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:frosty/models/video.dart';
import 'package:frosty/screens/channel/vods/stores/vod_player_store.dart';
import 'package:frosty/screens/channel/vods/vod_list.dart';
import 'package:frosty/screens/channel/vods/vod_player_view.dart';
import 'package:frosty/utils/context_extensions.dart';
import 'package:intl/intl.dart';

/// Plays a VOD under Frosty's own controls ([VodPlayerView]), like the live
/// player: tap to show them, seek bar, 10-second skips, quality,
/// picture-in-picture and AirPlay on iOS, and rotate.
class VodPlayer extends StatefulWidget {
  static const routeName = 'VodPlayer';

  final VideoTwitch video;

  /// Start here instead of where the viewer last stopped.
  final Duration? startAt;

  const VodPlayer({super.key, required this.video, this.startAt});

  @override
  State<VodPlayer> createState() => _VodPlayerState();
}

class _VodPlayerState extends State<VodPlayer> {
  /// Reparents the native player view across the portrait/landscape layout
  /// swap instead of recreating it (which would reload the video).
  final _playerKey = GlobalKey();

  late final _store = VodPlayerStore(
    video: widget.video,
    twitchGqlApi: context.twitchGqlApi,
    authStore: context.authStore,
    settingsStore: context.settingsStore,
    startAt: widget.startAt,
  );

  @override
  void dispose() {
    _store.dispose();
    // Undo a rotation lock from the overlay's rotate button.
    SystemChrome.setPreferredOrientations([]);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final video = widget.video;
    final createdAt = DateTime.tryParse(video.createdAt)?.toLocal();

    final player = VodPlayerView(key: _playerKey, store: _store);

    if (context.isLandscape) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Center(
            child: AspectRatio(aspectRatio: 16 / 9, child: player),
          ),
        ),
      );
    }

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            AspectRatio(aspectRatio: 16 / 9, child: player),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text(
                    video.title.trim().isEmpty
                        ? 'Untitled'
                        : video.title.trim(),
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    [
                      video.userName,
                      if (createdAt != null)
                        DateFormat.yMMMd().format(createdAt),
                      VodCard.formatLength(video.length),
                      '${NumberFormat().format(video.viewCount)} views',
                    ].join(' · '),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
