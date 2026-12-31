import 'dart:io';

import 'package:flutter/services.dart';

/// 后台保活的实际生效状态（由原生侧回传，Android）
class KeepAliveStatus {
  final bool supported; // 当前平台是否支持保活（Android）
  final bool notification; // 通知权限（Android 13 以下恒为 true）
  final bool battery; // 忽略电池优化白名单
  final bool active; // 保活是否生效（Android 权限齐备即视为生效）

  const KeepAliveStatus({
    required this.supported,
    this.notification = true,
    this.battery = true,
    this.active = false,
  });

  bool get ok => supported && notification && battery && active;

  factory KeepAliveStatus.fromMap(Map<Object?, Object?>? m) => KeepAliveStatus(
        supported: m?['supported'] as bool? ?? false,
        notification: m?['notification'] as bool? ?? true,
        battery: m?['battery'] as bool? ?? true,
        active: m?['active'] as bool? ?? false,
      );

  /// 未生效时给用户的说明（列出缺失项），已生效时为空串
  String get failureReason {
    if (!supported) return '当前平台不支持后台保活';
    final missing = <String>[
      if (!notification) '通知权限',
      if (!battery) '电池优化白名单',
    ];
    return missing.isEmpty ? '' : '缺少：${missing.join('、')}';
  }
}

/// 后台保活（Android）：前台服务（常驻通知 + WakeLock/WifiLock），
/// 生命周期由原生侧实现，Dart 只做调用与状态回传。
/// iOS 无后台保活机制（下载仅前台进行，退后台会被系统挂起）。
class BackgroundService {
  BackgroundService._();

  static const _channel = MethodChannel('media_downloader/background');
  static bool _running = false;
  static KeepAliveStatus _keepAlive = const KeepAliveStatus(supported: false);

  static bool get isSupported => Platform.isAndroid;
  static bool get isRunning => _running;

  static bool get keepAliveActive => _keepAlive.ok;

  static Future<Map<Object?, Object?>?> _invoke(
    String method, [
    Map<String, Object?> args = const {},
  ]) async {
    if (!isSupported) return null;
    try {
      return await _channel.invokeMethod(method, args);
    } catch (_) {
      return null;
    }
  }

  /// 查询原生保活状态（不弹窗，不同步任何设置）
  static Future<KeepAliveStatus> queryKeepAlive() async {
    final r = await _invoke('checkKeepAlive');
    _keepAlive = KeepAliveStatus.fromMap(r);
    return _keepAlive;
  }

  /// 开启保活：Android 会依次弹通知权限、电池优化白名单的系统弹窗，
  /// 全部授权后启动前台服务。失败时返回原因，不抛异常。
  static Future<KeepAliveStatus> requestKeepAlive() async {
    final r = await _invoke('requestKeepAlive');
    _keepAlive = KeepAliveStatus.fromMap(r);
    if (_keepAlive.ok) _running = true;
    return _keepAlive;
  }

  /// 静默恢复保活（应用启动时调用）：已授权则直接拉起服务，不弹任何窗
  static Future<KeepAliveStatus> resumeKeepAlive() async {
    final r = await _invoke('resumeKeepAlive');
    _keepAlive = KeepAliveStatus.fromMap(r);
    if (_keepAlive.ok) _running = true;
    return _keepAlive;
  }

  /// 关闭保活：仅通知原生侧关闭意愿；
  /// 前台服务是否立刻停止由 TaskManager 决定（下载进行中则保留）
  static Future<void> disableKeepAlive() async {
    await _invoke('disableKeepAlive');
    _keepAlive = KeepAliveStatus(
      supported: isSupported,
      notification: _keepAlive.notification,
      battery: _keepAlive.battery,
      active: false,
    );
  }

  /// 启停前台服务（下载进行中调用；保活常驻由 resumeKeepAlive/requestKeepAlive 负责）
  static Future<void> setActive({required bool active, String text = ''}) async {
    if (!isSupported) return;
    try {
      if (active) {
        await _channel
            .invokeMethod('start', {'text': text.isEmpty ? '下载进行中' : text});
        _running = true;
      } else if (_running) {
        await _channel.invokeMethod('stop');
        _running = false;
      }
    } catch (_) {}
  }

  static Future<void> update(String text) async {
    if (!isSupported || !_running) return;
    try {
      await _channel.invokeMethod('update', {'text': text});
    } catch (_) {}
  }
}
