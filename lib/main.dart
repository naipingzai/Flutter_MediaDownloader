import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'core/storage.dart';
import 'core/task_manager.dart';
import 'ui/background.dart';
import 'ui/blackout.dart';
import 'ui/bootstrap_error.dart';
import 'ui/glass/glass_components.dart';
import 'ui/page_nav.dart';
import 'ui/pages/main_page.dart';
import 'ui/theme.dart';

// 全局异常落盘 app.log；构建期异常显示错误面板
void _logError(String tag, Object error, [StackTrace? stack]) {
  try {
    Storage.instance.log(tag, '$error\n${stack ?? ''}');
  } catch (_) {}
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterError.onError = (details) =>
      _logError('UI', details.exception, details.stack);
  WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
    _logError('ASYNC', error, stack);
    return true;
  };
  ErrorWidget.builder = (details) {
    _logError('BUILD', details.exception, details.stack);
    return _GracefulErrorPanel(summary: '${details.exception}');
  };
  try {
    MediaKit.ensureInitialized();
  } catch (_) {}
  String? bootstrapError;
  try {
    await bootstrapCore();
  } catch (e) {
    bootstrapError = e.toString();
  }
  if (bootstrapError != null) {
    runApp(BootstrapErrorApp(message: bootstrapError));
    return;
  }
  AppBackgroundStore.instance.ensureInitialized();
  PaintingBinding.instance.imageCache
    ..maximumSize = 2000
    ..maximumSizeBytes = 256 << 20;
  runApp(const MediaDownloaderApp());
}

class _GracefulErrorPanel extends StatelessWidget {
  const _GracefulErrorPanel({required this.summary});

  final String summary;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF17171C),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline, size: 40, color: Color(0xFF8A8A96)),
          const SizedBox(height: 12),
          const Text('页面加载异常', style: TextStyle(fontSize: 15)),
          const SizedBox(height: 6),
          Text(
            summary.length > 200 ? '${summary.substring(0, 200)}…' : summary,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: Color(0xFF8A8A96)),
          ),
        ],
      ),
    );
  }
}

class MediaDownloaderApp extends StatefulWidget {
  const MediaDownloaderApp({super.key});

  @override
  State<MediaDownloaderApp> createState() => _MediaDownloaderAppState();
}

class _MediaDownloaderAppState extends State<MediaDownloaderApp>
    with WidgetsBindingObserver {
  late bool _darkBg;
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  void _handleGlobalBack() {
    final nav = _navigatorKey.currentState;
    if (nav != null && nav.canPop()) {
      nav.maybePop();
      return;
    }
    globalBackRequest.value++;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final store = AppBackgroundStore.instance;
    store.ensureInitialized();
    _darkBg = store.dark;
    store.addListener(_onBackgroundChanged);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 退后台/被回收前立即落盘下载条目，避免 debounce 期间进程被杀丢任务
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(TaskManager.instance.flushItemsState());
    }
  }

  void _onBackgroundChanged() {
    final dark = AppBackgroundStore.instance.dark;
    if (dark != _darkBg && mounted) setState(() => _darkBg = dark);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppBackgroundStore.instance.removeListener(_onBackgroundChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MediaDownloader',
      navigatorKey: _navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.build(dark: _darkBg),
      scrollBehavior: const MaterialScrollBehavior().copyWith(
        overscroll: false,
      ),
      home: const MainPage(),
      builder: (context, child) => LayoutBuilder(
        builder: (context, constraints) => Stack(
          fit: StackFit.expand,
          children: [
            child ?? const SizedBox.shrink(),
            _GlobalBackButtonLayer(
              constraints: constraints,
              onBack: _handleGlobalBack,
            ),
            const BlackoutOverlay(),
          ],
        ),
      ),
    );
  }
}

/// 全平台全局液态玻璃返回按钮：配置显隐，支持拖动自定义位置
class _GlobalBackButtonLayer extends StatefulWidget {
  const _GlobalBackButtonLayer({
    required this.constraints,
    required this.onBack,
  });

  final BoxConstraints constraints;
  final VoidCallback onBack;

  @override
  State<_GlobalBackButtonLayer> createState() => _GlobalBackButtonLayerState();
}

