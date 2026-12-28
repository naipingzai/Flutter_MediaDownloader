import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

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

class AppBarAction extends StatelessWidget {
  const AppBarAction({
    super.key,
    required this.icon,
    required this.onTap,
    this.label,
  });

  final IconData icon;

  final String? label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = OutlinedButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: label == null
          ? const EdgeInsets.symmetric(horizontal: 7)
          : const EdgeInsets.symmetric(horizontal: 10),
      minimumSize: Size(label == null ? 34 : 0, 34),
      side: BorderSide(color: scheme.outlineVariant),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadiusButton)),
    );
    if (label == null) {
      return OutlinedButton(
        onPressed: onTap,
        style: style,
        child: Icon(icon, size: 16),
      );
    }
    return OutlinedButton.icon(
      onPressed: onTap,
      style: style,
      icon: Icon(icon, size: 16),
      label: Text(label!,
          style: const TextStyle(fontSize: 12),
          maxLines: 1,
          overflow: TextOverflow.ellipsis),
    );
  }
}

class CompactIconButton extends StatelessWidget {
  const CompactIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onPressed,
        child: SizedBox(
          width: 32,
          height: 32,
          child: Icon(
            icon,
            size: 18,
            color: !enabled
                ? scheme.onSurface.withValues(alpha: .38)
                : (color ?? scheme.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
}

class CharBadgeButton extends StatelessWidget {
  const CharBadgeButton({
    super.key,
    required this.label,
    required this.tooltip,
    required this.onPressed,
    this.size = 34,
    this.background = const Color(0x4D000000),
    this.foreground = Colors.white,
  });

  final String label;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: background,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: size,
            height: size,
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                    fontSize: size * 0.42,
                    fontWeight: FontWeight.w600,
                    color: foreground),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Color popupSurface(BuildContext context) =>
    Theme.of(context).cardColor.withValues(alpha: .92);

Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String content,
  String confirmLabel = '确定',
  String cancelLabel = '取消',
  bool destructive = false,
}) async {
  final scheme = Theme.of(context).colorScheme;
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      constraints: const BoxConstraints(minWidth: 320, maxWidth: 400),
      insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadiusCard)),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
      contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      title: Text(title,
          style:
              const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      content: Text(content,
          style: const TextStyle(fontSize: 13, height: 1.45)),
      actions: [
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => Navigator.pop(context, false),
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 40)),
                child: Text(cancelLabel,
                    style: const TextStyle(fontSize: 13)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                onPressed: () => Navigator.pop(context, true),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  backgroundColor:
                      destructive ? scheme.error : null,
                ),
                child: Text(confirmLabel,
                    style: const TextStyle(fontSize: 13)),
              ),
            ),
          ],
        ),
      ],
    ),
  );
  return ok ?? false;
}

const double kRadiusButton = 12; // 按钮 / 输入框 / 小控件
const double kRadiusCard = 14; // 卡片 / 弹层面板 / 大容器
const double kRadiusMedia = 8; // 图片 / 媒体缩略图
const double kRadiusBadge = 6; // 状态徽标
const double kTapAlpha = 0.15; // 选中 / 按压背景的 primary 不透明度

class DockSpace extends InheritedWidget {
  const DockSpace({super.key, required this.bottom, required super.child});

  final double bottom;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DockSpace>()?.bottom ?? 0;

  @override
  bool updateShouldNotify(DockSpace oldWidget) => oldWidget.bottom != bottom;
}

class CardBox extends StatelessWidget {
  const CardBox({
    super.key,
    required this.child,
    this.padding,
    this.minHeight,
    this.height,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;

  final double? minHeight;

  final double? height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: padding ?? const EdgeInsets.all(16),
      height: height,
      constraints: minHeight != null
          ? BoxConstraints(minHeight: minHeight!)
          : null,
      alignment: (minHeight != null || height != null)
          ? Alignment.centerLeft
          : null,
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(kRadiusCard),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: child,
    );
  }
}

