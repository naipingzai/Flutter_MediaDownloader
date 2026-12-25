import 'dart:convert';

import 'engines.dart';
import 'http_client.dart';
import 'models.dart';
import 'native/mediadl_isolate.dart';
import 'native/mediadl.dart';
import 'platforms_douyin_bili.dart';


class XhsPlatform {
  static const site = 'https://www.xiaohongshu.com';

  static Future<void> run({
    required HttpClientWrapper http,
    required String outputRoot,
    required String rawInput,
    required String cookie,
    required Settings settings,
    required TaskContext ctx,
  }) async {
    final core = MediaDlCore.instance;
    final ua = UA.xhs;
    final referer = 'https://www.xiaohongshu.com/';

    final lines = splitInputLines(rawInput);
    if (lines.length > 1) {
      for (final line in lines) {
        if (ctx.cancelled) throw MediaDlException('已取消');
        await run(
            http: http,
            outputRoot: outputRoot,
            rawInput: line,
            cookie: cookie,
            settings: settings,
            ctx: ctx);
      }
      return;
    }

    final userId = core.xhsExtractUserId(rawInput);
    if (userId.isNotEmpty) {
      final r = await http.getText('$site/user/profile/$userId',
          ua: ua, referer: referer, cookie: cookie);
      if (!r.ok) {
        throw MediaDlException('作者页请求失败 HTTP=${r.code}（多半需要登录 cookie）');
      }
      final root =
          (jsonDecode(
                  await mediadlParse((c) => c.xhsParseUserPage(r.body))) as Map)
              .cast<String, dynamic>();
      if (root['ok'] != 1) {
        throw MediaDlException(root['error'] as String? ?? '作者页解析失败');
      }
      final notes = ((root['notes'] as List?) ?? []).cast<String>();
      ctx.log('作者 ${root['nickname']} 笔记 ${notes.length} 篇');
      for (final nid in notes) {
        if (ctx.cancelled) throw MediaDlException('已取消');
        try {
          final work = await fetchNote(
              http: http, noteId: nid, cookie: cookie, ua: ua, referer: referer);
          ctx.emit(work);
        } on MediaDlException catch (err) {
          ctx.log('笔记解析失败: $nid（$err）');
        }
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
      return;
    }

    var noteId = core.xhsExtractNoteId(rawInput);
    if (noteId.isEmpty) {
      final url = core.extractUrl(rawInput);
      if (url.isNotEmpty) {
        final finalUrl = await http.resolveRedirect(url, ua: ua, cookie: cookie);
        noteId = core.xhsExtractNoteId(finalUrl);
        if (noteId.isEmpty) {
          final r = await http.getText(url, ua: ua, referer: referer, cookie: cookie);
          if (r.ok) {
            noteId = core.xhsExtractNoteId(r.body);
          }
        }
      }
    }
    if (noteId.isEmpty) {
      throw MediaDlException('无法提取笔记 ID');
    }
    final work = await fetchNote(
        http: http, noteId: noteId, cookie: cookie, ua: ua, referer: referer);
    ctx.log('标题: ${work.title}（${work.medias.length} 个文件）');
    ctx.emit(work);
  }

  static Future<Work> fetchNote({
    required HttpClientWrapper http,
    required String noteId,
    required String cookie,
    required String ua,
    required String referer,
  }) async {
    final r = await http.getText('$site/explore/$noteId',
        ua: ua, referer: referer, cookie: cookie);
    if (!r.ok) {
      throw MediaDlException('HTTP=${r.code}（笔记不可访问，多半需要登录 cookie）');
    }
    return Work.fromResultJson(
        await mediadlParse((c) => c.xhsParseNote(r.body, noteId)));
  }
}


class WeiboPlatform {
  static const ajaxBase = 'https://weibo.com/ajax';

  static Future<void> run({
    required HttpClientWrapper http,
    required String outputRoot,
    required String rawInput,
    required int mode,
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
            outputRoot: outputRoot,
            rawInput: line,
            mode: mode,
            cookie: cookie,
            settings: settings,
            ctx: ctx);
      }
      return;
    }
    if (cookie.isEmpty) {
      throw MediaDlException('需要微博登录 Cookie（点左侧「账号」按钮设置）');
    }
    final ua = UA.wbpc;
    final referer = 'https://weibo.com/';
    var input = rawInput.trim();

