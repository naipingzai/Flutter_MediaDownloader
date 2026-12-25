import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import 'core/storage.dart';
import 'core/task_manager.dart';
import 'ui/bootstrap_error.dart';
import 'ui/pages/main_page.dart';
import 'ui/theme.dart';

// 全局异常统一落盘 app.log，任何构建期异常都渲染为友好提示，不出现灰屏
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
    String? baseDir;
    if (Platform.isAndroid) {
      final docs = await getApplicationDocumentsDirectory();
      baseDir = docs.path;
    }
    await bootstrapCore(baseDir: baseDir);
  } catch (e) {
    bootstrapError = e.toString();
  }
  if (bootstrapError != null) {
    runApp(BootstrapErrorApp(message: bootstrapError));
    return;
  }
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

class MediaDownloaderApp extends StatelessWidget {
  const MediaDownloaderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MediaDownloader',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.build(),
      scrollBehavior: const MaterialScrollBehavior().copyWith(
        overscroll: false,
      ),
      home: const MainPage(),
    );
  }
}
