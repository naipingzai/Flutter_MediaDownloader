import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart'
    show PointerScrollEvent, PointerSignalEvent;
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart' as mkv;

import '../../core/task_manager.dart';
import '../media/media_models.dart';
import '../motion.dart';
import '../page_nav.dart';
import 'media_detail.dart' show PostDetailPage;
import '../glass/video_controls.dart';
import '../glass/glass_components.dart';
import '../no_glass/no_glass_components.dart';
import '../popups/toast.dart';
import '../ui_utils.dart';

/// 进入瀑布流前预热首批动态的前景图与模糊背景，降低首帧与切页卡顿
void prewarmMediaFeedEntries(
  List<MediaEntry> entries,
  BuildContext context, {
  int count = 2,
}) {
  for (final e in entries.take(count)) {
    final cover = e.cover;
    if (cover != null) {
      precacheImage(ResizeImage(FileImage(cover), width: 1600), context);
      unawaited(NoGlass.preCacheDarkBackdrop(cover, cacheWidth: 640)
          .then((b) {
        if (b != null && context.mounted) {
          precacheImage(MemoryImage(b), context);
        }
      }));
    }
    for (final f in e.images.take(4)) {
      precacheImage(ResizeImage(FileImage(f), width: 1600), context);
      precacheImage(ResizeImage(FileImage(f), width: 640), context);
      unawaited(NoGlass.preCacheDarkBackdrop(f, cacheWidth: 640).then((b) {
        if (b != null && context.mounted) {
          precacheImage(MemoryImage(b), context);
        }
      }));
    }
  }
}

class MediaFeedPage extends StatefulWidget {
  const MediaFeedPage(
      {super.key,
      required this.entries,
      this.initialIndex = 0,
      this.allowDetail = true});

  final List<MediaEntry> entries;

  final int initialIndex;

  /// 是否允许跳转详情页（从详情页进入的瀑布流 = false，防套娃）
  final bool allowDetail;

  @override
  State<MediaFeedPage> createState() => _MediaFeedPageState();
}