class IconTextButton extends StatelessWidget {
  const IconTextButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap; // null = 禁用（）
  final Color? color; // 图标/文字主色（默认 onSurface）

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onTap != null;
    final c = !enabled
        ? scheme.onSurface.withValues(alpha: .38)
        : (color ?? scheme.onSurface);
    return InkWell(
      borderRadius: BorderRadius.circular(kRadiusButton),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: Theme.of(context).cardColor,
          borderRadius: BorderRadius.circular(kRadiusButton),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: c),
            const SizedBox(height: 1),
            Text(label,
                style: TextStyle(fontSize: 11, height: 1.2, color: c),
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
          ],
        ),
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
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: c.withValues(alpha: .15),
        borderRadius: BorderRadius.circular(kRadiusBadge),
      ),
      child: Text(label, style: TextStyle(fontSize: 11, color: c)),
    );
  }
}

class CountBadge extends StatelessWidget {
  const CountBadge({super.key, required this.count, required this.child});

  final int count;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        if (count > 0)
          Positioned(
            top: -5,
            right: -7,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              constraints: const BoxConstraints(minWidth: 15),
              decoration: BoxDecoration(
                color: const Color(0xFFE53935),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                    color: Theme.of(context).cardColor, width: 1),
              ),
              alignment: Alignment.center,
              child: Text(
                count > 99 ? '99+' : '$count',
                style: const TextStyle(
                    fontSize: 10,
                    height: 1.2,
                    color: Colors.white,
                    fontWeight: FontWeight.w600),
              ),
            ),
          ),
      ],
    );
  }
}

class SettingRow extends StatelessWidget {
  const SettingRow({
    super.key,
    required this.title,
    required this.trailing,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 14)),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(subtitle!,
                        style: Theme.of(context).textTheme.bodySmall),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          trailing,
        ],
      ),
    );
  }
}

class NumberStepper extends StatelessWidget {
  const NumberStepper({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 32,
    this.step = 1,
  });

  final int value;
  final ValueChanged<int> onChanged;
  final int min;
  final int max;
  final int step;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          onPressed: value - step >= min ? () => onChanged(value - step) : null,
          icon: const Icon(Icons.remove_circle_outline, size: 20),
        ),
        SizedBox(
          width: 44,
          child: Text(
            step > 1 ? '${value ~/ step * step}s' : '$value',
            textAlign: TextAlign.center,
          ),
        ),
        IconButton(
          onPressed: value + step <= max ? () => onChanged(value + step) : null,
          icon: const Icon(Icons.add_circle_outline, size: 20),
        ),
      ],
    );
  }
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

String formatSpeed(double bytesPerSecond) {
  if (bytesPerSecond <= 0) return '0 B/s';
  return '${formatBytes(bytesPerSecond.round())}/s';
}

