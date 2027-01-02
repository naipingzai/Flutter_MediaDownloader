import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'video_meta.dart';

/// 视频真实首帧封面：平台接口下发的 cover 图常被裁成 9:16 或根本不是首帧，
/// 这里直接解码本地视频首帧，按视频原比例生成并持久化，供瀑布流/详情页使用。
class VideoPoster {
  VideoPoster._();

  static const _channel = MethodChannel('media_downloader/video_poster');
  static final Map<String, Future<Uint8List?>> _pending = {};

  static bool get _nativeSupported => Platform.isAndroid || Platform.isIOS;

  static File posterFile(File video) =>
      File('${video.parent.path}/video_poster.jpg');

  static Future<Uint8List?> forVideo(File video) {
    final key = video.path;
    final hit = VideoMeta.cachedCover(key);
    if (hit != null) return Future.value(hit);
    final pending = _pending[key];
    if (pending != null) return pending;
    final fut = _load(key, video).whenComplete(() => _pending.remove(key));
    _pending[key] = fut;
    return fut;
  }

  /// 保存已有帧（如播放器截图）为视频封面
  static Future<Uint8List?> store(File video, Uint8List bytes) async {
    if (bytes.isEmpty) return null;
    VideoMeta.cacheCover(video.path, bytes);
    try {
      await posterFile(video).writeAsBytes(bytes, flush: true);
    } catch (_) {}
    return bytes;
  }

  static Future<Uint8List?> _load(String key, File video) async {
    try {
      final file = posterFile(video);
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        if (bytes.isNotEmpty && !await VideoMeta.isAllBlackFrame(bytes)) {
          VideoMeta.cacheCover(key, bytes);
          return bytes;
        }
      }
      if (!_nativeSupported) return null;
      for (final ms in const [0, 350, 900, 1800]) {
        final bytes = await _nativeFrame(key, ms);
        if (bytes == null || bytes.isEmpty) continue;
        if (await VideoMeta.isAllBlackFrame(bytes)) continue;
        VideoMeta.cacheCover(key, bytes);
        try {
          await file.writeAsBytes(bytes, flush: true);
        } catch (_) {}
        return bytes;
      }
    } catch (_) {}
    return null;
  }

  static Future<Uint8List?> _nativeFrame(String path, int timeMs) async {
    try {
      return await _channel.invokeMethod<Uint8List>('firstFrame', {
        'path': path,
        'timeMs': timeMs,
      });
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } catch (_) {
      return null;
    }
  }
}