    final m1 = RegExp(r'weibo\.com/\d{6,}/([0-9]{10,}|[A-Za-z][A-Za-z0-9]{4,15})')
        .firstMatch(input);
    final m2 = RegExp(r'(?:m\.)?weibo\.c[n|om]/status(?:es)?/([0-9A-Za-z]{6,20})')
        .firstMatch(input);
    final m3 = RegExp(r'weibo\.com/sshow/([0-9A-Za-z]{6,20})').firstMatch(input);
    final isPostLink = m1 != null || m2 != null || m3 != null;
    if (mode == 0 && !isPostLink) {
      throw MediaDlException('未识别到微博链接；下载用户作品请切换到「用户相册」模式');
    }
    if (mode == 1 && isPostLink) {
      throw MediaDlException('检测到单条微博链接，请切换到「单条微博」模式解析');
    }
    var showId = '';
    if (m1 != null) {
      showId = m1.group(1)!;
    } else if (m2 != null) {
      showId = m2.group(1)!;
    } else if (m3 != null) {
      showId = m3.group(1)!;
    }
    if (showId.isNotEmpty) {
      await _runSingleShowAjax(
          http: http,
          id: showId,
          cookie: cookie,
          ctx: ctx,
          ua: ua,
          referer: referer);
      return;
    }

    var input2 = input;
    final uMatch = RegExp(r'/u/(\d{6,})').firstMatch(input2);
    if (uMatch != null) {
      input2 = uMatch.group(1)!;
    }
    var uid = '';
    if (RegExp(r'^\d{6,}$').hasMatch(input2)) {
      uid = input2;
    } else {
      final m = RegExp(r'weibo\.com/u/(\d{6,})').firstMatch(input2);
      if (m != null) {
        uid = m.group(1)!;
      } else {
        final nick = core_extract(input2);
        final r = await http.getText('https://m.weibo.cn/n/$nick',
            ua: UA.wb, referer: 'https://m.weibo.cn/', cookie: cookie);
        final m2u = RegExp(r'/u/(\d{6,})').firstMatch(r.finalUrl);
        if (m2u == null) {
          throw MediaDlException('无效账号（昵称解析失败）: $nick（建议直接粘贴 UID 数字）');
        }
        uid = m2u.group(1)!;
      }
    }

    var nickname = uid;
    var avatarUrl = '';
    try {
      final nameR = await http.getText('$ajaxBase/profile/info?uid=$uid',
          ua: ua, referer: referer, cookie: cookie);
      if (nameR.ok) {
        final core2 = MediaDlCore.instance;
        final n = core2.jsonGet(nameR.body, 'data.user.screen_name');
        if (n.isNotEmpty) nickname = n;
        avatarUrl = core2.jsonGet(nameR.body, 'data.user.avatar_large');
        if (avatarUrl.isEmpty) {
          avatarUrl = core2.jsonGet(nameR.body, 'data.user.profile_image_url');
        }
      }
    } catch (_) {}
    ctx.log('账号: $nickname ($uid)');