class EmptyPlaceholder extends StatelessWidget {
  const EmptyPlaceholder({super.key, required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 48, color: scheme.outline),
          const SizedBox(height: 10),
          Text(text, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

class AdaptiveActionRow extends MultiChildRenderObjectWidget {
  const AdaptiveActionRow({
    super.key,
    required super.children,
    this.spacing = 8,
    this.runSpacing = 8,
    this.minChildWidth = 108,
  });

  final double spacing;
  final double runSpacing;

  final double minChildWidth;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderAdaptiveActionRow(
        spacing: spacing,
        runSpacing: runSpacing,
        minChildWidth: minChildWidth,
      );

  @override
  void updateRenderObject(
      BuildContext context, covariant RenderAdaptiveActionRow renderObject) {
    renderObject
      ..spacing = spacing
      ..runSpacing = runSpacing
      ..minChildWidth = minChildWidth;
  }
}

class NoShrink extends ParentDataWidget<_AdaptiveRowParentData> {
  const NoShrink({super.key, required super.child});

  @override
  void applyParentData(RenderObject renderObject) {
    final pd = renderObject.parentData;
    if (pd is _AdaptiveRowParentData && !pd.noShrink) {
      pd.noShrink = true;
      final parent = renderObject.parent;
      if (parent is RenderAdaptiveActionRow) {
        parent.markNeedsLayout();
      }
    }
  }

  @override
  Type get debugTypicalAncestorWidgetClass => AdaptiveActionRow;
}

class _AdaptiveRowParentData extends ContainerBoxParentData<RenderBox> {
  bool noShrink = false;
}

class RenderAdaptiveActionRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _AdaptiveRowParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _AdaptiveRowParentData> {
  RenderAdaptiveActionRow({
    required double spacing,
    required double runSpacing,
    required double minChildWidth,
  })  : _spacing = spacing,
        _runSpacing = runSpacing,
        _minChildWidth = minChildWidth;

  double _spacing;
  double get spacing => _spacing;
  set spacing(double v) {
    if (_spacing == v) return;
    _spacing = v;
    markNeedsLayout();
  }

  double _runSpacing;
  double get runSpacing => _runSpacing;
  set runSpacing(double v) {
    if (_runSpacing == v) return;
    _runSpacing = v;
    markNeedsLayout();
  }

  double _minChildWidth;
  double get minChildWidth => _minChildWidth;
  set minChildWidth(double v) {
    if (_minChildWidth == v) return;
    _minChildWidth = v;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _AdaptiveRowParentData) {
      child.parentData = _AdaptiveRowParentData();
    }
  }

  bool _rowFeasible(
      List<int> row, List<double> natW, List<_AdaptiveRowParentData> pds, double avail) {
    var need = spacing * (row.length - 1);
    for (final i in row) {
      need += pds[i].noShrink ? natW[i] : math.min(natW[i], minChildWidth);
    }
    return need <= avail;
  }

  @override
  void performLayout() {
    final boxes = <RenderBox>[];
    final pds = <_AdaptiveRowParentData>[];
    for (RenderBox? child = firstChild; child != null; child = childAfter(child)) {
      boxes.add(child);
      pds.add(child.parentData as _AdaptiveRowParentData);
    }
    final n = boxes.length;
    final natW = List<double>.filled(n, 0);
    var natSum = 0.0;
    for (var i = 0; i < n; i++) {
      boxes[i].layout(const BoxConstraints(), parentUsesSize: true);
      natW[i] = boxes[i].size.width;
      natSum += natW[i];
    }
    final hasBounded = constraints.hasBoundedWidth;
    final avail = hasBounded
        ? constraints.maxWidth
        : natSum + spacing * math.max(0, n - 1);

    final rows = List<List<int>>.empty(growable: true);
    var cur = <int>[];
    for (var i = 0; i < n; i++) {
      if (cur.isNotEmpty &&
          !_rowFeasible([...cur, i], natW, pds, avail)) {
        rows.add(cur);
        cur = <int>[i];
      } else {
        cur.add(i);
      }
    }
    if (cur.isNotEmpty) rows.add(cur);

    var y = 0.0;
    for (final row in rows) {
      final m = row.length;
      final budget = math.max(0.0, avail - spacing * (m - 1));
      var rowNat = 0.0;
      var rowLo = 0.0;
      for (final i in row) {
        rowNat += natW[i];
        rowLo += pds[i].noShrink ? natW[i] : math.min(natW[i], minChildWidth);
      }
      final widths = List<double>.generate(m, (k) => natW[row[k]]);
      if (rowNat > budget) {
        final deficit = rowNat - budget;
        final capacity = rowNat - rowLo; // 全部可缩小项压到下限的总量
        if (deficit <= capacity) {
          for (var k = 0; k < m; k++) {
            final i = row[k];
            final lo = math.min(natW[i], minChildWidth);
            if (!pds[i].noShrink && natW[i] > lo) {
              widths[k] = natW[i] - (natW[i] - lo) * deficit / capacity;
            }
          }
        } else {
          for (var k = 0; k < m; k++) {
            widths[k] = math.max(24, math.min(natW[row[k]], budget));
          }
        }
      }
      var x = 0.0;
      var rowH = 0.0;
      for (var k = 0; k < m; k++) {
        final child = boxes[row[k]];
        child.layout(BoxConstraints.tightFor(width: math.max(0, widths[k])),
            parentUsesSize: true);
        (child.parentData as _AdaptiveRowParentData).offset = Offset(x, y);
        x += widths[k] + spacing;
        rowH = math.max(rowH, child.size.height);
      }
      y += rowH + runSpacing;
    }
    if (rows.isNotEmpty) y -= runSpacing;
    size = constraints.constrain(Size(
        hasBounded ? constraints.maxWidth : natSum + spacing * math.max(0, n - 1),
        y));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    return defaultHitTestChildren(result, position: position);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    defaultPaint(context, offset);
  }
}



// 顶栏单字文字按钮（替代图标按钮）
class AppBarCharButton extends StatelessWidget {
  const AppBarCharButton({
    super.key,
    required this.label,
    this.tooltip,
    this.onPressed,
    this.color,
  });

  final String label;
  final String? tooltip;
  final VoidCallback? onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip ?? label,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onPressed,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: !enabled
                    ? scheme.onSurface.withValues(alpha: .38)
                    : (color ?? scheme.onSurfaceVariant),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
