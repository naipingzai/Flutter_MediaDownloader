import 'dart:io';

import '../engines.dart';
import '../http_client.dart';
import '../models.dart';
import '../native/mediadl.dart';
import '../platform_common.dart';
import '../platform_contract.dart';


class HlsPlatform {
  static Future<void> run({
    required HttpClientWrapper http,
    required HlsEngine hls,
    required String outputRoot,
    required String rawInput,
    required String cookie,
    required TaskContext ctx,
  }) async {
    final lines = splitInputLines(rawInput);
    if (lines.length > 1) {
      for (final line in lines) {
        if (ctx.cancelled) throw MediaDlException('已取消');
        await run(
            http: http,
            hls: hls,
            outputRoot: outputRoot,
            rawInput: line,
            cookie: cookie,
            ctx: ctx);
      }
      return;
    }
    final input = rawInput.trim().contains('http')
        ? MediaDlCore.instance.extractUrl(rawInput)
        : rawInput.trim();
    if (input.isEmpty) {
      throw MediaDlException('链接为空');
    }
    final work = Work(
        workId: '',
        title: 'video_${DateTime.now().millisecondsSinceEpoch}',
        shareUrl: input,
        author: const Author(name: 'HLS'),
        mediaType: 'video',
        medias: [Media(url: input, type: 'hls', ext: 'mp4')]);
    ctx.emit(work, kind: 'hls');
  }
}

class HlsAdapter extends PlatformAdapter {
  const HlsAdapter();

  @override
  ({
    String ua,
    String referer,
  }) get net => (ua: UA.hls, referer: '');

  @override
  bool get usesHls => true;

  @override
  bool get sharedOutputDir => true;

  @override
  Directory outputDirFor(
          String platform, String outputRoot, Work work, String kind) =>
      namedDir(outputRoot, PlatformId.hls, '直链下载');

  @override
  String get defaultKind => 'hls';

  @override
  Future<void> parse(ParseRequest req, PlatformRuntime rt) async {
    await HlsPlatform.run(
      http: rt.http,
      hls: rt.hls,
      outputRoot: req.outputRoot,
      rawInput: req.rawInput,
      cookie: req.cookie,
      ctx: req.ctx,
    );
  }

  @override
  Future<TaskOutcome> download(DownloadRequest req, PlatformRuntime rt) async {
    if (req.kind != 'hls') return downloadDefaultMedias(req, rt);
    final name = MediaDlCore.instance
        .sanitizeFilename(req.work.title, maxBytes: 60);
    final safe = name.isEmpty ? 'video' : name;
    final dir = namedDir(req.outputRoot, PlatformId.hls, '直链下载');
    final mediaDir = await ensureMediaDir(dir);
    await saveInfoJson(dir, req.work, PlatformId.hls);
    final out = '${mediaDir.path}/$safe.mp4';
    await rt.hls.download(
      req.work.medias.first.url,
      out,
      ua: UA.hls,
      referer: req.work.medias.first.url,
      cookie: req.cookie,
      onProgress: (p) => req.ctx.progress(p),
      isCancelled: () => req.ctx.cancelled,
    );
    return TaskOutcome(
      title: req.work.title,
      author: 'HLS',
      workId: '',
      outputDir: dir.path,
      files: [out],
    );
  }

  @override
  Future<AccountInfo> account(HttpClientWrapper http, String cookie) async =>
      const AccountInfo();

  @override
  Future<String> extractAuthorLink({
    required String input,
    required HttpClientWrapper http,
    required String cookie,
  }) async {
    throw MediaDlException('该平台暂不支持提取作者链接');
  }
}