class _MediaFeedPageState extends State<MediaFeedPage>
    with WidgetsBindingObserver {
  bool _controlsVisible = true;
  bool _videoFullscreen = false;

  void _toggleVideoControls() {
    setState(() => _controlsVisible = !_controlsVisible);
  }

  void _toggleFullscreen() {
    if (_player == null ||
        _controller == null ||
        !_hasVideo(_activeEntry)) {
      return;
    }
    final next = !_videoFullscreen;
    setState(() {
      _videoFullscreen = next;
      _controlsVisible = true;
    });
    globalBackVisible.value = !next;
    // 只铺满全屏并隐藏系统栏，不修改屏幕方向
    unawaited(setImmersiveSystemUi(next));
  }

  final Map<String, double> _aspectByDir = {};

  late List<MediaEntry> _entries;
  mk.Player? _player;
  mkv.VideoController? _controller;
  bool _playerInitStarted = false;
  ModalRoute<dynamic>? _route;
  Animation<double>? _routeAnim;
  final Set<String> _favs = {};
  final Map<String, int> _imgIdx = {};
  final Map<String, PageController> _galleryCtrls = {};
  late final PageController _pageCtrl =
      PageController(initialPage: widget.initialIndex);
  DateTime _lastWheel = DateTime.now();
  int _index = 0;
  int _playToken = 0;
  String? _openedVideoPath;
  String? _videoFrameReadyPath;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _entries = List.of(widget.entries);
    _index = widget.initialIndex.clamp(0, _entries.length - 1);
    _loadFavorites();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _precacheAround(_index);
    });
  }

  Future<void> _loadFavorites() async {
    if (widget.entries.isEmpty) return;
    final platform = widget.entries.first.history.platform;
    try {
      final favs = await TaskManager.instance.favoritesFor(platform);
      if (!mounted) return;
      setState(() {
        _favs
          ..clear()
          ..addAll(favs);
      });
    } catch (_) {}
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
    if (anim == null || anim.isCompleted) _initPlayer();
  }

  void _initPlayer() {
    if (_playerInitStarted) return;
    _playerInitStarted = true;
    final player = mk.Player();
    _player = player;
    _controller = mkv.VideoController(
      player,
      configuration: const mkv.VideoControllerConfiguration(
        enableHardwareAcceleration: true,
      ),
    );
    player.stream.videoParams.listen((_) {
      _captureActiveVideoAspect();
      _markVideoFrameReady();
    });
    _controller!.rect.addListener(_onVideoRectChanged);
    _playCurrent();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    if (_videoFullscreen) {
      globalBackVisible.value = true;
      unawaited(setImmersiveSystemUi(false));
    }
    WidgetsBinding.instance.removeObserver(this);
    _routeAnim?.removeListener(_onRouteAnimation);
    _controller?.rect.removeListener(_onVideoRectChanged);
    _player?.dispose();
    _pageCtrl.dispose();
    for (final c in _galleryCtrls.values) {
      c.dispose();
    }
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

  MediaEntry get _current => _entries[_index];

  bool _hasVideo(MediaEntry e) => e.videos.isNotEmpty && !e.isImagePost;

  bool _isFav(MediaEntry e) => _favs.contains(e.dir);

  void _onVideoRectChanged() {
    _captureActiveVideoAspect();
    _markVideoFrameReady();
  }

  void _markVideoFrameReady() {
    if (!mounted) return;
    final path = _openedVideoPath;
    if (path == null || _videoFrameReadyPath == path) return;
    setState(() => _videoFrameReadyPath = path);
  }

  Future<void> _playCurrent() async {
    final player = _player;
    if (player == null) return;
    final token = ++_playToken;
    final e = _current;
    if (_hasVideo(e)) {
      _ensureAspect(e);
      final path = e.videos.first.path;
      if (_openedVideoPath != path || _videoFrameReadyPath != path) {
        // 切换视频时先隐藏旧画面（显示封面），等新视频首帧参数就绪后再显示，
        // 避免旧帧/黑屏先出现再跳成新内容
        _openedVideoPath = null;
        _videoFrameReadyPath = null;
        if (mounted) setState(() {});
        final paramsFuture = player.stream.videoParams.first.timeout(
              const Duration(milliseconds: 1800),
              onTimeout: () => player.state.videoParams,
            );
        await player.open(mk.Media(path));
        if (!mounted || token != _playToken || _current.dir != e.dir) return;
        try {
          await paramsFuture;
        } catch (_) {}
        if (!mounted || token != _playToken || _current.dir != e.dir) return;
        _openedVideoPath = path;
        _videoFrameReadyPath = path;
        _captureActiveVideoAspect();
        if (mounted) setState(() {});
      }
      await player.play();
    } else {
      _openedVideoPath = null;
      _videoFrameReadyPath = null;
      await player.pause();
    }
  }

  void _ensureAspect(MediaEntry e) {
    if (!_hasVideo(e) || _aspectByDir.containsKey(e.dir)) return;
    final video = e.videos.first;
    final cached = TaskManager.instance.cachedVideoAspect(video);
    if (cached != null) {
      _aspectByDir[e.dir] = cached;
      return;
    }
    TaskManager.instance.videoAspect(video).then((aspect) {
      if (!mounted || aspect == null || _aspectByDir.containsKey(e.dir)) return;
      setState(() => _aspectByDir[e.dir] = aspect);
    });
  }

  void _captureActiveVideoAspect() {
    if (!mounted) return;
    final e = _activeEntry;
    if (!_hasVideo(e) || _aspectByDir.containsKey(e.dir)) return;
    if (_openedVideoPath != e.videos.first.path) return;
    final player = _player;
    if (player == null) return;
    final aspect = videoDisplayAspect(player.state.videoParams);
    if (aspect == null) return;
    TaskManager.instance.rememberVideoAspect(File(e.videos.first.path), aspect);
    setState(() => _aspectByDir[e.dir] = aspect);
  }

  MediaEntry get _activeEntry =>
      _entries[_index.clamp(0, _entries.length - 1)];

  void _onPageChanged(int i) {
    setState(() {
      _index = i;
      _controlsVisible = true;
    });
    _playCurrent();
    _precacheAround(i);
  }

  int _mediaTotal(MediaEntry e) {
    if (_hasVideo(e)) return e.videos.isEmpty ? 1 : e.videos.length;
    if (e.images.isNotEmpty) return e.images.length;
    final t = e.total;
    return t <= 0 ? 1 : t;
  }

  int _mediaIndex(MediaEntry e) {
    if (_hasVideo(e)) return 1;
    if (e.images.isNotEmpty) {
      final len = e.images.length;
      return ((_imgIdx[e.dir] ?? 0) % len) + 1;
    }
    return 1;
  }

  void _precacheAround(int i) {
    for (final j in [i, i + 1, i - 1, i + 2, i - 2]) {
      if (j < 0 || j >= _entries.length) continue;
      final e = _entries[j];
      _ensureAspect(e);
      final near = (j - i).abs() <= 1;
      // 背景图（640 宽）与前景内容图（1600 宽）必须一起预缓存，
      // 否则切页时低清背景会晚于内容图解码，出现背景后显示的问题
      File? bg;
      if (e.images.isNotEmpty) {
        final idx = (_imgIdx[e.dir] ?? 0) % e.images.length;
        bg = e.images[idx];
      } else {
        bg = e.cover;
      }
      if (bg != null) {
        precacheImage(ResizeImage(FileImage(bg), width: 640), context);
        unawaited(NoGlass.preCacheDarkBackdrop(bg, cacheWidth: 640).then((b) {
          if (b != null && mounted) {
            precacheImage(MemoryImage(b), context);
          }
        }));
      }
      final cover = e.cover;
      if (cover != null) {
        precacheImage(ResizeImage(FileImage(cover), width: 640), context);
        if (near) {
          precacheImage(ResizeImage(FileImage(cover), width: 1600), context);
        }
        unawaited(NoGlass.preCacheDarkBackdrop(cover, cacheWidth: 640).then((b) {
          if (b != null && mounted) {
            precacheImage(MemoryImage(b), context);
          }
        }));
      }
      if (near) {
        for (final f in e.images.take(6)) {
          precacheImage(
              ResizeImage(FileImage(File(f.path)), width: 1600), context);
          precacheImage(
              ResizeImage(FileImage(File(f.path)), width: 640), context);
          unawaited(NoGlass.preCacheDarkBackdrop(f, cacheWidth: 640)
              .then((b) {
            if (b != null && mounted) {
              precacheImage(MemoryImage(b), context);
            }
          }));
        }
      }
    }
  }

  Future<void> _toggleFav() async {
    final dir = _current.dir;
    setState(() {
      if (!_favs.add(dir)) _favs.remove(dir);
    });
    await TaskManager.instance.toggleFavorite(_current.history.platform, dir);
  }

  Future<void> _deleteCurrent(MediaEntry e) async {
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
    if (!mounted) return;
    showToast(context, '已删除该动态');
    final idx = _entries.indexOf(e);
    if (idx < 0) return;
    setState(() => _entries.removeAt(idx));
    if (_entries.isEmpty) {
      Navigator.pop(context);
      return;
    }
    if (_index >= _entries.length) _index = _entries.length - 1;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_pageCtrl.hasClients) _pageCtrl.jumpToPage(_index);
    });
    setState(() {});
  }

  PageController _galleryCtrl(String dir, int len) =>
      _galleryCtrls.putIfAbsent(
          dir,
          () => PageController(
              initialPage: len * 500 + (_imgIdx[dir] ?? 0) % len));

  Future<void> _goRelative(int delta) async {
    final target = _index + delta;
    if (target < 0 || target >= _entries.length || target == _index) return;
    await _pageCtrl.animateToPage(
      target,
      duration: AppMotion.layerIn,
      curve: Curves.easeOutCubic,
    );
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final now = DateTime.now();
    if (now.difference(_lastWheel) < const Duration(milliseconds: 250)) {
      return;
    }
    _lastWheel = now;
    if (event.delta.dy > 0) {
      _goRelative(-1);
    } else if (event.delta.dy < 0) {
      _goRelative(1);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_videoFullscreen,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _videoFullscreen) _toggleFullscreen();
      },
      child: Scaffold(
      backgroundColor: NoGlass.mediaBackground,
      body: BackdropGroup(
        child: Stack(
        fit: StackFit.expand,
        children: [
          Listener(
            onPointerSignal: _onPointerSignal,
            child: PageView.builder(
              scrollDirection: Axis.vertical,
              physics: const PageScrollPhysics(),
              allowImplicitScrolling: true,
              controller: _pageCtrl,
              itemCount: _entries.length,
              onPageChanged: _onPageChanged,
              itemBuilder: (context, i) {
                final e = _entries[i];
                return _FeedMediaGate(
                  key: ValueKey('feed_gate_${e.dir}'),
                  backdrop: _backgroundFile(e),
                  foreground: _gateForeground(e),
                  child: _feedItem(e, active: i == _index),
                );
              },
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Row(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: GlassBackButton(
                      onPressed: () => Navigator.pop(context),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      heightFactor: 1,
                      child: _authorPill(context, _activeEntry),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Material(
                          type: MaterialType.transparency,
                          child: SizedBox(
                            height: 42,
                            child: GlassSurface(
                              shape: GlassShape.pill,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              child: Center(
                                widthFactor: 1,
                                child: Text(
                                  '${_index + 1}/${_entries.length}',
                                  style: const TextStyle(
                                      fontSize: 13,
                                      color: Colors.white,
                                      fontWeight: FontWeight.w600),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Material(
                          type: MaterialType.transparency,
                          child: SizedBox(
                            height: 42,
                            child: GlassSurface(
                              shape: GlassShape.pill,
                              tintColor: Colors.black,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              child: Center(
                                widthFactor: 1,
                                child: Text(
                                  '${_mediaIndex(_activeEntry)}/${_mediaTotal(_activeEntry)}',
                                  style: const TextStyle(
                                      fontSize: 13,
                                      color: Colors.white,
                                      fontWeight: FontWeight.w600),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_videoFullscreen &&
              _hasVideo(_activeEntry) &&
              _player != null &&
              _controller != null)
            Positioned.fill(child: _fullscreenVideoLayer(context)),
        ],
      ),
      ),
    ),
    );
  }

  Widget _fullscreenVideoLayer(BuildContext context) {
    final e = _activeEntry;
    final controller = _controller!;
    final poster = e.cover;
    return BackdropGroup(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (poster != null)
            NoGlass.darkBackdrop(image: poster, cacheWidth: 640)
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
                    if (!ready && poster != null)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: Center(
                            child: Image.file(
                              poster,
                              fit: BoxFit.contain,
                              cacheWidth: 1600,
                              gaplessPlayback: true,
                              errorBuilder: (_, __, ___) => _blackFill(),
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
      ),
    );
  }

  void _jumpToAuthor(MediaEntry e) {
    FeedReturnSnapshot.entries = _entries;
    FeedReturnSnapshot.index = _index;
    mediaAuthorJumpRequest.value =
        '${e.history.platform}/${e.authorName.isEmpty ? "未知作者" : e.authorName}';
    Navigator.pop(context);
  }

  Widget _authorPill(BuildContext context, MediaEntry e) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final name = e.authorName.isEmpty ? '未知作者' : e.authorName;
    return Material(
      type: MaterialType.transparency,
      child: SizedBox(
        height: 42,
        child: GlassSurface(
          shape: GlassShape.pill,
          tintColor: Colors.black,
          padding: const EdgeInsets.all(3),
          child: GlassTap(
            onTap: () => _jumpToAuthor(e),
            child: Padding(
              padding: const EdgeInsets.only(right: 10),
              child: SizedBox(
                height: 36,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    NoGlass.circle(
                      size: 32,
                      color: Colors.white.withValues(alpha: .12),
                      child: e.authorAvatar.isNotEmpty
                          ? ClipOval(
                              child: Image.file(
                                File(e.authorAvatar),
                                width: 32,
                                height: 32,
                                fit: BoxFit.cover,
                                cacheWidth: (96 * dpr).round(),
                                errorBuilder: (_, __, ___) => const Icon(
                                  Icons.person,
                                  size: 18,
                                  color: Colors.white,
                                ),
                              ),
                            )
                          : const Icon(
                              Icons.person,
                              size: 18,
                              color: Colors.white,
                            ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        name,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _feedItem(MediaEntry e, {required bool active}) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      fit: StackFit.expand,
      children: [
        _itemBackground(e),
        _mediaForeground(e, active: active),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: NoGlass.bottomScrim(height: 220),
        ),
        if (_hasVideo(e) && active) _videoControlsOverlay(context, e),
        Positioned(
          right: 12,
          bottom: 14 + MediaQuery.paddingOf(context).bottom,
          child: Material(
            type: MaterialType.transparency,
            child: GlassSurface(
              shape: GlassShape.pill,
              tintColor: Colors.black,
              padding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _barAction(
                    icon: _isFav(e) ? Icons.favorite : Icons.favorite_border,
                    tooltip: _isFav(e) ? '取消收藏' : '收藏',
                    color: _isFav(e) ? scheme.primary : Colors.white,
                    onTap: _toggleFav,
                  ),
                  _barAction(
                    icon: Icons.delete_outline,
                    tooltip: '删除',
                    onTap: () => _deleteCurrent(e),
                  ),
                  if (widget.allowDetail)
                    _barAction(
                      icon: Icons.view_stream,
                      tooltip: '详情',
                      onTap: () async {
                        await _player?.pause();
                        if (!context.mounted) return;
                        await Navigator.push(
                            context,
                            glassPageRoute<void>(
                                builder: (_) => PostDetailPage(entry: e)));
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _barAction({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    Color color = Colors.white,
  }) {
    return CompactIconButton(
      icon: icon,
      tooltip: tooltip,
      color: color,
      glass: false,
      onPressed: onTap,
    );
  }


  Widget _blackFill() => NoGlass.surface(
        color: Colors.black,
        radius: 0,
        borderWidth: 0,
        child: const SizedBox.expand(),
      );

  File? _backgroundFile(MediaEntry e) {
    if (e.images.isNotEmpty) {
      final idx = (_imgIdx[e.dir] ?? 0) % e.images.length;
      return e.images[idx];
    }
    return e.cover;
  }

  List<File> _gateForeground(MediaEntry e) {
    if (_hasVideo(e)) {
      final c = e.cover;
      return c == null ? const [] : [c];
    }
    if (e.images.isNotEmpty) {
      final idx = (_imgIdx[e.dir] ?? 0) % e.images.length;
      return [e.images[idx]];
    }
    final c = e.cover;
    return c == null ? const [] : [c];
  }

  Widget _itemBackground(MediaEntry e) {
    return NoGlass.darkBackdrop(image: _backgroundFile(e), cacheWidth: 640);
  }

  Widget _videoControlsOverlay(BuildContext context, MediaEntry e) {
    final aspect = _aspectByDir[e.dir];
    if (_player == null || _videoFullscreen || aspect == null || aspect <= 0) {
      return const SizedBox.shrink();
    }
    final size = MediaQuery.sizeOf(context);
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    var bottomInset = 6.0;
    final screenAspect = size.width / size.height;
    final vh = aspect >= screenAspect ? size.width / aspect : size.height;
    bottomInset += (size.height - vh) / 2;
    // 竖屏视频铺满高度时，控制条避让底部信息玻璃条
    final barReserve = 64.0 + safeBottom;
    if (bottomInset < barReserve) bottomInset = barReserve;
    return Positioned(
      left: 12,
      right: 12,
      bottom: bottomInset,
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
    );
  }

  Widget _mediaForeground(MediaEntry e, {required bool active}) {
    if (_hasVideo(e)) {
      final poster = e.cover;
      final aspect = _aspectByDir[e.dir];
      if (aspect == null) {
        return const Positioned.fill(
          child: Center(child: GlassLoadingBox()),
        );
      }
      final lockedAspect = aspect;
      final showingVideo =
          _videoFrameReadyPath == e.videos.first.path && !_videoFullscreen;
      Widget media;
      if (!active ||
          _videoFullscreen ||
          _player == null ||
          _controller == null) {
        media = Stack(
          fit: StackFit.expand,
          children: [
            if (poster != null)
              Image.file(
                File(poster.path),
                fit: BoxFit.cover,
                cacheWidth: 1600,
                gaplessPlayback: true,
                errorBuilder: (_, __, ___) => _blackFill(),
              )
            else
              _blackFill(),
          ],
        );
      } else {
        media = GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggleVideoControls,
          child: StreamBuilder<bool>(
            stream: _player!.stream.playing,
            initialData: _player!.state.playing,
            builder: (context, snap) {
              return AnimatedBuilder(
                animation:
                    Listenable.merge([_controller!.id, _controller!.rect]),
                builder: (context, _) {
                  final id = _controller!.id.value;
                  final rect = _controller!.rect.value;
                  final ready = id != null &&
                      rect != null &&
                      rect.width > 1 &&
                      rect.height > 1;
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      if (showingVideo && ready)
                        mkv.Video(
                          controller: _controller!,
                          controls: mkv.NoVideoControls,
                          fit: BoxFit.cover,
                          fill: Colors.transparent,
                        ),
                      if (!showingVideo || !ready)
                        Positioned.fill(
                          child: poster != null
                              ? Image.file(
                                  File(poster.path),
                                  fit: BoxFit.cover,
                                  cacheWidth: 1600,
                                  gaplessPlayback: true,
                                  errorBuilder: (_, __, ___) => _blackFill(),
                                )
                              : _blackFill(),
                        ),
                    ],
                  );
                },
              );
            },
          ),
        );
      }
      // 瀑布流媒体区域铺满屏幕、不做边框和额外留白；按比例最大化显示
      return Positioned.fill(
        child: Center(
          child: AspectRatio(
            aspectRatio: lockedAspect,
            child: media,
          ),
        ),
      );
    }
    if (e.images.isEmpty) {
      return const Positioned.fill(
        child: Center(
          child: Icon(Icons.music_note, size: 48, color: Colors.white24),
        ),
      );
    }
    return Positioned.fill(child: _imageBody(e));
  }

  Widget _imageBody(MediaEntry e) {
    final len = e.images.length;
    final ctrl = _galleryCtrl(e.dir, len);
    return PageView.builder(
      controller: ctrl,
      itemCount: len * 1000,
      onPageChanged: (i) {
        final idx = i % len;
        setState(() => _imgIdx[e.dir] = idx);
        precacheImage(
            ResizeImage(FileImage(e.images[idx]), width: 640), context);
        unawaited(NoGlass.preCacheDarkBackdrop(e.images[idx], cacheWidth: 640)
            .then((b) {
          if (b != null && mounted) {
            precacheImage(MemoryImage(b), context);
          }
        }));
      },
      itemBuilder: (context, i) => SizedBox.expand(
        child: Image.file(
          File(e.images[i % len].path),
          fit: BoxFit.contain,
          cacheWidth: 1600,
          gaplessPlayback: true,
        ),
      ),
    );
  }


}

/// 媒体就绪门：等背景模糊图与前景媒体都完成解码后再一起显示，避免出现先后顺序
class _FeedMediaGate extends StatefulWidget {
  const _FeedMediaGate({
    super.key,
    required this.backdrop,
    required this.foreground,
    required this.child,
  });

  final File? backdrop;
  final List<File> foreground;
  final Widget child;

  @override
  State<_FeedMediaGate> createState() => _FeedMediaGateState();
}

class _FeedMediaGateState extends State<_FeedMediaGate> {
  bool _ready = false;
  int _token = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _prepare());
  }

  Future<void> _prepare() async {
    final token = ++_token;
    try {
      final bytes =
          await NoGlass.preCacheDarkBackdrop(widget.backdrop, cacheWidth: 640);
      if (!mounted || token != _token) return;
      if (bytes != null) {
        try {
          await precacheImage(MemoryImage(bytes), context);
        } catch (_) {}
      }
      final futs = <Future<void>>[];
      for (final f in widget.foreground) {
        futs.add(precacheImage(
            ResizeImage(FileImage(f), width: 1600), context));
      }
      if (futs.isNotEmpty) {
        try {
          await Future.wait(futs).timeout(const Duration(seconds: 4));
        } catch (_) {}
      }
    } catch (_) {}
    if (!mounted || token != _token) return;
    setState(() => _ready = true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return const ColoredBox(color: Colors.black, child: SizedBox.expand());
    }
    return widget.child;
  }
}
