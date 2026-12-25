import 'dart:io';

import 'package:flutter/services.dart';

class BackgroundService {
  BackgroundService._();

  static const _channel = MethodChannel('media_downloader/background');
  static bool _running = false;
  static bool get isRunning => _running;

  static Future<void> setActive({required bool active, String text = ''}) async {
    if (!Platform.isAndroid) return;
    try {
      if (active) {
        await _channel
            .invokeMethod('start', {'text': text.isEmpty ? '下载进行中' : text});
        _running = true;
      } else if (_running) {
        await _channel.invokeMethod('stop');
        _running = false;
      }
    } catch (_) {
    }
  }

  static Future<void> update(String text) async {
    if (!Platform.isAndroid || !_running) return;
    try {
      await _channel.invokeMethod('update', {'text': text});
    } catch (_) {}
  }
}
