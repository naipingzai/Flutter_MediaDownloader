import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/task_manager.dart';
import '../core/models.dart';

// 媒体展示区的统一模糊背景：由 app 背景图（或背景色）预渲染一次，全局复用。
// 纯背景色时无需模糊，直接铺色。
class MediaBackdrop {
  MediaBackdrop._();

  static ui.Image? _image;
  static String _key = '';

  static String get _keyNow {
    final s = TaskManager.instance.settings;
    return '${s.background}|${s.bgImagePath}';
  }

  static Color get bgColor =>
      BackgroundPreset.colors[TaskManager.instance.settings.background
          .clamp(0, BackgroundPreset.colors.length - 1)];

  static Future<ui.Image?> obtain() async {
    final key = _keyNow;
    if (_image != null && key == _key) return _image;
    final old = _image;
    _key = key;
    _image = await _render(TaskManager.instance.settings.bgImagePath);
    old?.dispose();
    return _image;
  }

  static Future<ui.Image?> _render(String path) async {
    if (path.isEmpty || !File(path).existsSync()) return null;
    final bytes = await File(path).readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 720);
    final src = (await codec.getNextFrame()).image;
    const w = 540;
    const h = 960;
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    final scale = max(w / src.width, h / src.height);
    final dx = (w - src.width * scale) / 2;
    final dy = (h - src.height * scale) / 2;
    c.drawImageRect(
        src,
        Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()),
        Rect.fromLTWH(dx, dy, src.width * scale, src.height * scale),
        Paint()
          ..imageFilter = ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24));
    final pic = rec.endRecording();
    final out = await pic.toImage(w, h);
    pic.dispose();
    src.dispose();
    return out;
  }
}

// 背景组件：有背景图时显示预渲染的模糊图，否则铺背景色
class MediaBackdropWidget extends StatelessWidget {
  const MediaBackdropWidget({super.key});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<ui.Image?>(
      future: MediaBackdrop.obtain(),
      builder: (context, snap) {
        final img = snap.data;
        if (img != null) {
          return RawImage(image: img, fit: BoxFit.cover);
        }
        return ColoredBox(color: MediaBackdrop.bgColor);
      },
    );
  }
}
