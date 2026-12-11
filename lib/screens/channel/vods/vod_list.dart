import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:frosty/constants.dart';
import 'package:frosty/models/video.dart';
import 'package:frosty/screens/channel/vods/stores/vod_list_store.dart';
import 'package:frosty/screens/channel/vods/vod_player.dart';
import 'package:frosty/utils/context_extensions.dart';
import 'package:frosty/utils/vod_discovery.dart';
import 'package:frosty/widgets/alert_message.dart';
import 'package:frosty/widgets/frosty_app_bar.dart';
import 'package:frosty/widgets/frosty_cached_network_image.dart';
import 'package:frosty/widgets/skeleton_loader.dart';
import 'package:intl/intl.dart';

/// A channel's past broadcasts, highlights and uploads.
class VodList extends StatefulWidget {
  static const routeName = 'VodList';

  final String userId;
  final String displayName;

  /// The channel's login (lowercase); keys the vodvod index that surfaces
  /// hidden and sub-only past broadcasts.
  final String login;

  const VodList({
    super.key,
    required this.userId,
    required this.displayName,
    required this.login,
  });

  @override
  State<VodList> createState() => _VodListState();
}

class _VodListState extends State<VodList> {
  late final _store = VodListStore(
    twitchApi: context.twitchApi,
    vodVodApi: context.vodVodApi,
    userId: widget.userId,
    login: widget.login,
    userName: widget.displayName,
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: FrostyAppBar(title: Text('${widget.displayName} · Videos')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Observer(
              builder: (_) => SegmentedButton<VideoType>(
                showSelectedIcon: false,
                segments: [
                  for (final type in VideoType.values)
                    ButtonSegment(value: type, label: Text(type.label)),
                ],
                selected: {_store.type},
                onSelectionChanged: (selection) =>
                    _store.setType(selection.first),
              ),
            ),
          ),
          Expanded(
            child: RefreshIndicator.adaptive(
              onRefresh: _store.refresh,
              child: Observer(builder: (_) => _buildList()),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildList() {
    final videos = _store.videos;

    if (videos.isEmpty) {
      final message = !_store.hasLoaded
          ? null
          : _store.error ?? 'No ${_store.type.label.toLowerCase()} yet.';
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          const SizedBox(height: 96),
          message == null
              ? const Center(child: CircularProgressIndicator.adaptive())
              : AlertMessage(message: message, vertical: true),
        ],
      );
    }

    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      itemCount: videos.length + 1,
      itemBuilder: (context, index) {
        // Runs during layout, outside the Observer's tracking, like the
        // stream list's pagination.
        if (index > videos.length - 5 &&
            _store.hasMore &&
            _store.error == null) {
          _store.loadMore();
        }
        if (index < videos.length) return VodCard(video: videos[index]);

        return Observer(
          builder: (_) {
            if (_store.error != null) {
              return Padding(
                padding: const EdgeInsets.all(16),
                child: Center(
                  child: TextButton(
                    onPressed: _store.loadMore,
                    child: const Text('Retry'),
                  ),
                ),
              );
            }
            return _store.isLoading
                ? const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator.adaptive()),
                  )
                : const SizedBox(height: 16);
          },
        );
      },
    );
  }
}

/// A tappable row with a video's thumbnail, length, title, date and views.
class VodCard extends StatelessWidget {
  final VideoTwitch video;

  const VodCard({super.key, required this.video});

  static String formatLength(Duration length) {
    final hours = length.inHours;
    final minutes = length.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = length.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final pixelRatio = MediaQuery.of(context).devicePixelRatio;
    final thumbWidth = min((size.width * pixelRatio) ~/ 3, 1920);
    final thumbHeight = thumbWidth * 9 ~/ 16;
    final thumbnailUrl = video.thumbnail(
      width: thumbWidth,
      height: thumbHeight,
    );

    final fontColor = DefaultTextStyle.of(context).style.color;
    final subStyle = TextStyle(
      fontSize: 13,
      color: fontColor?.withValues(alpha: 0.7),
    );
    final createdAt = DateTime.tryParse(video.createdAt)?.toLocal();

    final badgeDecoration = BoxDecoration(
      color: Colors.black.withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(6),
    );
    const badgeStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      color: Colors.white,
      fontFeatures: [FontFeature.tabularFigures()],
    );

    final thumbnail = ClipRRect(
      borderRadius: kCardBorderRadius,
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (thumbnailUrl != null)
              FrostyCachedNetworkImage(
                imageUrl: thumbnailUrl,
                placeholder: (context, url) =>
                    const SkeletonLoader(borderRadius: kCardBorderRadius),
              )
            else
              const ColoredBox(color: Colors.black26),
            Positioned(
              right: 3,
              bottom: 3,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                decoration: badgeDecoration,
                child: Text(formatLength(video.length), style: badgeStyle),
              ),
            ),
            if (video.isPrivate || isHiddenVideo(video))
              Positioned(
                left: 3,
                top: 3,
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: badgeDecoration,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (video.isPrivate)
                        const Icon(
                          Icons.lock_rounded,
                          size: 12,
                          color: Colors.white,
                          semanticLabel: 'Restricted',
                        ),
                      if (isHiddenVideo(video))
                        const Padding(
                          padding: EdgeInsets.only(
                            left: 2,
                            right: 1,
                          ),
                          child: Icon(
                            Icons.visibility_off_rounded,
                            size: 12,
                            color: Colors.white,
                            semanticLabel: 'Hidden',
                          ),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );

    return InkWell(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          settings: const RouteSettings(name: VodPlayer.routeName),
          builder: (context) => VodPlayer(video: video),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.only(
          top: 8,
          bottom: 8,
          left: 16 + MediaQuery.of(context).padding.left,
          right: 16 + MediaQuery.of(context).padding.right,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(child: thumbnail),
            const SizedBox(width: 12),
            Flexible(
              flex: 2,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    video.title.trim().isEmpty
                        ? 'Untitled'
                        : video.title.trim(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (createdAt != null)
                    Text(DateFormat.yMMMd().format(createdAt), style: subStyle),
                  Text(
                    '${NumberFormat().format(video.viewCount)} views',
                    style: subStyle,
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
