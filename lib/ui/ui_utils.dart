import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 所有主页/详情页统一的页面左右边距
const double kPageMargin = 12;

/// 全屏查看媒体时隐藏/恢复系统状态栏与导航栏（不改变屏幕方向）
Future<void> setImmersiveSystemUi(bool immersive) async {
  try {
    if (immersive) {
      await SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: const <SystemUiOverlay>[],
      );
    } else {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  } catch (_) {}
}

class DockSpace extends InheritedWidget {
  const DockSpace({super.key, required this.bottom, required super.child});

  final double bottom;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DockSpace>()?.bottom ?? 0;

  @override
  bool updateShouldNotify(DockSpace oldWidget) => oldWidget.bottom != bottom;
}

/// 页面顶部状态栏高度：页面内嵌 Scaffold 会移除 MediaQuery top padding，统一由主页面传入
class PageInset extends InheritedWidget {
  const PageInset({super.key, required this.top, required super.child});

  final double top;

  static double topOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PageInset>()?.top ??
      MediaQuery.paddingOf(context).top;

  @override
  bool updateShouldNotify(PageInset oldWidget) => oldWidget.top != top;
}

String formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = bytes.toDouble();
  var u = 0;
  while (v >= 1024 && u < units.length - 1) {
    v /= 1024;
    u++;
  }
  return u == 0 ? '${v.toStringAsFixed(0)} B' : '${v.toStringAsFixed(1)} ${units[u]}';
}