class _GlobalBackButtonLayerState extends State<_GlobalBackButtonLayer> {
  static const double _btnSize = 42;
  Offset? _dragTopLeft;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<GlobalBackConfig>(
      valueListenable: globalBackConfig,
      builder: (context, cfg, _) {
        return ValueListenableBuilder<bool>(
          valueListenable: globalBackVisible,
          builder: (context, visible, _) {
            if (!cfg.enabled || !visible) return const SizedBox.shrink();
            final padding = MediaQuery.paddingOf(context);
            final w = widget.constraints.maxWidth;
            final h = widget.constraints.maxHeight;
            var maxLeft = w - _btnSize;
            if (maxLeft < 0) maxLeft = 0;
            var maxTop = h - _btnSize - padding.bottom;
            if (maxTop < padding.top) maxTop = padding.top;
            double left;
            double top;
            if (_dragTopLeft != null) {
              left = _dragTopLeft!.dx;
              top = _dragTopLeft!.dy;
            } else if (cfg.x >= 0 && cfg.y >= 0) {
              left = cfg.x.clamp(0.0, 1.0) * maxLeft;
              top = padding.top +
                  cfg.y.clamp(0.0, 1.0) * (maxTop - padding.top);
            } else {
              left = maxLeft - 12;
              top = maxTop - 84;
            }
            left = left.clamp(0.0, maxLeft).toDouble();
            top = top.clamp(padding.top, maxTop).toDouble();
            return Positioned(
              left: left,
              top: top,
              child: _GlobalBackButton(
                onTap: widget.onBack,
                onDragStart: () =>
                    setState(() => _dragTopLeft = Offset(left, top)),
                onDragUpdate: (delta) {
                  final cur = _dragTopLeft ?? Offset(left, top);
                  setState(() {
                    _dragTopLeft = Offset(
                      (cur.dx + delta.dx).clamp(0.0, maxLeft).toDouble(),
                      (cur.dy + delta.dy)
                          .clamp(padding.top, maxTop)
                          .toDouble(),
                    );
                  });
                },
                onDragEnd: () {
                  final pos = _dragTopLeft;
                  if (pos == null) return;
                  final nx = maxLeft <= 0 ? 0.0 : (pos.dx / maxLeft).clamp(0.0, 1.0);
                  final ny = maxTop <= padding.top
                      ? 0.0
                      : ((pos.dy - padding.top) /
                              (maxTop - padding.top))
                          .clamp(0.0, 1.0);
                  final s = TaskManager.instance.settings;
                  s.globalBackX = nx.toDouble();
                  s.globalBackY = ny.toDouble();
                  globalBackConfig.value = GlobalBackConfig(
                    enabled: s.globalBackButton,
                    x: s.globalBackX,
                    y: s.globalBackY,
                  );
                  unawaited(TaskManager.instance.updateSettings(s));
                  setState(() => _dragTopLeft = null);
                },
              ),
            );
          },
        );
      },
    );
  }
}

class _GlobalBackButton extends StatefulWidget {
  const _GlobalBackButton({
    required this.onTap,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  final VoidCallback onTap;
  final VoidCallback onDragStart;
  final ValueChanged<Offset> onDragUpdate;
  final VoidCallback onDragEnd;

  @override
  State<_GlobalBackButton> createState() => _GlobalBackButtonState();
}

class _GlobalBackButtonState extends State<_GlobalBackButton> {
  bool _pressed = false;

  void _press(bool v) {
    if (_pressed == v) return;
    setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: '返回',
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onTapDown: (_) => _press(true),
        onTapUp: (_) => _press(false),
        onTapCancel: () => _press(false),
        onPanStart: (_) {
          _press(true);
          widget.onDragStart();
        },
        onPanUpdate: (d) => widget.onDragUpdate(d.delta),
        onPanEnd: (_) {
          _press(false);
          widget.onDragEnd();
        },
        onPanCancel: () {
          _press(false);
          widget.onDragEnd();
        },
        child: AnimatedScale(
          scale: _pressed ? kGlassPressScale : 1.0,
          duration: _pressed ? kGlassPressInDuration : kGlassPressOutDuration,
          curve: _pressed ? kGlassPressInCurve : kGlassPressOutCurve,
          child: SizedBox(
            width: 42,
            height: 42,
            child: GlassSurface(
              shape: GlassShape.pill,
              padding: const EdgeInsets.all(3),
              child: Center(
                child: Icon(
                  Icons.arrow_back,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
