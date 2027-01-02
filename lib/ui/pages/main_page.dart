import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../background.dart';
import '../../core/models.dart';
import '../../core/task_manager.dart';
import '../motion.dart';
import '../page_nav.dart';
import 'downloads_page.dart';
import 'func_page.dart';
import 'history_page.dart';
import 'media_page.dart';
import '../media/media_models.dart';
import 'media_feed.dart';
import '../platforms.dart';
import 'settings_page.dart';
import '../popups/anchored_popup.dart';
import '../glass/glass_components.dart';
import '../ui_utils.dart';
import '../no_glass/no_glass_components.dart';


class MainPage extends StatefulWidget {
  const MainPage({super.key});

  @override
  State<MainPage> createState() => _MainPageState();
}

class _MainPageState extends State<MainPage> {
  Dest _dest = Dest.home;
  PlatformUI _current = PlatformUI.bilibili;
  final GlobalKey _pagesKey = GlobalKey();
  StreamSubscription<dynamic>? _sub;

  final ValueNotifier<int> _pendingBadge = ValueNotifier<int>(0);
  bool _lastGlassColorPick = false;
  int _lastGlassEffect = 20;
  bool _lastGlobalBackButton = true;
  double _lastGlobalBackX = -1;
  double _lastGlobalBackY = -1;
  final Map<Dest, Widget> _pageCache = {};
  String? _pagePlatform;
  int _prerenderGen = 0;

  static const _dockHeight = kGlassDockHeight;
  static const _dockBottom = 12.0;

  double _dockBottomInset(BuildContext context) {
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    return safeBottom > 0 ? safeBottom : _dockBottom;
  }

  double get _dockSpace =>
      _dockHeight + _dockBottomInset(context) + 4;

  @override
  void initState() {
    super.initState();
    final env = Platform.environment['MDL_ROUTE'] ?? '';
    final dest = Dest.values.where((d) => d.name == env).firstOrNull;
    if (dest != null) {
      _dest = dest;
    }
    final platEnv = Platform.environment['MDL_PLATFORM'] ?? '';
    _current = PlatformUI.all.where((x) => x.id == platEnv).firstOrNull ??
        PlatformUI.byId(TaskManager.instance.settings.defaultPlatform);
    currentDest.value = _dest;
    _lastGlassColorPick = TaskManager.instance.settings.glassColorPick;
    _lastGlassEffect = TaskManager.instance.settings.glassEffect;
    glassEffectPreview.value = _lastGlassEffect;
    glassEffectPreview.addListener(_onGlassEffectPreview);
    final gb = TaskManager.instance.settings;
    _lastGlobalBackButton = gb.globalBackButton;
    _lastGlobalBackX = gb.globalBackX;
    _lastGlobalBackY = gb.globalBackY;
    globalBackConfig.value = GlobalBackConfig(
      enabled: gb.globalBackButton,
      x: gb.globalBackX,
      y: gb.globalBackY,
    );
    _pendingBadge.value = _pendingCount();
    _sub = TaskManager.instance.changes.listen((_) => _onManagerChange());
    mediaJumpRequest.addListener(_onMediaJump);
    globalBackRequest.addListener(_handleBackAction);
    _schedulePrerender();
  }

  void _handleBackAction() {
    if (TaskManager.instance.blackoutActive) return;
    if (AnchoredPopup.closeAnyOpen()) return;
    if (_dest == Dest.media && mediaInAuthorView.value) {
      if (FeedReturnSnapshot.pending) {
        final entries = FeedReturnSnapshot.entries!;
        final index = FeedReturnSnapshot.index;
        FeedReturnSnapshot.clear();
        Navigator.of(this.context, rootNavigator: true).push(
          glassPageRoute<void>(
              builder: (_) => MediaFeedPage(
                  entries: entries, initialIndex: index)),
        );
        return;
      }
      mediaExitAuthorRequest.value = true;
      return;
    }
    if (_dest != Dest.home) {
      _setDest(Dest.home);
      return;
    }
    SystemNavigator.pop();
  }

  /// 首帧后按帧空闲依次预渲染其余主页上下文，切页时直接切换已构建页面
  void _schedulePrerender() {
    final gen = ++_prerenderGen;
    WidgetsBinding.instance.addPostFrameCallback((_) => _prerenderNext(gen));
  }

