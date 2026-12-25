import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart'
    show PointerScrollEvent, PointerSignalEvent;
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart' as mkv;

import '../../core/storage.dart';
import '../../core/task_manager.dart';
import '../media_models.dart';
import 'media_detail.dart' show PostDetailPage;
import '../video_controls.dart';
import '../widgets.dart';
import '../popups/anchored_popup.dart';
import '../popups/toast.dart';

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

class _MediaFeedPageState extends State<MediaFeedPage> {
  static const _mediaBottomReserve = 60.0;

  final Set<String> _descExpanded = {};

  bool _controlsVisible = true;
  Timer? _controlsTimer;

  void _pokeControls() {
    _controlsTimer?.cancel();
    if (mounted && !_controlsVisible) {
      setState(() => _controlsVisible = true);
    }
    _controlsTimer = Timer(const Duration(seconds: 2), () {
      if (mounted && _controlsVisible) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _toggleVideoControls() {
    if (_controlsVisible) {
      _controlsTimer?.cancel();
      setState(() => _controlsVisible = false);
    } else {
      _pokeControls();
    }
  }

  final Map<String, double> _aspectByDir = {};

  late List<MediaEntry> _entries;
  late final mk.Player _player;
  late final mkv.VideoController _controller;
  final Set<String> _favs = {};
  final Map<String, int> _imgIdx = {}; // 图集横向滑动页码
  final Map<String, PageController> _galleryCtrls = {};
  late final PageController _pageCtrl =
      PageController(initialPage: widget.initialIndex);
  DateTime _lastWheel = DateTime.now();
  int _index = 0;
  final _commentsPopup = AnchoredPopup();

  @override
  void initState() {
    super.initState();
    _entries = List.of(widget.entries);
    _index = widget.initialIndex.clamp(0, _entries.length - 1);
    _player = mk.Player();
    _controller = mkv.VideoController(
      _player,
      configuration: const mkv.VideoControllerConfiguration(
        enableHardwareAcceleration: true,
      ),
    );
    _favs.addAll(Storage.instance.loadFavorites());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _playCurrent();
      _pokeControls(); // 首帧显示控制条并启动自动隐藏计时
    });
  }

  @override
  void dispose() {
    _controlsTimer?.cancel();
    _commentsPopup.dispose();
    _player.dispose();
    _pageCtrl.dispose();
    for (final c in _galleryCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  MediaEntry get _current => _entries[_index];

  bool _hasVideo(MediaEntry e) => e.videos.isNotEmpty;
  bool _isFav(MediaEntry e) => _favs.contains(e.dir);

  Future<void> _playCurrent() async {
    final e = _current;
    if (_hasVideo(e)) {
      await _player.open(mk.Media(e.videos.first.path));
    } else {
      await _player.pause();
    }
  }

  void _onPageChanged(int i) {
    setState(() => _index = i);
    _playCurrent();
    _pokeControls(); // 换到新视频：重新显示控制条并计时
    _precacheAround(i);
  }

  void _precacheAround(int i) {
    for (final j in [i + 1, i - 1]) {
      if (j < 0 || j >= _entries.length) continue;
      for (final f in _entries[j].images.take(6)) {
        precacheImage(
            ResizeImage(FileImage(File(f.path)), width: 1600), context);
      }
    }
  }

  Future<void> _toggleFav() async {
    final dir = _current.dir;
    setState(() {
      if (!_favs.add(dir)) _favs.remove(dir);
    });
    await Storage.instance.toggleFavorite(dir);
    TaskManager.instance.notifyChanges();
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
    await Storage.instance.deleteWorkFiles(e.dir);
    TaskManager.instance.notifyChanges();
    mediaRescanRequest.value++; // 媒体库重新扫描
    if (!mounted) return;
    showToast(context, '已删除该动态');
    final idx = _entries.indexOf(e);
    if (idx < 0) return;
    setState(() => _entries.removeAt(idx));
    if (_entries.isEmpty) {
      Navigator.pop(context); // 全部删完：退出动态模式
      return;
    }
    if (_index >= _entries.length) _index = _entries.length - 1;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_pageCtrl.hasClients) _pageCtrl.jumpToPage(_index);
    });
    setState(() {});
  }

