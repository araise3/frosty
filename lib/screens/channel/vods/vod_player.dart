import 'package:better_native_video_player/better_native_video_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:frosty/models/video.dart';
import 'package:frosty/screens/channel/video/quality_menu.dart';
import 'package:frosty/screens/channel/vods/stores/vod_player_store.dart';
import 'package:frosty/screens/channel/vods/vod_list.dart';
import 'package:frosty/utils/context_extensions.dart';
import 'package:frosty/widgets/frosty_app_bar.dart';
import 'package:intl/intl.dart';

/// Plays a VOD with the platform's own player controls (seek bar,
/// play/pause, PiP, AirPlay, fullscreen).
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

  /// Opens the quality menu. Shows the current quality as a tooltip.
  Widget _qualityButton({Color? color}) => Observer(
    builder: (context) => IconButton(
      tooltip: 'Quality: ${_store.quality}',
      color: color,
      icon: const Icon(Icons.settings_rounded),
      onPressed: () => showQualityMenu(
        context: context,
        qualities: () => _store.availableQualities,
        selected: () => _store.quality,
        restricted: () => _store.restrictedQualities,
        onSelected: _store.setQuality,
      ),
    ),
  );

  @override
  void dispose() {
    _store.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final video = widget.video;
    final createdAt = DateTime.tryParse(video.createdAt)?.toLocal();

    final player = ColoredBox(
      key: _playerKey,
      color: Colors.black,
      child: Observer(
        builder: (_) {
          final controller = _store.controller;
          final error = _store.error;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (controller != null)
                NativeVideoPlayer(
                  key: ObjectKey(controller),
                  controller: controller,
                ),
              if (_store.loading && error == null)
                const IgnorePointer(
                  child: Center(
                    child: CircularProgressIndicator(
                      color: Colors.white38,
                      strokeWidth: 2,
                    ),
                  ),
                ),
              if (error != null)
                ColoredBox(
                  color: Colors.black,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            video.isPrivate
                                ? Icons.lock_rounded
                                : Icons.error_outline_rounded,
                            color: Colors.amber.withValues(alpha: 0.7),
                            size: 32,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            error,
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 13,
                              height: 1.4,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          TextButton(
                            onPressed: _store.load,
                            child: const Text('Try again'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );

    if (context.isLandscape) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          // Back and quality sit in the side bars next to the 16:9 video,
          // clear of the player's own controls.
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconButton(
                tooltip: 'Back',
                color: Colors.white70,
                icon: Icon(Icons.adaptive.arrow_back_rounded),
                onPressed: Navigator.of(context).pop,
              ),
              Expanded(
                child: Center(
                  child: AspectRatio(aspectRatio: 16 / 9, child: player),
                ),
              ),
              _qualityButton(color: Colors.white70),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      appBar: FrostyAppBar(
        title: Text(video.userName),
        actions: [_qualityButton()],
      ),
      body: ListView(
        children: [
          AspectRatio(aspectRatio: 16 / 9, child: player),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(
                  video.title.trim().isEmpty ? 'Untitled' : video.title.trim(),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  [
                    if (createdAt != null) DateFormat.yMMMd().format(createdAt),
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
    );
  }
}
