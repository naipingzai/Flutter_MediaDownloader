import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart' as mkv;

import '../../core/models.dart';
import '../../core/media_export.dart';
import '../../core/task_manager.dart';
import '../media/media_models.dart';
import '../motion.dart';
import '../page_nav.dart';
import '../glass/video_controls.dart';
import 'media_feed.dart';
import '../background.dart';
import '../glass/glass_components.dart';
import '../no_glass/no_glass_components.dart';
import '../popups/toast.dart';
import '../ui_utils.dart';

class PostDetailPage extends StatefulWidget {
  const PostDetailPage({super.key, required this.entry, this.allowFeed = true});

  final MediaEntry entry;

  /// 是否允许跳转瀑布流（从瀑布流进入的详情页 = false，防套娃）
  final bool allowFeed;

  @override
  State<PostDetailPage> createState() => _PostDetailPageState();
}

class _PostDetailPageState extends State<PostDetailPage>
    with WidgetsBindingObserver {
  mk.Player? _player;
  mkv.VideoController? _videoController;
  bool _playerInitStarted = false;
  ModalRoute<dynamic>? _route;
  Animation<double>? _routeAnim;
  File? _activeMedia;
  bool _isAudioActive = false;
  final Map<String, double> _videoAspectByPath = {};
  final Map<String, Uint8List> _videoCoverByPath = {};
  final Set<String> _coverExtracting = {};
  final Set<String> _videoStarted = {};
  StreamSubscription<bool>? _playingSub;
  String? _openedMediaPath;
  int _coverToken = 0;
  int _currentEp = 0;

  bool _controlsVisible = true;
  bool _exporting = false;
  bool _videoFullscreen = false;

  void _toggleVideoControls() {
    setState(() => _controlsVisible = !_controlsVisible);
  }

  void _toggleFullscreen() {
    if (_player == null || _videoController == null) return;
    final next = !_videoFullscreen;
    setState(() {
      _videoFullscreen = next;
      _controlsVisible = true;
    });
    globalBackVisible.value = !next;
    // 只铺满全屏并隐藏系统栏，不修改屏幕方向
    unawaited(setImmersiveSystemUi(next));
  }

  Future<void> _exportMedia() async {
    if (_exporting) return;
    final e = widget.entry;
    final files = e.mediaFiles;
    if (files.isEmpty) {
      await showInfoDialog(context, content: '没有可导出的媒体文件');
      return;
    }
    setState(() => _exporting = true);
    MediaExportResult r;
    try {
      r = await TaskManager.instance.exportMedia(files);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
    if (!mounted) return;
    if (r.cancelled) return;
    if (r.ok) {
      final dirText = r.dir.isNotEmpty && !r.dir.startsWith('content://')
          ? ' 到 ${r.dir}'
          : '';
      showToast(context, '已导出 ${r.count} 个文件$dirText');
    } else {
      await showInfoDialog(
          context, content: r.error.isEmpty ? '导出失败' : '导出失败：${r.error}');
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route == null || identical(route, _route)) return;
    _routeAnim?.removeListener(_onRouteAnimation);
    _route = route;
    _routeAnim = route.animation;
    _routeAnim?.addListener(_onRouteAnimation);
    _onRouteAnimation();
  }

  void _onRouteAnimation() {
    final anim = _routeAnim;
    if (anim == null || anim.isCompleted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _initPlayer();
      });
    }
  }

  Future<void> _initPlayer() async {
    if (widget.entry.isImagePost) return;
    if (_playerInitStarted) return;
    _playerInitStarted = true;
    final videos = widget.entry.videos;
    final v = videos.isEmpty
        ? null
        : videos[_currentEp.clamp(0, videos.length - 1)];
    if (v != null) {
      _coverToken++;
      setState(() {
        _activeMedia = v;
        _isAudioActive = false;
        _controlsVisible = true;
      });
      _resolveAspectFromFile(v);
    }
    // 等待首帧布局完成后再创建播放器，避免与路由进场动画争抢 UI 线程
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final player = _ensurePlayer();
    if (player == null || v == null) return;
    await player.open(mk.Media(v.path), play: false);
    if (!mounted || _activeMedia?.path != v.path) return;
    _openedMediaPath = v.path;
    _captureActiveVideoAspect();
    unawaited(_extractVideoCover(v, player));
  }

  mk.Player? _ensurePlayer() {
    if (_player != null) return _player;
    final player = mk.Player();
    _player = player;
    _videoController = mkv.VideoController(
      player,
      configuration: const mkv.VideoControllerConfiguration(
        enableHardwareAcceleration: true,
      ),
    );
    player.stream.error.listen((e) {
      try {
        TaskManager.instance.logEvent('PLAYER', '详情页播放错误: $e');
      } catch (_) {}
    });
    player.stream.videoParams.listen((_) => _captureActiveVideoAspect());
    _playingSub = player.stream.playing.listen(_onPlayingChanged);
    if (mounted) setState(() {});
    return player;
  }

  void _onPlayingChanged(bool playing) {
    if (!playing || !mounted) return;
    final path = _activeMedia?.path;
    if (path == null || _isAudioActive) return;
    if (_videoStarted.add(path)) {
      _coverToken++;
      _coverExtracting.remove(path);
      setState(() {});
    }
  }

  Future<bool> _waitVideoFrameReady(String path, int token) async {
    final deadline = DateTime.now().add(const Duration(milliseconds: 1600));
    while (DateTime.now().isBefore(deadline)) {
      if (!mounted || _activeMedia?.path != path || token != _coverToken) {
        return false;
      }
      if (_videoAspectByPath.containsKey(path)) {
        final c = _videoController;
        if (c != null) {
          final id = c.id.value;
          final rect = c.rect.value;
          if (id != null && rect != null && rect.width > 1 && rect.height > 1) {
            return true;
          }
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    return _videoAspectByPath.containsKey(path);
  }

  Future<void> _seekAndWait(mk.Player player, Duration target) async {
    await player.seek(target);
    try {
      await player.stream.position
          .firstWhere((p) => (p - target).abs() <= const Duration(milliseconds: 400))
          .timeout(const Duration(milliseconds: 700));
    } catch (_) {}
    await Future<void>.delayed(const Duration(milliseconds: 80));
  }

  Future<void> _extractVideoCover(File v, mk.Player player) async {
    final path = v.path;
    final cached = TaskManager.instance.cachedVideoCover(path);
    if (cached != null) {
      _videoCoverByPath[path] = cached;
      return;
    }
    if (_videoCoverByPath.containsKey(path) ||
        _coverExtracting.contains(path)) {
      return;
    }
    _coverExtracting.add(path);
    final token = ++_coverToken;
    if (mounted) setState(() {});
    try {
      if (!await _waitVideoFrameReady(path, token)) return;
      var duration = player.state.duration;
      if (duration <= Duration.zero) {
        try {
          duration = await player.stream.duration
              .firstWhere((d) => d > Duration.zero)
              .timeout(const Duration(milliseconds: 600));
        } catch (_) {}
      }
      final candidates = <Duration>[
        Duration.zero,
        if (duration > const Duration(milliseconds: 600))
          const Duration(milliseconds: 600),
        if (duration > const Duration(seconds: 1)) const Duration(seconds: 1),
        if (duration > const Duration(seconds: 2)) const Duration(seconds: 2),
        if (duration > const Duration(seconds: 3)) const Duration(seconds: 3),
        if (duration > const Duration(seconds: 5)) const Duration(seconds: 5),
        if (duration > const Duration(seconds: 2)) duration * 0.2,
        if (duration > const Duration(seconds: 3)) duration * 0.35,
        if (duration > const Duration(seconds: 4)) duration * 0.5,
        if (duration > const Duration(seconds: 6)) duration * 0.7,
      ];
      for (final t in candidates) {
        if (!mounted || _activeMedia?.path != path || token != _coverToken) {
          return;
        }
        if (t > Duration.zero) {
          await _seekAndWait(player, t);
          if (!mounted || _activeMedia?.path != path || token != _coverToken) {
            return;
          }
        }
        final shot = await player.screenshot(format: 'image/jpeg');
        if (shot == null || shot.isEmpty) continue;
        final black = await TaskManager.instance.isAllBlackFrame(shot);
        if (!black) {
          TaskManager.instance.cacheVideoCover(path, shot);
          _videoCoverByPath[path] = shot;
          break;
        }
      }
      if (mounted && _activeMedia?.path == path && token == _coverToken) {
        await player.seek(Duration.zero);
      }
    } catch (_) {
    } finally {
      _coverExtracting.remove(path);
      if (mounted) setState(() {});
    }
  }

  void _resolveAspectFromFile(File v) {
    if (_videoAspectByPath.containsKey(v.path)) return;
    final cached = TaskManager.instance.cachedVideoAspect(v);
    if (cached != null) {
      _videoAspectByPath[v.path] = cached;
      return;
    }
    unawaited(TaskManager.instance.videoAspect(v).then((aspect) {
      if (!mounted || aspect == null) return;
      if (_videoAspectByPath.containsKey(v.path)) return;
      setState(() => _videoAspectByPath[v.path] = aspect);
      final player = _player;
      if (player != null &&
          _openedMediaPath == v.path &&
          _activeMedia?.path == v.path &&
          !_isAudioActive) {
        unawaited(_extractVideoCover(v, player));
      }
    }));
  }

  void _captureActiveVideoAspect() {
    if (!mounted) return;
    final path = _activeMedia?.path;
    final player = _player;
    if (path == null || player == null) return;
    if (_videoAspectByPath.containsKey(path)) return;
    final aspect = videoDisplayAspect(player.state.videoParams);
    if (aspect == null) return;
    TaskManager.instance.rememberVideoAspect(File(path), aspect);
    setState(() => _videoAspectByPath[path] = aspect);
  }

  @override
  void dispose() {
    if (_videoFullscreen) {
      globalBackVisible.value = true;
      unawaited(setImmersiveSystemUi(false));
    }
    WidgetsBinding.instance.removeObserver(this);
    _routeAnim?.removeListener(_onRouteAnimation);
    _playingSub?.cancel();
    _player?.dispose();
    super.dispose();
  }

  bool _playingBeforePause = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      final player = _player;
      if (player != null && player.state.playing) {
        _playingBeforePause = true;
        player.pause();
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_playingBeforePause) {
        _playingBeforePause = false;
        _player?.play();
      }
    }
  }

  Future<void> _deleteEntry() async {
    final e = widget.entry;
    final ok = await showConfirmDialog(
      context,
      title: '删除动态',
      content: '删除该动态的全部文件并清除下载记录？\n${e.dir}',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await runWithGlassLoading(
      context,
      () => TaskManager.instance.deleteWork(e.history.platform, e.dir),
      label: '正在删除',
    );
    mediaRescanRequest.value++;
    if (mounted) Navigator.pop(context);
  }

  Future<void> _play(File f, {bool audio = false}) async {
    _coverToken++;
    _openedMediaPath = null;
    setState(() {
      _activeMedia = f;
      _isAudioActive = audio;
      _controlsVisible = true;
    });
    final player = _ensurePlayer();
    if (!audio) _resolveAspectFromFile(f);
    if (player != null) await player.open(mk.Media(f.path));
    if (!mounted || _activeMedia?.path != f.path) return;
    _openedMediaPath = f.path;
    if (!audio && player != null) {
      _captureActiveVideoAspect();
      unawaited(_extractVideoCover(f, player));
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    return PopScope(
      canPop: !_videoFullscreen,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _videoFullscreen) _toggleFullscreen();
      },
      child: AppBackground(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
        backgroundColor: Colors.transparent,
        centerTitle: false,
        leading: GlassBackButton(
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: GlassToolbar(
              children: [
                if (widget.allowFeed)
                  CompactIconButton(
                    icon: Icons.view_stream,
                    tooltip: '瀑布流显示',
                    glass: false,
                    onPressed: () async {
                      await _player?.pause();
                      if (!mounted) return;
                      if (!context.mounted) return;
                      prewarmMediaFeedEntries([widget.entry], context, count: 1);
                      Navigator.push(
                          context,
                          glassPageRoute<void>(
                              builder: (_) => MediaFeedPage(
                                  entries: [widget.entry], allowDetail: false)));
                    },
                  ),
                CompactIconButton(
                  icon: Icons.delete_outline,
                  tooltip: '删除该动态',
                  glass: false,
                  onPressed: _deleteEntry,
                ),
                CompactIconButton(
                  icon: Icons.file_upload_outlined,
                  tooltip: '导出媒体到系统目录',
                  glass: false,
                  onPressed: _exporting ? null : _exportMedia,
                  child: _exporting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : null,
                ),
                CompactIconButton(
                  icon: Icons.link,
                  tooltip: '复制作品链接',
                  glass: false,
                  onPressed: () {
                    final link = widget.entry.workUrl;
                    if (link.isEmpty) {
                      showInfoDialog(context,
                          content: '该作品没有可用链接');
                      return;
                    }
                    Clipboard.setData(ClipboardData(text: link));
                    showToast(context, '作品链接已复制');
                  },
                ),
              ],
            ),
          ),
        ],
      ),
      body: _detailBody(context, e),
    ),
          if (_videoFullscreen &&
              _player != null &&
              _videoController != null &&
              e.videos.isNotEmpty)
            Positioned.fill(child: _fullscreenVideoLayer(context)),
        ],
      ),
      ),
    );
  }

  Widget _fullscreenVideoLayer(BuildContext context) {
    final e = widget.entry;
    final v = e.videos[_currentEp.clamp(0, e.videos.length - 1)];
    final controller = _videoController!;
    final cover =
        _videoCoverByPath[v.path] ?? TaskManager.instance.cachedVideoCover(v.path);
    return Stack(
        fit: StackFit.expand,
        children: [
          if (e.cover != null)
            NoGlass.darkBackdrop(image: e.cover, cacheWidth: 640)
          else
            const ColoredBox(color: Colors.black),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggleVideoControls,
            child: AnimatedBuilder(
              animation: Listenable.merge([controller.id, controller.rect]),
              builder: (context, _) {
                final rect = controller.rect.value;
                final ready = controller.id.value != null &&
                    rect != null &&
                    rect.width > 1 &&
                    rect.height > 1;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    mkv.Video(
                      controller: controller,
                      controls: mkv.NoVideoControls,
                      fit: BoxFit.contain,
                      fill: Colors.black,
                    ),
                    if (!ready && cover != null)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: Center(
                            child: Image.memory(
                              cover,
                              fit: BoxFit.contain,
                              gaplessPlayback: true,
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 12 + MediaQuery.paddingOf(context).bottom,
            child: IgnorePointer(
              ignoring: !_controlsVisible,
              child: AnimatedOpacity(
                opacity: _controlsVisible ? 1 : 0,
                duration: AppMotion.normal,
                child: VideoSeekControls(
                  player: _player!,
                  foreground: Colors.white,
                  darkGlass: true,
                  isFullscreen: true,
                  onFullscreen: _toggleFullscreen,
                  onInteraction: () {
                    if (!_controlsVisible) {
                      setState(() => _controlsVisible = true);
                    }
                  },
                ),
              ),
            ),
          ),
        ],
      );
  }


  Widget _authorHeader(BuildContext context, MediaEntry e) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Row(
      children: [
        ClipOval(
          child: SizedBox(
            width: 44,
            height: 44,
            child: e.authorAvatar.isNotEmpty
                ? Image.file(
                    File(e.authorAvatar),
                    fit: BoxFit.cover,
                    cacheWidth: (44 * dpr).round(),
                    filterQuality: FilterQuality.medium,
                    errorBuilder: (_, __, ___) => _avatarFallback(context),
                  )
                : _avatarFallback(context),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                e.authorName,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Builder(
                builder: (context) {
                  final dt = DateTime.fromMillisecondsSinceEpoch(
                    e.history.finishedAt,
                  );
                  var published = e.createTime;
                  final ts = int.tryParse(e.createTime);
                  if (ts != null && ts > 100000000) {
                    final pd = DateTime.fromMillisecondsSinceEpoch(ts * 1000);
                    published =
                        '${pd.year}-${pd.month.toString().padLeft(2, '0')}-${pd.day.toString().padLeft(2, '0')} '
                        '${pd.hour.toString().padLeft(2, '0')}:${pd.minute.toString().padLeft(2, '0')}';
                  }
                  return Text(
                    '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}'
                    '${published.isEmpty ? "" : "  发布于 $published"}',
                    style: Theme.of(context).textTheme.bodySmall,
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _videoArea(
    BuildContext context,
    double areaWidth,
    File v,
    bool active,
  ) {
    final aspect = _videoAspectByPath[v.path];
    final controller = _videoController;
    if (aspect == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(child: GlassLoadingBox()),
      );
    }
    final cover =
        _videoCoverByPath[v.path] ?? TaskManager.instance.cachedVideoCover(v.path);
    final started = _videoStarted.contains(v.path);
    final showCover = cover != null && !started;
    final waitingCover = _coverExtracting.contains(v.path) && !showCover;
    final cacheWidth =
        (areaWidth * MediaQuery.devicePixelRatioOf(context)).round();
    Widget coverImage() => Image.memory(
          cover!,
          fit: BoxFit.cover,
          cacheWidth: cacheWidth,
          gaplessPlayback: true,
        );
    final Widget child;
    if (active && !_videoFullscreen && controller != null) {
      child = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggleVideoControls,
        child: Stack(
          fit: StackFit.expand,
          children: [
            mkv.Video(
              controller: controller,
              controls: mkv.NoVideoControls,
              fit: BoxFit.cover,
              fill: Colors.black,
            ),
            if (showCover)
              Positioned.fill(
                child: IgnorePointer(child: coverImage()),
              ),
            if (waitingCover)
              Positioned.fill(
                child: NoGlass.surface(
                  color: Colors.black,
                  radius: 0,
                  borderWidth: 0,
                  child: const Center(child: GlassLoadingBox()),
                ),
              ),
            if (_player != null)
              Positioned(
                left: 6,
                right: 6,
                bottom: 6,
                child: IgnorePointer(
                  ignoring: !_controlsVisible,
                  child: AnimatedOpacity(
                    opacity: _controlsVisible ? 1 : 0,
                    duration: AppMotion.normal,
                    child: VideoSeekControls(
                      player: _player!,
                      foreground: Colors.white,
                      darkGlass: true,
                      onFullscreen: _toggleFullscreen,
                      onInteraction: () {
                        if (!_controlsVisible) {
                          setState(() => _controlsVisible = true);
                        }
                      },
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    } else {
      child = NoGlass.surface(
        color: Colors.black,
        radius: 0,
        borderWidth: 0,
        child: showCover
            ? Center(child: coverImage())
            : const SizedBox.expand(),
      );
    }
    return _videoBox(context, areaWidth: areaWidth, aspect: aspect, child: child);
  }

  Widget _videoBox(
    BuildContext context, {
    required double areaWidth,
    required double aspect,
    required Widget child,
  }) {
    final safeAspect = aspect;
    final maxH = MediaQuery.sizeOf(context).height * 0.72;
    var w = areaWidth;
    var h = w / safeAspect;
    if (h > maxH) {
      h = maxH;
      w = h * safeAspect;
    }
    return Center(
      child: NoGlass.surface(
        width: w,
        height: h,
        color: Colors.black,
        radius: kRadiusMedia,
        borderWidth: 0,
        child: child,
      ),
    );
  }


  Widget _episodeChips(BuildContext context, MediaEntry e) {
    if (e.videos.isEmpty) {
      return Center(
        child: Text('无视频', style: Theme.of(context).textTheme.bodySmall),
      );
    }
    if (e.videos.length <= 1) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (var i = 0; i < e.videos.length; i++)
            GlassChip(
              label: _epLabel(e.videos[i]),
              selected: i == _currentEp,
              onTap: () {
                setState(() => _currentEp = i);
                _play(e.videos[i]);
              },
            ),
        ],
      ),
    );
  }

  String _epLabel(File v) {
    final name = v.path.split('/').last;
    final dot = name.lastIndexOf('.');
    final base = dot > 0 ? name.substring(0, dot) : name;
    return base.length > 18 ? '${base.substring(0, 18)}…' : base;
  }

  Widget _commentRow(BuildContext context, Comment c) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipOval(
            child: SizedBox(
              width: 28,
              height: 28,
              child: c.avatar.isNotEmpty
                  ? Image.network(
                      c.avatar,
                      fit: BoxFit.cover,
                      cacheWidth: (28 * dpr * 2).round(),
                      errorBuilder: (_, __, ___) =>
                          _commentAvatarFallback(context),
                    )
                  : _commentAvatarFallback(context),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        c.nickname.isEmpty ? c.userId : c.nickname,
                        style: Theme.of(context).textTheme.bodySmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (c.digg > 0)
                      Text(
                        '赞 ${c.digg}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  c.text,
                  style: const TextStyle(fontSize: 13, height: 1.35),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _commentsSection(BuildContext context, MediaEntry e) {
    if (e.comments.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final c in e.comments) _commentRow(context, c),
      ],
    );
  }

  Widget _imagesArea(BuildContext context, MediaEntry e, double width) {
    final s = TaskManager.instance.settings;
    final cols = s.mediaImageColumns.clamp(2, 8);
    final fitComplete = s.mediaImageFitComplete;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final tileWidth = (width - 6 * (cols - 1)) / cols;
    final cacheWidth = (tileWidth * dpr).round().clamp(64, 1024);
    final liveVideos = [
      for (var j = 0; j < e.images.length; j++) e.liveVideoAt(j),
    ];
    return GridView.count(
      crossAxisCount: cols,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      childAspectRatio: 1,
      crossAxisSpacing: 6,
      mainAxisSpacing: 6,
      children: [
        for (var i = 0; i < e.images.length; i++)
          GestureDetector(
            onTap: () => _openImageViewer(context, e.images, i, liveVideos),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(kRadiusMedia),
              child: fitComplete
                  ? _completeImage(context, e.images[i], cacheWidth)
                  : Image.file(
                      e.images[i],
                      fit: BoxFit.cover,
                      cacheWidth: cacheWidth,
                      errorBuilder: (_, __, ___) => NoGlass.placeholder(
                        context,
                        label: '加载失败',
                        radius: kRadiusMedia,
                      ),
                    ),
            ),
          ),
      ],
    );
  }

  Widget _completeImage(BuildContext context, File img, int cacheWidth) {
    return Stack(
      fit: StackFit.expand,
      children: [
        NoGlass.darkBackdrop(image: img),
        Center(
          child: Image.file(
            img,
            fit: BoxFit.contain,
            cacheWidth: cacheWidth,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          ),
        ),
      ],
    );
  }


  Widget _visibilityButton(
      BuildContext context, MediaEntry e, String sec, String label) {
    final s = TaskManager.instance.settings;
    final hidden = s.detailHidden(e.history.platform, sec);
    return CompactIconButton(
      icon: hidden ? Icons.visibility_off : Icons.visibility,
      tooltip: hidden ? '显示$label' : '隐藏$label',
      onPressed: () {
        setState(() => s.toggleDetailHidden(e.history.platform, sec));
        unawaited(TaskManager.instance.updateSettings(s));
      },
    );
  }

  Widget _mediaContent(BuildContext context, MediaEntry e, double areaWidth) {
    final scheme = Theme.of(context).colorScheme;
    final imagePost = e.isImagePost && e.images.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!imagePost && e.videos.isNotEmpty) ...[
          _videoArea(
            context,
            areaWidth,
            e.videos[_currentEp.clamp(0, e.videos.length - 1)],
            _activeMedia?.path ==
                    e.videos[_currentEp.clamp(0, e.videos.length - 1)].path &&
                !_isAudioActive,
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: _episodeChips(context, e),
          ),
          const SizedBox(height: 6),
        ],
        for (final a in e.audios) ...[
          _audioRow(a, scheme),
          const SizedBox(height: 8),
        ],
        if (imagePost || (e.videos.isEmpty && e.images.isNotEmpty)) ...[
          const SizedBox(height: 4),
          _imagesArea(context, e, areaWidth),
        ],
      ],
    );
  }

  Widget _detailBody(BuildContext context, MediaEntry e) {
    final platform = e.history.platform;
    final s = TaskManager.instance.settings;
    final showDesc = !s.detailHidden(platform, 'desc');
    final showMedia = !s.detailHidden(platform, 'media');
    final showComments = !s.detailHidden(platform, 'comments');
    final showLinks = !s.detailHidden(platform, 'links');
    final linksEmpty = e.authorUrl.isEmpty && widget.entry.workUrl.isEmpty;
    return BackdropGroup(
      child: ListView(
      padding: EdgeInsets.fromLTRB(kPageMargin, 12, kPageMargin,
          24 + MediaQuery.paddingOf(context).bottom),
      children: [
        CardBox(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _authorHeader(context, e)),
                  if (e.desc.isNotEmpty)
                    _visibilityButton(context, e, 'desc', '动态描述'),
                  if (!linksEmpty)
                    _visibilityButton(context, e, 'links', '链接'),
                ],
              ),
              if (e.title.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  e.title,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w600, height: 1.3),
                ),
              ],
              if (e.desc.isNotEmpty && showDesc) ...[
                const SizedBox(height: 8),
                Text(
                  e.desc,
                  style: const TextStyle(fontSize: 13, height: 1.45),
                ),
              ],
              if (showLinks && !linksEmpty) ...[
                const SizedBox(height: 10),
                Divider(
                  height: 1,
                  color: Theme.of(context)
                      .colorScheme
                      .outlineVariant
                      .withValues(alpha: .5),
                ),
                const SizedBox(height: 10),
                _linkRow('作者链接', e.authorUrl),
                _linkRow('作品链接', widget.entry.workUrl),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        CardBox(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Row(
                  children: [
                    const Text('媒体',
                        style: TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    _visibilityButton(context, e, 'media', '媒体'),
                  ],
                ),
              ),
              if (showMedia)
                LayoutBuilder(
                  builder: (context, constraints) =>
                      _mediaContent(context, e, constraints.maxWidth),
                ),
            ],
          ),
        ),
        if (e.comments.isNotEmpty) ...[
          const SizedBox(height: 12),
          CardBox(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 2),
                  child: Row(
                    children: [
                      Text('评论（${e.comments.length}）',
                          style: const TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w600)),
                      const Spacer(),
                      _visibilityButton(context, e, 'comments', '评论'),
                    ],
                  ),
                ),
                if (showComments)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: _commentsSection(context, e),
                  ),
              ],
            ),
          ),
        ],
      ],
      ),
    );
  }

  Widget _linkRow(String label, String link) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 76,
            child: Text(label,
                style: TextStyle(
                    fontSize: 12, color: scheme.onSurfaceVariant)),
          ),
          Expanded(
            child: SelectableText(
              link.isEmpty ? '—' : link,
              style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _avatarFallback(BuildContext context) {
    return NoGlass.placeholder(
      context,
      icon: Icons.person,
      iconSize: 22,
      radius: 0,
    );
  }

  Widget _commentAvatarFallback(BuildContext context) {
    return NoGlass.placeholder(
      context,
      icon: Icons.person,
      iconSize: 14,
      radius: 0,
    );
  }

  Widget _audioRow(File a, ColorScheme scheme) {
    final active = _activeMedia?.path == a.path && _isAudioActive;
    return GlassSurface(
      shape: GlassShape.panel,
      tintColor: active ? scheme.primary : null,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Column(
        children: [
          Row(
            children: [
              Icon(
                active ? Icons.graphic_eq : Icons.music_note,
                size: 20,
                color: scheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  a.path.split('/').last,
                  style: const TextStyle(fontSize: 12),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (_player == null)
                CompactIconButton(
                  icon: Icons.play_circle_fill,
                  tooltip: '播放',
                  color: scheme.primary,
                  onPressed: () async {
                    if (!active) {
                      await _play(a, audio: true);
                    } else {
                      _initPlayer();
                    }
                  },
                )
              else
                StreamBuilder<bool>(
                  stream: _player!.stream.playing,
                  initialData: false,
                  builder: (context, snap) {
                    final playing = active && (snap.data ?? false);
                    return CompactIconButton(
                      icon: playing
                          ? Icons.pause_circle_filled
                          : Icons.play_circle_fill,
                      tooltip: playing ? '暂停' : '播放',
                      color: scheme.primary,
                      onPressed: () async {
                        if (!active) {
                          await _play(a, audio: true);
                        } else if (playing) {
                          await _player?.pause();
                        } else {
                          await _player?.play();
                        }
                      },
                    );
                  },
                ),
            ],
          ),
          if (active && _videoController != null)
            SizedBox(
              height: 40,
              child: mkv.Video(
                controller: _videoController!,
                controls: mkv.NoVideoControls,
              ),
            ),
        ],
      ),
    );
  }

  void _openImageViewer(
    BuildContext context,
    List<File> images,
    int initial,
    List<File?> videos,
  ) {
    if (initial >= 0 && initial < images.length) {
      // 跳转前预热当前图与相邻图的背景/前景缓存，减少进入全屏首帧卡顿
      for (final j in {initial, initial - 1, initial + 1}) {
        if (j < 0 || j >= images.length) continue;
        unawaited(NoGlass.preCacheDarkBackdrop(images[j], cacheWidth: 640)
            .then((b) {
          if (b != null && context.mounted) {
            precacheImage(MemoryImage(b), context);
          }
        }));
        precacheImage(
            ResizeImage(FileImage(images[j]), width: 1600), context);
        precacheImage(ResizeImage(FileImage(images[j]), width: 640), context);
      }
    }
    Navigator.push(
      context,
      glassPageRoute<void>(
        builder: (_) =>
            ImageViewerPage(images: images, videos: videos, initial: initial),
      ),
    );
  }
}

class ImageViewerPage extends StatefulWidget {
  const ImageViewerPage({
    required this.images,
    this.videos,
    required this.initial,
  });

  final List<File> images;
  final List<File?>? videos;
  final int initial;

  @override
  State<ImageViewerPage> createState() => _ImageViewerPageState();
}

class _ImageViewerPageState extends State<ImageViewerPage> {
  late int _index = widget.initial;
  mk.Player? _player;
  mkv.VideoController? _controller;
  File? _liveVideo;
  String? _openedVideoPath;
  int _syncToken = 0;
  late final int _count = widget.images.length;
  // 与瀑布流图片区一致的无限循环 PageView 横滑方案
  late final PageController _pageCtrl =
      PageController(initialPage: _count * 500 + widget.initial);
  bool _cleanMode = false;

  void _toggleCleanMode() {
    final next = !_cleanMode;
    setState(() => _cleanMode = next);
    globalBackVisible.value = !next;
    unawaited(setImmersiveSystemUi(next));
  }

  void _switchTo(int i) {
    if (i < 0 || i >= _count || i == _index) return;
    final file = widget.images[i];
    precacheImage(_imageProvider(file, 1600), context);
    precacheImage(_imageProvider(file, 640), context);
    final current = _pageCtrl.hasClients
        ? (_pageCtrl.page?.round() ?? _count * 500 + _index)
        : _count * 500 + _index;
    var delta = i - current % _count;
    if (delta > _count ~/ 2) delta -= _count;
    if (delta < -(_count ~/ 2)) delta += _count;
    _pageCtrl.animateToPage(
      current + delta,
      duration: AppMotion.pageIn,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncLivePlayback();
      _precacheAround(widget.initial);
    });
  }

  ImageProvider _imageProvider(File file, int width) =>
      ResizeImage(FileImage(file), width: width);

  void _precacheAround(int i) {
    if (_count == 0) return;
    final indices = _count <= 1
        ? {0}
        : {i, (i + 1) % _count, (i - 1 + _count) % _count};
    for (final j in indices) {
      final file = widget.images[j];
      unawaited(NoGlass.preCacheDarkBackdrop(file, cacheWidth: 640).then((b) {
        if (b != null && mounted) precacheImage(MemoryImage(b), context);
      }));
      if (j == i) continue;
      precacheImage(_imageProvider(file, 1600), context);
      precacheImage(_imageProvider(file, 640), context);
    }
  }

  File? _videoAt(int i) {
    final videos = widget.videos;
    if (videos == null || i < 0 || i >= videos.length) return null;
    return videos[i];
  }

  void _ensurePlayer() {
    if (_player != null) return;
    final player = mk.Player();
    _player = player;
    _controller = mkv.VideoController(
      player,
      configuration: const mkv.VideoControllerConfiguration(
        enableHardwareAcceleration: true,
      ),
    );
  }

  Future<void> _syncLivePlayback() async {
    final token = ++_syncToken;
    final video = _videoAt(_index);
    if (video == null) {
      if (_liveVideo != null && mounted) setState(() => _liveVideo = null);
      await _player?.pause();
      return;
    }
    _ensurePlayer();
    if (_openedVideoPath == video.path) {
      if (_liveVideo?.path != video.path && mounted) {
        setState(() => _liveVideo = video);
      }
      await _player?.play();
      return;
    }
    _openedVideoPath = video.path;
    if (mounted) setState(() => _liveVideo = video);
    await _player?.open(mk.Media(video.path));
    if (token != _syncToken) return;
  }

  @override
  void dispose() {
    if (_cleanMode) {
      globalBackVisible.value = true;
      unawaited(setImmersiveSystemUi(false));
    }
    _pageCtrl.dispose();
    _player?.dispose();
    super.dispose();
  }

  Widget _livePage(BuildContext context, File img, File video) {
    final controller = _controller;
    if (controller == null || _liveVideo?.path != video.path) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggleCleanMode,
        child: Center(
          child: Image.file(
            img,
            fit: BoxFit.contain,
            cacheWidth: 1600,
            gaplessPlayback: true,
          ),
        ),
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggleCleanMode,
      child: AnimatedBuilder(
        animation: Listenable.merge([controller.id, controller.rect]),
        builder: (context, _) {
          final rect = controller.rect.value;
          final ready = controller.id.value != null &&
              rect != null &&
              rect.width > 1 &&
              rect.height > 1;
          return Stack(
            fit: StackFit.expand,
            children: [
              mkv.Video(
                controller: controller,
                controls: mkv.NoVideoControls,
                fit: BoxFit.contain,
                fill: Colors.transparent,
              ),
              if (!ready)
                Positioned.fill(
                  child: Center(
                    child: Image.file(
                      img,
                      fit: BoxFit.contain,
                      cacheWidth: 1600,
                      gaplessPlayback: true,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _pageContent(BuildContext context, int i) {
    final img = widget.images[i];
    final live = _videoAt(i);
    if (live != null) return _livePage(context, img, live);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggleCleanMode,
      child: SizedBox.expand(
        child: Image.file(
          img,
          fit: BoxFit.contain,
          cacheWidth: 1600,
          gaplessPlayback: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final showPreview =
        TaskManager.instance.settings.mediaPreviewStrip && _count > 1;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    // 各平台底部安全区/导航条差异较大，预览条分别留出额外上移间距
    final previewExtra = switch (defaultTargetPlatform) {
      TargetPlatform.android => 30.0,
      TargetPlatform.iOS => 26.0,
      TargetPlatform.macOS => 24.0,
      TargetPlatform.windows => 22.0,
      TargetPlatform.linux => 22.0,
      TargetPlatform.fuchsia => 16.0,
    };
    return Scaffold(
      backgroundColor: NoGlass.mediaBackground,
      body: BackdropGroup(
        child: Stack(
        fit: StackFit.expand,
        children: [
          // 背景固定在 PageView 下层，随当前页切换，与瀑布流保持一致；
          // 纯净模式传 null 显示纯黑，保持组件类型稳定避免重建 PageView
          NoGlass.darkBackdrop(
            image: _cleanMode ? null : widget.images[_index],
            cacheWidth: 640,
          ),
          PageView.builder(
            key: const ValueKey('image_viewer_pager'),
            controller: _pageCtrl,
            itemCount: _count * 1000,
            onPageChanged: (i) {
              final idx = i % _count;
              _precacheAround(idx);
              if (idx == _index) return;
              setState(() => _index = idx);
              _syncLivePlayback();
            },
            itemBuilder: (context, i) => _pageContent(context, i % _count),
          ),
          if (!_cleanMode)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Row(
                    children: [
                      GlassBackButton(
                        onPressed: () => Navigator.pop(context),
                      ),
                      const Spacer(),
                      Material(
                        type: MaterialType.transparency,
                        child: GlassSurface(
                          shape: GlassShape.pill,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          child: Text(
                            '${_index + 1}/${widget.images.length}',
                            style: const TextStyle(
                              fontSize: 13,
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (showPreview && !_cleanMode)
            Positioned(
              left: 12,
              right: 12,
              bottom: safeBottom + previewExtra,
              child: Center(
                child: GlassPreviewStrip(
                  thumbs: List<File?>.from(widget.images),
                  current: _index,
                  onSelect: _switchTo,
                ),
              ),
            ),
        ],
      ),
      ),
    );
  }
}
