import 'package:flutter/material.dart';

import '../platforms.dart';
import 'no_glass.dart';

export 'no_glass.dart';

class AppScrollbar extends StatelessWidget {
  const AppScrollbar({super.key, required this.controller, required this.child});

  final ScrollController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ScrollbarTheme(
      data: ScrollbarTheme.of(context).copyWith(
        thickness: const WidgetStatePropertyAll(8.0),
        thumbVisibility: const WidgetStatePropertyAll(true),
        radius: const Radius.circular(4),
        crossAxisMargin: 2,
        mainAxisMargin: 4,
      ),
      child: Scrollbar(
        controller: controller,
        thumbVisibility: true,
        interactive: true,
        child: child,
      ),
    );
  }
}


class StatusChip extends StatelessWidget {
  const StatusChip({super.key, required this.label, this.color});

  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = color ?? scheme.primary;
    return NoGlass.badge(label: label, color: c);
  }
}

class CountBadge extends StatelessWidget {
  const CountBadge({super.key, required this.count, required this.child});

  final int count;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return NoGlass.countBadge(context, count: count, child: child);
  }
}


class PlatformBadge extends StatelessWidget {
  const PlatformBadge({super.key, required this.plat, this.size = 24});

  final PlatformUI plat;
  final double size;

  @override
  Widget build(BuildContext context) {
    return NoGlass.surface(
      width: size,
      height: size,
      color: plat.color,
      radius: size * 0.28,
      borderWidth: 0,
      alignment: Alignment.center,
      child: Text(
        plat.badge,
        style: TextStyle(
          color: Colors.white,
          fontSize: size * 0.52,
          fontWeight: FontWeight.w700,
          height: 1.0,
        ),
      ),
    );
  }
}
