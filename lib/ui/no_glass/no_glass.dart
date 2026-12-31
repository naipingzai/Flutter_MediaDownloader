import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../glass/glass.dart';

/// 非玻璃语义层统一接口：横幅以外的状态徽标、占位图、色块、媒体瓦片、遮罩等。
/// 所有非玻璃样式集中在此实现，页面不得自行手写 BoxDecoration / 透明背景色。
class NoGlass {
  NoGlass._();

  static const Color mediaBackground = Colors.black;

  static BoxDecoration decoration({
    Color? color,
    Color? borderColor,
    double borderWidth = 1,
    double radius = kRadiusButton,
    BoxShape shape = BoxShape.rectangle,
    Gradient? gradient,
    List<BoxShadow>? boxShadow,
  }) {
    final border = borderColor != null && borderWidth > 0
        ? Border.all(color: borderColor, width: borderWidth)
        : null;
    if (shape == BoxShape.circle) {
      return BoxDecoration(
        shape: BoxShape.circle,
        color: color,
        gradient: gradient,
        border: border,
        boxShadow: boxShadow,
      );
    }
    return BoxDecoration(
      color: color,
      gradient: gradient,
      border: border,
      borderRadius: BorderRadius.circular(radius),
      boxShadow: boxShadow,
    );
  }

  static Widget surface({
    required Widget child,
    Color? color,
    Color? borderColor,
    double borderWidth = 1,
    double radius = kRadiusButton,
    BoxShape shape = BoxShape.rectangle,
    Gradient? gradient,
    List<BoxShadow>? boxShadow,
    EdgeInsetsGeometry? padding,
    double? width,
    double? height,
    AlignmentGeometry? alignment,
    BoxConstraints? constraints,
  }) {
    return Container(
      width: width,
      height: height,
      padding: padding,
      alignment: alignment,
      constraints: constraints,
      decoration: decoration(
        color: color,
        borderColor: borderColor,
        borderWidth: borderWidth,
        radius: radius,
        shape: shape,
        gradient: gradient,
        boxShadow: boxShadow,
      ),
      child: child,
    );
  }

  static Widget placeholder(
    BuildContext context, {
    IconData icon = Icons.theaters,
    double iconSize = 18,
    double radius = kRadiusMedia,
    double? width,
    double? height,
    String? label,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final child = label != null
        ? Text(label, style: Theme.of(context).textTheme.bodySmall)
        : Icon(icon, size: iconSize, color: scheme.outline);
    return surface(
      width: width,
      height: height,
      color: scheme.surfaceContainerHighest,
      radius: radius,
      borderWidth: 0,
      alignment: Alignment.center,
      child: child,
    );
  }

  static Widget badge({required String label, required Color color}) {
    return surface(
      color: color.withValues(alpha: .15),
      radius: kRadiusBadge,
      borderWidth: 0,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Text(label, style: TextStyle(fontSize: 11, color: color)),
    );
  }

  static Widget countBadge(
    BuildContext context, {
    required int count,
    required Widget child,
  }) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        if (count > 0)
          Positioned(
            top: -5,
            right: -7,
            child: surface(
              color: const Color(0xFFE53935),
              radius: 8,
              borderColor: Theme.of(context).cardColor,
              constraints: const BoxConstraints(minWidth: 15),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.center,
              child: Text(
                count > 99 ? '99+' : '$count',
                style: const TextStyle(
                  fontSize: 10,
                  height: 1.2,
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
      ],
    );
  }

  static Widget colorSwatch({
    required Color color,
    required bool selected,
    required Color selectedBorder,
    required Color unselectedBorder,
    Widget? child,
    double radius = kRadiusMedia,
    EdgeInsetsGeometry? margin,
  }) {
    return Container(
      margin: margin,
      height: 30,
      alignment: Alignment.center,
      decoration: decoration(
        color: color,
        radius: radius,
        borderColor: selected ? selectedBorder : unselectedBorder,
        borderWidth: selected ? 2 : 1,
      ),
      child: child,
    );
  }

  static Widget mediaTile(
    BuildContext context, {
    required Widget child,
    VoidCallback? onTap,
    double radius = kRadiusCard,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Material(
        color: scheme.surfaceContainerHighest,
        child: onTap == null ? child : InkWell(onTap: onTap, child: child),
      ),
    );
  }

  static Widget tapArea({
    required Widget child,
    VoidCallback? onTap,
    BorderRadius? borderRadius,
  }) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: borderRadius,
        onTap: onTap,
        child: child,
      ),
    );
  }

  static Widget bottomScrim({double height = 220}) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: DecoratedBox(
        decoration: decoration(
          radius: 0,
          borderWidth: 0,
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.transparent,
              Colors.black.withValues(alpha: .55),
            ],
          ),
        ),
      ),
    );
  }

  static Widget circle({
    double size = 32,
    Color? color,
    Widget? child,
  }) {
    return surface(
      shape: BoxShape.circle,
      width: size,
      height: size,
      color: color,
      borderWidth: 0,
      alignment: Alignment.center,
      child: child ?? const SizedBox.shrink(),
    );
  }

  static Widget darkBackdrop({File? image, int cacheWidth = 640}) {
    return Stack(
      fit: StackFit.expand,
      children: [
        surface(
          color: Colors.black,
          radius: 0,
          borderWidth: 0,
          child: const SizedBox.expand(),
        ),
        if (image != null)
          Positioned.fill(
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 28, sigmaY: 28),
              child: Image.file(
                image,
                fit: BoxFit.cover,
                cacheWidth: cacheWidth,
                gaplessPlayback: true,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
          ),
        if (image != null)
          Positioned.fill(
            child: surface(
              color: Colors.black.withValues(alpha: .5),
              radius: 0,
              borderWidth: 0,
              child: const SizedBox.expand(),
            ),
          ),
      ],
    );
  }
}
