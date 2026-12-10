import 'package:better_native_video_player/better_native_video_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:frosty/utils/modal_bottom_sheet.dart';
import 'package:frosty/widgets/section_header.dart';

final _bareResolutionRe = RegExp(r'^(\d+)p$');

/// The variants the native player reported, cleaned up for a quality menu,
/// highest first: without the plugin's own Auto entry and duplicate labels,
/// and without bare `{height}p` entries when an fps-suffixed one (e.g.
/// `160p30`) exists at that height. Those are usually a duplicate variant
/// with a missing FRAME-RATE that freezes the video when selected.
List<NativeVideoPlayerQuality> menuQualities(
  List<NativeVideoPlayerQuality> qualities,
) {
  final seen = <String>{};
  final filtered = qualities
      .where((q) => !q.isAuto && seen.add(q.label))
      .toList();

  final labels = filtered.map((q) => q.label).toSet();
  filtered.removeWhere((q) {
    final bare = _bareResolutionRe.firstMatch(q.label);
    if (bare == null) return false;
    final height = bare.group(1)!;
    return labels.any((l) => l != q.label && l.startsWith('${height}p'));
  });

  // The player lists lowest first.
  return filtered.reversed.toList();
}

/// Bottom sheet listing [qualities] with a check on the selected one, then
/// [restricted] qualities (subscribers only) disabled. [qualities] and
/// [selected] are read inside an Observer, so MobX values stay live.
Future<void> showQualityMenu({
  required BuildContext context,
  required List<String> Function() qualities,
  required String Function() selected,
  required List<String> Function() restricted,
  required void Function(String quality) onSelected,
}) {
  return showModalBottomSheetWithProperFocus(
    context: context,
    builder: (context) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(
          'Quality',
          padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
          isFirst: true,
        ),
        Flexible(
          child: Observer(
            builder: (context) => ListView(
              shrinkWrap: true,
              primary: false,
              children: [
                ...qualities().map(
                  (quality) => ListTile(
                    trailing: selected() == quality
                        ? const Icon(Icons.check_rounded)
                        : null,
                    title: Text(quality),
                    onTap: () {
                      onSelected(quality);
                      Navigator.pop(context);
                    },
                  ),
                ),
                // Qualities the broadcaster offers only to subscribers
                // (from the playback token's restricted_bitrates).
                ...restricted().map(
                  (quality) => ListTile(
                    enabled: false,
                    title: Text(quality),
                    subtitle: const Text('Subscribers only'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
