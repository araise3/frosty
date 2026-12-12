import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:frosty/screens/channel/rewind/rewind_store.dart';
import 'package:frosty/screens/channel/vods/stores/vod_player_store.dart';
import 'package:frosty/services/shared_timer_service.dart';
import 'package:frosty/theme.dart';
import 'package:frosty/utils/context_extensions.dart';

/// Stream Rewind's timeline in the live overlay: a seek bar from the start
/// of the broadcast to now, its thumb at the live end. Letting go anywhere
/// earlier rewinds to that point; at the live end it stays live.
///
/// Empty until the broadcast's recording is found.
class LiveTimelineBar extends StatefulWidget {
  final RewindStore store;

  const LiveTimelineBar({super.key, required this.store});

  @override
  State<LiveTimelineBar> createState() => _LiveTimelineBarState();
}

class _LiveTimelineBarState extends State<LiveTimelineBar> {
  final _timer = SharedTimerService.instance;

  /// Where the thumb is being dragged, in seconds into the broadcast.
  double? _dragSeconds;

  @override
  void initState() {
    super.initState();
    // The live end moves on every second.
    _timer.addListener(_onTick);
  }

  void _onTick() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _timer.removeListener(_onTick);
    super.dispose();
  }

  void _endDrag(double seconds, Duration elapsed) {
    setState(() => _dragSeconds = null);
    widget.store.liveStore.pinOverlay(pinned: false);
    final picked = Duration(milliseconds: (seconds * 1000).round());
    if (RewindStore.timelineBehind(elapsed: elapsed, picked: picked) != null) {
      widget.store.rewindTo(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = context.frostyColors.overlayOnSurface;

    return Observer(
      builder: (context) {
        if (!widget.store.available) return const SizedBox.shrink();
        final elapsed = widget.store.elapsed;
        final max = elapsed.inMilliseconds / 1000;
        if (max <= 0) return const SizedBox.shrink();
        final drag = _dragSeconds;
        final behind = drag == null
            ? null
            : RewindStore.timelineBehind(
                elapsed: elapsed,
                picked: Duration(milliseconds: (drag * 1000).round()),
              );

        return Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 12, 2),
          child: Row(
            children: [
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    activeTrackColor: color,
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
                    value: (drag ?? max).clamp(0.0, max),
                    max: max,
                    onChangeStart: (value) {
                      widget.store.liveStore.pinOverlay(pinned: true);
                      setState(() => _dragSeconds = value);
                    },
                    onChanged: (value) => setState(() => _dragSeconds = value),
                    onChangeEnd: (value) => _endDrag(value, elapsed),
                  ),
                ),
              ),
              // While dragging: how far back letting go would rewind.
              if (drag != null)
                Text(
                  behind == null
                      ? 'Live'
                      : VodPlayerStoreBase.formatBehindLive(behind),
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.w500,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    shadows: kOverlayShadow,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
