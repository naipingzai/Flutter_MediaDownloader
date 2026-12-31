import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

// 本地视频文件元数据解析：直接读 mp4/mov 容器拿视频轨宽高，无需播放
class VideoMeta {
  VideoMeta._();

  static final Map<String, double?> _aspectCache = {};
  static final Map<String, Future<double?>> _aspectPending = {};
  static const int _maxCoverEntries = 48;
  static final Map<String, Uint8List> _coverCache = {};
  static final List<String> _coverOrder = [];

  static double? cachedAspectOf(File f) => _aspectCache[f.path];

  static void rememberAspect(File f, double aspect) {
    if (aspect > 0) _aspectCache[f.path] = aspect;
  }

  static Future<double?> aspectOf(File f) async {
    final key = f.path;
    if (_aspectCache.containsKey(key)) return _aspectCache[key];
    final pending = _aspectPending[key];
    if (pending != null) return pending;
    final fut = _parseAspect(key);
    _aspectPending[key] = fut;
    try {
      return await fut;
    } finally {
      _aspectPending.remove(key);
    }
  }

  static Future<double?> _parseAspect(String key) async {
    final bool inTest = Platform.environment.containsKey('FLUTTER_TEST');
    final dims = inTest
        ? await _parseMp4Dimensions(key)
        : await Isolate.run(() => _parseMp4Dimensions(key));
    final aspect = (dims != null && dims.$1 > 0 && dims.$2 > 0)
        ? dims.$1 / dims.$2
        : null;
    _aspectCache[key] = aspect;
    return aspect;
  }

  static Uint8List? cachedCover(String path) => _coverCache[path];

  static void cacheCover(String path, Uint8List bytes) {
    if (bytes.isEmpty || _coverCache.containsKey(path)) return;
    _coverCache[path] = bytes;
    _coverOrder.add(path);
    while (_coverOrder.length > _maxCoverEntries) {
      final oldest = _coverOrder.removeAt(0);
      _coverCache.remove(oldest);
    }
  }

  /// 判断一帧画面是否几乎全黑（用于视频封面截取时跳过黑帧）
  static Future<bool> isAllBlackFrame(Uint8List bytes) async {
    if (bytes.isEmpty) return true;
    ui.Codec? codec;
    ui.Image? image;
    try {
      codec = await ui.instantiateImageCodec(bytes, targetWidth: 64);
      final frame = await codec.getNextFrame();
      image = frame.image;
      final data =
          await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return false;
      final pixels = data.buffer.asUint8List(
          data.offsetInBytes, data.lengthInBytes);
      final total = pixels.length ~/ 4;
      if (total == 0) return true;
      var dark = 0;
      for (var i = 0; i + 3 < pixels.length; i += 4) {
        final a = pixels[i + 3];
        if (a < 16 ||
            (pixels[i] <= 16 && pixels[i + 1] <= 16 && pixels[i + 2] <= 16)) {
          dark++;
        }
      }
      return dark >= (total * 0.985).ceil();
    } catch (_) {
      return false;
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  static Future<(int, int)?> _parseMp4Dimensions(String path) async {
    RandomAccessFile? raf;
    try {
      final f = File(path);
      raf = await f.open();
      final fileLen = await f.length();

      // 定位顶层 moov 盒（faststart 文件在头部，普通文件在尾部）
      final moov = await _findTopBox(raf, fileLen, 0, 'moov');
      if (moov == null) return null;
      if (moov.$2 > 32 * 1024 * 1024) return null; // 异常大的 moov 放弃
      await raf.setPosition(moov.$1 + 8);
      final body = await raf.read(moov.$2 - 8);
      final bd = ByteData.sublistView(body);

      // 遍历 moov 下的 trak，取视频轨（hdlr = vide）的 tkhd 宽高
      var off = 0;
      while (off + 8 <= bd.lengthInBytes) {
        final size = bd.getUint32(off);
        final type = String.fromCharCodes(
            body.sublist(off + 4, off + 8));
        if (size < 8) break;
        if (type == 'trak') {
          final dims = _dimsFromTrak(bd, body, off + 8, off + size);
          if (dims != null) return dims;
        }
        off += size;
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      await raf?.close();
    }
  }

  static Future<(int, int)?> _findTopBox(
      RandomAccessFile raf, int fileLen, int start, String type) async {
    var off = start;
    while (off + 8 <= fileLen) {
      await raf.setPosition(off);
      final raw = await raf.read(16);
      if (raw.length < 8) return null;
      final bd = ByteData.sublistView(raw);
      var size = bd.getUint32(0);
      final t = String.fromCharCodes(raw.sublist(4, 8));
      if (size == 0) size = fileLen - off;
      if (size == 1) {
        if (raw.length < 16) return null;
        size = bd.getUint64(8);
      }
      if (t == type) return (off, size);
      if (size < 8) return null;
      off += size;
    }
    return null;
  }

  // 在 trak 内找 tkhd（宽高）与 mdia/hdlr（轨道类型），视频轨才返回
  static (int, int)? _dimsFromTrak(ByteData bd, Uint8List body, int start,
      int end) {
    int? width;
    int? height;
    var isVideo = false;
    var off = start;
    while (off + 8 <= end) {
      final size = bd.getUint32(off);
      final type = String.fromCharCodes(body.sublist(off + 4, off + 8));
      if (size < 8) break;
      final dataStart = off + 8;
      if (type == 'tkhd' && size >= 8 + 84) {
        final version = body[dataStart];
        final whOff = dataStart + (version == 1 ? 88 : 76);
        if (whOff + 8 <= off + size) {
          width = bd.getUint32(whOff) >> 16;
          height = bd.getUint32(whOff + 4) >> 16;
          final matOff = dataStart + (version == 1 ? 52 : 40);
          if (matOff + 20 <= off + size) {
            final a = bd.getInt32(matOff).abs();
            final b = bd.getInt32(matOff + 4).abs();
            final c = bd.getInt32(matOff + 12).abs();
            final d = bd.getInt32(matOff + 16).abs();
            if (b > a || c > d) {
              final tmp = width;
              width = height;
              height = tmp;
            }
          }
        }
      } else if (type == 'mdia' && size >= 16) {
        if (_hdlrIsVideo(bd, body, dataStart, off + size)) isVideo = true;
      }
      off += size;
    }
    if (!isVideo || width == null || height == null) return null;
    return (width, height);
  }

  static bool _hdlrIsVideo(
      ByteData bd, Uint8List body, int start, int end) {
    var off = start;
    while (off + 8 <= end) {
      final size = bd.getUint32(off);
      final type = String.fromCharCodes(body.sublist(off + 4, off + 8));
      if (size < 8) break;
      if (type == 'hdlr' && size >= 20) {
        final handler = String.fromCharCodes(body.sublist(off + 16, off + 20));
        return handler == 'vide';
      }
      off += size;
    }
    return false;
  }
}