  void _prerenderNext(int gen) {
    if (!mounted || gen != _prerenderGen) return;
    Dest? next;
    for (final d in Dest.values) {
      if (!_pageCache.containsKey(d)) {
        next = d;
        break;
      }
    }
    if (next == null) return;
    setState(() {
      _pageCache[next!] = _buildPage(next);
    });
    Future<void>.delayed(const Duration(milliseconds: 40), () {
      if (!mounted || gen != _prerenderGen) return;
      WidgetsBinding.instance.addPostFrameCallback((_) => _prerenderNext(gen));
    });
  }

  void _onGlassEffectPreview() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    globalBackRequest.removeListener(_handleBackAction);
    glassEffectPreview.removeListener(_onGlassEffectPreview);
    _sub?.cancel();
    _pendingBadge.dispose();
    mediaJumpRequest.removeListener(_onMediaJump);
    mediaAuthorJumpRequest.removeListener(_onAuthorJump);
    super.dispose();
  }

  int _pendingCount() {
    final s = TaskManager.instance.settings;
    return s.showPendingBadge
        ? TaskManager.instance.pendingCountFor(_current.id)
        : 0;
  }

  void _onManagerChange() {
    final pending = _pendingCount();
    if (pending != _pendingBadge.value) _pendingBadge.value = pending;
    final s = TaskManager.instance.settings;
    var glassChanged = false;
    if (s.glassColorPick != _lastGlassColorPick) {
      _lastGlassColorPick = s.glassColorPick;
      glassChanged = true;
    }
    if (s.glassEffect != _lastGlassEffect) {
      _lastGlassEffect = s.glassEffect;
      if (glassEffectPreview.value != s.glassEffect) {
        glassEffectPreview.value = s.glassEffect;
      }
      glassChanged = true;
    }
    if (glassChanged) {
      // 页面实例被缓存，玻璃参数变化时需要重建已访问页面（同一槽位保留 State）
      for (final d in _pageCache.keys.toList()) {
        _pageCache[d] = _buildPage(d);
      }
      if (mounted) setState(() {});
    }
    if (s.globalBackButton != _lastGlobalBackButton ||
        s.globalBackX != _lastGlobalBackX ||
        s.globalBackY != _lastGlobalBackY) {
      _lastGlobalBackButton = s.globalBackButton;
      _lastGlobalBackX = s.globalBackX;
      _lastGlobalBackY = s.globalBackY;
      globalBackConfig.value = GlobalBackConfig(
        enabled: s.globalBackButton,
        x: s.globalBackX,
        y: s.globalBackY,
      );
    }
  }

  void _onMediaJump() {
    if (mediaJumpRequest.value != null && _dest != Dest.media) {
      _go(Dest.media);
    }
  }

  void _onAuthorJump() {
    if (mediaAuthorJumpRequest.value != null && _dest != Dest.media) {
      _go(Dest.media);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleBackAction();
      },
      child: AppBackground(
        child: PageInset(
          top: MediaQuery.paddingOf(context).top,
          child: Stack(
            children: [
              Column(
                children: [
                  Expanded(
                    child: DockSpace(
                      bottom: _dockSpace,
                      child: _contentStack(),
                    ),
                  ),
                ],
              ),
              _floatingDock(context),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _clearHistoryConfirm() async {
    final ok = await showConfirmDialog(
      context,
      title: '清空历史',
      content: '清空当前平台「${PlatformId.label(_current.id)}」的下载记录，不删除已下载的文件。',
      confirmLabel: '清空',
      destructive: true,
    );
    if (ok) {
      await runWithGlassLoading(
        context,
        () => TaskManager.instance.clearHistoryFor(_current.id),
        label: '正在清空下载记录',
      );
    }
  }

  Widget _buildPage(Dest d) {
    switch (d) {
      case Dest.home:
        return FuncView(
          plat: _current,
          onPlatformChanged: (id) {
            if (id == _current.id) return;
            TaskManager.instance.pausePlatform(_current.id);
            setState(
                () => _current = PlatformUI.all.firstWhere((x) => x.id == id));
            _pendingBadge.value = _pendingCount();
            _schedulePrerender();
          },
          onOpenSettings: () => _go(Dest.settings),
        );
      case Dest.progress:
        return DownloadsView(platform: _current.id);
      case Dest.history:
        return _PaddedView(
          bodyPadding: EdgeInsets.zero,
          actions: [
            CompactIconButton(
              icon: Icons.playlist_remove,
              tooltip: '清空记录',
              glass: false,
              onPressed: _clearHistoryConfirm,
            ),
          ],
          child: HistoryListView(platform: _current.id),
        );
      case Dest.media:
        return MediaLibraryView(platform: _current.id);
      case Dest.settings:
        return _PaddedView(
          title: '设置',
          narrowBack: true,
          onNarrowBack: () => _go(Dest.home),
          child: const SettingsView(),
        );
    }
  }

  List<Widget> _pages() {
    if (_pagePlatform != _current.id) {
      _pagePlatform = _current.id;
      _pageCache.clear();
    }
    _pageCache.putIfAbsent(_dest, () => _buildPage(_dest));
    return [
      for (final d in Dest.values)
        _pageCache[d] == null
            ? const SizedBox.shrink()
            : RepaintBoundary(
                child: TickerMode(
                  enabled: d == _dest,
                  child: _pageCache[d]!,
                ),
              ),
    ];
  }

  Widget _contentStack() {
    return IndexedStack(
      key: _pagesKey,
      index: _dest.index,
      children: _pages(),
    );
  }

  Widget _floatingDock(BuildContext context) {
    return Positioned(
      left: 18,
      right: 18,
      bottom: _dockBottomInset(context),
      child: ValueListenableBuilder<int>(
        valueListenable: _pendingBadge,
        builder: (context, badge, _) => _LiquidDock(
          selectedIndex: _dest.index < 4 ? _dest.index : -1,
          badge: badge,
          onTap: _selectDockTab,
        ),
      ),
    );
  }

  void _selectDockTab(int index) {
    if (_dest.index == index) {
      pageTopNotifier.request(Dest.values[index]);
      return;
    }
    _setDest(Dest.values[index]);
  }

  void _setDest(Dest d) {
    if (_dest == d) return;
    currentDest.value = d;
    setState(() => _dest = d);
  }

  void _go(Dest d) {
    _setDest(d);
  }
}


class _LiquidDock extends StatefulWidget {
  const _LiquidDock({
    required this.selectedIndex,
    required this.badge,
    required this.onTap,
  });

  final int selectedIndex;
  final int badge;
  final void Function(int index) onTap;

  @override
  State<_LiquidDock> createState() => _LiquidDockState();
}

class _LiquidDockState extends State<_LiquidDock> {
  static const _dockHeight = kGlassDockHeight;
  static const _itemCount = 4;

  bool _pressing = false;
  int? _pointer;
  double _pressX = 0;
  void _onPointerDown(PointerDownEvent e) {
    if (_pressing) return;
    setState(() {
      _pointer = e.pointer;
      _pressX = e.localPosition.dx.clamp(0.0, double.infinity);
      _pressing = true;
    });
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (_pointer != e.pointer) return;
    setState(() => _pressX = e.localPosition.dx.clamp(0.0, double.infinity));
  }

  void _onPointerEnd(PointerEvent e, {required bool commit}) {
    if (_pointer != e.pointer) return;
    final itemW = _lastItemWidth;
    final idx = (_pressX / itemW).floor().clamp(0, _itemCount - 1);
    setState(() {
      _pointer = null;
      _pressing = false;
    });
    if (commit) widget.onTap(idx);
  }

  double _lastItemWidth = 1;

  @override
  Widget build(BuildContext context) {
    final spec = GlassSpec.of(context);
    final darkBg = spec.darkBg;
    final opacity = spec.opacity;
    return SizedBox(
      height: _dockHeight,
      child: GlassSurface(
        shape: GlassShape.pill,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        child: Material(
          type: MaterialType.transparency,
          child: LayoutBuilder(
            builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final innerH = constraints.maxHeight;
                  final itemW = width / _itemCount;
                  _lastItemWidth = itemW;
                  final pressed = _pressing;
                  final pressX = _pressX.clamp(0.0, width);
                  final hovered = pressed
                      ? (pressX / itemW).floor().clamp(0, _itemCount - 1)
                      : -1;
                  final selIdx = widget.selectedIndex;
                  final normalW = itemW - 6;
                  final bigW = normalW * 1.15;
                  final bigH = innerH * 1.12;
                  double indLeft;
                  double indTop;
                  double indW;
                  double indH;
                  if (pressed) {
                    final centerX =
                        pressX.clamp(bigW / 2, width - bigW / 2);
                    indW = bigW;
                    indH = bigH;
                    indTop = (innerH - bigH) / 2;
                    indLeft = centerX - bigW / 2;
                  } else {
                    final idx = selIdx >= 0 ? selIdx : 0;
                    indW = normalW;
                    indH = innerH;
                    indTop = 0;
                    indLeft = idx * itemW + 3;
                  }
                  final fillColor = Colors.white.withValues(
                      alpha: darkBg
                          ? 0.10 + opacity * 0.16
                          : 0.16 + opacity * 0.30);
                  final borderColor = Colors.white.withValues(
                      alpha: darkBg ? 0.28 : 0.72);
                  return Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: _onPointerDown,
                    onPointerMove: _onPointerMove,
                    onPointerUp: (e) => _onPointerEnd(e, commit: true),
                    onPointerCancel: (e) => _onPointerEnd(e, commit: false),
                    child: Stack(
                      fit: StackFit.expand,
                      clipBehavior: Clip.none,
                      children: [
                        AnimatedPositioned(
                          duration: pressed
                              ? const Duration(milliseconds: 90)
                              : const Duration(milliseconds: 320),
                          curve: pressed
                              ? Curves.easeOutCubic
                              : Curves.easeOutBack,
                          left: indLeft,
                          top: indTop,
                          width: indW,
                          height: indH,
                          child: IgnorePointer(
                            child: AnimatedOpacity(
                              duration: AppMotion.fast,
                              opacity: (pressed || selIdx >= 0) ? 1 : 0,
                              child: AnimatedContainer(
                                duration: AppMotion.layerOut,
                                curve: Curves.easeOutCubic,
                                decoration: NoGlass.decoration(
                                  radius: pressed ? bigH / 2 : innerH / 2,
                                  color: fillColor,
                                  borderColor: borderColor,
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                          alpha: darkBg
                                              ? .26
                                              : (pressed ? .16 : .10)),
                                      blurRadius: pressed ? 16 : 10,
                                      offset: const Offset(0, 3),
                                      spreadRadius: -2,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _dockItem(context,
                                icon: Icons.home_outlined,
                                activeIcon: Icons.home,
                                label: '首页',
                                index: Dest.home.index,
                                pressed: pressed,
                                hovered: hovered == Dest.home.index),
                            _dockItem(context,
                                icon: Icons.download_outlined,
                                activeIcon: Icons.download,
                                label: '下载进度',
                                index: Dest.progress.index,
                                badge: widget.badge,
                                pressed: pressed,
                                hovered: hovered == Dest.progress.index),
                            _dockItem(context,
                                icon: Icons.history_outlined,
                                activeIcon: Icons.history,
                                label: '下载记录',
                                index: Dest.history.index,
                                pressed: pressed,
                                hovered: hovered == Dest.history.index),
                            _dockItem(context,
                                icon: Icons.perm_media_outlined,
                                label: '媒体库',
                                index: Dest.media.index,
                                pressed: pressed,
                                hovered: hovered == Dest.media.index),
                          ],
                        ),
                      ],
                    ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _dockItem(BuildContext context,
      {required IconData icon,
      IconData? activeIcon,
      required String label,
      required int index,
      required bool pressed,
      required bool hovered,
      int badge = 0}) {
    final scheme = Theme.of(context).colorScheme;
    final darkBg = GlassSpec.of(context).darkBg;
    final sel = widget.selectedIndex == index;
    final active = hovered || (!pressed && sel);
    final itemColor = active
        ? scheme.primary
        : (darkBg
            ? Colors.white.withValues(alpha: .92)
            : scheme.onSurface.withValues(alpha: .88));
    return Expanded(
      child: AnimatedScale(
        scale: hovered ? kGlassPressScale : 1.0,
        duration: hovered ? kGlassPressInDuration : kGlassPressOutDuration,
        curve: hovered ? kGlassPressInCurve : kGlassPressOutCurve,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              CountBadge(
                count: badge,
                child: Icon(sel ? (activeIcon ?? icon) : icon,
                    size: 20, color: itemColor),
              ),
              const SizedBox(height: 1),
              Text(label,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.2,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    color: itemColor,
                  )),
            ],
          ),
        ),
      ),
    );
  }
}

class _PaddedView extends StatelessWidget {
  const _PaddedView({
    this.title,
    required this.child,
    this.actions,
    this.narrowBack = false,
    this.onNarrowBack,
    this.bodyPadding = EdgeInsets.zero,
  });

  final String? title;
  final Widget child;
  final List<Widget>? actions;
  final bool narrowBack;
  final VoidCallback? onNarrowBack;

  final EdgeInsetsGeometry bodyPadding;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        automaticallyImplyLeading: false,
        centerTitle: false,
        leading: narrowBack
            ? GlassBackButton(onPressed: onNarrowBack)
            : null,
        title: title == null
            ? null
            : GlassTitle(
                child: Text(title!,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w600)),
              ),
        actions: actions == null || actions!.isEmpty
            ? null
            : [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: GlassToolbar(children: actions!),
                ),
              ],
      ),
      body: Padding(
        padding: bodyPadding,
        child: child,
      ),
    );
  }
}
