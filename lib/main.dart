import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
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
      builder: (context, child) => Stack(
        fit: StackFit.expand,
        children: [
          child ?? const SizedBox.shrink(),
          if (defaultTargetPlatform == TargetPlatform.iOS)
            ValueListenableBuilder<bool>(
              valueListenable: globalBackVisible,
              builder: (context, visible, _) {
                if (!visible) return const SizedBox.shrink();
                return Positioned(
                  right: 12,
                  bottom: 84 + MediaQuery.paddingOf(context).bottom,
                  child: _GlobalBackButton(onTap: _handleGlobalBack),
                );
              },
            ),
          const BlackoutOverlay(),
        ],
      ),
    );
  }
}

/// 苹果平台全局右下角液态玻璃返回按钮
class _GlobalBackButton extends StatelessWidget {
  const _GlobalBackButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: '返回',
      button: true,
      child: SizedBox(
        width: 42,
        height: 42,
        child: GlassSurface(
          shape: GlassShape.pill,
          padding: const EdgeInsets.all(3),
          child: GlassTap(
            onTap: onTap,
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
    );
  }
}
