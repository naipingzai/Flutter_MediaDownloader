import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' as mk;

class VideoSeekControls extends StatefulWidget {
  const VideoSeekControls({
    super.key,
    required this.player,
    required this.foreground,
    this.step = 10,
    this.onInteraction,
  });

  final mk.Player player;

  final Color foreground;

  final int step;

  final VoidCallback? onInteraction;

  @override
  State<VideoSeekControls> createState() => _VideoSeekControlsState();
}

class _VideoSeekControlsState extends State<VideoSeekControls> {
  double? _dragMs; // 拖动中的临时进度（未松手不落库）

  void _seekTo(Duration target) {
    final dur = widget.player.state.duration;
    final clamped = target < Duration.zero
        ? Duration.zero
        : (target > dur && dur > Duration.zero ? dur : target);
    widget.player.seek(clamped);
  }

  void _seekRel(int seconds) =>
      _seekTo(widget.player.state.position + Duration(seconds: seconds));

  void _poke() => widget.onInteraction?.call();

  void _togglePlay() async {
    if (widget.player.state.playing) {
      await widget.player.pause();
    } else {
      await widget.player.play();
    }
  }

  @override
  Widget build(BuildContext context) {
    final fg = widget.foreground;
    return StreamBuilder<bool>(
      stream: widget.player.stream.playing,
      initialData: widget.player.state.playing,
      builder: (context, playingSnap) {
        final playing = playingSnap.data ?? false;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            StreamBuilder<Duration>(
              stream: widget.player.stream.duration,
              builder: (context, durSnap) {
                final durMs =
                    (durSnap.data ?? widget.player.state.duration).inMilliseconds;
                final maxMs = durMs > 0 ? durMs : 1;
                return StreamBuilder<Duration>(
                  stream: widget.player.stream.position,
                  builder: (context, posSnap) {
                    final posMs = _dragMs ??
                        (posSnap.data ?? widget.player.state.position)
                            .inMilliseconds;
                    return SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3,
                        thumbShape:
                            const RoundSliderThumbShape(enabledThumbRadius: 7),
                        overlayShape:
                            const RoundSliderOverlayShape(overlayRadius: 14),
                        activeTrackColor: fg,
                        inactiveTrackColor: fg.withValues(alpha: .25),
                        thumbColor: fg,
                        overlayColor: fg.withValues(alpha: .15),
                      ),
                      child: Slider(
                        value: posMs.clamp(0, maxMs).toDouble(),
                        min: 0,
                        max: maxMs.toDouble(),
                        onChanged: durMs > 0
                            ? (v) {
                                _poke();
                                setState(() => _dragMs = v);
                              }
                            : null,
                        onChangeEnd: (v) {
                          _seekTo(Duration(milliseconds: v.round()));
                          setState(() => _dragMs = null);
                        },
                      ),
                    );
                  },
                );
              },
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: '快退 ${widget.step} 秒',
                  icon: Icon(Icons.fast_rewind, color: fg, size: 26),
                  onPressed: () {
                    _poke();
                    _seekRel(-widget.step);
                  },
                ),
                const SizedBox(width: 18),
                IconButton(
                  tooltip: playing ? '暂停' : '播放',
                  icon: Icon(
                      playing ? Icons.pause_circle_outline : Icons.play_circle_outline,
                      color: fg,
                      size: 34),
                  onPressed: () {
                    _poke();
                    _togglePlay();
                  },
                ),
                const SizedBox(width: 18),
                IconButton(
                  tooltip: '快进 ${widget.step} 秒',
                  icon: Icon(Icons.fast_forward, color: fg, size: 26),
                  onPressed: () {
                    _poke();
                    _seekRel(widget.step);
                  },
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
