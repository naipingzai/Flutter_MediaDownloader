import 'dart:io';

import 'dart:convert';

import '../engines.dart';
import '../http_client.dart';
import '../models.dart';
import '../native/mediadl_isolate.dart';
import '../platform_common.dart';
import '../platform_contract.dart';


class HongguoPlatform {
  static const site = 'https://hongguoduanju.com';
  static const siteReelshort = 'https://www.reelshort.com';
  static const siteDramabox = 'https://www.dramabox.com';

  static Future<void> run({
    required HttpClientWrapper http,
    required HlsEngine hls,
    required String outputRoot,
    required String rawInput,
    required String cookie,
    required Settings settings,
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
            settings: settings,
            ctx: ctx);
      }
      return;
    }
    final ua = UA.hg;
    final link = (jsonDecode(
            await mediadlParse((c) => c.hgParseLink(rawInput))) as Map)
        .cast<String, dynamic>();
    if (link['ok'] != 1) {
      throw MediaDlException('无法识别短剧链接');
    }
    final platform = link['platform'] as String;
    final seriesId = link['series_id'] as String;
    final bookId = link['book_id'] as String;
    final slug = link['slug'] as String;

    String pageUrl;
    String pageReferer;
    switch (platform) {
      case 'reelshort':
        pageUrl = '$siteReelshort/movie/$slug-$bookId';
        pageReferer = '$siteReelshort/';
        break;
      case 'dramabox':
        pageUrl = '$siteDramabox/drama/$bookId';
        pageReferer = '$siteDramabox/';
        break;
      default:
        pageUrl = '$site/player/$seriesId';
        pageReferer = site;
    }
    final r = await http.getText(pageUrl, ua: ua, referer: pageReferer, cookie: cookie);
    if (!r.ok) {
      throw MediaDlException('拉取剧集页失败 HTTP=${r.code}');
    }
    final series = (jsonDecode(await mediadlParse(
            (c) => c.hgParseSeries(platform, r.body, bookId, slug))) as Map)
        .cast<String, dynamic>();
    if (series['ok'] != 1) {
      throw MediaDlException(series['error'] as String? ?? '剧集解析失败');
    }
    final title = series['title'] as String? ?? 'untitled';
    final eps = ((series['eps'] as List?) ?? []).whereType<Map>().toList();
    ctx.log('剧集: $title  共 ${eps.length} 集');

    final urls = List<String?>.filled(eps.length, null);
    var got = 0;
    var next = 0;
    Future<void> resolveWorker() async {
      while (true) {
        if (ctx.cancelled) return;
        final i = next;
        if (i >= eps.length) return;
        next = next + 1;
        final ep = eps[i].cast<String, dynamic>();
        if ((ep['url'] as String?)?.isNotEmpty == true) {
          urls[i] = ep['url'] as String;
          got++;
          continue;
        }
        final vid = ep['vid'] as String? ?? '';
        try {
          if (vid.startsWith('reelshort:')) {
            final parts = vid.substring('reelshort:'.length).split(':');
            if (parts.length >= 4) {
              final epUrl =
                  '$siteReelshort/episodes/episode-${parts[1]}-${parts[3]}-${parts[0]}-${parts[2]}?play_time=1';
              final er = await http.getText(epUrl,
                  ua: ua, referer: '$siteReelshort/', cookie: cookie);
              if (er.ok) {
                final p = (jsonDecode(
                        await mediadlParse((c) => c.hgParseEpisode('reelshort', er.body))) as Map)
                    .cast<String, dynamic>();
                if (p['ok'] == 1) {
                  urls[i] = p['url'] as String;
                  got++;
                }
              }
            }
          } else {
            final candidates = <String>[
              if (seriesId.isNotEmpty) '$site/player/$seriesId/$vid',
              '$site/player/_/$vid',
            ];
            for (final c in candidates) {
              final er = await http.getText(c, ua: ua, referer: site, cookie: cookie);
              if (!er.ok) continue;
              final p = (jsonDecode(
                      await mediadlParse((c) => c.hgParseEpisode('hongguo', er.body))) as Map)
                  .cast<String, dynamic>();
              if (p['ok'] == 1) {
                urls[i] = p['url'] as String;
                got++;
                break;
              }
            }
          }
        } catch (_) {}
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }

    final workers = <Future<void>>[];
    final n = settings.threads < eps.length ? settings.threads : eps.length;
    for (var s = 0; s < (n == 0 ? 1 : n); s++) {
      workers.add(resolveWorker());
    }
    await Future.wait(workers);
    ctx.log('解析到 $got/${eps.length} 集播放地址');

    final medias = <Media>[];
    for (var i = 0; i < eps.length; i++) {
      final url = urls[i];
      if (url == null || url.isEmpty) continue;
      medias.add(Media(
        url: url,
        type: url.contains('.m3u8') ? 'hls' : 'video',
        ext: 'mp4',
        quality: 'E${(i + 1).toString().padLeft(3, '0')}',
      ));
    }
    if (medias.isEmpty) {
      throw MediaDlException('未解析到任何分集直链');
    }
    final work = Work(
        workId: seriesId.isNotEmpty ? seriesId : bookId,
        title: title,
        shareUrl: rawInput.trim(),
        author: Author(name: '短剧'),
        mediaType: 'series',
        medias: medias);
    ctx.emit(work, kind: 'hongguo');
  }

  static Future<TaskOutcome> downloadSeries({
    required HttpClientWrapper http,
    required HlsEngine hls,
    required Work work,
    required String outputRoot,
    required String cookie,
    required Settings settings,
    required TaskContext ctx,
  }) async {
    final dir = namedDir(outputRoot, PlatformId.hongguo, work.title);
    final mediaDir = await ensureMediaDir(dir);
    await saveInfoJson(dir, work, PlatformId.hongguo);
    final files = <String>[];
    var okCount = 0;
    for (var i = 0; i < work.medias.length; i++) {
      if (ctx.cancelled) throw MediaDlException('已暂停');
      final m = work.medias[i];
      final name = m.quality.isEmpty
          ? 'E${(i + 1).toString().padLeft(3, '0')}'
          : m.quality;
      final dest = '${mediaDir.path}/$name.mp4';
      try {
        if (m.type == 'hls') {
          await hls.download(m.url, dest,
              ua: UA.hg,
              referer: site,
              cookie: cookie,
              onProgress: (p) => ctx.progress((i + p) / work.medias.length),
              isCancelled: () => ctx.cancelled);
        } else {
          await http.downloadToFile(m.url, dest,
              ua: UA.hg,
              referer: site,
              cookie: cookie,
              onProgress: (r, t) {
                ctx.transfer(r, t);
                ctx.progress((i + (t > 0 ? r / t : 0)) / work.medias.length);
              },
              isCancelled: () => ctx.cancelled);
        }
        files.add(dest);
        okCount++;
        ctx.log('$name 已保存');
      } on MediaDlException {
        rethrow;
      } catch (err) {
        ctx.log('下载失败: $name（$err）');
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    ctx.log('完成: 成功 $okCount/${work.medias.length} 集');
    return TaskOutcome(
      title: work.title,
      author: '短剧',
      workId: work.workId,
      outputDir: dir.path,
      files: files,
      note: '已保存 $okCount/${work.medias.length} 集',
    );
  }
}

class HongguoAdapter extends PlatformAdapter {
  const HongguoAdapter();

  @override
  ({
    String ua,
    String referer,
  }) get net => (ua: UA.hg, referer: 'https://hongguoduanju.com');

  @override
  bool get usesHls => true;

  @override
  Directory outputDirFor(
          String platform, String outputRoot, Work work, String kind) =>
      namedDir(outputRoot, PlatformId.hongguo, work.title);

  @override
  String get defaultKind => 'hongguo';

  @override
  Future<void> parse(ParseRequest req, PlatformRuntime rt) async {
    if (req.rawInput.trim().isEmpty) throw MediaDlException('请先粘贴链接');
    await HongguoPlatform.run(
      http: rt.http,
      hls: rt.hls,
      outputRoot: req.outputRoot,
      rawInput: req.rawInput,
      cookie: req.cookie,
      settings: req.settings,
      ctx: req.ctx,
    );
  }

  @override
  Future<TaskOutcome> download(DownloadRequest req, PlatformRuntime rt) async {
    if (req.kind == 'hongguo') {
      return HongguoPlatform.downloadSeries(
        http: rt.http,
        hls: rt.hls,
        work: req.work,
        outputRoot: req.outputRoot,
        cookie: req.cookie,
        settings: req.settings,
        ctx: req.ctx,
      );
    }
    return downloadDefaultMedias(req, rt);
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
