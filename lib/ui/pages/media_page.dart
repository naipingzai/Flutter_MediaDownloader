import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models.dart';
import '../../core/storage.dart';
import '../../core/task_manager.dart';
import 'media_detail.dart' show PostDetailPage;
import 'media_feed.dart';
import '../media_models.dart';
import '../widgets.dart';
import '../popups/toast.dart';

final ValueNotifier<HistoryItem?> mediaJumpRequest =
    ValueNotifier(null);

final ValueNotifier<bool> mediaInAuthorView = ValueNotifier(false);

final ValueNotifier<bool> mediaExitAuthorRequest = ValueNotifier(false);

class MediaLibraryView extends StatefulWidget {
  const MediaLibraryView(
      {super.key, required this.platform, required this.active});

  final String platform; // 当前选中平台（只显示该平台的媒体）
  final bool active; // 是否为当前显示页面（决定是否响应系统返回分级）

  @override
  State<MediaLibraryView> createState() => _MediaLibraryViewState();
}

class _MediaAuthorGroup {
  final String platform; // 平台 id（隔离维度之一）
  final String name; // 作者名
  final String avatar; // 作者头像文件路径（任一动态的，可空）
  final List<MediaEntry> entries; // 按时间倒序

  _MediaAuthorGroup({
    required this.platform,
    required this.name,
    required this.avatar,
    required this.entries,
  });

  String get key => '$platform/$name';
}

