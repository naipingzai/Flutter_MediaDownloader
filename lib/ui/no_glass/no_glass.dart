import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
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
    final content = ColoredBox(color: scheme.surfaceContainerHighest, child: child);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: onTap == null
          ? content
          : GlassTap(
              onTap: onTap,
              pressScale: kGlassPressScaleCard,
              child: content,
            ),
    );
  }

  static Widget tapArea({
    required Widget child,
    VoidCallback? onTap,
    BorderRadius? borderRadius,
  }) {
    if (onTap == null) return child;
    // 统一走 GlassTap 液态按压回弹效果，不使用 Material 水波纹
    return GlassTap(
      onTap: onTap,
      pressScale: kGlassPressScaleCard,
      child: child,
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

  static Widget darkBackdrop({
    File? image,
    Uint8List? imageBytes,
    int cacheWidth = 640,
  }) {
    if (image == null && imageBytes == null) {
      return surface(
        color: Colors.black,
        radius: 0,
        borderWidth: 0,
        child: const SizedBox.expand(),
      );
    }
    return _DarkBackdrop(
      image: image,
      imageBytes: imageBytes,
      cacheWidth: cacheWidth,
    );
  }

  /// 预渲染暗化模糊背景（切页/进入全屏前预热，避免当帧现算）
  static Future<Uint8List?> preCacheDarkBackdrop(
    File? image, {
    int cacheWidth = 640,
  }) {
    if (image == null) return Future.value(null);
    return _DarkBackdropCache.preload(image, cacheWidth);
  }

  static Future<Uint8List?> preCacheDarkBackdropBytes(
    Uint8List? bytes, {
    int cacheWidth = 640,
  }) {
    if (bytes == null || bytes.isEmpty) return Future.value(null);
    return _DarkBackdropCache.preloadBytes(bytes, cacheWidth);
  }
}

/// 预渲染并缓存模糊暗化背景：一次性生成低清模糊图，后续帧直接绘制，
/// 避免 ImageFiltered 全屏高斯模糊在滑动/切页时每帧重算导致卡顿。
class _DarkBackdropCache {
  _DarkBackdropCache._();

  static const int _maxEntries = 16;
  static final Map<String, Uint8List> _cache = {};
  static final List<String> _order = [];
  static final Map<String, Future<Uint8List?>> _pending = {};

  static String keyOf(File file, int cacheWidth) =>
      '${file.path}|$cacheWidth';

  static String keyOfBytes(Uint8List bytes, int cacheWidth) =>
      'bytes:${identityHashCode(bytes)}:${bytes.length}|$cacheWidth';

  static Uint8List? get(File file, int cacheWidth) =>
      _cache[keyOf(file, cacheWidth)];

  static Uint8List? getBytes(Uint8List bytes, int cacheWidth) =>
      _cache[keyOfBytes(bytes, cacheWidth)];

  static Future<Uint8List?> preload(File file, int cacheWidth) {
    final key = keyOf(file, cacheWidth);
    final hit = _cache[key];
    if (hit != null) return Future.value(hit);
    final pending = _pending[key];
    if (pending != null) return pending;
    final fut = _generate(file, cacheWidth).whenComplete(() {
      _pending.remove(key);
    });
    _pending[key] = fut;
    return fut;
  }

  static Future<Uint8List?> preloadBytes(Uint8List bytes, int cacheWidth) {
    final key = keyOfBytes(bytes, cacheWidth);
    final hit = _cache[key];
    if (hit != null) return Future.value(hit);
    final pending = _pending[key];
    if (pending != null) return pending;
    final fut = _generateFromBytes(bytes, cacheWidth).whenComplete(() {
      _pending.remove(key);
    });
    _pending[key] = fut;
    return fut;
  }

  static Future<Uint8List?> _generate(File file, int cacheWidth) async {
    final key = keyOf(file, cacheWidth);
    final hit = _cache[key];
    if (hit != null) return hit;
    try {
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return null;
      return await _blur(bytes, key, cacheWidth);
    } catch (_) {
      return null;
    }
  }

  static Future<Uint8List?> _generateFromBytes(
      Uint8List bytes, int cacheWidth) async {
    final key = keyOfBytes(bytes, cacheWidth);
    final hit = _cache[key];
    if (hit != null) return hit;
    try {
      if (bytes.isEmpty) return null;
      return await _blur(bytes, key, cacheWidth);
    } catch (_) {
      return null;
    }
  }

  static Future<Uint8List?> _blur(
      Uint8List bytes, String key, int cacheWidth) async {
    final targetWidth = cacheWidth < 128 ? cacheWidth : 128;
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: targetWidth < 32 ? 32 : targetWidth,
    );
    final frame = await codec.getNextFrame();
    codec.dispose();
    final src = frame.image;
    final w = src.width;
    final h = src.height;
    if (w <= 0 || h <= 0) {
      src.dispose();
      return null;
    }
    final recorder = ui.PictureRecorder();
    final bounds = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
    final canvas = Canvas(recorder, bounds);
    canvas.drawRect(bounds, Paint()..color = Colors.black);
    final srcRect = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
    // 稍微放大绘制以隐藏高斯模糊的边缘透明衰减
    final dstRect = Rect.fromLTWH(
      -w * 0.08,
      -h * 0.08,
      w * 1.16,
      h * 1.16,
    );
    canvas.drawImageRect(
      src,
      srcRect,
      dstRect,
      Paint()
        ..filterQuality = FilterQuality.medium
        ..imageFilter =
            ui.ImageFilter.blur(sigmaX: 4, sigmaY: 4, tileMode: TileMode.clamp),
    );
    final picture = recorder.endRecording();
    final output = await picture.toImage(w, h);
    picture.dispose();
    src.dispose();
    final data = await output.toByteData(format: ui.ImageByteFormat.png);
    output.dispose();
    final result = data?.buffer.asUint8List();
    if (result != null) {
      _cache[key] = result;
      _order.add(key);
      while (_order.length > _maxEntries) {
        final old = _order.removeAt(0);
        _cache.remove(old);
      }
    }
    return result;
  }
}

