import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';

import '../../core/task_manager.dart';
import '../background.dart';

const int kGlassTransparency = 80; // 液态玻璃透明度固定 80（0 不透明 ~ 100 完全透明）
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
const double kGlassPressScale = 1.10;
const Duration kGlassPressInDuration = Duration(milliseconds: 110);
const Duration kGlassPressOutDuration = Duration(milliseconds: 230);
const Curve kGlassPressInCurve = Curves.easeOutCubic;
const Curve kGlassPressOutCurve = Curves.easeOutBack;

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
    final t = kGlassTransparency / 100.0;
    final op = (1 - t).clamp(0.0, 1.0);
    return GlassSpec(
      opacity: op,
      blurSigma: op * 12.0,
      fillAlpha: (op * 0.80).clamp(0.0, 1.0),
      borderAlpha: (op * 0.65).clamp(0.0, 1.0),
      darkBg: Theme.of(context).brightness == Brightness.dark,
      colorPick: TaskManager.instance.settings.glassColorPick,
    );
  }

  Color borderColor(ColorScheme scheme, {double factor = 1.0}) => Color.lerp(
        Colors.white,
        scheme.outlineVariant,
        0.55,
      )!
          .withValues(alpha: borderAlpha * factor);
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
    final neutral = tintColor ?? spec.neutralTint;
    // 取色模式用当前应用背景色近似玻璃后方颜色，避免逐帧读取背景
    final tint = pick
        ? Color.lerp(neutral, MediaBackdrop.bgColor, 0.35)!
        : neutral;
    // 不使用 BackdropFilter：每个玻璃组件每帧都做 saveLayer 模糊会在列表滚动时
    // 把 CPU/GPU 打满。这里用半透明渐变 + 边框模拟玻璃高光，绘制成本恒定。
    final fill = tint.withValues(alpha: (spec.fillAlpha * factor).clamp(0.0, 1.0));
    final highlight = Colors.white.withValues(
      alpha: ((spec.darkBg ? .10 : .22) * factor).clamp(0.0, 1.0),
    );
    return ClipRRect(
      borderRadius: borderRadius,
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color.alphaBlend(highlight, fill), fill],
          ),
          border: border
              ? Border.all(
                  color: spec.borderColor(scheme, factor: factor), width: 1)
              : null,
        ),
        child: child,
      ),
    );
  }
}

class GlassTap extends StatefulWidget {
  const GlassTap({
    super.key,
    required this.child,
    required this.onTap,
  });

  final Widget child;
  final VoidCallback? onTap;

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
            scale: _pressed ? kGlassPressScale : 1.0,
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