class _MediaLibraryViewState extends State<MediaLibraryView>
    with WidgetsBindingObserver {
  List<_MediaAuthorGroup> _groups = [];
  bool _loading = true;
  String? _selectedAuthor; // null = 作者列表页；非空 = 该作者的作品页
  Set<String> _favorites = {}; // 收藏的作品目录（favorites.json）
  bool _favOnly = false; // 只看收藏
  final ScrollController _worksCtrl = ScrollController();
  final ScrollController _authorsCtrl = ScrollController();

  HistoryItem? _pendingJump; // 扫描未完成时暂存的跳转请求

  final GlobalKey _jumpTargetKey = GlobalKey();
  String? _jumpDir; // 待定位/高亮的作品目录
  Timer? _jumpHighlightTimer;


  @override
  void initState() {
    super.initState();
    _favorites = Storage.instance.loadFavorites();
    _scan();
    mediaJumpRequest.addListener(_handleJumpRequest);
    mediaExitAuthorRequest.addListener(_onExitAuthorRequest);
    mediaRescanRequest.addListener(_onRescanRequest);
    mediaAuthorJumpRequest.addListener(_onAuthorJumpRequest);
    _lastCompletedStamp = TaskManager.instance.completedStamp;
    // 只有条目完成戳变化（有下载完成）才自动重扫；进度广播不触发扫描
    _changesSub = TaskManager.instance.changes.listen((_) {
      if (TaskManager.instance.completedStamp == _lastCompletedStamp) return;
      _lastCompletedStamp = TaskManager.instance.completedStamp;
      _refreshDebounce?.cancel();
      _refreshDebounce = Timer(const Duration(milliseconds: 1500), _scan);
    });
  }

  void _onRescanRequest() => _scan();

  void _onAuthorJumpRequest() {
    final key = mediaAuthorJumpRequest.value;
    if (key == null || key.isEmpty) return;
    mediaAuthorJumpRequest.value = null;
    if (_groups.any((g) => g.key == key)) {
      setState(() => _selectedAuthor = key);
    }
  }

  void _onExitAuthorRequest() {
    if (widget.active && _selectedAuthor != null) {
      setState(() => _selectedAuthor = null); // 回到作者列表
    }
    mediaExitAuthorRequest.value = false;
  }

  @override
  void didUpdateWidget(covariant MediaLibraryView old) {
    super.didUpdateWidget(old);
    if (old.platform != widget.platform) {
      _selectedAuthor = null;
      _scan();
    }
  }

  @override
  void dispose() {
    _jumpHighlightTimer?.cancel();
    _worksCtrl.dispose();
    _authorsCtrl.dispose();
    mediaJumpRequest.removeListener(_handleJumpRequest);
    mediaExitAuthorRequest.removeListener(_onExitAuthorRequest);
    mediaRescanRequest.removeListener(_onRescanRequest);
    mediaAuthorJumpRequest.removeListener(_onAuthorJumpRequest);
    _refreshDebounce?.cancel();
    _changesSub?.cancel();
    super.dispose();
  }

  void _handleJumpRequest() {
    final req = mediaJumpRequest.value;
    if (req == null) return;
    mediaJumpRequest.value = null;
    if (_loading) {
      _pendingJump = req;
      return;
    }
    _jumpToEntry(req);
  }

  void _jumpToEntry(HistoryItem req) {
    final g = _visibleGroups
        .where((g) =>
            g.platform == req.platform &&
            g.entries.any((e) => e.dir == req.outputDir))
        .firstOrNull;
    if (g == null) {
      showToast(context, '该记录没有本地媒体文件');
      return;
    }
    setState(() {
      _selectedAuthor = g.key;
      _jumpDir = req.outputDir;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _jumpTargetKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx,
            duration: const Duration(milliseconds: 300), alignment: 0.2);
      }
    });
    _jumpHighlightTimer?.cancel();
    _jumpHighlightTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _jumpDir = null);
    });
  }

  bool _scanning = false;
  bool _rescanPending = false;
  Timer? _refreshDebounce;
  StreamSubscription<dynamic>? _changesSub;
  int _lastCompletedStamp = -1;

  Future<void> _scan() async {
    if (_scanning) {
      _rescanPending = true; // 扫描期间的请求：本轮结束后再扫一次
      return;
    }
    _scanning = true;
    try {
      do {
        _rescanPending = false;
        List<_MediaAuthorGroup> groups;
        try {
          groups = await _doScan();
        } catch (e) {
          // 扫描出错（坏数据/IO 异常）：保留已有分组，不卡在加载中
          Storage.instance.log('SCAN', '媒体库扫描失败: $e');
          groups = _groups;
        }
        if (!mounted) return;
        setState(() {
          _groups = groups;
          _loading = false; // 仅首次加载显示加载提示，之后静默刷新
          if (_selectedAuthor != null &&
              !groups.any((g) => g.key == _selectedAuthor)) {
            _selectedAuthor = null;
          }
        });
        final pending = _pendingJump;
        if (mounted && pending != null) {
          _pendingJump = null;
          _jumpToEntry(pending);
        }
        if (mounted) {
          try {
            _favorites = Storage.instance.loadFavorites();
          } catch (_) {}
          setState(() {});
        }
      } while (_rescanPending);
    } finally {
      _scanning = false;
    }
  }

  Future<List<_MediaAuthorGroup>> _doScan() async {
    final hist = Storage.instance.loadHistory();
    final histMaps = <String, Map<String, dynamic>>{
      for (final h in hist) h.outputDir: h.toJson(),
    };
    final root = _outputRoot();
    final roots = <String>[
      root,
      for (final h in hist)
        if (!_normSep(h.outputDir).startsWith(_normSep(root))) h.outputDir,
    ];
    final List<Map<String, dynamic>> raws;
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      raws = _scanIsolate(roots, histMaps);
    } else {
      raws = await Isolate.run(() => _scanIsolate(roots, histMaps));
    }

    final entries = <MediaEntry>[];
    for (final raw in raws) {
      try {
        final h = HistoryItem.fromJson(
            (raw['history'] as Map).cast<String, dynamic>());
        final e = MediaEntry(
            h,
            [for (final p in (raw['images'] as List)) File(p as String)],
            [for (final p in (raw['videos'] as List)) File(p as String)],
            [for (final p in (raw['audios'] as List)) File(p as String)]);
        e.authorAvatar = raw['avatar'] as String? ?? '';
        final info = raw['info'] as Map?;
        if (info != null) {
          e.desc = info['desc'] as String? ?? '';
          e.createTime = info['create_time'] as String? ?? '';
          e.shareUrl = info['share_url'] as String? ?? '';
          final author = (info['author'] as Map?)?.cast<String, dynamic>();
          if (author != null) {
            final name = author['name'] as String? ?? '';
            if (name.isNotEmpty) e.authorName = name;
            e.authorId = (author['id'] ?? '').toString();
            e.authorSecUid = author['sec_uid'] as String? ?? '';
          }
        }
        // 无 info.json（如“本地已存在”直接补记的作品）：用下载记录里的描述兜底
        if (e.desc.isEmpty) e.desc = h.desc;
        e.comments = [
          for (final c in ((raw['comments'] as List?) ?? []))
            Comment.fromJson((c as Map).cast<String, dynamic>()),
        ];
        entries.add(e);
      } catch (err) {
        Storage.instance.log('SCAN', '条目数据异常，跳过: $err');
      }
    }

    final byDir = <String, MediaEntry>{};
    final mergedEntries = <MediaEntry>[];
    for (final e in entries) {
      final ex = byDir[e.dir];
      if (ex == null) {
        byDir[e.dir] = e;
        mergedEntries.add(e);
      } else {
        ex.videos.addAll(e.videos);
        ex.images.addAll(e.images);
        ex.audios.addAll(e.audios);
        ex.videos.sort((a, b) => a.path.compareTo(b.path));
        ex.images.sort((a, b) => a.path.compareTo(b.path));
        if (e.comments.length > ex.comments.length) ex.comments = e.comments;
      }
    }

    final byAuthor = <String, List<MediaEntry>>{};
    for (final e in mergedEntries) {
      final key =
          '${e.history.platform}/${e.authorName.isEmpty ? "未知作者" : e.authorName}';
      byAuthor.putIfAbsent(key, () => []).add(e);
    }
    final groups = <_MediaAuthorGroup>[];
    for (final e in byAuthor.entries) {
      final list = e.value
        ..sort((a, b) => b.history.finishedAt.compareTo(a.history.finishedAt));
      final platform = list.first.history.platform;
      final slash = e.key.indexOf('/');
      final authorName = slash >= 0 ? e.key.substring(slash + 1) : e.key;
      groups.add(_MediaAuthorGroup(
        platform: platform,
        name: authorName,
        avatar: list.firstWhere((x) => x.authorAvatar.isNotEmpty,
                orElse: () => list.first)
            .authorAvatar,
        entries: list,
      ));
    }
    groups.sort((a, b) => b.entries.first.history.finishedAt
        .compareTo(a.entries.first.history.finishedAt));
    return groups;
  }

  String _normSep(String p) => p.replaceAll('\\', '/');

  String _outputRoot() {
    final out = TaskManager.instance.settings.outputDir;
    return out.isEmpty ? '${Storage.instance.rootDir}/output' : out;
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        mediaInAuthorView.value = widget.active && _selectedAuthor != null;
      }
    });
    final scheme = Theme.of(context).colorScheme;
    final g = _selectedAuthor == null
        ? null
        : _groups.where((g) => g.key == _selectedAuthor).firstOrNull;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        automaticallyImplyLeading: false,
        centerTitle: false,
        leading: g == null
            ? null
            : IconButton(
                icon: const Icon(Icons.arrow_back),
                tooltip: '返回作者列表',
                onPressed: () => setState(() => _selectedAuthor = null),
              ),
        title: g == null
            ? const Text('媒体库',
                style:
                    TextStyle(fontSize: 18, fontWeight: FontWeight.w600))
            : Text(g.name,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: scheme.primary)),
        actions: [
          IconButton(
            icon: const Icon(Icons.view_stream),
            tooltip: '动态模式（上下滑动浏览）',
            onPressed: _openFeed,
          ),
          IconButton(
            icon: Icon(_favOnly ? Icons.favorite : Icons.favorite_border),
            color: _favOnly ? scheme.primary : null,
            tooltip: _favOnly ? '显示全部' : '只看收藏',
            onPressed: () => setState(() => _favOnly = !_favOnly),
          ),
          if (g != null) ...[
            IconButton(
              icon: const Icon(Icons.link),
              tooltip: '复制该作者全部作品链接',
              onPressed: () => _copyLinks(g.entries),
            ),
            IconButton(
              icon: const Icon(Icons.delete_sweep_outlined),
              tooltip: '删除该作者全部文件',
              onPressed: () => _deleteAuthor(context, g),
            ),
          ] else if (_groups.isNotEmpty) ...[
            IconButton(
              icon: const Icon(Icons.link),
              tooltip: '复制全部作品链接',
              onPressed: _copyAllLinks,
            ),
            IconButton(
              icon: const Icon(Icons.delete_sweep_outlined),
              tooltip: '删除全部文件',
              onPressed: () => _deleteAll(context),
            ),
          ],
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: AppBarAction(
              icon: Icons.refresh,
              onTap: _scanning ? null : _scan,
            ),
          ),
        ],
      ),
      body: _loading
          ? const Center(
              child: Text('正在扫描媒体库…', style: TextStyle(fontSize: 13)))
          : _buildBody(context),
    );
  }

  // 点击底部作者信息框：直接复制作者主页链接
  void _copyAuthorLink(_MediaAuthorGroup g) {
    var link = '';
    for (final e in g.entries) {
      if (e.authorUrl.isNotEmpty) {
        link = e.authorUrl;
        break;
      }
    }
    if (link.isEmpty) {
      showToast(context, '暂无作者链接');
      return;
    }
    Clipboard.setData(ClipboardData(text: link));
    showToast(context, '作者链接已复制');
  }

  void _openFeed() {
    var groups = _visibleGroups;
    if (_selectedAuthor != null) {
      groups = groups.where((g) => g.key == _selectedAuthor).toList();
    }
    final entries = <MediaEntry>[
      for (final g in groups)
        for (final e in g.entries) e,
    ]..sort((a, b) => b.history.finishedAt.compareTo(a.history.finishedAt));
    var list = entries;
    if (TaskManager.instance.settings.mediaFeedOrder == 'random') {
      list = entries.toList()..shuffle();
    }
    if (list.isEmpty) return;
    Navigator.push(
      context,
      MaterialPageRoute<void>(
          builder: (_) => MediaFeedPage(entries: list)),
    );
  }

  List<_MediaAuthorGroup> get _visibleGroups {
    final groups = _groups
        .where((g) => g.platform == widget.platform)
        .where((g) => !_favOnly || g.entries.any((e) => _isFav(e)))
        .toList();
    groups.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return groups;
  }

  bool _isFav(MediaEntry e) => _favorites.contains(e.dir);

  Future<void> _toggleFavorite(MediaEntry e) async {
    await Storage.instance.toggleFavorite(e.dir);
    setState(() => _favorites = Storage.instance.loadFavorites());
    TaskManager.instance.notifyChanges();
  }

  Widget _buildBody(BuildContext context) {
    if (_selectedAuthor != null) {
      final g =
          _visibleGroups.where((g) => g.key == _selectedAuthor).firstOrNull;
      if (g == null) {
        return const EmptyPlaceholder(
            icon: Icons.collections, text: '该作者暂无已下载媒体');
      }
      final scheme = Theme.of(context).colorScheme;
      return Stack(
        children: [
          RefreshIndicator(
            onRefresh: _scan,
            child: AppScrollbar(
              controller: _worksCtrl,
              child: ListView(
                controller: _worksCtrl,
                padding:
                    EdgeInsets.fromLTRB(16, 0, 16, 146 + DockSpace.of(context)),
                children: [
                  for (final e in g.entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _maybeJumpHighlighted(context, e),
                    ),
                ],
              ),
            ),
          ),
          Positioned(
            left: 20,
            right: 20,
            bottom: 78 + MediaQuery.paddingOf(context).bottom,
            child: Material(
              key: const Key('author_bar'),
              color: scheme.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(22), // 胶囊圆角，与底栏一致
                side: BorderSide(color: scheme.outlineVariant),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(22),
                onTap: () => _copyAuthorLink(g),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 8),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 14,
                        backgroundColor:
                            scheme.surfaceContainerHighest,
                        backgroundImage: g.avatar.isNotEmpty
                            ? FileImage(File(g.avatar))
                            : null,
                        child: g.avatar.isEmpty
                            ? Icon(Icons.person,
                                size: 16, color: scheme.onSurfaceVariant)
                            : null,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(g.name,
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: scheme.onSurface),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }
    final groups = _visibleGroups;
    if (groups.isEmpty) {
      return const EmptyPlaceholder(
          icon: Icons.collections, text: '当前平台暂无已下载媒体');
    }
    return RefreshIndicator(
      onRefresh: _scan,
      child: AppScrollbar(
        controller: _authorsCtrl,
        child: ListView(
          controller: _authorsCtrl,
          padding: EdgeInsets.fromLTRB(16, 0, 16, 12 + DockSpace.of(context)),
          children: [
            for (final g in groups)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _authorRow(context, g,
                    onTap: () => setState(() => _selectedAuthor = g.key)),
              ),
          ],
        ),
      ),
    );
  }

  Widget _maybeJumpHighlighted(BuildContext context, MediaEntry e) {
    final row = _workRow(context, e);
    if (e.dir != _jumpDir) return row;
    return KeyedSubtree(
      key: _jumpTargetKey,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(kRadiusCard + 2),
          border: Border.all(
              color: Theme.of(context).colorScheme.primary, width: 2),
        ),
        child: row,
      ),
    );
  }

  Widget _authorRow(BuildContext context, _MediaAuthorGroup g,
      {VoidCallback? onTap}) {
    final scheme = Theme.of(context).colorScheme;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return CardBox(
      height: 76,
      padding: const EdgeInsets.all(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(kRadiusButton),
        onTap: onTap,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(kRadiusMedia),
              child: SizedBox(
                width: 64,
                height: 48,
                child: g.avatar.isNotEmpty
                    ? Image.file(
                        File(g.avatar),
                        fit: BoxFit.cover,
                        cacheWidth: (64 * dpr).round(),
                        errorBuilder: (_, __, ___) => _avatarBoxFallback(scheme),
                      )
                    : _avatarBoxFallback(scheme),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(g.name,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 4),
                  Text(
                    '${g.entries.length} 条动态  ·  最新 ${_fmtDate(g.entries.first.history.finishedAt)}',
                    style: Theme.of(context).textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            CompactIconButton(
              icon: Icons.restart_alt,
              color: scheme.primary,
              tooltip: '一键重新下载该作者全部动态',
              onPressed: () async {
                final ok = await showConfirmDialog(
                  context,
                  title: '重新下载「${g.name}」',
                  content:
                      '将删除该作者现有文件，并按原链接重新下载全部 ${g.entries.length} 条动态。',
                  confirmLabel: '重新下载',
                );
                if (ok && context.mounted) {
                  await _redownloadEntries(g.entries);
                }
              },
            ),
            CompactIconButton(
              icon: Icons.delete_outline,
              tooltip: '删除该作者全部文件',
              onPressed: () => _deleteAuthor(context, g),
            ),
            if (onTap != null)
              const Text('›', style: TextStyle(fontSize: 20, color: Colors.grey)),
          ],
        ),
      ),
    );
  }

  String _fmtDate(int ms) {
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }

  Widget _avatarBoxFallback(ColorScheme scheme) {
    return Container(
      color: scheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(Icons.person, size: 20, color: scheme.outline),
    );
  }

  Widget _workRow(BuildContext context, MediaEntry e) {
    final scheme = Theme.of(context).colorScheme;
    final dt = DateTime.fromMillisecondsSinceEpoch(e.history.finishedAt);
    final date =
        '${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
    final stats = [
      '${e.images.length} 图',
      if (e.videos.isNotEmpty) '${e.videos.length} 视频',
      if (e.audios.isNotEmpty) '${e.audios.length} 音频',
      if (e.comments.isNotEmpty) '${e.comments.length} 评论',
    ].join(' ');
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final showDesc = e.desc.isNotEmpty;
    final meta = showDesc
        ? e.desc
        : '$date${stats.isEmpty ? "" : "  ·  $stats"}';
    return CardBox(
      height: 76,
      padding: const EdgeInsets.all(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(kRadiusButton),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(
              builder: (_) => PostDetailPage(entry: e)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(kRadiusMedia),
              child: SizedBox(
                width: 64,
                height: 48,
                child: e.cover != null
                    ? Image.file(
                        e.cover!,
                        fit: BoxFit.cover,
                        cacheWidth: (64 * dpr).round(),
                        errorBuilder: (_, __, ___) => _coverFallback(context),
                      )
                    : _coverFallback(context),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(e.title,
                      style: const TextStyle(fontSize: 14),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 4),
                  Text(
                    meta,
                    style: Theme.of(context).textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            CompactIconButton(
              icon: Icons.restart_alt,
              tooltip: '重新下载该动态',
              onPressed: () async {
                final ok = await showConfirmDialog(
                  context,
                  title: '重新下载',
                  content: '将删除现有文件，并按原链接重新下载该动态？\n${e.dir}',
                  confirmLabel: '重新下载',
                );
                if (ok && context.mounted) {
                  await _redownloadEntries([e]);
                }
              },
            ),
            CompactIconButton(
              icon: _isFav(e) ? Icons.favorite : Icons.favorite_border,
              color: _isFav(e) ? scheme.primary : null,
              tooltip: _isFav(e) ? '取消收藏' : '收藏',
              onPressed: () => _toggleFavorite(e),
            ),
            CompactIconButton(
              icon: Icons.delete_outline,
              tooltip: '删除文件并清除记录',
              onPressed: () => _deleteEntry(context, e),
            ),
          ],
        ),
      ),
    );
  }

  Future<int> _redownloadEntries(List<MediaEntry> list) async {
    final targets =
        list.where((e) => e.workUrl.isNotEmpty).toList();
    final skipped = list.length - targets.length;
    if (targets.isEmpty) {
      showToast(context, '这些动态没有可用的链接，无法重新下载');
      return 0;
    }
    for (final e in targets) {
      await Storage.instance.deleteWorkFiles(e.dir);
      TaskManager.instance.submit(e.history.platform, e.workUrl);
    }
    TaskManager.instance.notifyChanges();
    mediaRescanRequest.value++;
    if (mounted) {
      showToast(context, skipped > 0
          ? '已提交 ${targets.length} 项重新下载，跳过 $skipped 项（无链接）'
          : '已提交 ${targets.length} 项重新下载');
    }
    return targets.length;
  }

  Future<void> _deleteEntry(BuildContext context, MediaEntry e) async {
    final ok = await showConfirmDialog(
      context,
      title: '删除文件',
      content: '删除该作品的全部文件并清除下载记录？\n${e.dir}',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!ok) return;
    await Storage.instance.deleteWorkFiles(e.dir);
    if (!context.mounted) return;
    showToast(context, '已删除文件并清除记录');
    _scan();
  }

  // 提取作品链接到剪贴板（作者页=该作者；主页=全部）
  void _copyLinks(List<MediaEntry> entries) {
    final links =
        [for (final e in entries) if (e.workUrl.isNotEmpty) e.workUrl];
    if (links.isEmpty) {
      showToast(context, '没有可提取的作品链接');
      return;
    }
    Clipboard.setData(ClipboardData(text: links.join('\n')));
    showToast(context, '已复制 ${links.length} 条作品链接');
  }

  void _copyAllLinks() =>
      _copyLinks([for (final g in _groups) ...g.entries]);

  Future<void> _deleteAll(BuildContext context) async {
    final total = [for (final g in _groups) ...g.entries].length;
    final ok = await showConfirmDialog(
      context,
      title: '删除全部文件',
      content: '将删除媒体库 $total 个作品目录的全部文件并清除下载记录，不可恢复。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!ok) return;
    for (final g in _groups) {
      for (final e in g.entries) {
        await Storage.instance.deleteWorkFiles(e.dir);
      }
    }
    if (!context.mounted) return;
    showToast(context, '已删除媒体库全部文件');
    _scan();
  }

  Future<void> _deleteAuthor(BuildContext context, _MediaAuthorGroup g) async {
    final ok = await showConfirmDialog(
      context,
      title: '删除「${g.name}」的全部文件',
      content: '将删除该作者 ${g.entries.length} 个作品目录的全部文件并清除下载记录。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!ok) return;
    for (final e in g.entries) {
      await Storage.instance.deleteWorkFiles(e.dir);
    }
    if (!context.mounted) return;
    showToast(context, '已删除「${g.name}」的全部文件');
    setState(() => _selectedAuthor = null);
    _scan();
  }

  Widget _coverFallback(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      color: scheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(Icons.theaters, size: 20, color: scheme.outline),
    );
  }
}


String _normPath(String p) => p.replaceAll('\\', '/');
String _pathBasename(String p) => _normPath(p).split('/').last;
String _pathDirname(String p) {
  final segs = _normPath(p).split('/')..removeLast();
  return segs.join('/');
}

const _platformLabelToId = {
  'B站': 'bilibili',
  '抖音': 'douyin',
  '小红书': 'xiaohongshu',
  '微博': 'weibo',
  '短剧': 'hongguo',
  'HLS': 'hls',
};

List<Map<String, dynamic>> _scanIsolate(
    List<String> roots, Map<String, Map<String, dynamic>> histMaps) {
  const imageExts = {'jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp'};
  const videoExts = {'mp4', 'ts', 'mov', 'mkv', 'webm', 'm4v'};
  const audioExts = {'mp3', 'm4a', 'aac', 'flac', 'wav', 'ogg'};
  const maxDepth = 4;
  final out = <Map<String, dynamic>>[];
  final seen = <String>{};

  void scanDir(String dirPath, int depth) {
    if (depth > maxDepth || seen.contains(_normPath(dirPath))) return;
    List<FileSystemEntity> children;
    try {
      children = Directory(dirPath).listSync();
    } catch (_) {
      return;
    }
    final media = <File>[];
    final subDirs = <String>[];
    for (final f in children) {
      if (f is File) {
        final ext = f.path.contains('.')
            ? f.path.split('.').last.toLowerCase()
            : '';
        if (imageExts.contains(ext) ||
            videoExts.contains(ext) ||
            audioExts.contains(ext)) {
          media.add(f);
        }
      } else if (f is Directory) {
        if (_pathBasename(f.path) != '作者信息') subDirs.add(f.path);
      }
    }
    if (media.isNotEmpty) {
      final key = _normPath(dirPath);
      if (seen.contains(key)) return;
      seen.add(key);
      final r = _entryFromDirIsolate(
          dirPath, media, imageExts, videoExts, audioExts, histMaps, roots);
      if (r != null) out.add(r);
      return;
    }
    for (final sub in subDirs) {
      scanDir(sub, depth + 1);
    }
  }

  for (final r in roots) {
    scanDir(r, 0);
  }
  return out;
}

Map<String, dynamic>? _entryFromDirIsolate(
    String dirPath,
    List<File> media,
    Set<String> imageExts,
    Set<String> videoExts,
    Set<String> audioExts,
    Map<String, Map<String, dynamic>> histMaps,
    List<String> roots) {
  final images = <String>[];
  final videos = <String>[];
  final audios = <String>[];
  var newest = 0;
  for (final f in media) {
    final ext =
        f.path.contains('.') ? f.path.split('.').last.toLowerCase() : '';
    if (imageExts.contains(ext)) {
      images.add(f.path);
    } else if (videoExts.contains(ext)) {
      videos.add(f.path);
    } else if (audioExts.contains(ext)) {
      audios.add(f.path);
    }
    try {
      final m = f.lastModifiedSync().millisecondsSinceEpoch;
      if (m > newest) newest = m;
    } catch (_) {}
  }
  images.sort();
  videos.sort();
  audios.sort();
  if (images.isEmpty && videos.isEmpty && audios.isEmpty) return null;

  final dirNorm = _normPath(dirPath);
  Map<String, dynamic> history;
  final hMap = histMaps[dirPath];
  if (hMap != null) {
    history = hMap;
  } else {
    final rootNorm = _normPath(roots.first);
    String platform = '';
    if (dirNorm.startsWith('$rootNorm/')) {
      final seg = dirNorm.substring(rootNorm.length + 1).split('/').first.trim();
      platform = _platformLabelToId[seg] ?? '';
    }
    final parentName = _pathBasename(_pathDirname(dirNorm));
    String author = '';
    if (parentName.isNotEmpty &&
        parentName != _pathBasename(rootNorm) &&
        !_platformLabelToId.containsKey(parentName)) {
      author = parentName;
    }
    history = {
      'platform': platform,
      'work_id': _pathBasename(dirNorm),
      'title': _pathBasename(dirNorm),
      'author': author,
      'output_dir': dirPath,
      'files': [for (final f in media) f.path],
      'finished_at': newest,
      'note': '',
    };
  }

  final parentDir = _pathDirname(dirNorm);
  String avatar = '';
  for (final p in [
    '$dirNorm/作者信息/avatar.jpg',
    '$parentDir/作者信息/avatar.jpg',
  ]) {
    if (File(p).existsSync()) {
      avatar = p;
      break;
    }
  }
  Map<String, dynamic>? info;
  for (final p in ['$dirNorm/info.json', '$parentDir/info.json']) {
    final f = File(p);
    if (!f.existsSync()) continue;
    try {
      info = (jsonDecode(f.readAsStringSync()) as Map).cast<String, dynamic>();
    } catch (_) {}
    break;
  }
  final comments = <Map<String, dynamic>>[];
  for (final p in ['$dirNorm/comments.jsonl', '$parentDir/comments.jsonl']) {
    final f = File(p);
    if (!f.existsSync()) continue;
    try {
      for (final line in f.readAsLinesSync()) {
        if (line.trim().isEmpty) continue;
        try {
          comments.add((jsonDecode(line) as Map).cast<String, dynamic>());
        } catch (_) {}
      }
    } catch (_) {}
    break;
  }
  return {
    'dir': dirPath,
    'images': images,
    'videos': videos,
    'audios': audios,
    'history': history,
    'avatar': avatar,
    'info': info,
    'comments': comments,
  };
}