    final byMid = <String, List<Media>>{};
    var page = 0;
    while (true) {
      if (ctx.cancelled) throw MediaDlException('已取消');
      page++;
      final r = await http.getText(
          '$ajaxBase/statuses/mymblog?uid=$uid&page=$page&count=20',
          ua: ua,
          referer: 'https://weibo.com/u/$uid',
          cookie: cookie);
      if (r.code == 418 || r.code == 432) {
        throw MediaDlException('触发反爬（HTTP=${r.code}），请更新微博登录 Cookie');
      }
      if (!r.ok) {
        ctx.log('第 $page 页抓取失败 HTTP=${r.code}，停止翻页');
        break;
      }
      final root = (jsonDecode(
              await mediadlParse((c) => c.wbAjaxParseMymblog(r.body))) as Map)
          .cast<String, dynamic>();
      if (root['ok'] != 1) {
        throw MediaDlException(root['error'] as String? ?? '相册解析失败');
      }
      for (final item in ((root['items'] as List?) ?? [])) {
        final m = (item as Map).cast<String, dynamic>();
        final url = m['url'] as String? ?? '';
        final mid = m['mid'] as String? ?? '';
        if (url.isEmpty || mid.isEmpty) continue;
        final index = (m['index'] as num?)?.toInt() ?? 1;
        final isVideo = m['video'] == '1';
        var ext = isVideo ? 'mp4' : 'jpg';
        final dot = url.lastIndexOf('.');
        final q = url.indexOf('?');
        if (dot >= 0 && (q < 0 || dot < q) && dot + 1 < url.length) {
          final e2 = url.substring(dot + 1, q < 0 ? null : q);
          if (e2.length <= 5) ext = e2;
        }
        byMid.putIfAbsent(mid, () => []).add(Media(
            url: url,
            type: isVideo ? 'video' : 'image',
            ext: ext,
            quality: '${mid}_$index'));
      }
      ctx.log('第 $page 页，累计 ${byMid.length} 条微博');
      final hasMore = root['has_more'] == 1;
      if (!hasMore) break;
      await Future<void>.delayed(const Duration(milliseconds: 900));
      final cap =
          settings.weiboMaxPages > 0 ? settings.weiboMaxPages.clamp(1, 50) : 50;
      if (page >= cap) break;
    }
    if (byMid.isEmpty) {
      ctx.log('未发现媒体');
      return;
    }
    for (final entry in byMid.entries) {
      if (ctx.cancelled) throw MediaDlException('已取消');
      final mid = entry.key;
      final group = entry.value;
      final hasImage = group.any((m) => m.type == 'image');
      ctx.emit(Work(
          workId: mid,
          title: '微博_$mid',
          cover: hasImage
              ? group.firstWhere((m) => m.type == 'image').url
              : avatarUrl, // 无封面 → 作者头像
          author: Author(name: nickname, id: uid, avatar: avatarUrl),
          mediaType: group.length > 1 ? 'images' : group.first.type,
          medias: group));
    }
    ctx.log('共解析 ${byMid.length} 条微博，逐条送入下载');
  }

  static String core_extract(String text) =>
      MediaDlCore.instance.extractUrl(text).isNotEmpty
          ? MediaDlCore.instance.extractUrl(text)
          : text.trim();

  static Future<void> _runSingleShowAjax({
    required HttpClientWrapper http,
    required String id,
    required String cookie,
    required TaskContext ctx,
    required String ua,
    required String referer,
  }) async {
    ctx.log('单条微博 $id');
    final r = await http.getText('$ajaxBase/statuses/show?id=$id',
        ua: ua, referer: referer, cookie: cookie);
    if (r.code == 418 || r.code == 432) {
      throw MediaDlException('触发反爬（HTTP=${r.code}），请更新微博登录 Cookie');
    }
    if (!r.ok) {
      throw MediaDlException('微博详情请求失败 HTTP=${r.code}');
    }
    final root = (jsonDecode(
            await mediadlParse((c) => c.wbAjaxParseShow(r.body))) as Map)
        .cast<String, dynamic>();
    if (root['ok'] != 1) {
      throw MediaDlException(root['error'] as String? ?? '微博详情解析失败');
    }
    final items = ((root['items'] as List?) ?? [])
        .whereType<Map>()
        .map((m) => m.cast<String, dynamic>())
        .toList();
    if (items.isEmpty) {
      throw MediaDlException('该微博没有可下载的媒体（可能是纯文字动态）');
    }
    final medias = <Media>[];
    for (final it in items) {
      final url = it['url'] as String? ?? '';
      if (url.isEmpty) continue;
      final isVideo = it['video'] == '1';
      var ext = isVideo ? 'mp4' : 'jpg';
      final dot = url.lastIndexOf('.');
      final q = url.indexOf('?');
      if (dot >= 0 && (q < 0 || dot < q) && dot + 1 < url.length) {
        final e2 = url.substring(dot + 1, q < 0 ? null : q);
        if (e2.length <= 5) ext = e2;
      }
      medias.add(Media(
          url: url,
          type: isVideo ? 'video' : 'image',
          ext: ext,
          quality: '${id}_${it['index'] ?? 1}'));
    }
    if (medias.isEmpty) {
      throw MediaDlException('该微博没有可下载的媒体');
    }
    final text = root['text'] as String? ?? '';
    final author = root['author'] as String? ?? '';
    ctx.log('微博内容: $text（${medias.length} 个媒体）');
    final firstImage = medias.firstWhere((m) => m.type == 'image',
        orElse: () => medias.first);
    ctx.emit(Work(
        workId: id,
        title: text.isEmpty ? '微博 $id' : text,
        desc: text,
        cover: firstImage.type == 'image' ? firstImage.url : '',
        author: Author(name: author),
        mediaType: medias.length > 1 ? 'images' : medias.first.type,
        medias: medias));
  }
}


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
    final core = MediaDlCore.instance;
    final ua = UA.hg;
    final link =
        (jsonDecode(core.hgParseLink(rawInput)) as Map).cast<String, dynamic>();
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
    final files = <String>[];
    var okCount = 0;
    for (var i = 0; i < work.medias.length; i++) {
      if (ctx.cancelled) throw MediaDlException('已暂停');
      final m = work.medias[i];
      final name = m.quality.isEmpty
          ? 'E${(i + 1).toString().padLeft(3, '0')}'
          : m.quality;
      final dest = '${dir.path}/$name.mp4';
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
        author: const Author(name: 'HLS'),
        mediaType: 'video',
        medias: [Media(url: input, type: 'hls', ext: 'mp4')]);
    ctx.emit(work, kind: 'hls');
  }
}
