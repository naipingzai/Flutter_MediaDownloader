import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';

class MediaExportResult {
  const MediaExportResult({
    required this.ok,
    this.cancelled = false,
    this.count = 0,
    this.dir = '',
    this.error = '',
  });

  final bool ok;
  final bool cancelled;
  final int count;
  final String dir;
  final String error;
}

/// 将原始媒体文件导出到系统文件目录：
/// Android / iOS 走原生系统目录选择器，桌面端使用系统目录选择框后复制文件。
class MediaExporter {
  MediaExporter._();

  static const _channel = MethodChannel('media_downloader/background');

  static Future<MediaExportResult> export(List<File> files) async {
    final sources = [for (final f in files) if (f.path.isNotEmpty) f];
    if (sources.isEmpty) {
      return const MediaExportResult(ok: false, error: '没有可导出的媒体文件');
    }
    if (Platform.isAndroid || Platform.isIOS) {
      return _exportNative(sources);
    }
    return _exportDesktop(sources);
  }

  static Future<MediaExportResult> _exportNative(List<File> files) async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>(
        'exportFiles',
        {'paths': [for (final f in files) f.path]},
      );
      final m = res ?? const <Object?, Object?>{};
      return MediaExportResult(
        ok: m['ok'] == true,
        cancelled: m['cancelled'] == true,
        count: (m['count'] as num?)?.toInt() ?? 0,
        dir: m['dir']?.toString() ?? '',
        error: m['error']?.toString() ?? '',
      );
    } catch (e) {
      return MediaExportResult(ok: false, error: e.toString());
    }
  }

  static Future<MediaExportResult> _exportDesktop(List<File> files) async {
    try {
      final dir = await getDirectoryPath(confirmButtonText: '导出到此目录');
      if (dir == null) {
        return const MediaExportResult(ok: false, cancelled: true);
      }
      final sep = Platform.pathSeparator;
      final base = dir.endsWith(sep) ? dir : '$dir$sep';
      var count = 0;
      for (final f in files) {
        if (!await f.exists()) continue;
        final name = f.path.split(Platform.pathSeparator).last;
        await f.copy('$base$name');
        count++;
      }
      if (count == 0) {
        return MediaExportResult(ok: false, dir: dir, error: '未找到可导出的媒体文件');
      }
      return MediaExportResult(ok: true, count: count, dir: dir);
    } catch (e) {
      return MediaExportResult(ok: false, error: e.toString());
    }
  }
}
