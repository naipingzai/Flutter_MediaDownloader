import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' as mk;

import 'glass_components.dart';

double? videoDisplayAspect(mk.VideoParams p) {
  final rotate = (p.rotate ?? 0).abs() % 180;
  final dw = p.dw ?? 0;
  final dh = p.dh ?? 0;
  if (dw > 0 && dh > 0) {
    final a = rotate == 90 ? dh / dw : dw / dh;
    if (a.isFinite && a > 0) return a;
  }
  final aspect = p.aspect;
  if (aspect != null && aspect.isFinite && aspect > 0) {
    final a = rotate == 90 ? 1 / aspect : aspect;
    if (a.isFinite && a > 0) return a;
  }
  final w = p.w ?? 0;
  final h = p.h ?? 0;
  if (w > 0 && h > 0) {
    final a = rotate == 90 ? h / w : w / h;
    if (a.isFinite && a > 0) return a;
  }
  return null;
}

class VideoSeekControls extends StatefulWidget {
  const VideoSeekControls({
    super.key,
    required this.player,
    required this.foreground,
    this.step = 10,
    this.onInteraction,
    this.darkGlass = false,
    this.onFullscreen,
    this.isFullscreen = false,
  });

  final mk.Player player;

  final Color foreground;

  final int step;

  final VoidCallback? onInteraction;
  final bool darkGlass;
  final VoidCallback? onFullscreen;
  final bool isFullscreen;

  @override
  State<VideoSeekControls> createState() => _VideoSeekControlsState();
}

class _VideoSeekControlsState extends State<VideoSeekControls> {
  double? _dragMs; // 拖动中的进度（毫秒），松手后提交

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
    return Material(
      type: MaterialType.transparency,
      child: GlassSurface(
        shape: GlassShape.panel,
        tintColor: widget.darkGlass ? Colors.black : null,
        padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
        child: _buildControls(fg),
      ),
    );
  }

  Widget _buildControls(Color fg) {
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
            SizedBox(
              height: kGlassMediaPrimarySize,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CompactIconButton(
                        tooltip: '快退 ${widget.step} 秒',
                        icon: Icons.fast_rewind,
                        color: fg,
                        glass: false,
                        size: kGlassMediaControlSize,
                        iconSize: 26,
                        onPressed: () {
                          _poke();
                          _seekRel(-widget.step);
                        },
                      ),
                      const SizedBox(width: 14),
                      CompactIconButton(
                        tooltip: playing ? '暂停' : '播放',
                        icon: playing
                            ? Icons.pause_circle_outline
                            : Icons.play_circle_outline,
                        color: fg,
                        glass: false,
                        size: kGlassMediaPrimarySize,
                        iconSize: 34,
                        onPressed: () {
                          _poke();
                          _togglePlay();
                        },
                      ),
                      const SizedBox(width: 14),
                      CompactIconButton(
                        tooltip: '快进 ${widget.step} 秒',
                        icon: Icons.fast_forward,
                        color: fg,
                        glass: false,
                        size: kGlassMediaControlSize,
                        iconSize: 26,
                        onPressed: () {
                          _poke();
                          _seekRel(widget.step);
                        },
                      ),
                    ],
                  ),
                  if (widget.onFullscreen != null)
                    Align(
                      alignment: Alignment.centerRight,
                      child: CompactIconButton(
                        tooltip: widget.isFullscreen ? '退出全屏' : '全屏',
                        icon: widget.isFullscreen
                            ? Icons.fullscreen_exit
                            : Icons.fullscreen,
                        color: fg,
                        glass: false,
                        size: kGlassMediaControlSize,
                        iconSize: 26,
                        onPressed: () {
                          _poke();
                          widget.onFullscreen!();
                        },
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
