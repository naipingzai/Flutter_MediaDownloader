import 'dart:convert';
import 'dart:io';

import '../engines.dart';
import '../http_client.dart';
import '../models.dart';
import '../native/mediadl.dart';
import '../native/mediadl_isolate.dart';
import '../platform_common.dart';
import '../platform_contract.dart';


class _NullCtx implements TaskContext {
  @override
  void log(String msg) {}
  @override
  void progress(double v) {}
  @override
  void status(String msg) {}
  @override
  void transfer(int received, int total) {}
  @override
  bool get cancelled => false;
  @override
  void emit(Work work, {String kind = 'normal'}) {}
}


class BiliPlatform {
  static const apiBase = 'https://api.bilibili.com';

  static Future<void> run({
    required HttpClientWrapper http,
    required String outputRoot,
    required String rawInput,
    required String cookie,
    required Settings settings,
    required TaskContext ctx,
  }) async {
    final core = MediaDlCore.instance;
    final ua = UA.bili;
    final referer = 'https://www.bilibili.com/';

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
          ctx: ctx,
        );
      }
      return;
    }

    var favId = '';
    final ml = RegExp(r'ml(\d{6,})').firstMatch(rawInput);
    final mediaId = RegExp(r'media_id[=:](\d{6,})').firstMatch(rawInput);
    if (ml != null) {
      favId = ml.group(1)!;
    } else if (mediaId != null) {
      favId = mediaId.group(1)!;
    }
    if (favId.isNotEmpty) {
      await _runFavlist(
        http: http,
        favId: favId,
        cookie: cookie,
        ctx: ctx,
        ua: ua,
        referer: referer,
      );
      return;
    }

    final collM = RegExp(r'channel/(collection|series)detail')
        .firstMatch(rawInput);
    final sidM = RegExp(r'[?&]sid=(\d{4,})').firstMatch(rawInput);
    final midM = RegExp(r'space\.bilibili\.com/(\d{4,})').firstMatch(rawInput);
    if (collM != null && sidM != null && midM != null) {
      await _runSeason(
        http: http,
        mid: midM.group(1)!,
        sid: sidM.group(1)!,
        isSeries: collM.group(1) == 'series',
        cookie: cookie,
        ctx: ctx,
        ua: ua,
        referer: referer,
      );
      return;
    }

    if (favId.isEmpty && _wantsOwnFav(rawInput)) {
      await _runOwnFavlists(
        http: http,
        cookie: cookie,
        ctx: ctx,
        ua: ua,
        referer: referer,
      );
      return;
    }

    final mid = core.biliExtractMid(rawInput);
    if (mid.isNotEmpty &&
        (rawInput.contains('space.bilibili.com') ||
            rawInput.contains('/space/') ||
            RegExp(r'^\d+$').hasMatch(rawInput.trim()))) {
      await _runSpace(
        http: http,
        mid: mid,
        cookie: cookie,
        ctx: ctx,
        ua: ua,
        referer: referer,
      );
      return;
    }

    var bvid = core.biliExtractBvid(rawInput);
    if (bvid.isEmpty) {
      final url = core.extractUrl(rawInput);
      if (url.isNotEmpty && url.contains('b23.tv')) {
        final finalUrl = await http.resolveRedirect(
          url,
          ua: ua,
          cookie: cookie,
        );
        ctx.log('重定向到: $finalUrl');
        bvid = core.biliExtractBvid(finalUrl);
      }
      bvid = bvid.isEmpty ? core.biliExtractBvid(url) : bvid;
    }
    if (bvid.isEmpty) {
      throw MediaDlException('无法提取 BV 号');
    }
    final view = await fetchView(http, bvid, cookie, ua, referer, ctx);
    ctx.log('标题: ${view.title}');
    _emitBiliWork(ctx, view);
  }

  static void _emitBiliWork(
    TaskContext ctx,
    Work view, {
    String? groupTitle,
    int? groupIndex,
  }) {
    var v = view;
    if (groupTitle != null) {
      v = v.copyWith(groupTitle: groupTitle, groupIndex: groupIndex ?? 0);
    }
    ctx.emit(v, kind: 'bili');
  }

  static Future<void> _runSeason({
    required HttpClientWrapper http,
    required String mid,
    required String sid,
    required bool isSeries,
    required String cookie,
    required TaskContext ctx,
    required String ua,
    required String referer,
  }) async {
    final core = MediaDlCore.instance;
    final keys = await fetchWbiKeys(http, cookie, ua, referer);
    final items = <Map<String, dynamic>>[];
    var name = '合集$sid';
    var total = 0;
    var page = 1;
    while (page <= 100) {
      if (ctx.cancelled) throw MediaDlException('已取消');
      final wts = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
      final params = isSeries
          ? <String, String>{
              'mid': mid,
              'series_id': sid,
              'pn': '$page',
              'ps': '30',
              'order': 'desc',
              'platform': 'web',
              'web_location': '1550101',
            }
          : <String, String>{
              'mid': mid,
              'season_id': sid,
              'pagenum': '$page',
              'pagesize': '30',
              'platform': 'web',
              'web_location': '1550101',
            };
      final signed = core.biliWbiSign(
        jsonEncode(params),
        keys.$1,
        keys.$2,
        wts,
      );
      final url = isSeries
          ? '$apiBase/x/series/archives?$signed'
          : '$apiBase/x/polymer/web-space/seasons_archives_list?$signed';
      final r = await http.getText(
        url,
        ua: ua,
        referer: 'https://space.bilibili.com/$mid',
        cookie: cookie,
      );
      if (!r.ok) {
        throw MediaDlException('合集请求失败 HTTP=${r.code}');
      }
      final root = (jsonDecode(
        await mediadlParse((c) => c.biliParseSeason(r.body)),
      ) as Map).cast<String, dynamic>();
      if (root['ok'] != 1) {
        throw MediaDlException(
          root['error'] as String? ?? '合集解析失败（请确认链接是合集页链接）',
        );
      }
      name = (root['name'] as String?) ?? name;
      if (name.isEmpty) name = '合集$sid';
      total = (root['total'] as num?)?.toInt() ?? total;
      final pageItems = ((root['items'] as List?) ?? [])
          .whereType<Map>()
          .map((m) => m.cast<String, dynamic>())
          .toList();
      if (pageItems.isEmpty) break;
      items.addAll(pageItems);
      ctx.log('合集「$name」第 $page 页，累计 ${items.length}/$total');
      if (items.length >= total) break;
      page++;
      await Future<void>.delayed(const Duration(milliseconds: 700));
    }
    if (items.isEmpty) {
      throw MediaDlException('该合集没有视频');
    }
    ctx.log('合集「$name」共 ${items.length} 个视频，拆分为独立任务');
    var idx = 0;
    for (final it in items) {
      if (ctx.cancelled) throw MediaDlException('已取消');
      idx++;
      final bv = it['bvid'] as String? ?? '';
      if (bv.isEmpty) continue;
      try {
        final view = await fetchView(http, bv, cookie, ua, referer, ctx);
        _emitBiliWork(ctx, view, groupTitle: name, groupIndex: idx);
      } on MediaDlException catch (e) {
        ctx.log('分集解析失败: $bv（$e）');
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
  }

  static Future<Work> fetchView(
    HttpClientWrapper http,
    String bvid,
    String cookie,
    String ua,
    String referer,
    TaskContext? ctx,
  ) async {
    final r = await http.getText(
      '$apiBase/x/web-interface/view?bvid=$bvid',
      ua: ua,
      referer: referer,
      cookie: cookie,
    );
    if (!r.ok) {
      throw MediaDlException('视频信息请求失败 HTTP=${r.code}');
    }
    return Work.fromResultJson(
      await mediadlParse((c) => c.biliParseView(r.body)),
    );
  }

  static Future<(String, String)> fetchWbiKeys(
    HttpClientWrapper http,
    String cookie,
    String ua,
    String referer,
  ) async {
    final r = await http.getText(
      '$apiBase/x/web-interface/nav',
      ua: ua,
      referer: referer,
      cookie: cookie,
    );
    if (!r.ok) {
      throw MediaDlException('获取 WBI key 失败 HTTP=${r.code}');
    }
    final root = (jsonDecode(r.body) as Map).cast<String, dynamic>();
    final wbi = ((root['data'] as Map?)?['wbi_img'] as Map?)
        ?.cast<String, dynamic>();
    if (wbi == null) {
      throw MediaDlException('nav 响应缺少 wbi_img');
    }
    String keyOf(String url) {
      final slash = url.lastIndexOf('/');
      final dot = url.lastIndexOf('.');
      if (slash < 0) return '';
      return dot > slash
          ? url.substring(slash + 1, dot)
          : url.substring(slash + 1);
    }

    final imgKey = keyOf(wbi['img_url'] as String? ?? '');
    final subKey = keyOf(wbi['sub_url'] as String? ?? '');
    if (imgKey.isEmpty || subKey.isEmpty) {
      throw MediaDlException('WBI key 解析失败');
    }
    return (imgKey, subKey);
  }

  static Future<String> fetchPlayurl(
    HttpClientWrapper http,
    String bvid,
    String cid,
    String cookie,
    String ua,
    String referer,
    TaskContext ctx,
  ) async {
    final core = MediaDlCore.instance;
    final keys = await fetchWbiKeys(http, cookie, ua, referer);
    final wts = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
    final signed = core.biliWbiSign(
      jsonEncode({
        'bvid': bvid,
        'cid': cid,
        'fnval': '4048',
        'fnver': '0',
        'fourk': '1',
        'qn': '127',
      }),
      keys.$1,
      keys.$2,
      wts,
    );
    for (final ep in ['/x/player/wbi/playurl?', '/x/player/playurl?']) {
      final r = await http.getText(
        '$apiBase$ep$signed',
        ua: ua,
        referer: referer,
        cookie: cookie,
      );
      if (!r.ok) continue;
      final parsed = await mediadlParse((c) => c.biliParsePlayurl(r.body));
      final root = (jsonDecode(parsed) as Map).cast<String, dynamic>();
      if (root['ok'] == 1) return parsed;
      if (ep.endsWith('wbi/playurl?')) continue;
      throw MediaDlException(root['error'] as String? ?? '获取播放地址失败');
    }
    throw MediaDlException('获取播放地址失败（Cookie 可能失效或需大会员）');
  }

  static Future<TaskOutcome> downloadView({
    required HttpClientWrapper http,
    required Work view,
    required String outputRoot,
    required String cookie,
    required Settings settings,
    required TaskContext ctx,
  }) async {
    final core = MediaDlCore.instance;
    final ua = UA.bili;
    final referer = 'https://www.bilibili.com/';
    final dir = workDirFor(outputRoot, view, PlatformId.bilibili);
    final mediaDir = await ensureMediaDir(dir);
    final files = <String>[];

    if (settings.saveMeta) {
      await saveInfoJson(dir, view, PlatformId.bilibili);
    }
    if (view.cover.isNotEmpty) {
      final coverPath =
          '${dir.path}/${core.sanitizeFilename(workBaseName(view, PlatformId.bilibili), maxBytes: 100)}_cover.jpg';
      try {
        await http.downloadToFile(
          view.cover,
          coverPath,
          ua: ua,
          referer: referer,
        );
      } catch (_) {}
    }

    final pages = view.pages.isEmpty ? [Page(view.cid, '')] : view.pages;
    final multi = pages.length > 1;
    var pageIdx = 0;
    var mergedAll = true;
    for (final page in pages) {
      if (ctx.cancelled) throw MediaDlException('已暂停');
      pageIdx++;
      ctx.log('分 P $pageIdx/${pages.length}：${page.part}');
      final playJson = await fetchPlayurl(
        http,
        view.workId,
        page.cid,
        cookie,
        ua,
        referer,
        ctx,
      );
      final play = (jsonDecode(playJson) as Map).cast<String, dynamic>();
      final videoUrl = play['video'] as String? ?? '';
      final audioUrl = play['audio'] as String? ?? '';
      ctx.log('清晰度: ${play['quality_name']} (${play['quality']})');
      if (videoUrl.isEmpty) {
        throw MediaDlException('响应中无播放地址');
      }
      final groupBase = view.groupTitle.isEmpty
          ? null
          : core.sanitizeFilename(
              'P${view.groupIndex.toString().padLeft(2, '0')}_${view.title.isEmpty ? view.workId : view.title}',
              maxBytes: 100,
            );
      final base =
          groupBase ??
          (multi
              ? '${workBaseName(view, PlatformId.bilibili)}_P${pageIdx.toString().padLeft(2, '0')}'
              : workBaseName(view, PlatformId.bilibili));
      final videoPath = '${mediaDir.path}/$base.video.m4s';
      await http.downloadToFile(
        videoUrl,
        videoPath,
        ua: ua,
        referer: referer,
        cookie: cookie,
        onProgress: (r, t) {
          ctx.transfer(r, t);
          ctx.progress(t > 0 ? r / t * 0.45 : 0.2);
        },
        isCancelled: () => ctx.cancelled,
      );
      var audioPath = '';
      if (audioUrl.isNotEmpty) {
        audioPath = '${mediaDir.path}/$base.audio.m4s';
        try {
          await http.downloadToFile(
            audioUrl,
            audioPath,
            ua: ua,
            referer: referer,
            cookie: cookie,
            onProgress: (r, t) {
              ctx.transfer(r, t);
              ctx.progress(t > 0 ? 0.45 + r / t * 0.45 : 0.7);
            },
            isCancelled: () => ctx.cancelled,
          );
        } catch (_) {
          audioPath = '';
          ctx.log('音频下载失败，仅保留视频');
        }
      }
      final outMp4 = '${mediaDir.path}/$base.mp4';
      if (await FfmpegUtil.merge(videoPath, audioPath, outMp4)) {
        try {
          await File(videoPath).delete();
        } catch (_) {}
        if (audioPath.isNotEmpty) {
          try {
            await File(audioPath).delete();
          } catch (_) {}
        }
        files.add(outMp4);
        ctx.log('已保存: $outMp4');
      } else {
        mergedAll = false;
        ctx.log('ffmpeg 不可用或合并失败，分离流改存 mp4/m4a');
        try {
          final newVideo = '${mediaDir.path}/$base.mp4';
          await File(videoPath).rename(newVideo);
          files.add(newVideo);
          if (audioPath.isNotEmpty) {
            final newAudio = '${mediaDir.path}/$base.m4a';
            await File(audioPath).rename(newAudio);
            files.add(newAudio);
          }
        } catch (e) {
          ctx.log('分离流改名失败（$e）');
        }
      }
      ctx.progress(pageIdx / pages.length);
    }

    if (settings.saveComments && view.aid.isNotEmpty) {
      try {
        final r = await http.getText(
          '$apiBase/x/v2/reply?oid=${view.aid}&type=1&pn=1&ps=20&sort=1',
          ua: ua,
          referer: referer,
          cookie: cookie,
        );
        if (r.ok) {
          await saveComments(
              dir,
              parseCommentsJson(
                  await mediadlParse((c) => c.biliParseComments(r.body))));
        }
      } catch (_) {}
    }

    return TaskOutcome(
      title: view.title.isEmpty ? view.workId : view.title,
      author: view.author.name,
      workId: view.workId,
      outputDir: dir.path,
      files: files,
      note: mergedAll ? '' : '音视频未合并（需要 ffmpeg），已保留分离流',
    );
  }

  static Future<List<Work>> fetchSpaceWorks({
    required HttpClientWrapper http,
    required String mid,
    required String cookie,
    TaskContext? ctx,
    int limit = 50,
  }) async {
    final ua = UA.bili;
    final referer = 'https://www.bilibili.com/';
    final core = MediaDlCore.instance;
    final keys = await fetchWbiKeys(http, cookie, ua, referer);
    final bvids = <String>[];
    var page = 1;
    var totalPages = 1;
    do {
      if (ctx != null && ctx.cancelled) break;
      final wts = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
      final signed = core.biliWbiSign(
        jsonEncode({
          'mid': mid,
          'ps': '30',
          'pn': page.toString(),
          'order': 'pubdate',
          'platform': 'web',
          'web_location': '1550101',
        }),
        keys.$1,
        keys.$2,
        wts,
      );
      final r = await http.getText(
        '$apiBase/x/space/wbi/arc/search?$signed',
        ua: ua,
        referer: referer,
        cookie: cookie,
      );
      if (!r.ok) {
        throw MediaDlException('空间投稿请求失败 HTTP=${r.code}');
      }
      final root =
          (jsonDecode(await mediadlParse((c) => c.biliParseSpace(r.body)))
                  as Map)
              .cast<String, dynamic>();
      if (root['ok'] != 1) {
        throw MediaDlException(root['error'] as String? ?? '接口返回错误');
      }
      bvids.addAll(((root['bvids'] as List?) ?? []).cast<String>());
      totalPages = ((root['total_pages'] as num?)?.toInt() ?? 1).clamp(1, 20);
      page++;
      await Future<void>.delayed(const Duration(milliseconds: 600));
    } while (page <= totalPages && bvids.length < limit);
    final works = <Work>[];
    for (final bv in bvids.take(limit)) {
      if (ctx != null && ctx.cancelled) break;
      try {
        final view = await fetchView(
          http,
          bv,
          cookie,
          ua,
          referer,
          ctx ?? _NullCtx(),
        );
        _emitBiliWork(ctx ?? _NullCtx(), view);
        works.add(view);
      } on MediaDlException {
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    return works;
  }

  static Future<void> _runSpace({
    required HttpClientWrapper http,
    required String mid,
    required String cookie,
    required TaskContext ctx,
    required String ua,
    required String referer,
  }) async {
    final core = MediaDlCore.instance;
    final keys = await fetchWbiKeys(http, cookie, ua, referer);
    final bvids = <String>[];
    var page = 1;
    var totalPages = 1;
    do {
      if (ctx.cancelled) throw MediaDlException('已取消');
      final wts = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
      final signed = core.biliWbiSign(
        jsonEncode({
          'mid': mid,
          'ps': '30',
          'pn': page.toString(),
          'order': 'pubdate',
          'platform': 'web',
          'web_location': '1550101',
        }),
        keys.$1,
        keys.$2,
        wts,
      );
      final r = await http.getText(
        '$apiBase/x/space/wbi/arc/search?$signed',
        ua: ua,
        referer: referer,
        cookie: cookie,
      );
      if (!r.ok) {
        throw MediaDlException('空间投稿请求失败 HTTP=${r.code}');
      }
      final root = (jsonDecode(
        await mediadlParse((c) => c.biliParseSpace(r.body)),
      ) as Map).cast<String, dynamic>();
      if (root['ok'] != 1) {
        throw MediaDlException(root['error'] as String? ?? '接口返回错误');
      }
      bvids.addAll(((root['bvids'] as List?) ?? []).cast<String>());
      totalPages = ((root['total_pages'] as num?)?.toInt() ?? 1).clamp(1, 50);
      page++;
      await Future<void>.delayed(const Duration(milliseconds: 700));
    } while (page <= totalPages);
    ctx.log('UP主投稿 ${bvids.length} 个');
    for (final bv in bvids) {
      if (ctx.cancelled) throw MediaDlException('已取消');
      final view = await fetchView(http, bv, cookie, ua, referer, ctx);
      _emitBiliWork(ctx, view);
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
  }

  static bool _wantsOwnFav(String rawInput) {
    final t = rawInput.trim();
    return t.isEmpty || t == 'fav:mine' || t.contains('我的收藏夹');
  }

  static Future<void> _runOwnFavlists({
    required HttpClientWrapper http,
    required String cookie,
    required TaskContext ctx,
    required String ua,
    required String referer,
  }) async {
    final mid = RegExp(r'DedeUserID=(\d+)').firstMatch(cookie)?.group(1) ?? '';
    if (mid.isEmpty) {
      throw MediaDlException(
        '未设置 Cookie 或 Cookie 中无 DedeUserID，无法获取自己的收藏夹（点左侧「账号」按钮设置）',
      );
    }
    final r = await http.getText(
      '$apiBase/x/v3/fav/folder/created/list-all?up_mid=$mid&type=1',
      ua: ua,
      referer: referer,
      cookie: cookie,
    );
    if (!r.ok) {
      throw MediaDlException('收藏夹列表请求失败 HTTP=${r.code}（Cookie 可能失效或未登录）');
    }
    final root = (jsonDecode(r.body) as Map).cast<String, dynamic>();
    if ((root['code'] as num?)?.toInt() != 0) {
      throw MediaDlException(
        '收藏夹列表获取失败：code=${root['code']} ${root['message'] ?? ''}',
      );
    }
    final data = root['data'];
    final rawList = data is List
        ? data
        : (data is Map ? ((data['list'] as List?) ?? const []) : const []);
    final folders = <(String, String)>[
      for (final f in rawList.whereType<Map>())
        (
          ((f['id'] as num?)?.toInt() ?? 0).toString(),
          f['title'] as String? ?? '',
        ),
    ].where((x) => x.$1 != '0').toList();
    if (folders.isEmpty) {
      throw MediaDlException('该账号没有创建的收藏夹');
    }
    ctx.log('自己的收藏夹 ${folders.length} 个');
    for (final (id, title) in folders) {
      if (ctx.cancelled) throw MediaDlException('已取消');
      ctx.log('解析收藏夹「$title」（$id）');
      await _runFavlist(
        http: http,
        favId: id,
        cookie: cookie,
        ctx: ctx,
        ua: ua,
        referer: referer,
        title: title,
      );
    }
  }

  static Future<void> _runFavlist({
    required HttpClientWrapper http,
    required String favId,
    required String cookie,
    required TaskContext ctx,
    required String ua,
    required String referer,
    String title = '',
  }) async {
    final items = <Map<String, dynamic>>[];
    var page = 1;
    var hasMore = true;
    while (hasMore && page <= 50) {
      if (ctx.cancelled) throw MediaDlException('已取消');
      final r = await http.getText(
        '$apiBase/x/v3/fav/resource/list?media_id=$favId&pn=$page&ps=20&platform=web',
        ua: ua,
        referer: referer,
        cookie: cookie,
      );
      if (!r.ok) {
        throw MediaDlException('收藏夹请求失败 HTTP=${r.code}');
      }
      final root = (jsonDecode(
        await mediadlParse((c) => c.biliParseFavlist(r.body)),
      ) as Map).cast<String, dynamic>();
      for (final m in ((root['items'] as List?) ?? [])) {
        items.add((m as Map).cast<String, dynamic>());
      }
      hasMore = root['has_more'] == 1;
      page++;
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    ctx.log('收藏夹${title.isEmpty ? "" : "「$title」"} ${items.length} 个视频');
    for (final it in items) {
      if (ctx.cancelled) throw MediaDlException('已取消');
      final bv = it['bvid'] as String;
      try {
        final view = await fetchView(http, bv, cookie, ua, referer, ctx);
        _emitBiliWork(ctx, view);
      } on MediaDlException catch (e) {
        ctx.log('视频解析失败: $bv（$e）');
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
  }
}

class BilibiliAdapter extends PlatformAdapter {
  const BilibiliAdapter();

  @override
  ({
    String ua,
    String referer,
  }) get net => (ua: UA.bili, referer: 'https://www.bilibili.com/');

  @override
  bool get usesHls => true;

  @override
  String get defaultKind => 'bili';

  @override
  List<Work> expandWork(String kind, Work work) {
    if (kind != 'bili' || work.pages.length <= 1) return [work];
    return [
      for (var i = 0; i < work.pages.length; i++)
        work.copyWith(
          cid: work.pages[i].cid,
          pages: [work.pages[i]],
          groupTitle: work.title,
          groupIndex: i + 1,
        ),
    ];
  }

  @override
  String workUrl(String workId, String shareUrl) {
    if (shareUrl.isNotEmpty) return shareUrl;
    if (workId.isEmpty) return '';
    return 'https://www.bilibili.com/video/$workId';
  }

  @override
  String authorUrl(String authorId, String authorSecUid) {
    if (authorId.isEmpty) return '';
    return 'https://space.bilibili.com/$authorId';
  }

  static const _referer = 'https://www.bilibili.com/';

  @override
  Future<void> parse(ParseRequest req, PlatformRuntime rt) async {
    final core = MediaDlCore.instance;
    var text = req.rawInput.trim();
    if (req.mode == 1) {
      if (text.isEmpty) {
        final mid =
            RegExp(r'DedeUserID=(\d+)').firstMatch(req.cookie)?.group(1) ?? '';
        if (mid.isEmpty) {
          throw MediaDlException('未设置 B 站 Cookie，无法解析自己的投稿（点右上角「账号」按钮设置）');
        }
        text = mid;
      }
      final mid = core.biliExtractMid(text);
      if (mid.isEmpty) throw MediaDlException('无法提取 UP 主 mid');
      final works = await BiliPlatform.fetchSpaceWorks(
        http: rt.http,
        mid: mid,
        cookie: req.cookie,
        limit: 50,
      );
      for (final w in works) {
        if (req.ctx.cancelled) throw MediaDlException('已取消');
        req.ctx.emit(w);
      }
      return;
    }
    if (req.mode == 2 && text.isEmpty) text = 'fav:mine';
    if (text.isEmpty) throw MediaDlException('请先粘贴链接');
    await BiliPlatform.run(
      http: rt.http,
      outputRoot: req.outputRoot,
      rawInput: text,
      cookie: req.cookie,
      settings: req.settings,
      ctx: req.ctx,
    );
  }

  @override
  Future<TaskOutcome> download(DownloadRequest req, PlatformRuntime rt) async {
    if (req.kind == 'bili') {
      return BiliPlatform.downloadView(
        http: rt.http,
        view: req.work,
        outputRoot: req.outputRoot,
        cookie: req.cookie,
        settings: req.settings,
        ctx: req.ctx,
      );
    }
    return downloadDefaultMedias(req, rt);
  }

  @override
  Future<AccountInfo> account(HttpClientWrapper http, String cookie) async {
    if (cookie.isEmpty) return const AccountInfo();
    try {
      final r = await http.getText(
        '${BiliPlatform.apiBase}/x/web-interface/nav',
        ua: UA.bili,
        referer: _referer,
        cookie: cookie,
        retries: 2,
      );
      if (!r.ok) {
        return AccountInfo(
          error: '网络请求失败 HTTP=${r.code}'
              '${r.error.isEmpty ? "" : "（${r.error}）"}，检查网络/代理后重试',
        );
      }
      final root = (jsonDecode(r.body) as Map).cast<String, dynamic>();
      final apiCode = (root['code'] as num?)?.toInt();
      final data = (root['data'] as Map?)?.cast<String, dynamic>();
      final isLogin = data?['isLogin'];
      final loggedIn =
          isLogin == true || (isLogin is num && isLogin.toInt() == 1);
      if (data != null && loggedIn) {
        return AccountInfo(
          name: data['uname'] as String? ?? '',
          id: (data['mid'] as num?)?.toString() ??
              data['mid']?.toString() ??
              '',
          avatar: data['face'] as String? ?? '',
        );
      }
      return AccountInfo(
        error: switch (apiCode) {
          -101 => 'Cookie 未登录或已失效，请重新复制',
          -412 || -352 => '接口风控拦截（$apiCode），Cookie 本身可能有效',
          _ => '校验未通过（code ${apiCode ?? '?'}）：${root['message'] ?? ''}',
        },
      );
    } catch (e) {
      return AccountInfo(error: e.toString());
    }
  }

  @override
  Map<String, String> avatarHeaders() =>
      {'referer': 'https://www.bilibili.com/'};

  @override
  Future<String> extractAuthorLink({
    required String input,
    required HttpClientWrapper http,
    required String cookie,
  }) async {
    final core = MediaDlCore.instance;
    final url = core.extractUrl(input);
    if (url.isEmpty) throw MediaDlException('请先粘贴作品链接');
    final finalUrl =
        await http.resolveRedirect(url, ua: UA.bili, cookie: cookie);
    var mid = core.biliExtractMid(finalUrl);
    if (mid.isEmpty) mid = core.biliExtractMid(input);
    if (mid.isNotEmpty) return 'https://space.bilibili.com/$mid';
    var bvid = core.biliExtractBvid(finalUrl);
    if (bvid.isEmpty) bvid = core.biliExtractBvid(input);
    if (bvid.isEmpty) {
      throw MediaDlException('无法从链接中识别 BV 号或作者 UID');
    }
    final work = await BiliPlatform.fetchView(
      http,
      bvid,
      cookie,
      UA.bili,
      _referer,
      null,
    );
    if (work.author.id.isEmpty) throw MediaDlException('未获取到作者 UID');
    return 'https://space.bilibili.com/${work.author.id}';
  }
}
