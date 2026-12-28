import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show instantiateImageCodec;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart' as mkv;

import '../../core/app_platform.dart';
import '../../core/models.dart';
import '../../core/storage.dart';
import '../../core/task_manager.dart';
import '../media_models.dart';
import '../video_controls.dart';
import 'media_feed.dart';
import '../backdrop.dart';
import '../widgets.dart';
import '../popups/toast.dart';

class PostDetailPage extends StatefulWidget {
  const PostDetailPage({super.key, required this.entry, this.allowFeed = true});

  final MediaEntry entry;

  /// 是否允许跳转瀑布流（从瀑布流进入的详情页 = false，防套娃）
  final bool allowFeed;

  @override
  State<PostDetailPage> createState() => _PostDetailPageState();
}

class _PostDetailPageState extends State<PostDetailPage> {
  late final mk.Player _player;
  late final mkv.VideoController _videoController;
  File? _activeMedia; // 当前加载到播放器的文件
  bool _isAudioActive = false;
  final Map<String, Future<double>> _posterAspectCache = {};
  final Map<String, double> _videoAspectByPath = {};
  final Set<String> _probingPaths = {};
  int _currentEp = 0; // 当前选中的集数（多集视频）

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

  @override
  void initState() {
    super.initState();
    _player = mk.Player();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pokeControls();
      _probeVideoAspect();
    });
    _player.stream.error.listen((e) {
      try {
        Storage.instance.log('PLAYER', '详情页播放错误: $e');
      } catch (_) {}
    });
    _videoController = mkv.VideoController(
      _player,
      configuration: const mkv.VideoControllerConfiguration(
        enableHardwareAcceleration: true,
      ),
    );
  }

  // 进页面时直接解析本地视频文件的真实宽高（暂停加载即可拿到参数，无需播放）
  Future<void> _probeVideoAspect() async {
    final videos = widget.entry.videos;
    if (videos.isEmpty) return;
    final path = videos[_currentEp.clamp(0, videos.length - 1)].path;
    if (_videoAspectByPath.containsKey(path) ||
        _probingPaths.contains(path)) {
      return;
    }
    _probingPaths.add(path);
    final p = mk.Player();
    try {
      final aspect = await p.stream.videoParams
          .map((v) {
            final w = v.w ?? 0;
            final h = v.h ?? 0;
            return (w > 0 && h > 0) ? w / h : 0.0;
          })
          .firstWhere((a) => a > 0, orElse: () => 0.0)
          .timeout(const Duration(seconds: 3));
      if (aspect > 0) {
        _videoAspectByPath[path] = aspect;
        if (mounted) setState(() {});
      }
    } catch (_) {
      // 探测失败：交由封面比例兜底
    } finally {
      await p.dispose();
    }
  }

  @override
  void dispose() {
    _controlsTimer?.cancel();
    _player.dispose();
    super.dispose();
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
    await Storage.instance.deleteWorkFiles(e.dir);
    TaskManager.instance.notifyChanges();
    mediaRescanRequest.value++;
    if (mounted) Navigator.pop(context);
  }

  Future<void> _play(File f, {bool audio = false}) async {
    setState(() {
      _activeMedia = f;
      _isAudioActive = audio;
    });
    await _player.open(mk.Media(f.path));
    _pokeControls();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final e = widget.entry;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: scheme.surface,
        centerTitle: false,
        leading: CompactIconButton(
          icon: Icons.arrow_back,
          tooltip: '返回',
          onPressed: () => Navigator.pop(context),
        ),
        title: Text('${e.total} 个媒体', style: const TextStyle(fontSize: 15)),
        actions: [
          if (widget.allowFeed)
            CompactIconButton(
              icon: Icons.view_stream,
              tooltip: '瀑布流显示',
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                      builder: (_) => MediaFeedPage(
                          entries: [widget.entry], allowDetail: false))),
            ),
          CompactIconButton(
            icon: Icons.delete_outline,
            tooltip: '删除该动态',
            onPressed: _deleteEntry,
          ),
          CompactIconButton(
            icon: Icons.link,
            tooltip: '复制作品链接',
            onPressed: () {
              final link = widget.entry.workUrl;
              if (link.isEmpty) {
                showToast(context, '该作品没有可用链接');
                return;
              }
              Clipboard.setData(ClipboardData(text: link));
              showToast(context, '作品链接已复制');
            },
          ),
          CompactIconButton(
            icon: Icons.folder_open,
            tooltip: '打开所在目录',
            onPressed: () async {
              final ok = await revealInFileManager(e.dir);
              if (!ok && mounted) {
                showToast(context, '未找到可用的文件管理器');
              }
            },
          ),
        ],
      ),
      body: _detailBody(context, e),
    );
  }


  Widget _authorHeader(BuildContext context, MediaEntry e) {
    final scheme = Theme.of(context).colorScheme;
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
                    errorBuilder: (_, __, ___) => _avatarFallback(scheme),
                  )
                : _avatarFallback(scheme),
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
    MediaEntry e,
    File v,
    bool active,
  ) {
    final poster = e.images.isNotEmpty ? e.images.first : null;
    if (active) {
      // 播放参数到达前按封面比例撑区域，参数到达后无缝接管，避免进入/播放时跳变
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggleVideoControls,
        child: FutureBuilder<double>(
          future: poster == null ? null : _imageAspectFuture(poster),
          builder: (context, posterSnap) {
            final posterAspect = posterSnap.data;
            return StreamBuilder<mk.VideoParams>(
              stream: _player.stream.videoParams,
              builder: (context, snap) {
                final w = snap.data?.w ?? 0;
                final h = snap.data?.h ?? 0;
                final hasParams = w > 0 && h > 0;
                final aspect = hasParams
                    ? w / h
                    : (_videoAspectByPath[v.path] ??
                        posterAspect ??
                        16 / 9);
                return _videoBox(
                  context,
                  areaWidth: areaWidth,
                  aspect: aspect,
                  child: mkv.Video(
                    controller: _videoController,
                    controls: mkv.NoVideoControls,
                    fit: BoxFit.contain,
                  ),
                );
              },
            );
          },
        ),
      );
    }
    if (poster == null) {
      return _videoBox(
        context,
        areaWidth: areaWidth,
        aspect: 16 / 9,
        child: _videoPreview(context, v, null),
      );
    }
    return FutureBuilder<double>(
      future: _imageAspectFuture(poster),
      builder: (context, snap) => _videoBox(
        context,
        areaWidth: areaWidth,
        aspect: snap.data ?? 16 / 9,
        child: _videoPreview(context, v, poster),
      ),
    );
  }

  Widget _videoPreview(BuildContext context, File v, File? poster) {
    return InkWell(
      onTap: () => _play(v),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (poster != null)
            Image.file(
              poster,
              fit: BoxFit.cover,
              cacheWidth: 1600,
              gaplessPlayback: true,
            ),
          Center(
            child: Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: .55),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.play_arrow,
                size: 40,
                color: Colors.white,
              ),
            ),
          ),
          Positioned(
            left: 10,
            bottom: 8,
            child: Text(
              v.path.split('/').last,
              style: const TextStyle(fontSize: 11, color: Colors.white),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _videoBox(
    BuildContext context, {
    required double areaWidth,
    required double aspect,
    required Widget child,
  }) {
    final maxH = MediaQuery.sizeOf(context).height * 0.75;
    final h = math.min(areaWidth / aspect, maxH);
    return SizedBox(
      height: h,
      width: double.infinity,
      child: ColoredBox(color: Colors.black, child: child),
    );
  }

  Future<double> _imageAspectFuture(File img) {
    return _posterAspectCache.putIfAbsent(img.path, () async {
      try {
        final codec = await instantiateImageCodec(
          await img.readAsBytes(),
          targetWidth: 64,
        );
        final frame = await codec.getNextFrame();
        return frame.image.width / frame.image.height;
      } catch (_) {
        return 1.0;
      }
    });
  }

  Widget _episodeChips(BuildContext context, MediaEntry e) {
    if (e.videos.isEmpty) {
      return Center(
        child: Text('无视频', style: Theme.of(context).textTheme.bodySmall),
      );
    }
    if (e.videos.length <= 1) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (var i = 0; i < e.videos.length; i++)
            ActionChip(
              label: Text(
                _epLabel(e.videos[i]),
                style: TextStyle(
                  fontSize: 12,
                  color: i == _currentEp ? scheme.onPrimary : scheme.onSurface,
                ),
              ),
              backgroundColor: i == _currentEp
                  ? scheme.primary
                  : scheme.surfaceContainerHighest,
              side: BorderSide(
                color: i == _currentEp ? scheme.primary : scheme.outlineVariant,
              ),
              onPressed: () {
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
    final scheme = Theme.of(context).colorScheme;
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
                          _commentAvatarFallback(scheme),
                    )
                  : _commentAvatarFallback(scheme),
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final c in e.comments) _commentRow(context, c),
        ],
      ),
    );
  }

  Widget _imagesArea(BuildContext context, MediaEntry e, double width) {
    final s = TaskManager.instance.settings;
    final scheme = Theme.of(context).colorScheme;
    final cols = s.mediaImageColumns.clamp(2, 8);
    final fitComplete = s.mediaImageFitComplete;
    return GridView.count(
      crossAxisCount: cols,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      childAspectRatio: 1,
      crossAxisSpacing: 6, // 行列间隙（连在一起不好看）
      mainAxisSpacing: 6,
      children: [
        for (var i = 0; i < e.images.length; i++)
          GestureDetector(
            onTap: () => _openImageViewer(context, e.images, i),
            child: fitComplete
                ? _completeImage(context, e.images[i])
                : Image.file(
                    e.images[i],
                    fit: BoxFit.cover,
                    cacheWidth: 1080,
                    errorBuilder: (_, __, ___) => Container(
                      color: scheme.surfaceContainerHighest,
                      alignment: Alignment.center,
                      child: Text(
                        '加载失败',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ),
          ),
      ],
    );
  }

  Widget _completeImage(BuildContext context, File img) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        const MediaBackdropWidget(),
        Center(
          child: Image.file(
            img,
            fit: BoxFit.contain,
            cacheWidth: (1600 * dpr).round(),
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          ),
        ),
      ],
    );
  }


  Widget _sectionHeader(
      BuildContext context, MediaEntry e, String sec, String label,
      {int? count}) {
    final s = TaskManager.instance.settings;
    final hidden = s.detailHidden(e.history.platform, sec);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 0),
      child: Row(
        children: [
          Text(
            count != null ? '$label（$count）' : label,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          const Spacer(),
          CompactIconButton(
            icon: hidden ? Icons.visibility_off : Icons.visibility,
            tooltip: hidden ? '显示$label' : '隐藏$label',
            onPressed: () {
              setState(() => s.toggleDetailHidden(e.history.platform, sec));
              Storage.instance.saveSettings(s);
            },
          ),
        ],
      ),
    );
  }

  List<Widget> _mediaSections(BuildContext context, MediaEntry e) {
    final scheme = Theme.of(context).colorScheme;
    final width = MediaQuery.sizeOf(context).width;
    final areaWidth = width;
    return [
      if (e.videos.isNotEmpty) ...[
        _videoArea(
          context,
          areaWidth,
          e,
          e.videos[_currentEp.clamp(0, e.videos.length - 1)],
          _activeMedia?.path ==
                  e.videos[_currentEp.clamp(0, e.videos.length - 1)].path &&
              !_isAudioActive,
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          alignment: Alignment.topCenter,
          child: _controlsVisible
              ? Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: VideoSeekControls(
                    player: _player,
                    foreground: scheme.primary,
                    onInteraction: _pokeControls,
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: _episodeChips(context, e),
        ),
        const SizedBox(height: 10),
      ],
      for (final a in e.audios) ...[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _audioRow(a, scheme),
        ),
        const SizedBox(height: 8),
      ],
      if (e.videos.isEmpty && e.images.isNotEmpty) ...[
        const SizedBox(height: 4),
        _imagesArea(context, e, areaWidth),
      ],
    ];
  }

  Widget _detailBody(BuildContext context, MediaEntry e) {
    final platform = e.history.platform;
    final showDesc = !TaskManager.instance.settings
        .detailHidden(platform, 'desc');
    final showMedia = !TaskManager.instance.settings
        .detailHidden(platform, 'media');
    final showComments = !TaskManager.instance.settings
        .detailHidden(platform, 'comments');
    final showLinks = !TaskManager.instance.settings
        .detailHidden(platform, 'links');
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 16),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _authorHeader(context, e),
        ),
        if (e.title.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Text(
              e.title,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ),
        if (e.desc.isNotEmpty) ...[
          _sectionHeader(context, e, 'desc', '动态描述'),
          if (showDesc)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                e.desc,
                style: const TextStyle(fontSize: 13, height: 1.4),
              ),
            ),
        ],
        _sectionHeader(context, e, 'media', '媒体'),
        if (showMedia) ..._mediaSections(context, e),
        if (e.comments.isNotEmpty) ...[
          _sectionHeader(context, e, 'comments', '评论', count: e.comments.length),
          if (showComments) _commentsSection(context, e),
        ],
        _sectionHeader(context, e, 'links', '链接'),
        if (showLinks)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _linkRow('作者链接', e.authorUrl),
                _linkRow('作品链接', widget.entry.workUrl),
              ],
            ),
          ),
        const SizedBox(height: 24),
      ],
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

  Widget _avatarFallback(ColorScheme scheme) {
    return Container(
      color: scheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(Icons.person, size: 22, color: scheme.outline),
    );
  }

  Widget _commentAvatarFallback(ColorScheme scheme) {
    return Container(
      color: scheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(Icons.person, size: 14, color: scheme.outline),
    );
  }

  Widget _audioRow(File a, ColorScheme scheme) {
    final active = _activeMedia?.path == a.path && _isAudioActive;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: active ? scheme.primary.withValues(alpha: kTapAlpha) : null,
        borderRadius: BorderRadius.circular(kRadiusCard),
        border: Border.all(color: scheme.primary, width: 2),
      ),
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
              StreamBuilder<bool>(
                stream: _player.stream.playing,
                initialData: false,
                builder: (context, snap) {
                  final playing = active && (snap.data ?? false);
                  return IconButton(
                    onPressed: () async {
                      if (!active) {
                        await _play(a, audio: true);
                      } else if (playing) {
                        await _player.pause();
                      } else {
                        await _player.play();
                      }
                    },
                    icon: Icon(
                      playing
                          ? Icons.pause_circle_filled
                          : Icons.play_circle_fill,
                    ),
                    color: scheme.primary,
                  );
                },
              ),
            ],
          ),
          if (active)
            SizedBox(
              height: 40,
              child: mkv.Video(
                controller: _videoController,
                controls: mkv.NoVideoControls,
              ),
            ),
        ],
      ),
    );
  }

  void _openImageViewer(BuildContext context, List<File> images, int initial) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ImageViewerPage(images: images, initial: initial),
      ),
    );
  }
}

class ImageViewerPage extends StatefulWidget {
  const ImageViewerPage({required this.images, required this.initial});

  final List<File> images;
  final int initial;

  @override
  State<ImageViewerPage> createState() => _ImageViewerPageState();
}

class _ImageViewerPageState extends State<ImageViewerPage> {
  late final PageController _ctrl = PageController(initialPage: widget.initial);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: PageView.builder(
        itemCount: widget.images.length,
        controller: _ctrl,
        onPageChanged: (i) {}, // 无角标显示，仅维护页序
        itemBuilder: (context, i) {
          final img = widget.images[i];
          return Stack(
            fit: StackFit.expand,
            children: [
              const MediaBackdropWidget(),
              InteractiveViewer(
                maxScale: 4,
                alignment: Alignment.center,
                child: GestureDetector(
                  onTap: () => Navigator.pop(context),
                  child: Center(
                    child: Image.file(
                      img,
                      fit: BoxFit.contain,
                      cacheWidth: 1600,
                      gaplessPlayback: true,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
