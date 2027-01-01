import 'package:flutter/material.dart';

enum Dest { home, progress, history, media, settings }

/// 当前底部主页（供常驻页面按需响应激活状态，避免切页时整棵页面重建）
final ValueNotifier<Dest> currentDest = ValueNotifier(Dest.home);

/// 液态玻璃强度实时预览（设置页拖动时同步刷新底栏等常驻玻璃）
final ValueNotifier<int> glassEffectPreview = ValueNotifier<int>(20);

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
    transitionDuration: const Duration(milliseconds: 240),
    reverseTransitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (context, animation, secondaryAnimation) => builder(context),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final curved = animation.drive(
        CurveTween(curve: Curves.easeOutCubic),
      );
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      );
    },
  );
}
