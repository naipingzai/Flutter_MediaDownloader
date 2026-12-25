import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui show ImageByteFormat, instantiateImageCodec;
import 'dart:typed_data';

import 'http_client.dart';
import 'models.dart';
import 'native/mediadl.dart';

class DownloadEngine {
  DownloadEngine(this.http, {this.threads = 3});

  final HttpClientWrapper http;
  final int threads;

  Future<List<String>> downloadMedias(
    List<Media> medias,
    String baseName,
    String destDir, {
    String ua = UA.hls,
    String referer = '',
    String cookie = '',
    void Function(int received, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final saved = <String>[];
    final multi = medias.length > 1;
    var index = 0;
    for (final media in medias) {
      if (isCancelled != null && isCancelled()) {
        throw MediaDlException('已取消');
      }
      final suffix = multi ? '_${++index}' : '';
      final dest = '$destDir/$baseName$suffix.${media.ext}';
      try {
        await http.downloadToFile(
          media.url,
          dest,
          ua: ua,
          referer: referer,
          cookie: cookie,
          onProgress: onProgress,
          isCancelled: isCancelled,
        );
        saved.add(dest);
      } on MediaDlException {
        rethrow;
      } catch (_) {
      }
      if (index < medias.length) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
    return saved;
  }
}

class HlsEngine {
  HlsEngine(this.http, {this.segmentsConcurrency = 8});

  final HttpClientWrapper http;
  final int segmentsConcurrency;

  Future<String> download(
    String url,
    String outPath, {
    String ua = UA.hls,
    String referer = '',
    String cookie = '',
    void Function(double progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final probe = await http.getText(
      url,
      ua: ua,
      referer: referer,
      cookie: cookie,
    );
    if (!probe.ok) {
      throw MediaDlException('拉取失败 HTTP=${probe.code}（${probe.error}）: $url');
    }
    if (!probe.body.startsWith('#EXTM3U')) {
      final bytes = probe.bytes;
      if (bytes == null || bytes.isEmpty) {
        throw MediaDlException('直链内容为空');
      }
      await File(outPath).writeAsBytes(bytes, flush: true);
      return 'mp4';
    }

    final parsed = jsonDecodeResult(
      MediaDlCore.instance.hlsParse(probe.body, url),
    );
    if (parsed['master'] == 1) {
      final variant = parsed['best_variant'] as String? ?? '';
      if (variant.isEmpty) {
        throw MediaDlException('主播放列表未找到可用码率');
      }
      final r2 = await http.getText(
        variant,
        ua: ua,
        referer: referer,
        cookie: cookie,
      );
      if (!r2.ok) {
        throw MediaDlException('拉取媒体播放列表失败 HTTP=${r2.code}');
      }
      final p2 = jsonDecodeResult(
        MediaDlCore.instance.hlsParse(r2.body, variant),
      );
      return _downloadSegments(
        p2,
        outPath,
        ua,
        referer,
        cookie,
        onProgress,
        isCancelled,
      );
    }
    return _downloadSegments(
      parsed,
      outPath,
      ua,
      referer,
      cookie,
      onProgress,
      isCancelled,
    );
  }

  Future<String> _downloadSegments(
    Map<String, dynamic> pl,
    String outPath,
    String ua,
    String referer,
    String cookie,
    void Function(double progress)? onProgress,
    bool Function()? isCancelled,
  ) async {
    final initUrl = pl['init'] as String? ?? '';
    final segs = (pl['segments'] as List?) ?? const [];
    if (segs.isEmpty) {
      throw MediaDlException('m3u8 中没有分片');
    }
    final workDir = Directory('${outPath}.segments');
    if (!workDir.existsSync()) {
      workDir.createSync(recursive: true);
    }
    final keyCache = <String, Uint8List>{};
    final failed = <int>[];
    var next = 0; // 下一个待领取分片（事件循环内同步领取，无竞态）
    var completed = 0;

    Future<void> worker() async {
      while (true) {
        if (isCancelled != null && isCancelled()) {
          return;
        }
        final i = next;
        if (i >= segs.length) {
          return;
        }
        next = next + 1;
        final seg = (segs[i] as Map).cast<String, dynamic>();
        final segPath = '${workDir.path}/${i.toString().padLeft(5, '0')}.ts';
        if (File(segPath).existsSync() && File(segPath).lengthSync() > 0) {
          completed++;
          onProgress?.call(completed / segs.length);
          continue;
        }
        try {
          final data = await _fetchSegmentBytes(
            seg,
            ua,
            referer,
            cookie,
            keyCache,
          );
          await File(segPath).writeAsBytes(data, flush: true);
        } catch (_) {
          failed.add(i);
        }
        completed++;
        onProgress?.call(completed / segs.length);
      }
    }

    final workers = <Future<void>>[];
    final n = segmentsConcurrency < segs.length
        ? segmentsConcurrency
        : segs.length;
    for (var s = 0; s < n; s++) {
      workers.add(worker());
    }
    await Future.wait(workers);

    if (isCancelled != null && isCancelled()) {
      throw MediaDlException('已取消');
    }
    if (failed.isNotEmpty) {
      throw MediaDlException('有 ${failed.length} 个分片下载失败，可重试续传');
    }

    final out = File(outPath);
    final sink = out.openWrite();
    try {
      if (initUrl.isNotEmpty) {
        final ir = await http.getBytes(
          initUrl,
          ua: ua,
          referer: referer,
          cookie: cookie,
        );
        if (ir.bytes != null) {
          sink.add(ir.bytes!);
        }
      }
      for (var i = 0; i < segs.length; i++) {
        final f = File('${workDir.path}/${i.toString().padLeft(5, '0')}.ts');
        await sink.addStream(f.openRead());
      }
      await sink.flush();
      await sink.close();
    } catch (_) {
      await sink.close();
      rethrow;
    }
    try {
      workDir.deleteSync(recursive: true);
    } catch (_) {}
    return 'mp4';
  }

  Future<Uint8List> _fetchSegmentBytes(
    Map<String, dynamic> seg,
    String ua,
    String referer,
    String cookie,
    Map<String, Uint8List> keyCache,
  ) async {
    final segUrl = seg['url'] as String? ?? '';
    final method = seg['key_method'] as String? ?? '';
    if (method == 'AES-128') {
      final keyUri = seg['key_uri'] as String? ?? '';
      var key = keyCache[keyUri];
      if (key == null) {
        final kr = await http.getBytes(
          keyUri,
          ua: ua,
          referer: referer,
          cookie: cookie,
        );
        if (kr.bytes == null || kr.bytes!.length != 16) {
          throw MediaDlException('密钥拉取失败: $keyUri');
        }
        key = kr.bytes!;
        keyCache[keyUri] = key;
      }
      Uint8List iv;
      final ivHex = seg['key_iv'] as String? ?? '';
      if (ivHex.isEmpty) {
        iv = MediaDlCore.instance.hlsSeqIv((seg['key_seq'] as num).toInt());
      } else {
        iv = HlsEngine.hexToBytes(ivHex);
        if (iv.length != 16) {
          throw MediaDlException('IV 长度非法');
        }
      }
      final raw = await http.getBytes(
        segUrl,
        ua: ua,
        referer: referer,
        cookie: cookie,
      );
      if (raw.bytes == null) {
        throw MediaDlException('分片拉取失败 HTTP=${raw.code}');
      }
      return MediaDlCore.instance.hlsDecrypt(raw.bytes!, key, iv);
    }
    final r = await http.getBytes(
      segUrl,
      ua: ua,
      referer: referer,
      cookie: cookie,
    );
    if (r.bytes == null || r.bytes!.isEmpty) {
      throw MediaDlException('分片拉取失败 HTTP=${r.code}');
    }
    return r.bytes!;
  }

  Future<String> recordLive(
    String url,
    String outPath, {
    String ua = UA.hls,
    String referer = '',
    String cookie = '',
    int maxSeconds = 0,
    void Function(String status)? onStatus,
    bool Function()? isCancelled,
  }) async {
    final out = File(outPath);
    final sink = out.openWrite(mode: FileMode.append);
    var playlistUrl = url;
    final seen = <String>{};
    final keyCache = <String, Uint8List>{};
    var initWritten = false;
    var wroteAny = false;
    final start = DateTime.now();
    var consecutiveErrors = 0;
    try {
      while (true) {
        if (isCancelled != null && isCancelled()) break;
        if (maxSeconds > 0 &&
            DateTime.now().difference(start).inSeconds >= maxSeconds) {
          break;
        }
        final r = await http.getText(
          playlistUrl,
          ua: ua,
          referer: referer,
          cookie: cookie,
        );
        if (!r.ok || !r.body.startsWith('#EXTM3U')) {
          consecutiveErrors++;
          if (consecutiveErrors >= 8) {
            if (!wroteAny) {
              throw MediaDlException('直播流拉取失败 HTTP=${r.code}（可能未开播）');
            }
            break; // 已录到内容：流中断则收尾保存
          }
          await Future<void>.delayed(const Duration(seconds: 2));
          continue;
        }
        consecutiveErrors = 0;
        final parsed = jsonDecodeResult(
          MediaDlCore.instance.hlsParse(r.body, playlistUrl),
        );
        if (parsed['master'] == 1) {
          final variant = parsed['best_variant'] as String? ?? '';
          if (variant.isNotEmpty) playlistUrl = variant;
          await Future<void>.delayed(const Duration(milliseconds: 800));
          continue;
        }
        final initUrl = parsed['init'] as String? ?? '';
        if (initUrl.isNotEmpty && !initWritten) {
          final ir = await http.getBytes(
            initUrl,
            ua: ua,
            referer: referer,
            cookie: cookie,
          );
          if (ir.bytes != null) {
            sink.add(ir.bytes!);
            wroteAny = true;
          }
          initWritten = true;
        }
        final segs = (parsed['segments'] as List?) ?? const [];
        for (final raw in segs) {
          final seg = (raw as Map).cast<String, dynamic>();
          final segUrl = seg['url'] as String? ?? '';
          if (segUrl.isEmpty || !seen.add(segUrl)) continue;
          try {
            final data = await _fetchSegmentBytes(
              seg,
              ua,
              referer,
              cookie,
              keyCache,
            );
            sink.add(data);
            wroteAny = true;
          } catch (_) {
          }
        }
        if (onStatus != null) {
          final len = out.existsSync() ? await out.length() : 0;
          final elapsed = DateTime.now().difference(start);
          final two = (int v) => v.toString().padLeft(2, '0');
          onStatus(
            '录制中 ${two(elapsed.inMinutes)}:${two(elapsed.inSeconds % 60)} · '
            '${len >= 1024 * 1024 ? "${(len / 1024 / 1024).toStringAsFixed(1)} MB" : "${(len / 1024).toStringAsFixed(0)} KB"}',
          );
        }
        if (r.body.contains('#EXT-X-ENDLIST')) break;
        await Future<void>.delayed(const Duration(milliseconds: 2000));
      }
    } finally {
      await sink.flush();
      await sink.close();
    }
    if (!wroteAny || !out.existsSync() || out.lengthSync() == 0) {
      throw MediaDlException('未录到直播数据（可能未开播或流不可用）');
    }
    return outPath;
  }

  static Map<String, dynamic> jsonDecodeResult(String json) {
    return (jsonDecode(json) as Map).cast<String, dynamic>();
  }

  static Uint8List hexToBytes(String hex) {
    final s = hex.toLowerCase().startsWith('0x') ? hex.substring(2) : hex;
    final out = Uint8List(s.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(s.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }
}

class FfmpegUtil {
  static bool? _available;

  static Future<bool> availableAsync() async {
    final cached = _available;
    if (cached != null) return cached;
    try {
      final r = await Process.run('ffmpeg', ['-version'], runInShell: true);
      _available = r.exitCode == 0;
    } catch (_) {
      _available = false;
    }
    return _available!;
  }

  static Future<bool> merge(String video, String audio, String outMp4) async {
    if (!await availableAsync()) return false;
    final args = <String>[
      '-y',
      '-loglevel',
      'error',
      '-i',
      video,
      if (audio.isNotEmpty) ...['-i', audio],
      '-c',
      'copy',
      outMp4,
    ];
    try {
      final r = await Process.run('ffmpeg', args, runInShell: true);
      return r.exitCode == 0 &&
          File(outMp4).existsSync() &&
          File(outMp4).lengthSync() > 0;
    } catch (_) {
      return false;
    }
  }
}


Future<String> unifyImageToPng(String path) async {
  final ext = path.contains('.') ? path.split('.').last.toLowerCase() : '';
  if (ext == 'png' || ext == 'gif' || ext.isEmpty) return path;
  try {
    final file = File(path);
    if (!file.existsSync() || file.lengthSync() == 0) return path;
    final bytes = await file.readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) return path;
    final pngPath = '${path.substring(0, path.length - ext.length)}png';
    final pngFile = File(pngPath);
    await pngFile.writeAsBytes(data.buffer.asUint8List(), flush: true);
    try {
      if (pngPath != path) file.deleteSync();
    } catch (_) {}
    return pngPath;
  } catch (_) {
    return path; // 解码失败等异常：保留原文件
  }
}
