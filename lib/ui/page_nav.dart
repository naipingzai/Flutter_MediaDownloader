import 'package:flutter/material.dart';

import 'motion.dart';

enum Dest { home, progress, history, media, settings }

/// 当前底部主页（供常驻页面按需响应激活状态，避免切页时整棵页面重建）
final ValueNotifier<Dest> currentDest = ValueNotifier(Dest.home);

/// 液态玻璃强度实时预览（设置页拖动时同步刷新底栏等常驻玻璃）
final ValueNotifier<int> glassEffectPreview = ValueNotifier<int>(20);

/// 全局返回请求（右下角返回按钮在根路由无路由可退时转发给主页面处理）
final ValueNotifier<int> globalBackRequest = ValueNotifier<int>(0);

/// 全局返回按钮显隐（全屏/纯净模式等隐藏）
final ValueNotifier<bool> globalBackVisible = ValueNotifier<bool>(true);

class GlobalBackConfig {
  const GlobalBackConfig({
    this.enabled = true,
    this.x = -1,
    this.y = -1,
  });

  final bool enabled;
  final double x;
  final double y;
}

/// 全局返回按钮配置（全平台显示开关 + 自定义归一化位置）
final ValueNotifier<GlobalBackConfig> globalBackConfig =
    ValueNotifier<GlobalBackConfig>(const GlobalBackConfig());

class PageTopNotifier extends ChangeNotifier {
  Dest? page;

  void request(Dest target) {
    page = target;
    notifyListeners();
  }
}

final pageTopNotifier = PageTopNotifier();

void scrollControllerToTop(ScrollController controller) {
  if (!controller.hasClients) return;
  controller.animateTo(
    0,
    duration: const Duration(milliseconds: 250),
    curve: Curves.easeOut,
  );
}

Route<T> glassPageRoute<T>({required WidgetBuilder builder}) {
  return PageRouteBuilder<T>(
    transitionDuration: AppMotion.pageIn,
    reverseTransitionDuration: AppMotion.pageOut,
    pageBuilder: (context, animation, secondaryAnimation) => builder(context),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      return _GlassSnapshotSlide(animation: animation, child: child);
    },
  );
}

/// 路由切换动画使用快照预渲染：动画期间对页面拍一次快照并平移快照层，
/// 避免玻璃 BackdropFilter 每帧随页面位移重新模糊导致切入/退出卡顿；
/// 动画结束后恢复实时页面。
class _GlassSnapshotSlide extends StatefulWidget {
  const _GlassSnapshotSlide({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  State<_GlassSnapshotSlide> createState() => _GlassSnapshotSlideState();
}

class _GlassSnapshotSlideState extends State<_GlassSnapshotSlide> {
  late final SnapshotController _snap =
      SnapshotController(allowSnapshotting: true);

  @override
  void initState() {
    super.initState();
    widget.animation.addStatusListener(_onStatus);
  }

  @override
  void didUpdateWidget(covariant _GlassSnapshotSlide oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      oldWidget.animation.removeStatusListener(_onStatus);
      widget.animation.addStatusListener(_onStatus);
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.forward ||
        status == AnimationStatus.reverse) {
      if (!_snap.allowSnapshotting) {
        _snap.allowSnapshotting = true;
        _snap.clear();
      }
    } else if (status == AnimationStatus.completed ||
        status == AnimationStatus.dismissed) {
      if (_snap.allowSnapshotting) _snap.allowSnapshotting = false;
    }
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_onStatus);
    _snap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curved = widget.animation.drive(
      CurveTween(curve: AppMotion.ease),
    );
    return SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(1, 0),
        end: Offset.zero,
      ).animate(curved),
      child: SnapshotWidget(
        controller: _snap,
        mode: SnapshotMode.permissive,
        child: widget.child,
      ),
    );
  }
}
