import 'dart:ui' as ui show ColorFilter, ImageFilter;

import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';

import '../../core/task_manager.dart';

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

const List<double> _kPickColorMatrix = <double>[
  0.921, 0.072, 0.007, 0, 0,
  0.021, 0.972, 0.007, 0, 0,
  0.021, 0.072, 0.907, 0, 0,
  0, 0, 0, 1, 0,
];

final ui.ColorFilter _kPickColorFilter =
    ui.ColorFilter.matrix(_kPickColorMatrix);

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
    final tint = tintColor ?? spec.neutralTint;
    final ancestorBlurs = _GlassNest.of(context);
    final canBlur = blur && !ancestorBlurs && spec.blurSigma > 0.01;
    Widget body = Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        color: pick ? null : tint.withValues(alpha: spec.fillAlpha * factor),
        border: border
            ? Border.all(
                color: spec.borderColor(scheme, factor: factor), width: 1)
            : null,
      ),
      child: child,
    );
    if (pick) {
      // 嵌套在已启用模糊/取色的玻璃内时不再叠加滤镜：直接透出父玻璃已处理过的
      // 背景，避免二次取色滤镜把颜色算错（原实现会在嵌套框上重复取色）
      if (!ancestorBlurs) {
        final filter = canBlur
            ? ui.ImageFilter.compose(
                outer: _kPickColorFilter,
                inner: ui.ImageFilter.blur(
                  sigmaX: spec.blurSigma,
                  sigmaY: spec.blurSigma,
                ),
              )
            : _kPickColorFilter;
        // 取色滤镜与普通模糊滤镜不同，不能与 BackdropGroup 内的普通玻璃共用
        // 同一个 backdrop key（否则引擎只做一次过滤会把颜色算错），保持独立模糊
        body = BackdropFilter(filter: filter, child: body);
      }
    } else if (canBlur) {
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

