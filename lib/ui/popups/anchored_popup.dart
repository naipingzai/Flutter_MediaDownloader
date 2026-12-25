import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';


({double dx, double dy}) clampPanelPosition({
  required RenderBox triggerBox,
  required Size panelSize,
  required Size screenSize,
}) {
  final origin = triggerBox.localToGlobal(Offset.zero);
  final tw = triggerBox.size.width;
  final th = triggerBox.size.height;
  var dx = origin.dx + tw + 8;
  if (origin.dx + tw / 2 > screenSize.width / 2) {
    dx = origin.dx - 8 - panelSize.width;
  }
  if (dx + panelSize.width > screenSize.width - 8) {
    dx = screenSize.width - 8 - panelSize.width;
  }
  if (dx < 8) dx = 8;
  var dy = origin.dy + th + 8;
  if (origin.dy + th / 2 > screenSize.height / 2) {
    dy = origin.dy - 8 - panelSize.height;
  }
  if (dy + panelSize.height > screenSize.height - 8) {
    dy = screenSize.height - 8 - panelSize.height;
  }
  if (dy < 8) dy = 8;
  return (dx: dx, dy: dy);
}

class MeasureSize extends SingleChildRenderObjectWidget {
  const MeasureSize({super.key, required this.onChange, super.child});

  final ValueChanged<Size> onChange;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeasureSize(onChange);

  @override
  void updateRenderObject(
      BuildContext context, covariant _RenderMeasureSize renderObject) {
    renderObject.onChange = onChange;
  }
}

class _RenderMeasureSize extends RenderProxyBox {
  _RenderMeasureSize(this.onChange);

  ValueChanged<Size> onChange;
  Size? _reported;

  @override
  void performLayout() {
    super.performLayout();
    if (size != _reported) {
      final s = size;
      _reported = s;
      WidgetsBinding.instance.addPostFrameCallback((_) => onChange(s));
    }
  }
}

class AnchoredPopup {
  AnchoredPopup({this.onDismiss});

  final VoidCallback? onDismiss;
  final LayerLink link = LayerLink();
  OverlayEntry? _entry;

  static final List<AnchoredPopup> _openStack = [];

  static bool closeAnyOpen() {
    if (_openStack.isEmpty) return false;
    _openStack.last.close();
    return true;
  }

  bool get isOpen => _entry != null;

  void toggle(
    BuildContext context, {
    BuildContext? anchorContext,
    Size estimatedSize = const Size(200, 200),

    LayerLink? linkOverride,

    bool centered = false,
    required Widget Function(BuildContext context) panelBuilder,
  }) {
    if (_entry != null) {
      close();
      return;
    }
    final box = anchorContext?.findRenderObject() as RenderBox?;
    final triggerBox = (box != null && box.attached) ? box : null;
    _entry = OverlayEntry(
      builder: (context) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              onTap: close,
              behavior: HitTestBehavior.opaque,
              child: const SizedBox(),
            ),
          ),
          if (centered)
            Positioned.fill(
              child: Center(
                child: Builder(builder: panelBuilder),
              ),
            )
          else
            Positioned(
              child: _AnchoredFollower(
                link: linkOverride ?? link,
                triggerBox: triggerBox,
                estimatedSize: estimatedSize,
                child: Builder(builder: panelBuilder),
              ),
            ),
        ],
      ),
    );
    Overlay.of(context, rootOverlay: true).insert(_entry!);
    _openStack.add(this);
  }

  void close() {
    if (_entry == null) return;
    _entry?.remove();
    _entry = null;
    _openStack.remove(this);
    onDismiss?.call();
  }

  void dispose() {
    _entry?.remove();
    _entry = null;
    _openStack.remove(this);
  }
}

class _AnchoredFollower extends StatefulWidget {
  const _AnchoredFollower({
    required this.link,
    required this.triggerBox,
    required this.estimatedSize,
    required this.child,
  });

  final LayerLink link;
  final RenderBox? triggerBox;
  final Size estimatedSize;
  final Widget child;

  @override
  State<_AnchoredFollower> createState() => _AnchoredFollowerState();
}

class _AnchoredFollowerState extends State<_AnchoredFollower> {
  Offset _offset = Offset.zero;
  Size _positioned = Size.zero;
  bool _primed = false;

  Offset _compute(Size panelSize) {
    final trigger = widget.triggerBox;
    if (trigger == null || !trigger.attached) return Offset.zero;
    final screen = MediaQuery.sizeOf(context);
    final pos = clampPanelPosition(
        triggerBox: trigger, panelSize: panelSize, screenSize: screen);
    final origin = trigger.localToGlobal(Offset.zero);
    return Offset(pos.dx - origin.dx, pos.dy - origin.dy);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_primed) {
      _primed = true;
      _positioned = widget.estimatedSize;
      _offset = _compute(widget.estimatedSize);
    }
  }

  @override
  void didUpdateWidget(covariant _AnchoredFollower old) {
    super.didUpdateWidget(old);
    _offset = _compute(_positioned);
  }

  void _onMeasure(Size size) {
    if (!mounted) return;
    if ((size.width - _positioned.width).abs() < 0.5 &&
        (size.height - _positioned.height).abs() < 0.5) {
      return;
    }
    setState(() {
      _positioned = size;
      _offset = _compute(size);
    });
  }

  @override
  Widget build(BuildContext context) {
    return CompositedTransformFollower(
      link: widget.link,
      targetAnchor: Alignment.topLeft,
      followerAnchor: Alignment.topLeft,
      offset: _offset,
      child: MeasureSize(onChange: _onMeasure, child: widget.child),
    );
  }
}


