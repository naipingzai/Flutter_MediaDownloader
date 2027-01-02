import 'dart:ui' as ui show ImageFilter;

import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';

import '../../core/task_manager.dart';
import '../background.dart';
import '../motion.dart';

const int kGlassTransparency = 80; // 默认玻璃透明度（对应 glassEffect = 20）
const double kGlassRadius = 20;
const double kGlassInnerRadius = 14;
const double kGlassPillRadius = 999;
const double kGlassThumbRadius = 10;
const double kGlassIconButtonSize = 36;
const double kGlassIconButtonIconSize = 20;
const double kGlassIconButtonInsetRatio = 0.11;
const double kGlassToolbarPadding = 3;
const double kGlassButtonHeight = 40;
const double kGlassButtonCompactHeight = 34;
const double kGlassButtonPadding = 16;
const double kGlassButtonCompactPadding = 10;
const double kGlassChipHeight = 32;
const double kGlassChipPadding = 12;
const double kGlassDisabledStrength = 0.45;
const double kGlassMediaControlSize = 44;
const double kGlassMediaPrimarySize = 52;
const double kGlassSwitchWidth = 46;
const double kGlassSwitchHeight = 26;
const double kGlassPreviewThumbSize = 46;
const double kGlassDockHeight = 58;
const double kGlassPressScale = AppMotion.pressScale;
const double kGlassPressScaleCard = AppMotion.pressScaleCard;
const Duration kGlassPressInDuration = AppMotion.pressIn;
const Duration kGlassPressOutDuration = AppMotion.pressOut;
const Curve kGlassPressInCurve = AppMotion.ease;
const Curve kGlassPressOutCurve = AppMotion.bounce;

const double kRadiusButton = 12;
const double kRadiusCard = 14;
const double kRadiusMedia = 8;
const double kRadiusBadge = 6;
const double kTapAlpha = 0.15;

enum GlassShape { panel, pill, thumb, inner }

BorderRadius glassShapeRadius(GlassShape shape) => switch (shape) {
      GlassShape.panel =>
        const BorderRadius.all(Radius.circular(kGlassRadius)),
      GlassShape.pill =>
        const BorderRadius.all(Radius.circular(kGlassPillRadius)),
      GlassShape.thumb =>
        const BorderRadius.all(Radius.circular(kGlassThumbRadius)),
      GlassShape.inner =>
        const BorderRadius.all(Radius.circular(kGlassInnerRadius)),
    };

class GlassSpec {
  const GlassSpec({
    required this.opacity,
    required this.blurSigma,
    required this.fillAlpha,
    required this.borderAlpha,
    required this.darkBg,
    required this.colorPick,
  });

  final double opacity;
  final double blurSigma;
  final double fillAlpha;
  final double borderAlpha;
  final bool darkBg;
  final bool colorPick;

  Color get neutralTint => darkBg ? Colors.black : Colors.white;

  factory GlassSpec.of(BuildContext context) {
    final s = TaskManager.instance.settings;
    // 透明度固定为 kGlassTransparency=80（opacity=0.2），保证玻璃始终通透；
    // 液态玻璃强度只控制磨砂模糊深浅，不改变填充/描边透明度，避免强度高时发白不透明
    final op = (1 - kGlassTransparency / 100.0).clamp(0.0, 1.0);
    final effect = (s.glassEffect.clamp(0, 100)) / 100.0;
    return GlassSpec(
      opacity: op,
      // 强度越高：磨砂模糊更强、边缘折射感更明显；填充透明度保持固定，
      // 不会因为强度调高而发白或不透明
      blurSigma: effect * 12.0,
      fillAlpha: (op * 0.80).clamp(0.0, 1.0),
      borderAlpha: (op * 0.65 * (0.75 + 1.25 * effect)).clamp(0.0, 1.0),
      darkBg: Theme.of(context).brightness == Brightness.dark,
      colorPick: s.glassColorPick,
    );
  }

