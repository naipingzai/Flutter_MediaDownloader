import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/task_manager.dart';
import 'theme.dart';
import 'no_glass/no_glass.dart';

class MediaBackdrop {
  MediaBackdrop._();

  static Color get bgColor => BackgroundPreset.colors[TaskManager
      .instance.settings.background
      .clamp(0, BackgroundPreset.colors.length - 1)];
}

/// 应用背景唯一数据源：共享解码后的背景图/背景色与明暗判断，供所有页面复用
class AppBackgroundStore extends ChangeNotifier {
  AppBackgroundStore._();

  static final AppBackgroundStore instance = AppBackgroundStore._();

  ui.Image? _image;
  bool _hasImage = false;
  double? _imageLuminance;
  Color? _imageColor;
  int _stamp = -1;
  bool _initialized = false;
  bool _loading = false;
  bool _reloadAgain = false;
  Color _color = MediaBackdrop.bgColor;
  bool _dark = false;

  ui.Image? get image => _image;
  bool get hasImage => _hasImage;
  Color get color => _color;
  bool get dark => _dark;

  /// 液态玻璃取色使用固定颜色：背景图平均色，无图时使用背景色预设
  Color get glassPickColor => _imageColor ?? _color;

  void ensureInitialized() {
    if (_initialized) return;
    _initialized = true;
    _color = MediaBackdrop.bgColor;
    _dark = _computeDark();
    TaskManager.instance.backgroundChanges.listen((_) => reload());
    TaskManager.instance.changes.listen((_) => _syncColor());
    reload();
  }

  void _syncColor() {
    final color = MediaBackdrop.bgColor;
    final dark = _computeDark();
    if (color == _color && dark == _dark) return;
    _color = color;
    _dark = dark;
    notifyListeners();
  }

  bool _computeDark() {
    if (_hasImage && _imageLuminance != null) return _imageLuminance! < 0.45;
    return MediaBackdrop.bgColor.computeLuminance() < 0.45;
  }

  Future<void> reload() async {
    if (_loading) {
      _reloadAgain = true;
      return;
    }
    _loading = true;
    try {
      do {
        _reloadAgain = false;
        await _loadOnce();
      } while (_reloadAgain);
    } catch (_) {
      // 兜底：_loadOnce 内部异常不得让 _loading 卡死（否则背景状态永远不刷新）
    } finally {
      _loading = false;
      if (_reloadAgain) {
        _reloadAgain = false;
        unawaited(reload());
      }
    }
  }

  Future<void> _loadOnce() async {
    final stamp = await TaskManager.instance.backgroundStamp();
    if (stamp == _stamp) {
      _syncColor();
      return;
    }
    // 只有成功取到字节后才更新 stamp；读取失败时保留旧 stamp 以便下次重试，
    // 但清除背景（stamp==0）必须立即生效并同步内存状态
    if (stamp == 0) {
      _stamp = 0;
      final old = _image;
      _image = null;
      _hasImage = false;
      _imageLuminance = null;
      _imageColor = null;
      old?.dispose();
      _color = MediaBackdrop.bgColor;
      _dark = _computeDark();
      notifyListeners();
      return;
    }
    final bytes = await TaskManager.instance.readBackgroundBytes();
    if (bytes == null || bytes.isEmpty) {
      // 文件此刻不可读（删除/占用竞态）：按清除处理，避免 UI 卡在旧背景
      _stamp = 0;
      final old = _image;
      _image = null;
      _hasImage = false;
      _imageLuminance = null;
      _imageColor = null;
      old?.dispose();
      _color = MediaBackdrop.bgColor;
      _dark = _computeDark();
      notifyListeners();
      return;
    }
    _stamp = stamp;
    try {
      double? luminance;
      Color? pickedColor;
      try {
        final preview = await ui.instantiateImageCodec(bytes, targetWidth: 64);
        final pf = await preview.getNextFrame();
        final data =
            await pf.image.toByteData(format: ui.ImageByteFormat.rawRgba);
        pf.image.dispose();
        preview.dispose();
        if (data != null) {
          luminance = _avgLuminance(data);
          pickedColor = _pickFixedColor(data);
        }
      } catch (_) {}
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 1280);
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (_stamp != stamp) {
        frame.image.dispose();
        return;
      }
      final old = _image;
      _image = frame.image;
      _hasImage = true;
      _imageLuminance = luminance;
      _imageColor = pickedColor;
      _color = MediaBackdrop.bgColor;
      _dark = _computeDark();
      old?.dispose();
      notifyListeners();
    } catch (_) {}
  }

  /// 从背景缩略图中取出现次数最多的主色作为固定取色（每通道量化 5bit）
  static Color _pickFixedColor(ByteData data) {
    final bytes = data.buffer.asUint8List();
    final buckets = <int, List<int>>{};
    for (var i = 0; i + 3 < bytes.length; i += 4) {
      final r = bytes[i];
      final g = bytes[i + 1];
      final b = bytes[i + 2];
      final key = ((r >> 3) << 10) | ((g >> 3) << 5) | (b >> 3);
      final v = buckets.putIfAbsent(key, () => [0, 0, 0, 0]);
      v[0] += r;
      v[1] += g;
      v[2] += b;
      v[3] += 1;
    }
    if (buckets.isEmpty) return Colors.transparent;
    List<int>? best;
    for (final v in buckets.values) {
      if (best == null || v[3] > best[3]) best = v;
    }
    final count = best![3];
    return Color.fromARGB(
        255, best[0] ~/ count, best[1] ~/ count, best[2] ~/ count);
  }

  static double _avgLuminance(ByteData data) {
    final bytes = data.buffer.asUint8List();
    var sum = 0.0;
    var count = 0;
    for (var i = 0; i + 3 < bytes.length; i += 4) {
      sum += 0.2126 * bytes[i] + 0.7152 * bytes[i + 1] + 0.0722 * bytes[i + 2];
      count++;
    }
    return count == 0 ? 0 : (sum / count) / 255.0;
  }
}

/// 让玻璃等依赖背景取色的组件在背景变化时自动重建
class AppBackgroundScope extends InheritedNotifier<AppBackgroundStore> {
  const AppBackgroundScope({
    super.key,
    required AppBackgroundStore store,
    required super.child,
  }) : super(notifier: store);

  static AppBackgroundStore? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<AppBackgroundScope>()
      ?.notifier;
}

/// 应用级背景：背景图与背景色共用同一渲染层，所有路由共享同一份解码结果
class AppBackground extends StatelessWidget {
  const AppBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final store = AppBackgroundStore.instance;
    store.ensureInitialized();
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final image = store.image;
        return Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              child: image != null
                  ? RawImage(
                      image: image,
                      fit: BoxFit.cover,
                      alignment: Alignment.center,
                    )
                  : NoGlass.surface(
                      color: store.color,
                      radius: 0,
                      borderWidth: 0,
                      child: const SizedBox.expand(),
                    ),
            ),
            AppBackgroundScope(store: store, child: child),
          ],
        );
      },
    );
  }
}
