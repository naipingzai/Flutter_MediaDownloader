import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui show Image, instantiateImageCodec;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models.dart';
import '../../core/storage.dart';
import '../../core/task_manager.dart';
import 'downloads_page.dart';
import 'func_page.dart';
import 'history_page.dart';
import 'media_page.dart';
import '../media_models.dart';
import 'media_feed.dart';
import '../platforms.dart';
import 'settings_page.dart';
import '../popups/anchored_popup.dart';
import '../widgets.dart';

enum Dest { home, progress, history, media, settings }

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

  ui.Image? _bgUiImage;
  String? _bgLoadedPath;

  static const _dockHeight = 58.0;
  static const _dockBottom = 12.0;

  double get _dockSpace =>
      _dockHeight + _dockBottom + 4 + MediaQuery.paddingOf(context).bottom;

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
    _sub = TaskManager.instance.changes.listen((_) {
      if (mounted) {
        setState(() {});
        _loadBgImage(); // 设置里换了背景图时重载
      }
    });
    mediaJumpRequest.addListener(_onMediaJump);
    _loadBgImage();
  }

  @override
  void dispose() {
    _sub?.cancel();
    mediaJumpRequest.removeListener(_onMediaJump);
    mediaAuthorJumpRequest.removeListener(_onAuthorJump);
    super.dispose();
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

  Color get _bgColor {
    final bg = TaskManager.instance.settings.background;
    return BackgroundPreset
        .colors[bg.clamp(0, BackgroundPreset.colors.length - 1)];
  }

  Future<void> _loadBgImage() async {
    final path = TaskManager.instance.settings.bgImagePath;
    if (path.isEmpty) {
      if (_bgLoadedPath != null && mounted) {
        setState(() {
          _bgLoadedPath = null;
          _bgUiImage = null;
        });
      }
      return;
    }
    if (path == _bgLoadedPath) return;
    _bgLoadedPath = path;
    final f = File(path);
    if (!f.existsSync()) return;
    try {
      final bytes = await f.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 1280);
      final frame = await codec.getNextFrame();
      if (mounted && _bgLoadedPath == path) {
        setState(() => _bgUiImage = frame.image);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (AnchoredPopup.closeAnyOpen()) return;
        if (_dest == Dest.media && mediaInAuthorView.value) {
          if (FeedReturnSnapshot.pending) {
            final entries = FeedReturnSnapshot.entries!;
            final index = FeedReturnSnapshot.index;
            FeedReturnSnapshot.clear();
            Navigator.of(this.context, rootNavigator: true).push(
              MaterialPageRoute<void>(
                  builder: (_) => MediaFeedPage(
                      entries: entries, initialIndex: index)),
            );
            return;
          }
          mediaExitAuthorRequest.value = true;
          return;
        }
        if (_dest != Dest.home) {
          setState(() => _dest = Dest.home);
          return;
        }
        SystemNavigator.pop();
      },
      child: Container(
        color: _bgColor,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_bgUiImage != null)
              Positioned.fill(
                child: RawImage(
                  image: _bgUiImage,
                  fit: BoxFit.cover,
                  alignment: Alignment.center,
                ),
              ),
            SafeArea(
              top: true,
              bottom: false,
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
          ],
        ),
      ),
    );
  }

  Future<void> _clearHistoryConfirm() async {
    final ok = await showConfirmDialog(
      context,
      title: '清空历史',
      content: '不删除已下载的文件。',
      confirmLabel: '清空',
      destructive: true,
    );
    if (ok) {
      await Storage.instance.clearHistory();
      TaskManager.instance.notifyChanges();
    }
  }

  List<Widget> _pages() {
    return [
      FuncView(
        plat: _current,
        onPlatformChanged: (id) {
          if (id == _current.id) return;
          TaskManager.instance.pausePlatform(_current.id);
          setState(
              () => _current = PlatformUI.all.firstWhere((x) => x.id == id));
        },
        onOpenSettings: () => _go(Dest.settings),
      ),
      DownloadsView(platform: _current.id),
      _PaddedView(
        title: '下载记录',
        bodyPadding: const EdgeInsets.only(bottom: 16),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: CompactIconButton(
              icon: Icons.playlist_remove,
              tooltip: '清空记录',
              onPressed: _clearHistoryConfirm,
            ),
          ),
        ],
        child: HistoryListView(),
      ),
      MediaLibraryView(platform: _current.id, active: _dest == Dest.media),
      _PaddedView(
        title: '设置',
        narrowBack: true,
        onNarrowBack: () => _go(Dest.home),
        child: SettingsView(),
      ),
    ];
  }

  Widget _contentStack() {
    final pages = _pages();
    return IndexedStack(
      key: _pagesKey,
      index: _dest.index,
      children: [
        for (var i = 0; i < pages.length; i++)
          _AnimatedPage(active: _dest.index == i, child: pages[i]),
      ],
    );
  }

  Widget _floatingDock(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Positioned(
      left: 20,
      right: 20,
      bottom: _dockBottom + MediaQuery.paddingOf(context).bottom,
      child: Container(
        decoration: BoxDecoration(
          color: Theme.of(context).cardColor.withValues(alpha: .78),
          borderRadius: BorderRadius.circular(_dockHeight / 2),
          border: Border.all(color: scheme.outlineVariant),
        ),
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            _dockItem(context,
                icon: Icons.home_outlined,
                activeIcon: Icons.home,
                label: '首页',
                index: Dest.home.index),
            _dockItem(context,
                icon: Icons.download_outlined,
                activeIcon: Icons.download,
                label: '下载进度',
                index: Dest.progress.index,
                badge: TaskManager
                        .instance.settings.showPendingBadge
                    ? TaskManager.instance.pendingCountFor(_current.id)
                    : 0),
            _dockItem(context,
                icon: Icons.history_outlined,
                activeIcon: Icons.history,
                label: '下载记录',
                index: Dest.history.index),
            _dockItem(context,
                icon: Icons.perm_media_outlined,
                label: '媒体库',
                index: Dest.media.index),
          ],
        ),
      ),
    );
  }

  Widget _dockItem(BuildContext context,
      {required IconData icon,
      IconData? activeIcon,
      required String label,
      required int index,
      int badge = 0}) {
    final scheme = Theme.of(context).colorScheme;
    final sel = _dest.index == index;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        child: Material(
          color: sel
              ? scheme.primary.withValues(alpha: kTapAlpha)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(_dockHeight / 2 - 8),
          child: InkWell(
            borderRadius: BorderRadius.circular(_dockHeight / 2 - 8),
            onTap: () {
              setState(() => _dest = Dest.values[index]);
            },
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CountBadge(
                    count: badge,
                    child: Icon(sel ? (activeIcon ?? icon) : icon,
                        size: 20,
                        color:
                            sel ? scheme.primary : scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 1),
                  Text(label,
                      style: TextStyle(
                          fontSize: 11,
                          height: 1.2,
                          color: sel
                              ? scheme.primary
                              : scheme.onSurfaceVariant)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _go(Dest d) {
    setState(() => _dest = d);
  }
}

class _AnimatedPage extends StatelessWidget {
  const _AnimatedPage({required this.active, required this.child});

  final bool active;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: active ? 1 : 0,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      child: AnimatedSlide(
        offset: active ? Offset.zero : const Offset(0, 0.02),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        child: child,
      ),
    );
  }
}

class _PaddedView extends StatelessWidget {
  const _PaddedView({
    required this.title,
    required this.child,
    this.actions,
    this.narrowBack = false,
    this.onNarrowBack,
    this.bodyPadding = const EdgeInsets.fromLTRB(8, 0, 8, 16),
  });

  final String title;
  final Widget child;
  final List<Widget>? actions;
  final bool narrowBack;
  final VoidCallback? onNarrowBack;

  final EdgeInsetsGeometry bodyPadding;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        automaticallyImplyLeading: false,
        centerTitle: false,
        leading: narrowBack
            ? CompactIconButton(
                icon: Icons.arrow_back,
                tooltip: '返回',
                onPressed: onNarrowBack)
            : null,
        title: Text(title,
            style:
                const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        actions: actions,
      ),
      body: Padding(
        padding: bodyPadding,
        child: child,
      ),
    );
  }
}
