import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'glass.dart';
import '../motion.dart';
import '../no_glass/no_glass.dart';

export 'glass.dart';
export 'glass_loading.dart';

class GlassButton extends StatelessWidget {
  const GlassButton({
    super.key,
    this.onPressed,
    this.label,
    this.child,
    this.icon,
    this.iconWidget,
    this.minimumSize = const Size(0, kGlassButtonHeight),
    this.padding = const EdgeInsets.symmetric(horizontal: kGlassButtonPadding),
    this.accent,
    this.foregroundColor,
    this.fontSize = 14,
    this.framed = true,
  });

  final VoidCallback? onPressed;
  final String? label;
  final Widget? child;
  final IconData? icon;
  final Widget? iconWidget;
  final Size minimumSize;
  final EdgeInsetsGeometry padding;
  final Color? accent;
  final Color? foregroundColor;
  final double fontSize;
  final bool framed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onPressed != null;
    final fg = !enabled
        ? scheme.onSurface.withValues(alpha: .38)
        : (foregroundColor ?? accent ?? scheme.onSurface);
    final Widget content = child ??
        Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (iconWidget != null)
              IconTheme(
                data: IconThemeData(color: fg, size: 18),
                child: iconWidget!,
              ),
            if (icon != null) Icon(icon, size: 18, color: fg),
            if (icon != null || iconWidget != null) const SizedBox(width: 6),
            Text(
              label ?? '',
              style: TextStyle(
                fontSize: fontSize,
                color: fg,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        );
    final body = ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: minimumSize.width,
        minHeight: minimumSize.height,
      ),
      child: Padding(padding: padding, child: content),
    );
    return GlassTap(
      onTap: onPressed,
      child: framed
          ? GlassSurface(
              shape: GlassShape.panel,
              tintColor: accent,
              enabled: enabled,
              child: body,
            )
          : body,
    );
  }
}

class GlassChip extends StatelessWidget {
  const GlassChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GlassTap(
      onTap: onTap,
      child: GlassSurface(
        shape: GlassShape.pill,
        tintColor: selected ? scheme.primary : null,
        child: SizedBox(
          height: kGlassChipHeight,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: kGlassChipPadding),
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? scheme.primary : scheme.onSurface,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class GlassToolbar extends StatelessWidget {
  const GlassToolbar({
    super.key,
    required this.children,
    this.padding = const EdgeInsets.symmetric(
      horizontal: kGlassToolbarPadding,
      vertical: kGlassToolbarPadding,
    ),
  });

  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      shape: GlassShape.pill,
      padding: padding,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(width: 1),
            children[i],
          ],
        ],
      ),
    );
  }
}

class GlassPreviewStrip extends StatelessWidget {
  const GlassPreviewStrip({
    super.key,
    required this.thumbs,
    required this.current,
    required this.onSelect,
    this.icons,
  });

  final List<File?> thumbs;
  final int current;
  final ValueChanged<int> onSelect;
  final List<IconData?>? icons;

  static const int _maxVisible = 5;