  void _toggleOrder() {
    final s = TaskManager.instance.settings;
    final toRandom = s.mediaFeedOrder != 'random';
    s.mediaFeedOrder = toRandom ? 'random' : 'default';
    TaskManager.instance.updateSettings(s);
    setState(() {
      if (toRandom) {
        _entries.shuffle();
      } else {
        _entries.sort(
          (a, b) => b.history.finishedAt.compareTo(a.history.finishedAt),
        );
      }
      _index = 0;
    });
    _playCurrent();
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
      duration: const Duration(milliseconds: 260),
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

  void _goImg(MediaEntry e, int delta) {
    final ctrl = _galleryCtrl(e.dir, e.images.length);
    final cur = ctrl.hasClients ? (ctrl.page ?? 0).round() : 0;
    ctrl.animateToPage(
      cur + delta,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  void _toggleCommentsPopup(MediaEntry e) {
    _commentsPopup.toggle(
      context,
      linkOverride: _commentLink(e.dir),
      centered: true,
      estimatedSize: const Size(360, 420),
      panelBuilder: (context) => _commentsPanel(context, e),
    );
  }

  final Map<String, LayerLink> _commentLinks = {};

  LayerLink _commentLink(String dir) =>
      _commentLinks.putIfAbsent(dir, LayerLink.new);

  @override
  Widget build(BuildContext context) {
    final s = TaskManager.instance.settings;
    final random = s.mediaFeedOrder == 'random';
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Listener(
            onPointerSignal: _onPointerSignal,
            child: PageView.builder(
              scrollDirection: Axis.vertical,
              physics: const NeverScrollableScrollPhysics(),
              controller: _pageCtrl,
              itemCount: _entries.length,
              onPageChanged: _onPageChanged,
              itemBuilder: (context, i) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragEnd: (d) {
                  final v = d.primaryVelocity ?? 0;
                  if (v > 200) {
                    _goRelative(-1);
                  } else if (v < -200) {
                    _goRelative(1);
                  }
                },
                child: _feedItem(_entries[i], active: i == _index),
              ),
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
                  IconButton(
                    icon: const Icon(Icons.arrow_back, color: Colors.white),
                    tooltip: '返回',
                    onPressed: () => Navigator.pop(context),
                  ),
                  const Spacer(),
                  Text(
                    '${_index + 1}/${_entries.length}',
                    style: const TextStyle(fontSize: 13, color: Colors.white),
                  ),
                  const Spacer(),
                  // 顺序模式单字圆框：随 = 随机 / 顺 = 默认（最新优先）
                  CharBadgeButton(
                    label: random ? '随' : '顺',
                    tooltip: random ? '当前随机（点击切换默认顺序）' : '当前默认（点击切换随机）',
                    onPressed: _toggleOrder,
                  ),
                  const SizedBox(width: 8),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }


  Widget _feedItem(MediaEntry e, {required bool active}) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      fit: StackFit.expand,
      children: [
        _itemBackground(e, active: active),
        _mediaForeground(e, active: active),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 220,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  Colors.black.withValues(alpha: .55),
                ],
              ),
            ),
          ),
        ),
        if (_hasVideo(e) && active)
          Positioned(
            left: 24,
            right: 24,
            bottom: 92 + MediaQuery.paddingOf(context).bottom,
            child: IgnorePointer(
              ignoring: !_controlsVisible,
              child: AnimatedOpacity(
                opacity: _controlsVisible ? 1 : 0,
                duration: const Duration(milliseconds: 200),
                child: VideoSeekControls(
                  player: _player,
                  foreground: Colors.white,
                  onInteraction: _pokeControls,
                ),
              ),
            ),
          ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 14 + MediaQuery.paddingOf(context).bottom,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              GestureDetector(
                onTap: () {
                  FeedReturnSnapshot.entries = _entries;
                  FeedReturnSnapshot.index = _index;
                  mediaAuthorJumpRequest.value =
                      '${e.history.platform}/${e.authorName.isEmpty ? "未知作者" : e.authorName}';
                  Navigator.pop(context);
                },
                child: CircleAvatar(
                  radius: 18,
                  backgroundColor: Colors.black.withValues(alpha: 0.4),
                  backgroundImage: e.authorAvatar.isNotEmpty
                      ? FileImage(File(e.authorAvatar))
                      : null,
                  child: e.authorAvatar.isEmpty
                      ? const Icon(
                          Icons.person,
                          size: 20,
                          color: Colors.white,
                        )
                      : null,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      e.authorName.isEmpty ? '未知作者' : e.authorName,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (e.desc.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: GestureDetector(
                          onTap: () => setState(() {
                            if (!_descExpanded.add(e.dir)) {
                              _descExpanded.remove(e.dir);
                            }
                          }),
                          child: Text(
                            e.desc,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.35,
                              color: Colors.white.withValues(alpha: .9),
                            ),
                            maxLines: _descExpanded.contains(e.dir) ? 20 : 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _roundAction(
                icon: CompositedTransformTarget(
                  link: _commentLink(e.dir),
                  child: const Icon(
                    Icons.comment_outlined,
                    size: 22,
                    color: Colors.white,
                  ),
                ),
                onTap: () => _toggleCommentsPopup(e),
              ),
              const SizedBox(width: 10),
              _roundAction(
                icon: Icon(
                  _isFav(e) ? Icons.favorite : Icons.favorite_border,
                  size: 20,
                  color: _isFav(e) ? scheme.primary : Colors.white,
                ),
                onTap: _toggleFav,
              ),
              const SizedBox(width: 10),
              _roundAction(
                icon: const Icon(Icons.delete_outline,
                    size: 20, color: Colors.white),
                onTap: () => _deleteCurrent(e),
              ),
              const SizedBox(width: 8),
              if (widget.allowDetail)
                _roundAction(
                  icon: const Text('详',
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: Colors.white)),
                  onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                          builder: (_) => PostDetailPage(entry: e))),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _roundAction({required Widget icon, required VoidCallback onTap}) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.35),
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: icon,
      ),
    );
  }


  Widget _itemBackground(MediaEntry e, {required bool active}) {
    if (_hasVideo(e) || e.images.isEmpty) {
      return const ColoredBox(color: Colors.black);
    }
    final idx = (_imgIdx[e.dir] ?? 0).clamp(0, e.images.length - 1);
    return ImageFiltered(
      imageFilter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
      child: Image.file(
        File(e.images[idx].path),
        fit: BoxFit.cover,
        cacheWidth: 1600, // 与前景同 key：共用解码缓存，前景背景一起出现
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => const ColoredBox(color: Colors.black),
      ),
    );
  }

  Widget _mediaForeground(MediaEntry e, {required bool active}) {
    if (_hasVideo(e)) {
      if (!active) {
        final poster = e.images.isNotEmpty ? e.images.first : null;
        final aspect = _aspectByDir[e.dir];
        final screenAspect =
            MediaQuery.sizeOf(context).width /
            MediaQuery.sizeOf(context).height;
        final fillCover = aspect == null || aspect <= screenAspect;
        return Positioned.fill(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (poster != null)
                Image.file(
                  File(poster.path),
                  fit: fillCover ? BoxFit.cover : BoxFit.contain,
                  cacheWidth: 1600,
                  gaplessPlayback: true,
                )
              else
                const ColoredBox(color: Colors.black),
              const Center(
                child: Icon(Icons.play_arrow, size: 56, color: Colors.white70),
              ),
            ],
          ),
        );
      }
      return Positioned.fill(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggleVideoControls,
          child: StreamBuilder<mk.VideoParams>(
            stream: _player.stream.videoParams,
            builder: (context, snap) {
              final w = snap.data?.w ?? 0;
              final h = snap.data?.h ?? 0;
              final videoAspect = (w > 0 && h > 0) ? w / h : null;
              if (videoAspect != null) _aspectByDir[e.dir] = videoAspect;
              final screenAspect =
                  MediaQuery.sizeOf(context).width /
                  MediaQuery.sizeOf(context).height;
              final fillCover =
                  videoAspect == null || videoAspect <= screenAspect;
              return StreamBuilder<bool>(
                stream: _player.stream.playing,
                initialData: true,
                builder: (context, snap) {
                  final playing = snap.data ?? true;
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(
                        color: Colors.black,
                        child: mkv.Video(
                          controller: _controller,
                          controls: mkv.NoVideoControls,
                          fit: fillCover ? BoxFit.cover : BoxFit.contain,
                        ),
                      ),
                      if (!playing)
                        const Center(
                          child: Icon(
                            Icons.play_arrow,
                            size: 72,
                            color: Colors.white70,
                          ),
                        ),
                    ],
                  );
                },
              );
            },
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
    return Positioned.fill(
      child: Padding(
        padding: EdgeInsets.only(
          top: 48,
          bottom: _mediaBottomReserve + MediaQuery.paddingOf(context).bottom,
        ),
        child: Center(child: _imageBody(e)),
      ),
    );
  }

  Widget _imageBody(MediaEntry e) {
    final len = e.images.length;
    final ctrl = _galleryCtrl(e.dir, len);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v > 200) {
          _goImg(e, -1);
        } else if (v < -200) {
          _goImg(e, 1);
        }
      },
      child: PageView.builder(
        physics: const NeverScrollableScrollPhysics(),
        controller: ctrl,
        itemCount: len * 1000,
        onPageChanged: (i) => setState(() => _imgIdx[e.dir] = i % len),
        itemBuilder: (context, i) => Center(
          child: Image.file(
            File(e.images[i % len].path),
            fit: BoxFit.contain,
            cacheWidth: 1600,
            gaplessPlayback: true,
          ),
        ),
      ),
    );
  }


  Widget _commentsPanel(BuildContext context, MediaEntry e) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: popupSurface(context),
      borderRadius: BorderRadius.circular(kRadiusCard),
      elevation: 8,
      child: Container(
        width: 360,
        height: 420,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(kRadiusCard),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: e.comments.isEmpty
            ? const Center(child: Text('无评论数据'))
            : ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: e.comments.length,
                itemBuilder: (context, i) {
                  final c = e.comments[i];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CircleAvatar(
                          radius: 14,
                          backgroundImage: c.avatar.isNotEmpty
                              ? NetworkImage(c.avatar)
                              : null,
                          child: c.avatar.isEmpty
                              ? const Icon(Icons.person, size: 14)
                              : null,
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
                                      c.nickname.isEmpty
                                          ? c.userId
                                          : c.nickname,
                                      style: const TextStyle(fontSize: 12),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (c.digg > 0)
                                    Text(
                                      '赞 ${c.digg}',
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: scheme.outline,
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                c.text,
                                style: const TextStyle(fontSize: 13),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
      ),
    );
  }


}
