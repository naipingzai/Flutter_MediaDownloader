import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/media_library.dart';
import '../../core/models.dart';
import '../../core/task_manager.dart';
import 'media_detail.dart' show PostDetailPage;
import 'media_feed.dart';
import '../media/media_models.dart';
import '../media/media_sort.dart';
import '../page_nav.dart';
import '../background.dart';
import '../glass/glass_components.dart';
import '../ui_utils.dart';
import '../no_glass/no_glass_components.dart';
import '../popups/anchored_popup.dart';
import '../popups/toast.dart';

class MediaLibraryView extends StatefulWidget {
  const MediaLibraryView(
      {super.key, required this.platform, this.active = true});

  final String platform;
  final bool active;

  @override
  State<MediaLibraryView> createState() => _MediaLibraryViewState();
}

class _MediaLibraryViewState extends State<MediaLibraryView>
    with WidgetsBindingObserver {
  List<MediaAuthorGroup> _groups = [];
  bool _loading = true;
  String? _selectedAuthor;
  Set<String> _favorites = {};
  bool _favOnly = false;
  bool _grid = false;
  final ScrollController _worksCtrl = ScrollController();
  final ScrollController _authorsCtrl = ScrollController();
  final PageController _layerCtrl = PageController();
  final SnapshotController _authorsSnap = SnapshotController();
  final SnapshotController _worksSnap = SnapshotController();
  bool _layerAnimating = false;
  double _authorsOffset = 0;
  final Map<String, double> _worksOffsets = {};
  final _sortPopup = AnchoredPopup();
  final _sortBtnKey = GlobalKey();
  _MediaSort _sort = _MediaSort.time;

  HistoryItem? _pendingJump;

  final GlobalKey _jumpTargetKey = GlobalKey();
  String? _jumpDir;
  Timer? _jumpHighlightTimer;
  bool _started = false;
  List<MediaAuthorGroup>? _visibleCache;
  Map<String, List<MediaEntry>> _sortedCache = {};

  bool get _isActive => widget.active && currentDest.value == Dest.media;

  void _syncAuthorViewFlag() {
    mediaInAuthorView.value = _isActive && _selectedAuthor != null;
  }

  void _onDestChanged() {
    _syncAuthorViewFlag();
    if (!_isActive) return;
    if (!_started) {
      _start();
      if (mounted) setState(() {});
      return;
    }
    if (_lastCompletedStamp != TaskManager.instance.completedStamp) {
      _lastCompletedStamp = TaskManager.instance.completedStamp;
      _scan();
    }
  }

  @override
  void initState() {
    super.initState();
    _authorsCtrl.addListener(_rememberAuthorsOffset);
    _worksCtrl.addListener(_rememberWorksOffset);
    pageTopNotifier.addListener(_onTopRequest);
    mediaJumpRequest.addListener(_handleJumpRequest);
    mediaExitAuthorRequest.addListener(_onExitAuthorRequest);
    mediaRescanRequest.addListener(_onRescanRequest);
    mediaAuthorJumpRequest.addListener(_onAuthorJumpRequest);
    currentDest.addListener(_onDestChanged);
    _lastCompletedStamp = TaskManager.instance.completedStamp;
    _changesSub = TaskManager.instance.changes.listen((_) {
      if (!_started || !_isActive) return;
      if (TaskManager.instance.completedStamp == _lastCompletedStamp) return;
      _lastCompletedStamp = TaskManager.instance.completedStamp;
      _refreshDebounce?.cancel();
      _refreshDebounce = Timer(const Duration(milliseconds: 1500), _scan);
    });
    if (_isActive) _start();
    _syncAuthorViewFlag();
  }

  bool _applyCached(String platform) {
    final cached = TaskManager.instance.cachedMediaLibrary(platform);
    if (cached == null) return false;
    _groups = cached;
    _favorites = TaskManager.instance.cachedFavorites(platform) ?? {};
    _loading = false;
    _invalidateCache();
    return true;
  }

  void _start() {
    if (_started) return;
    _started = true;
    if (_applyCached(widget.platform)) return;
    _scan();
  }

  void _onRescanRequest() {
    if (!_started) {
      if (_isActive) {
        _start();
        if (mounted) setState(() {});
      }
      return;
    }
    if (!_isActive) return;
    _scan();
  }

  void _invalidateCache() {
    _visibleCache = null;
    _sortedCache = {};
  }

  void _onAuthorJumpRequest() {
    final key = mediaAuthorJumpRequest.value;
    if (key == null || key.isEmpty) return;
    mediaAuthorJumpRequest.value = null;
    if (_groups.any((g) => g.key == key)) {
      _openAuthor(key);
    }
  }

  void _onExitAuthorRequest() {
    if (_isActive && _selectedAuthor != null) {
      _closeAuthor();
    }
    mediaExitAuthorRequest.value = false;
  }

  void _rememberAuthorsOffset() {
    if (_authorsCtrl.hasClients) _authorsOffset = _authorsCtrl.offset;
  }

  void _rememberWorksOffset() {
    final key = _selectedAuthor;
    if (key != null && _worksCtrl.hasClients) {
      _worksOffsets[key] = _worksCtrl.offset;
    }
  }

  void _onTopRequest() {
    if (pageTopNotifier.page != Dest.media) return;
    scrollControllerToTop(
        _selectedAuthor == null ? _authorsCtrl : _worksCtrl);
  }

  void _beginLayerSnapshot() {
    _authorsSnap.clear();
    _worksSnap.clear();
    _authorsSnap.allowSnapshotting = true;
    _worksSnap.allowSnapshotting = true;
  }

  void _endLayerSnapshot() {
    _authorsSnap.allowSnapshotting = false;
    _worksSnap.allowSnapshotting = false;
  }

  Future<void> _warmEntries(List<MediaEntry> entries) async {
    if (!mounted) return;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final width = ((_grid ? 200 : 64) * dpr).round().clamp(64, 1024);
    final futs = <Future<void>>[];
    for (final e in entries.take(12)) {
      final cover = e.cover;
      if (cover != null) {
        futs.add(precacheImage(
            ResizeImage(FileImage(cover), width: width), context));
      }
      for (final f in e.images.take(1)) {
        futs.add(precacheImage(
            ResizeImage(FileImage(f), width: width), context));
      }
    }
    if (futs.isEmpty) return;
    try {
      await Future.wait(futs).timeout(const Duration(seconds: 3));
    } catch (_) {}
  }

  Future<void> _openAuthor(String key) async {
    if (_layerAnimating || _selectedAuthor == key) return;
    if (_authorsCtrl.hasClients) _authorsOffset = _authorsCtrl.offset;
    final g = _groups.where((g) => g.key == key).firstOrNull;
    if (g != null) {
      // 预估加载耗时：超过阈值才显示加载框，同时预热作品封面避免切入卡顿
      await runWithGlassLoading(
        context,
        () => _warmEntries(_sortedEntries(g)),
        label: '正在加载作品',
      );
      if (!mounted || _layerAnimating) return;
    }
    _layerAnimating = true;
    _beginLayerSnapshot();
    setState(() => _selectedAuthor = key);
    _syncAuthorViewFlag();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || _selectedAuthor != key) {
        _layerAnimating = false;
        _endLayerSnapshot();
        return;
      }
      if (_layerCtrl.hasClients && (_layerCtrl.page?.round() ?? 0) != 1) {
        await _layerCtrl.animateToPage(
          1,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
        );
      }
      _endLayerSnapshot();
      _layerAnimating = false;
      if (!mounted || _selectedAuthor != key) return;
      _restoreWorksOffset();
    });
  }

  Future<void> _closeAuthor() async {
    if (_layerAnimating || _selectedAuthor == null) return;
    _rememberWorksOffset();
    if (!_layerCtrl.hasClients) {
      setState(() => _selectedAuthor = null);
      _syncAuthorViewFlag();
      return;
    }
    _layerAnimating = true;
    _beginLayerSnapshot();
    await _layerCtrl.animateToPage(
      0,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
    _endLayerSnapshot();
    _layerAnimating = false;
    if (!mounted) return;
    setState(() => _selectedAuthor = null);
    _syncAuthorViewFlag();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_authorsCtrl.hasClients) return;
      final target = _authorsOffset
          .clamp(0.0, _authorsCtrl.position.maxScrollExtent)
          .toDouble();
      _authorsCtrl.jumpTo(target);
    });
  }

  void _restoreWorksOffset() {
    final key = _selectedAuthor;
    if (key == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _selectedAuthor != key || !_worksCtrl.hasClients) return;
      final target = (_worksOffsets[key] ?? 0)
          .clamp(0.0, _worksCtrl.position.maxScrollExtent)
          .toDouble();
      _worksCtrl.jumpTo(target);
    });
  }

  @override
  void didUpdateWidget(covariant MediaLibraryView old) {
    super.didUpdateWidget(old);
    if (old.platform != widget.platform) {
      _selectedAuthor = null;
      _authorsOffset = 0;
      _worksOffsets.clear();
      _favorites = {};
      _groups = [];
      _loading = true;
      _started = false;
      _invalidateCache();
      _endLayerSnapshot();
      if (_layerCtrl.hasClients) _layerCtrl.jumpToPage(0);
      if (!_applyCached(widget.platform)) _loading = true;
      if (_isActive) _start();
      _syncAuthorViewFlag();
    } else if (!old.active && widget.active && !_started) {
      _start();
    }
  }

  @override
  void dispose() {
    currentDest.removeListener(_onDestChanged);
    _jumpHighlightTimer?.cancel();
    pageTopNotifier.removeListener(_onTopRequest);
    _worksCtrl.removeListener(_rememberWorksOffset);
    _authorsCtrl.removeListener(_rememberAuthorsOffset);
    _worksCtrl.dispose();
    _authorsCtrl.dispose();
    _layerCtrl.dispose();
    _authorsSnap.dispose();
    _worksSnap.dispose();
    _sortPopup.dispose();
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

  Future<void> _jumpToEntry(HistoryItem req) async {
    final g = _visibleGroups
        .where((g) =>
            g.platform == req.platform &&
            g.entries.any((e) => e.dir == req.outputDir))
        .firstOrNull;
    if (g == null) {
      await showInfoDialog(context,
          content: '该记录没有本地媒体文件');
      return;
    }
    _beginLayerSnapshot();
    setState(() {
      _selectedAuthor = g.key;
      _jumpDir = req.outputDir;
    });
    _syncAuthorViewFlag();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) {
        _endLayerSnapshot();
        return;
      }
      if (_layerCtrl.hasClients && (_layerCtrl.page?.round() ?? 0) != 1) {
        await _layerCtrl.animateToPage(
          1,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
        );
      }
      _endLayerSnapshot();
      if (!mounted) return;
      _restoreWorksOffset();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final ctx = _jumpTargetKey.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(ctx,
              duration: const Duration(milliseconds: 300), alignment: 0.2);
        }
      });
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

  Future<void> _scan({bool force = false}) async {
    if (!_started) return;
    if (_scanning) {
      _rescanPending = true;
      return;
    }
    _scanning = true;
    var forceNext = force;
    try {
      do {
        _rescanPending = false;
        final platform = widget.platform;
        List<MediaAuthorGroup> groups;
        try {
          groups = await TaskManager.instance
              .scanMediaLibrary(platform, force: forceNext);
          forceNext = false;
        } catch (e) {
          TaskManager.instance.logEvent('SCAN', '媒体库扫描失败: $e');
          groups = _groups;
        }
        Set<String> favorites;
        try {
          favorites = await TaskManager.instance.favoritesFor(platform);
        } catch (_) {
          favorites = _favorites;
        }
        if (!mounted) return;
        if (platform != widget.platform) {
          _rescanPending = true;
          continue;
        }
        final clearAuthor = _selectedAuthor != null &&
            !groups.any((g) => g.key == _selectedAuthor);
        setState(() {
          _groups = groups;
          _favorites = favorites;
          _loading = false;
          if (clearAuthor) _selectedAuthor = null;
          _invalidateCache();
        });
        if (clearAuthor) _syncAuthorViewFlag();
        if (clearAuthor) {
          _endLayerSnapshot();
          if (_layerCtrl.hasClients) _layerCtrl.jumpToPage(0);
        }
        final pending = _pendingJump;
        if (mounted && pending != null) {
          _pendingJump = null;
          _jumpToEntry(pending);
        }
      } while (_rescanPending);
    } catch (e) {
      TaskManager.instance.logEvent('SCAN', '媒体库扫描异常: $e');
    } finally {
      _scanning = false;
      if (mounted && _loading) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = _selectedAuthor == null
        ? null
        : _groups.where((g) => g.key == _selectedAuthor).firstOrNull;
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        automaticallyImplyLeading: false,
        centerTitle: false,
        leading: g == null
            ? null
            : GlassBackButton(
                tooltip: '返回作者列表',
                onPressed: _closeAuthor,
              ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: GlassToolbar(
              children: [
                CompactIconButton(
                  icon: _grid ? Icons.view_list : Icons.grid_view,
                  tooltip: _grid ? '单列列表' : '多列显示',
                  glass: false,
                  onPressed: () => setState(() => _grid = !_grid),
                ),
                CompositedTransformTarget(
                  link: _sortPopup.link,
                  child: CompactIconButton(
                    key: _sortBtnKey,
                    icon: Icons.sort,
                    tooltip: '排序方式',
                    glass: false,
                    onPressed: () => _sortPopup.toggle(
                      context,
                      anchorContext: _sortBtnKey.currentContext,
                      estimatedSize: const Size(140, 92),
                      panelBuilder: (context) => _MediaSortPanel(
                        sort: _sort,
                        onSelected: (v) {
                          setState(() {
                            _sort = v;
                            _invalidateCache();
                          });
                          _sortPopup.close();
                        },
                      ),
                    ),
                  ),
                ),
                CompactIconButton(
                  icon: Icons.view_stream,
                  tooltip: '动态模式（上下滑动浏览）',
                  glass: false,
                  onPressed: _openFeed,
                ),
                CompactIconButton(
                  icon: _favOnly ? Icons.favorite : Icons.favorite_border,
                  tooltip: _favOnly ? '显示全部' : '只看收藏',
                  glass: false,
                  onPressed: () => setState(() {
                    _favOnly = !_favOnly;
                    _invalidateCache();
                  }),
                ),
                if (g != null) ...[
                  CompactIconButton(
                    icon: Icons.link,
                    tooltip: '复制该作者全部作品链接',
                    glass: false,
                    onPressed: () => _copyLinks(g.entries),
                  ),
                  CompactIconButton(
                    icon: Icons.delete_sweep_outlined,
                    tooltip: '删除该作者全部文件',
                    glass: false,
                    onPressed: () => _deleteAuthor(context, g),
                  ),
                ] else if (_groups.isNotEmpty) ...[
                  CompactIconButton(
                    icon: Icons.link,
                    tooltip: '复制全部作品链接',
                    glass: false,
                    onPressed: _copyAllLinks,
                  ),
                  CompactIconButton(
                    icon: Icons.delete_sweep_outlined,
                    tooltip: '删除全部文件',
                    glass: false,
                    onPressed: () => _deleteAll(context),
                  ),
                ],
                CompactIconButton(
                  icon: Icons.refresh,
                  tooltip: '刷新',
                  glass: false,
                  onPressed: _scanning ? null : () => _scan(force: true),
                ),
              ],
            ),
          ),
        ],
      ),
      body: _loading
          ? const GlassLoadingPage(label: '正在扫描媒体库…')
          : PageView(
              controller: _layerCtrl,
              physics: const NeverScrollableScrollPhysics(),
              allowImplicitScrolling: true,
              clipBehavior: Clip.hardEdge,
              children: [
                SnapshotWidget(
                  controller: _authorsSnap,
                  mode: SnapshotMode.permissive,
                  child: AppBackground(child: _buildAuthorsPage(context)),
                ),
                _selectedAuthor == null
                    ? const SizedBox.shrink()
                    : SnapshotWidget(
                        controller: _worksSnap,
                        mode: SnapshotMode.permissive,
                        child: AppBackground(child: _buildWorksPage(context)),
                      ),
              ],
            ),
    );
  }

  Future<void> _copyAuthorLink(MediaAuthorGroup g) async {
    var link = '';
    for (final e in g.entries) {
      if (e.authorUrl.isNotEmpty) {
        link = e.authorUrl;
        break;
      }
    }
    if (link.isEmpty) {
      await showInfoDialog(context, content: '暂无作者链接');
      return;
    }
    Clipboard.setData(ClipboardData(text: link));
    showToast(context, '作者链接已复制');
  }

  Future<void> _openFeed() async {
    _rememberWorksOffset();
    var groups = _visibleGroups;
    if (_selectedAuthor != null) {
      groups = groups.where((g) => g.key == _selectedAuthor).toList();
    }
    final entries = <MediaEntry>[
      for (final g in groups)
        for (final e in g.entries) e,
    ]..sort((a, b) => b.history.finishedAt.compareTo(a.history.finishedAt));
    if (entries.isEmpty) return;
    prewarmMediaFeedEntries(entries, context);
    await Navigator.push(
      context,
      glassPageRoute<void>(
          builder: (_) => MediaFeedPage(entries: entries)),
    );
    if (!mounted) return;
    _restoreWorksOffset();
  }

  List<MediaAuthorGroup> get _visibleGroups {
    final cached = _visibleCache;
    if (cached != null) return cached;
    final groups = _groups
        .where((g) => g.platform == widget.platform)
        .where((g) => !_favOnly || g.entries.any((e) => _isFav(e)))
        .toList();
    if (_sort == _MediaSort.name) {
      groups.sort((a, b) {
        final c = compareMediaName(a.name, b.name);
        if (c != 0) return c;
        return b.entries.first.history.finishedAt
            .compareTo(a.entries.first.history.finishedAt);
      });
    } else {
      groups.sort((a, b) => b.entries.first.history.finishedAt
          .compareTo(a.entries.first.history.finishedAt));
    }
    return _visibleCache = groups;
  }

  List<MediaEntry> _sortedEntries(MediaAuthorGroup g) {
    return _sortedCache.putIfAbsent(g.key, () {
      final list = List<MediaEntry>.from(g.entries);
      if (_sort == _MediaSort.name) {
        list.sort((a, b) {
          final c = compareMediaName(a.title, b.title);
          if (c != 0) return c;
          return b.history.finishedAt.compareTo(a.history.finishedAt);
        });
      } else {
        list.sort(
            (a, b) => b.history.finishedAt.compareTo(a.history.finishedAt));
      }
      return list;
    });
  }

  bool _isFav(MediaEntry e) => _favorites.contains(e.dir);

  Future<void> _toggleFavorite(MediaEntry e) async {
    await TaskManager.instance.toggleFavorite(e.history.platform, e.dir);
    Set<String> favorites;
    try {
      favorites = await TaskManager.instance.favoritesFor(e.history.platform);
    } catch (_) {
      favorites = _favorites;
    }
    if (!mounted) return;
    setState(() {
      _favorites = favorites;
      _invalidateCache();
    });
  }

  Widget _buildWorksPage(BuildContext context) {
    final g =
        _visibleGroups.where((g) => g.key == _selectedAuthor).firstOrNull;
    if (g == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final dockBottom = safeBottom > 0 ? safeBottom : 12.0;
    final topInset = kToolbarHeight + PageInset.topOf(context);
    final entries = _sortedEntries(g);
    final cols = TaskManager.instance.settings.mediaLibraryColumns.clamp(2, 5);
    return Stack(
      children: [
        BackdropGroup(
          child: RefreshIndicator(
          onRefresh: () => _scan(force: true),
          child: AppScrollbar(
            controller: _worksCtrl,
            child: _grid
                ? GridView.builder(
                    controller: _worksCtrl,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(kPageMargin, topInset,
                        kPageMargin, 54 + DockSpace.of(context)),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: cols,
                      mainAxisSpacing: 6,
                      crossAxisSpacing: 6,
                      childAspectRatio: 1,
                    ),
                    itemCount: entries.length,
                    itemBuilder: (context, i) => _decorateJump(
                      context,
                      entries[i].dir,
                      _workGridTile(context, entries[i]),
                    ),
                  )
                : ListView.builder(
                    controller: _worksCtrl,
                    padding: EdgeInsets.fromLTRB(kPageMargin, topInset,
                        kPageMargin, 54 + DockSpace.of(context)),
                    itemCount: entries.length,
                    itemBuilder: (context, i) => Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: _maybeJumpHighlighted(context, entries[i]),
                    ),
                  ),
          ),
        ),
        ),
        Positioned(
          left: kPageMargin,
          right: kPageMargin,
          bottom: dockBottom + 58 + 6,
          child: Material(
            key: const Key('author_bar'),
            type: MaterialType.transparency,
            child: GlassTap(
              onTap: () => _copyAuthorLink(g),
              child: GlassSurface(
                shape: GlassShape.pill,
                padding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    NoGlass.circle(
                      size: 28,
                      color: scheme.surfaceContainerHighest,
                      child: g.avatar.isNotEmpty
                          ? ClipOval(
                              child: Image.file(
                                File(g.avatar),
                                width: 28,
                                height: 28,
                                fit: BoxFit.cover,
                                cacheWidth: (84 * MediaQuery.devicePixelRatioOf(context)).round(),
                                errorBuilder: (_, __, ___) => Icon(
                                  Icons.person,
                                  size: 16,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            )
                          : Icon(Icons.person,
                              size: 16, color: scheme.onSurfaceVariant),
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

  Widget _buildAuthorsPage(BuildContext context) {
    final groups = _visibleGroups;
    if (groups.isEmpty) return const SizedBox.shrink();
    final cols = TaskManager.instance.settings.mediaLibraryColumns.clamp(2, 5);
    return BackdropGroup(
      child: RefreshIndicator(
      onRefresh: () => _scan(force: true),
      child: AppScrollbar(
        controller: _authorsCtrl,
        child: _grid
            ? GridView.builder(
                controller: _authorsCtrl,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                    kPageMargin,
                    kToolbarHeight + PageInset.topOf(context),
                    kPageMargin,
                    12 + DockSpace.of(context)),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  mainAxisSpacing: 6,
                  crossAxisSpacing: 6,
                  childAspectRatio: 1,
                ),
                itemCount: groups.length,
                itemBuilder: (context, i) =>
                    _authorGridTile(context, groups[i]),
              )
            : ListView.builder(
                controller: _authorsCtrl,
                padding: EdgeInsets.fromLTRB(
                    kPageMargin,
                    kToolbarHeight + PageInset.topOf(context),
                    kPageMargin,
                    12 + DockSpace.of(context)),
                itemCount: groups.length,
                itemBuilder: (context, i) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: _authorRow(context, groups[i],
                      onTap: () => _openAuthor(groups[i].key)),
                ),
              ),
      ),
      ),
    );
  }

  Widget _maybeJumpHighlighted(BuildContext context, MediaEntry e) =>
      _decorateJump(context, e.dir, _workRow(context, e));

  Widget _decorateJump(BuildContext context, String dir, Widget child) {
    if (dir != _jumpDir) return child;
    return KeyedSubtree(
      key: _jumpTargetKey,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(2),
        decoration: NoGlass.decoration(
          radius: kGlassRadius + 2,
          borderColor: Theme.of(context).colorScheme.primary,
          borderWidth: 2,
        ),
        child: child,
      ),
    );
  }

  Widget _authorGridTile(BuildContext context, MediaAuthorGroup g) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return NoGlass.mediaTile(
      context,
      radius: kRadiusCard,
      onTap: () => _openAuthor(g.key),
      child: g.avatar.isNotEmpty
          ? SizedBox.expand(
              child: Image.file(
                File(g.avatar),
                fit: BoxFit.cover,
                cacheWidth: (180 * dpr).round(),
                errorBuilder: (_, __, ___) => _avatarBoxFallback(context),
              ),
            )
          : _avatarBoxFallback(context),
    );
  }

  Widget _workGridTile(BuildContext context, MediaEntry e) {
    final cover = e.cover;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return NoGlass.mediaTile(
      context,
      radius: kRadiusCard,
      onTap: () => _openEntry(e),
      child: cover != null
          ? SizedBox.expand(
              child: Image.file(
                cover,
                fit: BoxFit.cover,
                cacheWidth: (200 * dpr).round(),
                errorBuilder: (_, __, ___) => _coverFallback(context),
              ),
            )
          : _coverFallback(context),
    );
  }

  Future<void> _openEntry(MediaEntry e) async {
    _rememberWorksOffset();
    // 进入详情页前预热图片网格缩略图；加载超过阈值才显示加载框
    final cols = TaskManager.instance.settings.mediaImageColumns.clamp(2, 8);
    final innerWidth = MediaQuery.sizeOf(context).width - 52;
    final tileWidth = (innerWidth - 6 * (cols - 1)) / cols;
    final cacheWidth =
        (tileWidth * MediaQuery.devicePixelRatioOf(context)).round().clamp(64, 1024);
    await runWithGlassLoading(
      context,
      () async {
        final futs = <Future<void>>[];
        final cover = e.cover;
        if (cover != null) {
          futs.add(precacheImage(
              ResizeImage(FileImage(cover), width: cacheWidth), context));
        }
        for (final f in e.images.take(6)) {
          futs.add(precacheImage(
              ResizeImage(FileImage(f), width: cacheWidth), context));
        }
        if (futs.isNotEmpty) {
          try {
            await Future.wait(futs).timeout(const Duration(seconds: 3));
          } catch (_) {}
        }
      },
      label: '正在加载作品',
    );
    if (!mounted) return;
    await Navigator.push(
      context,
      glassPageRoute<void>(builder: (_) => PostDetailPage(entry: e)),
    );
    if (!mounted) return;
    _restoreWorksOffset();
  }

  Widget _authorRow(BuildContext context, MediaAuthorGroup g,
      {VoidCallback? onTap}) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return CardBox(
      height: 64,
      padding: const EdgeInsets.all(8),
      child: NoGlass.tapArea(
        borderRadius: BorderRadius.circular(kRadiusButton),
        onTap: onTap,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(kRadiusMedia),
              child: SizedBox(
                width: 52,
                height: 38,
                child: g.avatar.isNotEmpty
                    ? Image.file(
                        File(g.avatar),
                        fit: BoxFit.cover,
                        cacheWidth: (64 * dpr).round(),
                        errorBuilder: (_, __, ___) => _avatarBoxFallback(context),
                      )
                    : _avatarBoxFallback(context),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(g.name,
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w600),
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

  Widget _avatarBoxFallback(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return NoGlass.surface(
      color: scheme.surfaceContainerHighest,
      radius: 0,
      borderWidth: 0,
      alignment: Alignment.center,
      child: Icon(Icons.person, size: 20, color: scheme.outline),
    );
  }

  Widget _workRow(BuildContext context, MediaEntry e) {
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
      height: 64,
      padding: const EdgeInsets.all(8),
      child: NoGlass.tapArea(
        borderRadius: BorderRadius.circular(kRadiusButton),
        onTap: () => _openEntry(e),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(kRadiusMedia),
              child: SizedBox(
                width: 52,
                height: 38,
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
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(e.title,
                      style: const TextStyle(fontSize: 13),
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
      await showInfoDialog(context,
          content: '这些动态没有可用的链接，无法重新下载');
      return 0;
    }
    await runWithGlassLoading(
      context,
      () => TaskManager.instance.redownloadWorks(
        widget.platform,
        [for (final e in targets) (dir: e.dir, url: e.workUrl)],
      ),
      label: '正在提交重新下载',
    );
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
    await runWithGlassLoading(
      context,
      () => TaskManager.instance.deleteWork(e.history.platform, e.dir),
      label: '正在删除',
    );
    if (!context.mounted) return;
    showToast(context, '已删除文件并清除记录');
    _scan();
  }

  Future<void> _copyLinks(List<MediaEntry> entries) async {
    final links =
        [for (final e in entries) if (e.workUrl.isNotEmpty) e.workUrl.trim()];
    if (links.isEmpty) {
      await showInfoDialog(context,
          content: '没有可提取的作品链接');
      return;
    }
    await Clipboard.setData(ClipboardData(text: links.join('\n\n')));
    if (!mounted) return;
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
    final dirs = [
      for (final g in _groups)
        for (final e in g.entries) e.dir,
    ];
    await runWithGlassLoading(
      context,
      () => TaskManager.instance.deleteWorks(widget.platform, dirs),
      label: '正在删除全部文件',
    );
    if (!context.mounted) return;
    showToast(context, '已删除媒体库全部文件');
    _scan();
  }

  Future<void> _deleteAuthor(BuildContext context, MediaAuthorGroup g) async {
    final ok = await showConfirmDialog(
      context,
      title: '删除「${g.name}」的全部文件',
      content: '将删除该作者 ${g.entries.length} 个作品目录的全部文件并清除下载记录。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!ok) return;
    await runWithGlassLoading(
      context,
      () => TaskManager.instance.deleteWorks(
        widget.platform,
        [for (final e in g.entries) e.dir],
      ),
      label: '正在删除该作者文件',
    );
    if (!context.mounted) return;
    showToast(context, '已删除「${g.name}」的全部文件');
    setState(() => _selectedAuthor = null);
    _syncAuthorViewFlag();
    _scan();
  }

  Widget _coverFallback(BuildContext context) {
    return NoGlass.placeholder(
      context,
      icon: Icons.theaters,
      iconSize: 20,
      radius: 0,
    );
  }
}


enum _MediaSort { name, time }

class _MediaSortPanel extends StatelessWidget {
  const _MediaSortPanel({required this.sort, required this.onSelected});

  final _MediaSort sort;
  final ValueChanged<_MediaSort> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const items = [
      (_MediaSort.name, '名称'),
      (_MediaSort.time, '时间'),
    ];
    return Material(
      type: MaterialType.transparency,
      child: GlassSurface(
        shape: GlassShape.panel,
        padding: const EdgeInsets.all(6),
        child: SizedBox(
          width: 140,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (value, label) in items)
                GlassTap(
                  onTap: () => onSelected(value),
                  child: Builder(
                    builder: (_) {
                      final row = Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(label,
                                  style: const TextStyle(fontSize: 14)),
                            ),
                            if (value == sort)
                              Icon(Icons.check, size: 16, color: scheme.primary),
                          ],
                        ),
                      );
                      if (value != sort) return row;
                      return GlassSurface(
                        shape: GlassShape.inner,
                        tintColor: scheme.primary,
                        blur: false,
                        child: row,
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