  Color borderColor(ColorScheme scheme, {double factor = 1.0}) => Color.lerp(
        Colors.white,
        scheme.outlineVariant,
        0.55,
      )!
          .withValues(alpha: borderAlpha * factor);
}

class _GlassNest extends InheritedWidget {
  const _GlassNest({required this.blurring, required super.child});

  final bool blurring;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_GlassNest>()?.blurring ??
      false;

  @override
  bool updateShouldNotify(_GlassNest oldWidget) =>
      oldWidget.blurring != blurring;
}

class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.shape = GlassShape.panel,
    this.tintColor,
    this.enabled = true,
    this.padding,
    this.border = true,
    this.blur = true,
  });

  final Widget child;
  final GlassShape shape;
  final Color? tintColor;
  final bool enabled;
  final EdgeInsetsGeometry? padding;
  final bool border;
  final bool blur;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final spec = GlassSpec.of(context);
    final factor = enabled ? 1.0 : kGlassDisabledStrength;
    final borderRadius = glassShapeRadius(shape);
    final pick = spec.colorPick && tintColor == null;
    // 玻璃取色：从背景图取一个固定颜色（平均色，无图时用背景色预设）作为玻璃底色，
    // 其余模糊/填充/描边逻辑与普通玻璃完全一致，不做其他调整
    final scopeStore = AppBackgroundScope.maybeOf(context);
    final pickedColor =
        (scopeStore ?? AppBackgroundStore.instance).glassPickColor;
    final tint = tintColor ?? (pick ? pickedColor : spec.neutralTint);
    final ancestorBlurs = _GlassNest.of(context);
    final canBlur = blur && !ancestorBlurs && spec.blurSigma > 0.01;
    Widget body = Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        color: tint.withValues(alpha: spec.fillAlpha * factor),
        border: border
            ? Border.all(
                color: spec.borderColor(scheme, factor: factor), width: 1)
            : null,
      ),
      child: child,
    );
    if (canBlur) {
      body = BackdropFilter.grouped(
        filter: ui.ImageFilter.blur(
          sigmaX: spec.blurSigma,
          sigmaY: spec.blurSigma,
        ),
        child: body,
      );
    }
    return _GlassNest(
      blurring: ancestorBlurs || canBlur,
      child: ClipRRect(borderRadius: borderRadius, child: body),
    );
  }
}

class GlassTap extends StatefulWidget {
  const GlassTap({
    super.key,
    required this.child,
    required this.onTap,
    this.pressScale = kGlassPressScale,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double pressScale;

  @override
  State<GlassTap> createState() => _GlassTapState();
}

class _GlassTapState extends State<GlassTap> {
  bool _pressed = false;
  int? _pointer;
  Offset? _downPos;

  void _setPressed(bool v) {
    if (widget.onTap == null || _pressed == v || !mounted) return;
    setState(() => _pressed = v);
  }

  void _onPointerDown(PointerDownEvent e) {
    if (widget.onTap == null) return;
    _pointer = e.pointer;
    _downPos = e.position;
    _setPressed(true);
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (e.pointer != _pointer) return;
    final down = _downPos;
    if (down != null && (e.position - down).distance > kTouchSlop) {
      _setPressed(false);
    }
  }

  void _onPointerEnd(PointerEvent e) {
    if (e.pointer != _pointer) return;
    _pointer = null;
    _downPos = null;
    _setPressed(false);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: enabled ? _onPointerDown : null,
        onPointerMove: enabled ? _onPointerMove : null,
        onPointerUp: enabled ? _onPointerEnd : null,
        onPointerCancel: enabled ? _onPointerEnd : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedScale(
            scale: _pressed ? widget.pressScale : 1.0,
            duration: _pressed
                ? kGlassPressInDuration
                : kGlassPressOutDuration,
            curve: _pressed ? kGlassPressInCurve : kGlassPressOutCurve,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

