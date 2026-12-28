import 'dart:io';
import 'dart:typed_data';

// 本地视频文件元数据解析：直接读 mp4/mov 容器拿视频轨宽高，无需播放
class VideoMeta {
  VideoMeta._();

  static final Map<String, double?> _aspectCache = {};

  static Future<double?> aspectOf(File f) async {
    final key = f.path;
    if (_aspectCache.containsKey(key)) return _aspectCache[key];
    final dims = await _parseMp4Dimensions(f);
    final aspect = (dims != null && dims.$1 > 0 && dims.$2 > 0)
        ? dims.$1 / dims.$2
        : null;
    _aspectCache[key] = aspect;
    return aspect;
  }

  static Future<(int, int)?> _parseMp4Dimensions(File f) async {
    RandomAccessFile? raf;
    try {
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
        final whOff = dataStart + (version == 1 ? 84 : 76);
        if (whOff + 8 <= off + size) {
          width = bd.getUint32(whOff) >> 16;
          height = bd.getUint32(whOff + 4) >> 16;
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
