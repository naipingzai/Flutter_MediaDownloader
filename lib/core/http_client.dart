import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'models.dart';

class HttpResult {
  final int code; // -1 = 网络层失败
  final String body;
  final String finalUrl;
  final String error;
  Uint8List? bytes;

  HttpResult(this.code, {this.body = '', this.finalUrl = '', this.error = ''});

  bool get ok => code == 200;
}

class HttpClientWrapper {
  HttpClientWrapper({this.proxy = ''});

  final String proxy;
  final Random _rng = Random();
  HttpClient? _client;

  HttpClient _get() {
    final c = _client;
    if (c != null) return c;
    final nc = HttpClient();
    nc.connectionTimeout = const Duration(seconds: 15);
    if (proxy.isNotEmpty && !proxy.startsWith('socks')) {
      nc.findProxy = (uri) => 'PROXY $proxy';
    }
    _client = nc;
    return nc;
  }

  Future<void> close() async {
    _client?.close(force: true);
    _client = null;
  }

  Future<void> _headers(HttpClientRequest req,
      {required String ua, String referer = '', String cookie = ''}) async {
    req.headers.set(HttpHeaders.userAgentHeader, ua);
    req.headers.set(HttpHeaders.acceptHeader, '*/*');
    req.headers.set(HttpHeaders.acceptLanguageHeader, 'zh-CN,zh;q=0.9');
    if (referer.isNotEmpty) {
      req.headers.set(HttpHeaders.refererHeader, referer);
    }
    if (cookie.isNotEmpty) {
      req.headers.set(HttpHeaders.cookieHeader, cookie);
    }
    req.followRedirects = true;
    req.maxRedirects = 5;
  }

  Future<String> _readBody(HttpClientResponse resp) async {
    final builder = BytesBuilder(copy: true);
    await for (final chunk in resp) {
      builder.add(chunk);
    }
    return utf8.decode(builder.takeBytes(), allowMalformed: true);
  }

  Future<HttpResult> getText(
    String url, {
    String ua = UA.hls,
    String referer = '',
    String cookie = '',
    int retries = 3,
  }) async {
    var lastErr = '';
    for (var attempt = 1; attempt <= retries; attempt++) {
      try {
        final req = await _get().getUrl(Uri.parse(url));
        await _headers(req, ua: ua, referer: referer, cookie: cookie);
        final resp = await req.close().timeout(const Duration(seconds: 20));
        if (resp.statusCode == 200) {
          final finalUrl = resp.redirects.isNotEmpty
              ? resp.redirects.last.location.toString()
              : url;
          final body = await _readBody(resp);
          return HttpResult(200, body: body, finalUrl: finalUrl);
        }
        await resp.drain<void>();
        lastErr = 'HTTP=${resp.statusCode}';
      } catch (e) {
        lastErr = e.toString();
      }
      if (attempt < retries) {
        // 指数退避：app 从后台恢复时，挂起期间超时的连接不会集中快速重试
        final backoff = 500 * (1 << (attempt - 1));
        await Future<void>.delayed(
            Duration(milliseconds: backoff + _rng.nextInt(500)));
      }
    }
    return HttpResult(-1, error: lastErr);
  }

  Future<HttpResult> getBytes(
    String url, {
    String ua = UA.hls,
    String referer = '',
    String cookie = '',
    int retries = 3,
  }) async {
    var lastErr = '';
    for (var attempt = 1; attempt <= retries; attempt++) {
      try {
        final req = await _get().getUrl(Uri.parse(url));
        await _headers(req, ua: ua, referer: referer, cookie: cookie);
        final resp = await req.close().timeout(const Duration(seconds: 30));
        if (resp.statusCode == 200) {
          final builder = BytesBuilder(copy: true);
          await for (final chunk in resp) {
            builder.add(chunk);
          }
          return HttpResult(200)..bytes = builder.takeBytes();
        }
        await resp.drain<void>();
        lastErr = 'HTTP=${resp.statusCode}';
      } catch (e) {
        lastErr = e.toString();
      }
      if (attempt < retries) {
        await Future<void>.delayed(Duration(milliseconds: 300 + _rng.nextInt(500)));
      }
    }
    return HttpResult(-1, error: lastErr);
  }

  Future<String> resolveRedirect(String url, {String ua = UA.hls, String cookie = ''}) async {
    try {
      final req = await _get().openUrl('GET', Uri.parse(url));
      await _headers(req, ua: ua, cookie: cookie);
      final resp = await req.close().timeout(const Duration(seconds: 15));
      await resp.drain<void>();
      if (resp.redirects.isNotEmpty) {
        return resp.redirects.last.location.toString();
      }
      return url;
    } catch (_) {
      return url;
    }
  }

  Future<void> downloadToFile(
    String url,
    String dest, {
    String ua = UA.hls,
    String referer = '',
    String cookie = '',
    int retries = 3,
    void Function(int received, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final destFile = File(dest);
    if (await destFile.exists() && await destFile.length() > 0) {
      return;
    }
    final tmpFile = File('$dest.tmp');
    var lastErr = '';
    for (var attempt = 1; attempt <= retries; attempt++) {
      if (isCancelled != null && isCancelled()) {
        throw MediaDlException('已取消');
      }
      final resumeFrom =
          await tmpFile.exists() ? await tmpFile.length() : 0;
      IOSink? sink;
      try {
        final req = await _get().openUrl('GET', Uri.parse(url));
        await _headers(req, ua: ua, referer: referer, cookie: cookie);
        if (resumeFrom > 0) {
          req.headers.set(HttpHeaders.rangeHeader, 'bytes=$resumeFrom-');
        }
        final resp = await req.close().timeout(const Duration(seconds: 20));
        if (resp.statusCode == 200 && resumeFrom > 0) {
          await resp.drain<void>();
          await tmpFile.delete();
          lastErr = '服务器不支持断点续传';
          continue;
        }
        if (resp.statusCode != 200 && resp.statusCode != 206) {
          await resp.drain<void>();
          lastErr = 'HTTP=${resp.statusCode}';
          continue;
        }
        final contentTotal = resp.contentLength;
        final total = contentTotal > 0 ? contentTotal + resumeFrom : -1;
        var received = resumeFrom;
        sink = tmpFile.openWrite(mode: FileMode.append);
        await for (final chunk in resp) {
          if (isCancelled != null && isCancelled()) {
            throw MediaDlException('已取消');
          }
          sink.add(chunk);
          received += chunk.length;
          if (onProgress != null) {
            onProgress(received, total);
          }
        }
        await sink.flush();
        await sink.close();
        sink = null;
        if (await tmpFile.length() == 0) {
          lastErr = '下载文件为空';
          continue;
        }
        await tmpFile.rename(dest);
        return;
      } on MediaDlException {
        await sink?.close();
        rethrow;
      } catch (e) {
        await sink?.close();
        lastErr = e.toString();
      }
      if (attempt < retries) {
        // 指数退避：app 从后台恢复时，挂起期间超时的连接不会集中快速重试
        final backoff = 500 * (1 << (attempt - 1));
        await Future<void>.delayed(
            Duration(milliseconds: backoff + _rng.nextInt(500)));
      }
    }
    throw MediaDlException('下载失败: $url（$lastErr）');
  }
}