class _DarkBackdrop extends StatefulWidget {
  const _DarkBackdrop({this.image, this.imageBytes, this.cacheWidth = 640});

  final File? image;
  final Uint8List? imageBytes;
  final int cacheWidth;

  @override
  State<_DarkBackdrop> createState() => _DarkBackdropState();
}

class _DarkBackdropState extends State<_DarkBackdrop> {
  Uint8List? _bytes;
  String? _key;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _DarkBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image?.path != widget.image?.path ||
        !identical(oldWidget.imageBytes, widget.imageBytes) ||
        oldWidget.cacheWidth != widget.cacheWidth) {
      _sync();
    }
  }

  void _sync() {
    final img = widget.image;
    final imgBytes = widget.imageBytes;
    if (img == null && imgBytes == null) {
      _key = null;
      _bytes = null;
      return;
    }
    final key = img != null
        ? _DarkBackdropCache.keyOf(img, widget.cacheWidth)
        : _DarkBackdropCache.keyOfBytes(imgBytes!, widget.cacheWidth);
    if (key == _key) return;
    _key = key;
    final hit = img != null
        ? _DarkBackdropCache.get(img, widget.cacheWidth)
        : _DarkBackdropCache.getBytes(imgBytes!, widget.cacheWidth);
    if (hit != null) {
      _bytes = hit;
      return;
    }
    _bytes = null;
    final fut = img != null
        ? _DarkBackdropCache.preload(img, widget.cacheWidth)
        : _DarkBackdropCache.preloadBytes(imgBytes!, widget.cacheWidth);
    unawaited(fut.then((data) {
      if (!mounted || _key != key || data == null) return;
      setState(() => _bytes = data);
    }));
  }

  @override
  Widget build(BuildContext context) {
    final hasImage = widget.image != null || widget.imageBytes != null;
    return Stack(
      fit: StackFit.expand,
      children: [
        NoGlass.surface(
          color: Colors.black,
          radius: 0,
          borderWidth: 0,
          child: const SizedBox.expand(),
        ),
        if (hasImage && _bytes != null)
          Positioned.fill(
            child: Image.memory(
              _bytes!,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              filterQuality: FilterQuality.low,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
        if (hasImage)
          Positioned.fill(
            child: NoGlass.surface(
              // 统一为黑色液态模糊：黑色底 + 模糊图 + 较深黑色遮罩
              color: Colors.black.withValues(alpha: .62),
              radius: 0,
              borderWidth: 0,
              child: const SizedBox.expand(),
            ),
          ),
      ],
    );
  }
}
