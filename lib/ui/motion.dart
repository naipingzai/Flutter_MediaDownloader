import 'package:flutter/animation.dart';

/// 全局 UI 动效统一令牌：页面、层级、弹窗与按压反馈共用同一套时长/曲线
class AppMotion {
  AppMotion._();

  static const Duration fast = Duration(milliseconds: 120);
  static const Duration normal = Duration(milliseconds: 180);
  static const Duration dialog = Duration(milliseconds: 120);
  static const Duration pageIn = Duration(milliseconds: 240);
  static const Duration pageOut = Duration(milliseconds: 200);
  static const Duration layerIn = Duration(milliseconds: 260);
  static const Duration layerOut = Duration(milliseconds: 220);
  static const Duration pressIn = Duration(milliseconds: 110);
  static const Duration pressOut = Duration(milliseconds: 230);

  static const Curve ease = Curves.easeOutCubic;
  static const Curve bounce = Curves.easeOutBack;

  static const double pressScale = 1.10;
  static const double pressScaleCard = 1.03;
}
