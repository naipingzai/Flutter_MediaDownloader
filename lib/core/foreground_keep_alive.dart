import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 前台保活：阻止系统自动息屏，并支持息屏显示（黑屏但应用继续运行）。
/// 平台实现均使用系统官方机制：
/// - Android：WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
/// - iOS：UIApplication.shared.isIdleTimerDisabled
/// - Windows：SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED)
/// - Linux：freedesktop ScreenSaver Inhibit / GNOME SessionManager Inhibit
class ForegroundKeepAlive extends ChangeNotifier {
  ForegroundKeepAlive._();

  static final ForegroundKeepAlive instance = ForegroundKeepAlive._();
  static const _channel = MethodChannel('media_downloader/foreground_keep_alive');

  bool get supported =>
      Platform.isAndroid ||
      Platform.isIOS ||
      Platform.isWindows ||
      Platform.isLinux;

  bool _enabled = false;
  bool _blackout = false;

  bool get enabled => _enabled;
  bool get blackout => _blackout;

  Future<bool> _invoke(String method, bool value) async {
    try {
      final r = await _channel.invokeMethod<bool>(method, {'enabled': value});
      return r ?? true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _setSystemUiMode(SystemUiMode mode) async {
    try {
      await SystemChrome.setEnabledSystemUIMode(mode);
    } catch (_) {}
  }

  Future<bool> setEnabled(bool value) async {
    if (!supported) {
      _enabled = false;
      _blackout = false;
      notifyListeners();
      return false;
    }
    if (!value) {
      _enabled = false;
      if (_blackout) {
        _blackout = false;
        await _setSystemUiMode(SystemUiMode.edgeToEdge);
        await _invoke('setBlackout', false);
      }
      await _invoke('setKeepScreenOn', false);
      notifyListeners();
      return true;
    }
    final ok = await _invoke('setKeepScreenOn', true);
    _enabled = ok;
    notifyListeners();
    return ok;
  }

  Future<bool> enterBlackout() async {
    if (!supported) return false;
    if (!_enabled) {
      final ok = await setEnabled(true);
      if (!ok) return false;
    }
    _blackout = true;
    notifyListeners();
    await _setSystemUiMode(SystemUiMode.immersiveSticky);
    await _invoke('setBlackout', true);
    return true;
  }

  Future<void> exitBlackout() async {
    if (!_blackout) return;
    _blackout = false;
    notifyListeners();
    await _setSystemUiMode(SystemUiMode.edgeToEdge);
    await _invoke('setBlackout', false);
  }
}