  @override
  Widget build(BuildContext context) {
    final total = thumbs.length;
    if (total <= 1) return const SizedBox.shrink();
    final count = total < _maxVisible ? total : _maxVisible;
    var start = current - count ~/ 2;
    if (start < 0) start = 0;
    if (start > total - count) start = total - count;
    return Material(
      type: MaterialType.transparency,
      child: GlassSurface(
        shape: GlassShape.panel,
        tintColor: Colors.black,
        padding: const EdgeInsets.all(6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = start; i < start + count; i++)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: GlassTap(
                  onTap: () => onSelect(i),
                  child: SizedBox(
                    width: kGlassPreviewThumbSize,
                    height: kGlassPreviewThumbSize,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        GlassSurface(
                          shape: GlassShape.inner,
                          tintColor:
                              i == current ? Colors.white : Colors.black,
                          padding: const EdgeInsets.all(4),
                          child: ClipRRect(
                            borderRadius:
                                BorderRadius.circular(kGlassThumbRadius),
                            child: _thumb(i),
                          ),
                        ),
                        if (icons != null &&
                            i < icons!.length &&
                            icons![i] != null)
                          Positioned(
                            right: 5,
                            bottom: 5,
                            child: Icon(
                              icons![i],
                              size: 14,
                              color: Colors.white,
                              shadows: const [
                                Shadow(color: Colors.black54, blurRadius: 4),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _thumb(int i) {
    final f = thumbs[i];
    if (f == null) return _placeholder(i);
    return Image.file(
      f,
      fit: BoxFit.cover,
      cacheWidth: 160,
      errorBuilder: (_, __, ___) => _placeholder(i),
    );
  }

  Widget _placeholder(int i) {
    final icon = (icons != null && i < icons!.length && icons![i] != null)
        ? icons![i]!
        : Icons.image_outlined;
    return NoGlass.surface(
      color: Colors.black.withValues(alpha: .35),
      radius: kGlassThumbRadius,
      borderWidth: 0,
      alignment: Alignment.center,
      child: Icon(icon, size: 16, color: Colors.white54),
    );
  }
}

class GlassTitle extends StatelessWidget {
  const GlassTitle({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      shape: GlassShape.pill,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      child: child,
    );
  }
}

class GlassBackButton extends StatelessWidget {
  const GlassBackButton({
    super.key,
    required this.onPressed,
    this.tooltip = '返回',
    this.icon = Icons.arrow_back,
  });

  final VoidCallback? onPressed;
  final String tooltip;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Align(
      widthFactor: 1,
      heightFactor: 1,
      child: GlassToolbar(
        children: [
          CompactIconButton(
            icon: icon,
            tooltip: tooltip,
            glass: false,
            onPressed: onPressed,
          ),
        ],
      ),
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
    this.child,
    this.size = kGlassIconButtonSize,
    this.iconSize = kGlassIconButtonIconSize,
    this.glass = true,
  });

  final IconData icon;
  final Widget? child; // 提供时替代图标（如头像）
  final String tooltip;
  final VoidCallback? onPressed;
  final Color? color;
  final double size;
  final double iconSize;
  final bool glass;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final scheme = Theme.of(context).colorScheme;
    final iconWidget = child ??
        Icon(
          icon,
          size: iconSize,
          color: !enabled
              ? scheme.onSurface.withValues(alpha: .38)
              : (color ?? scheme.onSurfaceVariant),
        );
    final inset = size * kGlassIconButtonInsetRatio;
    return Tooltip(
      message: tooltip,
      child: Align(
        alignment: Alignment.center,
        widthFactor: 1,
        heightFactor: 1,
        child: GlassTap(
          onTap: onPressed,
          child: SizedBox(
            width: size,
            height: size,
            child: glass
                ? Padding(
                    padding: EdgeInsets.all(inset),
                    child: GlassSurface(
                      shape: GlassShape.pill,
                      enabled: enabled,
                      child: Center(child: iconWidget),
                    ),
                  )
                : Center(child: iconWidget),
          ),
        ),
      ),
    );
  }
}

class GlassDialogFrame extends StatelessWidget {
  const GlassDialogFrame({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
  });

  final String title;
  final Widget content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      type: MaterialType.transparency,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: GlassSurface(
          shape: GlassShape.panel,
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w600)),
              const SizedBox(height: 12),
              DefaultTextStyle(
                style: TextStyle(
                  fontSize: 13,
                  height: 1.45,
                  color: scheme.onSurface,
                ),
                child: content,
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  for (var i = 0; i < actions.length; i++) ...[
                    if (i > 0) const SizedBox(width: 10),
                    Expanded(child: actions[i]),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 居中液态玻璃弹窗：面板自身 GlassSurface 模糊，透明遮罩，面板吸收点击避免穿透
Future<T?> showGlassDialog<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  bool dismissOnTapInside = false,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: '关闭',
    barrierColor: Colors.transparent,
    transitionDuration: AppMotion.dialog,
    pageBuilder: (dialogContext, _, __) {
      Widget panel = builder(dialogContext);
      if (dismissOnTapInside) {
        panel = GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => Navigator.of(dialogContext).pop(),
          child: panel,
        );
      } else {
        panel = Listener(
          behavior: HitTestBehavior.opaque,
          child: panel,
        );
      }
      return Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: barrierDismissible
                ? () => Navigator.of(dialogContext).pop()
                : null,
            child: const SizedBox.expand(),
          ),
          SafeArea(
            child: Center(
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
                child: panel,
              ),
            ),
          ),
        ],
      );
    },
  );
}

Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String content,
  String confirmLabel = '确定',
  String cancelLabel = '取消',
  bool destructive = false,
}) async {
  final scheme = Theme.of(context).colorScheme;
  final ok = await showGlassDialog<bool>(
    context,
    builder: (context) => GlassDialogFrame(
      title: title,
      content: Text(content, style: const TextStyle(fontSize: 13, height: 1.45)),
      actions: [
        GlassButton(
          onPressed: () => Navigator.pop(context, false),
          label: cancelLabel,
          fontSize: 13,
        ),
        GlassButton(
          onPressed: () => Navigator.pop(context, true),
          label: confirmLabel,
          fontSize: 13,
          accent: destructive ? scheme.error : scheme.primary,
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// 居中提示弹窗：只显示信息内容，点击任意位置关闭
/// [autoClose] 不为空时会在该时长后自动关闭，避免提示长期停留
Future<void> showInfoDialog(
  BuildContext context, {
  required String content,
  Duration? autoClose,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  return showGlassDialog<void>(
    context,
    dismissOnTapInside: true,
    builder: (context) => Material(
      type: MaterialType.transparency,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: GlassSurface(
          shape: GlassShape.panel,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
          child: _AutoCloseInfoText(content: content, autoClose: autoClose),
        ),
      ),
    ),
  );
}

class _AutoCloseInfoText extends StatefulWidget {
  const _AutoCloseInfoText({required this.content, this.autoClose});

  final String content;
  final Duration? autoClose;

  @override
  State<_AutoCloseInfoText> createState() => _AutoCloseInfoTextState();
}

class _AutoCloseInfoTextState extends State<_AutoCloseInfoText> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    final delay = widget.autoClose;
    if (delay != null) {
      _timer = Timer(delay, () {
        if (mounted) Navigator.of(context).maybePop();
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Text(
      widget.content,
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 14, height: 1.45),
    );
  }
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
    return GlassSurface(
      shape: GlassShape.panel,
      child: Container(
        padding: padding ?? const EdgeInsets.all(16),
        height: height,
        constraints: minHeight != null
            ? BoxConstraints(minHeight: minHeight!)
            : null,
        alignment: (minHeight != null || height != null)
            ? Alignment.centerLeft
            : null,
        child: child,
      ),
    );
  }
}

class SettingTile extends StatelessWidget {
  const SettingTile({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: GlassSurface(
        shape: GlassShape.panel,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        blur: false,
        child: child,
      ),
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
    return SettingTile(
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

class GlassSwitch extends StatelessWidget {
  const GlassSwitch({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onChanged != null;
    final active = value && enabled;
    return GlassTap(
      onTap: enabled ? () => onChanged!(!value) : null,
      child: GlassSurface(
        shape: GlassShape.pill,
        tintColor: active ? scheme.primary : scheme.onSurfaceVariant,
        enabled: enabled,
        padding: const EdgeInsets.all(3),
        child: SizedBox(
          width: kGlassSwitchWidth - 6,
          height: kGlassSwitchHeight - 6,
          child: AnimatedAlign(
            duration: AppMotion.normal,
            curve: AppMotion.ease,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: NoGlass.circle(
              size: kGlassSwitchHeight - 8,
              color: Colors.white.withValues(alpha: enabled ? .95 : .55),
            ),
          ),
        ),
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
        CompactIconButton(
          icon: Icons.remove_circle_outline,
          tooltip: '减少',
          onPressed: value - step >= min ? () => onChanged(value - step) : null,
        ),
        SizedBox(
          width: 44,
          child: Text(
            step > 1 ? '${value ~/ step * step}s' : '$value',
            textAlign: TextAlign.center,
          ),
        ),
        CompactIconButton(
          icon: Icons.add_circle_outline,
          tooltip: '增加',
          onPressed: value + step <= max ? () => onChanged(value + step) : null,
        ),
      ],
    );
  }
}
