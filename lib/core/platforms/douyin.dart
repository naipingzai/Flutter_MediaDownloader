import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;

import '../engines.dart';
import '../http_client.dart';
import '../models.dart';
import '../native/mediadl.dart';
import '../native/mediadl_isolate.dart';
import '../platform_common.dart';
import '../platform_contract.dart';
import '../storage.dart';


class DouyinPlatform {

  static const apiBase = 'https://www.douyin.com';

  /// 直播录制目录统一放在对应作者目录下：抖音/<作者>/直播_<rid>
  static Directory liveDir(String outputRoot, String rid, String authorName) {
    final author = MediaDlCore.instance.sanitizeFilename(
      authorName.isEmpty ? '未知名' : authorName,
      maxBytes: 60,
    );
    return Directory(
        '$outputRoot/${PlatformId.label(PlatformId.douyin)}/$author/直播_$rid');
  }

  static Future<void> run({
    required HttpClientWrapper http,
    required HlsEngine hls,
    required String outputRoot,
    required String rawInput,
    required String cookie,
    required Settings settings,
    required TaskContext ctx,
    bool liveOnly = false,
  }) async {
    final core = MediaDlCore.instance;
    final ua = UA.dy;
    final referer = 'https://www.douyin.com/?recommend=1';

    final rnd = Random();

    final lines = splitInputLines(rawInput);
    if (lines.length > 1) {
      // 自适应限速（app 自动控制，无需用户分批）：
      // - 正常：条间 1.5~3s 随机延时
      // - 触发风控（非 JSON/403/418/432）：指数退避（3s→6s→12s）后自动重试同一条
      // - 重试 3 次仍风控：跳过该条，基础延时翻倍（上限 60s）后继续后续链接
      var baseDelayMs = 1500;
      var done = 0;
      var failed = 0;
      for (final line in lines) {
        if (ctx.cancelled) throw MediaDlException('已取消');
        done++;
        var attempt = 0;
        while (true) {
          try {
            await run(
              http: http,
              hls: hls,
              outputRoot: outputRoot,
              rawInput: line,
              cookie: cookie,
              settings: settings,
              ctx: ctx,
              liveOnly: liveOnly,
            );
            // 成功：延时向最小值逐步回落
            if (baseDelayMs > 1500) baseDelayMs = baseDelayMs * 3 ~/ 4;
            break;
          } on MediaDlException catch (e) {
            final risk = e.message.contains('风控');
            if (!risk) {
              // 非风控错误（链接无效等）：记录后跳过该条
              failed++;
              ctx.log('第 $done 条失败: ${e.message}');
              break;
            }
            attempt++;
            if (attempt > 3) {
              failed++;
              ctx.log('第 $done 条多次风控，已跳过');
              baseDelayMs = (baseDelayMs * 2).clamp(1500, 60000);
              break;
            }
            // 指数退避等待（期间响应取消），随后自动重试同一条
            final waitMs = baseDelayMs * (1 << attempt);
            ctx.log('第 $done 条触发风控，'
                '${(waitMs / 1000).toStringAsFixed(0)}s 后自动重试（$attempt/3）');
            final steps = waitMs ~/ 500;
            for (var w = 0; w < steps; w++) {
              if (ctx.cancelled) throw MediaDlException('已取消');
              await Future<void>.delayed(const Duration(milliseconds: 500));
            }
          }
        }
        if (done < lines.length) {
          await Future<void>.delayed(
              Duration(milliseconds: baseDelayMs + rnd.nextInt(1500)));
        }
      }
      if (failed > 0) {
        ctx.log('批量完成：成功 ${done - failed} 条，失败 $failed 条');
      }
      return;
    }

    var webRid = core.dyExtractWebRid(rawInput);
    var secUid = core.dyExtractSecUid(rawInput);
    var workId = core.dyExtractAwemeId(rawInput);
    var isAuthor = secUid.isNotEmpty && rawInput.contains('/user/');
    var liveIdIsRoom = webRid.isNotEmpty && rawInput.contains('/reflow/');

    if (webRid.isEmpty || secUid.isEmpty || workId.isEmpty) {
      final url = core.extractUrl(rawInput);
      if (url.isNotEmpty) {
        ctx.log('尝试展开短链...');
        final finalUrl = await http.resolveRedirect(
          url,
          ua: ua,
          cookie: cookie,
        );
        ctx.log('重定向到: $finalUrl');
        if (webRid.isEmpty) {
          webRid = core.dyExtractWebRid(finalUrl);
          liveIdIsRoom =
              webRid.isNotEmpty && finalUrl.contains('/douyin/webcast/reflow/');
        }
        if (secUid.isEmpty) secUid = core.dyExtractSecUid(finalUrl);
        if (workId.isEmpty) workId = core.dyExtractAwemeId(finalUrl);
        if (finalUrl.contains('/user/') && secUid.isNotEmpty) {
          isAuthor = true;
        }
      }
    }

    if (webRid.isNotEmpty) {
      await _runLive(
        http: http,
        hls: hls,
        outputRoot: outputRoot,
        webRid: webRid,
        liveIdIsRoom: liveIdIsRoom,
        cookie: cookie,
        settings: settings,
        ctx: ctx,
      );
      return;
    }
    if (liveOnly) {
      throw MediaDlException('该链接不是直播间链接，请到「作品链接」模式下解析下载');
    }

    if (secUid.isNotEmpty && isAuthor) {
      throw MediaDlException(
        '识别到作者主页链接，请切换到「作者全部作品」模式解析；'
        '或用「提取作者链接」复制作者主页',
      );
    }

    if (workId.isEmpty) {
      final text = rawInput.trim();
      if (text.isNotEmpty &&
          !text.contains('http') &&
          text.replaceAll(RegExp(r'[\s\d]'), '').isNotEmpty) {
        final works = await searchWorks(
          http: http,
          keyword: text,
          cookie: cookie,
          ctx: ctx,
          ua: ua,
        );
        for (final w in works) {
          if (ctx.cancelled) throw MediaDlException('已取消');
          ctx.emit(w);
        }
        return;
      }
      throw MediaDlException('无法从输入中提取作品 ID');
    }

    final work = await fetchDetail(http, workId, cookie, ua, referer, ctx);
    ctx.emit(work);
  }

  static Future<Author> fetchSelfAuthor(
    HttpClientWrapper http,
    String cookie,
    String ua,
    String referer,
    TaskContext? ctx,
  ) async {
    final core = MediaDlCore.instance;
    final query = core.dyBaseParams();
    final signed = core.dySign(query, ua, cookie);
    final r = await http.getText(
      '$apiBase/aweme/v1/web/user/profile/self/?$signed',
      ua: ua,
      referer: referer,
      cookie: cookie,
    );
    if (!r.ok) {
      throw MediaDlException('自己的资料请求失败 HTTP=${r.code}（Cookie 可能过期）');
    }
    final root = (jsonDecode(
      await mediadlParse((c) => c.dyParseUser(r.body)),
    ) as Map).cast<String, dynamic>();
    if (root['ok'] != 1) {
      throw MediaDlException(root['error'] as String? ?? 'Cookie 作者解析失败');
    }
    final author = Author.fromJson(
      (root['author'] as Map).cast<String, dynamic>(),
    );
    ctx?.log('Cookie 作者: ${author.name} (${author.id})');
    return author;
  }

  static Future<List<Work>> fetchAuthorWorks({
    required HttpClientWrapper http,
    required String secUid,
    required String cookie,
    required String ua,
    required String referer,
    TaskContext? ctx,
    int maxPages = 20,
  }) async {
    final core = MediaDlCore.instance;
    final works = <Work>[];
    final seen = <String>{};
    var cursor = '0';
    var page = 0;
    while (page < maxPages) {
      if (ctx != null && ctx.cancelled) throw MediaDlException('已取消');
      page++;
      final query =
          '${core.dyBaseParams()}&sec_user_id=${core.urlEncode(secUid)}'
          '&max_cursor=${core.urlEncode(cursor)}&count=20&locate_query=false';
      final signed = await mediadlParse((c) => c.dySign(query, ua, cookie));
      final r = await http.getText(
        '$apiBase/aweme/v1/web/aweme/post/?$signed',
        ua: ua,
        referer: referer,
        cookie: cookie,
      );
      if (!r.ok) {
        throw MediaDlException('作者作品请求失败 HTTP=${r.code}（可能需要 Cookie/登录或被风控）');
      }
      final pageWorks = Work.listFromResultJson(
        await mediadlParse((c) => c.dyParseAwemeList(r.body)),
      );
      var added = 0;
      for (final w in pageWorks) {
        final key = w.workId.isNotEmpty ? w.workId : '${w.aid}_${w.title}';
        if (!seen.add(key)) continue;
        works.add(w);
        added++;
      }
      if (ctx != null) {
        ctx.log('第 $page 页，新增 $added 个（累计 ${works.length}）');
      }
      if (pageWorks.isEmpty || added == 0) break;
      final root = (jsonDecode(r.body) as Map).cast<String, dynamic>();
      final hasMore = (root['has_more'] as num?)?.toInt() ?? 0;
      final nextCursor = root['max_cursor']?.toString() ?? cursor;
      if (hasMore == 0 || nextCursor == cursor) break;
      cursor = nextCursor;
      await Future<void>.delayed(const Duration(milliseconds: 800));
    }
    return works;
  }

  static Future<List<Work>> searchWorks({
    required HttpClientWrapper http,
    required String keyword,
    required String cookie,
    TaskContext? ctx,
    required String ua,
  }) async {
    final core = MediaDlCore.instance;
    final all = <Work>[];
    final referer = 'https://www.douyin.com/search/${Uri.encodeComponent(keyword)}';
    for (var page = 0; page < 10; page++) {
      if (ctx != null && ctx.cancelled) throw MediaDlException('已取消');
      final q = '${core.dyBaseParams()}&search_channel=aweme_general'
          '&enable_history=1&keyword=${core.urlEncode(keyword)}'
          '&search_source=normal_search&query_correct_type=1'
          '&is_filter_search=0&sort_type=0&publish_time=0'
          '&offset=${page * 20}&count=20&from_group_id=';
      // 搜索接口同样需要完整的 uifid/msToken/a_bogus/web_sign 签名
      final signed = await mediadlParse((c) => c.dySign(q, ua, cookie));
      final r = await http.getText(
        '$apiBase/aweme/v1/web/search/item/?$signed',
        ua: ua,
        referer: referer,
        cookie: cookie,
      );
      if (!r.ok) {
        ctx?.log('搜索请求失败（第 ${page + 1} 页）HTTP=${r.code}');
        break;
      }
      final items = Work.listFromResultJson(
        await mediadlParse((c) => c.dyParseAwemeList(r.body)),
      );
      ctx?.log('第 ${page + 1} 页，作品 ${items.length} 个');
      if (items.isEmpty) break;
      all.addAll(items);
      if (all.length >= 200) break;
      await Future<void>.delayed(const Duration(milliseconds: 900));
    }
    return all;
  }

  static Future<Work> fetchDetail(
    HttpClientWrapper http,
    String workId,
    String cookie,
    String ua,
    String referer,
    TaskContext? ctx,
  ) async {
    final core = MediaDlCore.instance;
    final query = '${core.dyBaseParams()}&aweme_id=${core.urlEncode(workId)}';
    final signed = core.dySign(query, ua, cookie);
    final r = await http.getText(
      '$apiBase/aweme/v1/web/aweme/detail/?$signed',
      ua: ua,
      referer: referer,
      cookie: cookie,
    );
    if (!r.ok) {
      throw MediaDlException('详情请求失败 HTTP=${r.code}（Cookie 可能过期或风控拦截）');
    }
    return Work.fromResultJson(
      await mediadlParse((c) => c.dyParseDetail(r.body)),
    );
  }

  static Future<void> _runLive({
    required HttpClientWrapper http,
    required HlsEngine hls,
    required String outputRoot,
    required String webRid,
    bool liveIdIsRoom = false,
    required String cookie,
    required Settings settings,
    required TaskContext ctx,
  }) async {
    final core = MediaDlCore.instance;
    var rid = webRid;
    if (liveIdIsRoom) {
      ctx.log('解析直播间 web_rid（room_id=$webRid）...');
      final page = await http.getText(
        'https://webcast.amemv.com/douyin/webcast/reflow/$webRid',
        ua: UA.dy,
        referer: 'https://live.douyin.com/',
        cookie: cookie,
      );
      final m = RegExp(r'webRid\\?":\\?"?(\d{6,})').firstMatch(page.body);
      if (m == null) {
        throw MediaDlException('直播间页面未包含 web_rid（房间可能已关闭）');
      }
      rid = m.group(1)!;
      ctx.log('web_rid: $rid');
    }
    final query = 'aid=6383&app_name=douyin_web&live_id=1&device_platform=web'
        '&language=zh-CN&enter_from=web_live&cookie_enabled=true'
        '&browser_language=zh-CN&browser_platform=MacIntel&browser_name=Chrome'
        '&browser_version=146.0.0.0&web_rid=$rid';
    final signed = core.dySign(query, UA.dy, cookie);
    final r = await http.getText(
      'https://live.douyin.com/webcast/room/web/enter/?$signed',
      ua: UA.dy,
      referer: 'https://live.douyin.com/',
      cookie: cookie,
    );
    if (!r.ok || r.body.isEmpty) {
      throw MediaDlException('直播间请求失败 HTTP=${r.code}');
    }
    final root = (jsonDecode(await mediadlParse((c) => c.dyParseLive(r.body)))
            as Map)
        .cast<String, dynamic>();
    if (root['ok'] != 1) {
      final err = root['error'] as String? ?? '获取直播流失败（可能未开播）';
      throw MediaDlException(err.contains('缺少房间数据') ? '直播间未开播或已结束' : err);
    }
    final title = root['title'] as String? ?? rid;
    final hlsUrl = root['hls_url'] as String? ?? '';
    final flvUrl = root['flv_url'] as String? ?? '';
    final streamUrl = root['stream_url'] as String? ?? '';
    final owner = (root['owner'] as Map?)?.cast<String, dynamic>() ?? const {};
    final ownerName = (owner['name'] as String? ?? '').trim();
    final authorName = ownerName.isEmpty ? '直播' : ownerName;
    final ownerId = (owner['id'] ?? '').toString();
    final ownerSecUid = (owner['sec_uid'] ?? '').toString();
    final ownerAvatar = owner['avatar'] as String? ?? '';
    final dir = liveDir(outputRoot, rid, authorName);
    await dir.create(recursive: true);
    await File('${dir.path}/info.json').writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'room_id': liveIdIsRoom ? webRid : rid,
        'web_rid': rid,
        'title': title,
        'author': {
          'name': authorName,
          'id': ownerId,
          'sec_uid': ownerSecUid,
          'avatar': ownerAvatar,
        },
        'share_url': 'https://live.douyin.com/$rid',
        'avatar_url': ownerAvatar,
        'hls_url': hlsUrl,
        'flv_url': flvUrl,
        'stream_url': streamUrl,
      }),
      flush: true,
    );
    if (ownerAvatar.isNotEmpty) {
      // 直播动态封面使用主播头像，保存在直播目录根部供历史记录/媒体库读取
      try {
        final coverPath = '${dir.path}/cover.jpg';
        if (!await File(coverPath).exists()) {
          await http.downloadToFile(ownerAvatar, coverPath,
              ua: UA.dy, referer: 'https://www.douyin.com/');
        }
        if (settings.saveAvatar) {
          final avatarDir =
              Directory('${dir.parent.path}/作者信息');
          if (!await avatarDir.exists()) {
            await avatarDir.create(recursive: true);
          }
          final avatarPath = '${avatarDir.path}/avatar.jpg';
          if (!await File(avatarPath).exists()) {
            if (await File(coverPath).exists()) {
              await File(coverPath).copy(avatarPath);
            } else {
              await http.downloadToFile(ownerAvatar, avatarPath,
                  ua: UA.dy, referer: 'https://www.douyin.com/');
            }
          }
        }
      } catch (_) {} // 头像/封面失败不影响录制
    }
    ctx.log('直播间: $title  主播: ${ownerName.isEmpty ? "未知" : ownerName}');
    if (hlsUrl.isEmpty) {
      throw MediaDlException('未找到 HLS 直播流（FLV 录制需要 ffmpeg，当前环境不可用）');
    }
    ctx.emit(
      Work(
        workId: rid,
        title: title.isEmpty ? '直播_$rid' : title,
        cover: ownerAvatar,
        shareUrl: 'https://live.douyin.com/$rid',
        author: Author(
          name: authorName,
          id: ownerId,
          secUid: ownerSecUid,
          avatar: ownerAvatar,
        ),
        mediaType: 'video',
        medias: [Media(url: hlsUrl, type: 'live', ext: 'ts')],
      ),
      kind: 'live',
    );
  }

  /// 下载条目阶段：录制直播（HLS），完成后写入历史记录
  static Future<TaskOutcome> downloadLiveRecording({
    required HttpClientWrapper http,
    required HlsEngine hls,
    required Work work,
    required String outputRoot,
    required String cookie,
    required Settings settings,
    required TaskContext ctx,
  }) async {
    final rid = work.workId;
    final dir = liveDir(outputRoot, rid, work.author.name);
    await dir.create(recursive: true);
    if (work.cover.isNotEmpty) {
      final coverPath = '${dir.path}/cover.jpg';
      try {
        if (!await File(coverPath).exists()) {
          await http.downloadToFile(work.cover, coverPath,
              ua: UA.dy, referer: 'https://www.douyin.com/');
        }
      } catch (_) {}
    }
    final mediaDir = await ensureMediaDir(dir);
    final hlsUrl = work.medias.first.url;
    final duration = settings.douyinLiveDuration;
    final safe =
        MediaDlCore.instance.sanitizeFilename(work.title, maxBytes: 60);
    final out = '${mediaDir.path}/${safe}_$rid.ts';
    ctx.log(duration > 0 ? '开始录制 $duration 秒' : '开始录制（可手动停止）');
    await hls.recordLive(
      hlsUrl,
      out,
      ua: UA.dy,
      referer: 'https://live.douyin.com/',
      cookie: cookie,
      maxSeconds: duration,
      onStatus: ctx.status,
      isCancelled: () => ctx.cancelled,
    );
    ctx.log('录制完成: $out');
    await _appendLiveHistory(dir.path, rid, work.title, [out],
        work.author.name, work.cover);
    return TaskOutcome(
      title: work.title,
      author: work.author.name,
      workId: rid,
      outputDir: dir.path,
      files: [out],
    );
  }

  static Future<void> _appendLiveHistory(
    String dir,
    String webRid,
    String title,
    List<String> files,
    String authorName,
    String cover,
  ) async {
    try {
      await Storage.instance.appendHistory(
        HistoryItem(
          platform: PlatformId.douyin,
          workId: webRid,
          title: title,
          author: authorName.isEmpty ? '直播' : authorName,
          cover: cover,
          outputDir: dir,
          files: files,
          finishedAt: DateTime.now().millisecondsSinceEpoch,
          note: '直播录制',
        ),
      );
    } catch (_) {}
  }

  static Future<List<Comment>> fetchComments(
    HttpClientWrapper http,
    String awemeId,
    String cookie,
    String ua,
    int maxPages,
    TaskContext ctx,
  ) async {
    final core = MediaDlCore.instance;
    final all = <Comment>[];
    var cursor = 0;
    var hasMore = true;
    for (var page = 0; page < maxPages && hasMore; page++) {
      final q =
          '${core.dyBaseParams()}&aweme_id=${core.urlEncode(awemeId)}'
          '&count=20&cursor=$cursor';
      final signed = core.dySign(q, ua, cookie);
      final r = await http.getText(
        '$apiBase/aweme/v1/web/comment/list/?$signed',
        ua: ua,
        referer: 'https://www.douyin.com/',
        cookie: cookie,
      );
      if (!r.ok) break;
      final root =
          (jsonDecode(await mediadlParse((c) => c.dyParseComments(r.body)))
                  as Map)
              .cast<String, dynamic>();
      for (final c in parseCommentsJson(
        jsonEncode({'comments': root['comments'] ?? []}),
      )) {
        all.add(c);
      }
      hasMore = root['has_more'] == 1;
      final next = int.tryParse(root['cursor'] as String? ?? '') ?? 0;
      if (next == cursor) break;
      cursor = next;
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
    ctx.log('评论 ${all.length} 条');
    return all;
  }
}

class DouyinAdapter extends PlatformAdapter {
  const DouyinAdapter();

  @override
  ({
    String ua,
    String referer,
  }) get net => (ua: UA.dy, referer: 'https://www.douyin.com/');

  @override
  bool get usesHls => true;

  @override
  Directory outputDirFor(
      String platform, String outputRoot, Work work, String kind) {
    if (kind == 'live') {
      return DouyinPlatform.liveDir(
          outputRoot, work.workId, work.author.name);
    }
    return super.outputDirFor(platform, outputRoot, work, kind);
  }

  @override
  String workUrl(String workId, String shareUrl) {
    if (shareUrl.isNotEmpty) return shareUrl;
    if (workId.isEmpty) return '';
    return 'https://www.douyin.com/video/$workId';
  }

  @override
  String authorUrl(String authorId, String authorSecUid) {
    if (authorSecUid.isNotEmpty) {
      return 'https://www.douyin.com/user/$authorSecUid';
    }
    return '';
  }

  static const _referer = 'https://www.douyin.com/?recommend=1';

  @override
  Future<void> parse(ParseRequest req, PlatformRuntime rt) async {
    final core = MediaDlCore.instance;
    final ua = UA.dy;
    if (req.mode == 1) {
      var text = req.rawInput.trim();
      if (text.isEmpty) text = 'self';
      var secUid = core.dyExtractSecUid(text);
      if (secUid.isEmpty) {
        final url = core.extractUrl(text);
        if (url.isNotEmpty) {
          req.ctx.log('展开作者链接...');
          final finalUrl = await rt.http.resolveRedirect(
            url,
            ua: ua,
            cookie: req.cookie,
          );
          req.ctx.log('重定向到: $finalUrl');
          secUid = core.dyExtractSecUid(finalUrl);
        }
      }
      if (secUid.isEmpty && text == 'self') {
        final self = await DouyinPlatform.fetchSelfAuthor(
          rt.http,
          req.cookie,
          ua,
          _referer,
          null,
        );
        secUid = self.secUid;
      }
      if (secUid.isEmpty) {
        throw MediaDlException('无法提取作者 sec_user_id（留空可解析 Cookie 账号自己的作品）');
      }
      final works = await DouyinPlatform.fetchAuthorWorks(
        http: rt.http,
        secUid: secUid,
        cookie: req.cookie,
        ua: ua,
        referer: _referer,
        maxPages: 20,
        ctx: req.ctx,
      );
      for (final w in works) {
        if (req.ctx.cancelled) throw MediaDlException('已取消');
        req.ctx.emit(w);
      }
      return;
    }
    if (req.mode == 3) {
      if (req.rawInput.trim().isEmpty) throw MediaDlException('请输入搜索关键词');
      final kw = req.rawInput.contains('http')
          ? core.extractUrl(req.rawInput)
          : req.rawInput.trim();
      final works = await DouyinPlatform.searchWorks(
        http: rt.http,
        keyword: kw,
        cookie: req.cookie,
        ctx: req.ctx,
        ua: ua,
      );
      for (final w in works) {
        if (req.ctx.cancelled) throw MediaDlException('已取消');
        req.ctx.emit(w);
      }
      return;
    }
    if (req.rawInput.trim().isEmpty && !req.liveOnly) {
      throw MediaDlException('请先粘贴链接');
    }
    await DouyinPlatform.run(
      http: rt.http,
      hls: rt.hls,
      outputRoot: req.outputRoot,
      rawInput: req.rawInput,
      cookie: req.cookie,
      settings: req.settings,
      ctx: req.ctx,
      liveOnly: req.liveOnly,
    );
  }

  @override
  Future<TaskOutcome> download(DownloadRequest req, PlatformRuntime rt) async {
    if (req.kind == 'live') {
      return DouyinPlatform.downloadLiveRecording(
        http: rt.http,
        hls: rt.hls,
        work: req.work,
        outputRoot: req.outputRoot,
        cookie: req.cookie,
        settings: req.settings,
        ctx: req.ctx,
      );
    }
    final outcome = await downloadDefaultMedias(req, rt);
    if (req.work.workId.isNotEmpty) {
      try {
        final comments = await DouyinPlatform.fetchComments(
          rt.http,
          req.work.workId,
          req.cookie,
          UA.dy,
          1,
          req.ctx,
        );
        await saveComments(Directory(outcome.outputDir), comments);
      } catch (_) {}
    }
    return outcome;
  }

  @override
  Future<AccountInfo> account(HttpClientWrapper http, String cookie) async {
    if (cookie.isEmpty) return const AccountInfo();
    try {
      final author = await DouyinPlatform.fetchSelfAuthor(
        http,
        cookie,
        UA.dy,
        _referer,
        null,
      );
      return AccountInfo(
          name: author.name, id: author.id, avatar: author.avatar);
    } catch (e) {
      return AccountInfo(error: e.toString());
    }
  }

  @override
  Map<String, String> avatarHeaders() =>
      {'user-agent': UA.dy, 'referer': 'https://www.douyin.com/'};

  @override
  Future<String> extractAuthorLink({
    required String input,
    required HttpClientWrapper http,
    required String cookie,
  }) async {
    final core = MediaDlCore.instance;
    final url = core.extractUrl(input);
    if (url.isEmpty) throw MediaDlException('请先粘贴作品链接');
    final finalUrl = await http.resolveRedirect(url, ua: UA.dy, cookie: cookie);
    if (finalUrl.contains('/user/') &&
        core.dyExtractSecUid(finalUrl).isNotEmpty) {
      return 'https://www.douyin.com/user/${core.dyExtractSecUid(finalUrl)}';
    }
    var workId = core.dyExtractAwemeId(finalUrl);
    if (workId.isEmpty) workId = core.dyExtractAwemeId(input);
    if (workId.isEmpty) {
      throw MediaDlException('无法从链接中识别作品 ID 或作者链接');
    }
    final work = await DouyinPlatform.fetchDetail(
      http,
      workId,
      cookie,
      UA.dy,
      _referer,
      null,
    );
    if (work.author.secUid.isEmpty) {
      throw MediaDlException('未获取到作者 sec_user_id');
    }
    return 'https://www.douyin.com/user/${work.author.secUid}';
  }

  @override
  String extractLiveId(String text) =>
      MediaDlCore.instance.dyExtractWebRid(text);

  @override
  bool isLiveMode(int mode) => mode == 2;

  @override
  Future<String> resolveLiveId({
    required String text,
    required HttpClientWrapper http,
    required String cookie,
  }) async {
    final core = MediaDlCore.instance;
    var webRid = core.dyExtractWebRid(text);
    if (webRid.isEmpty) {
      final url = core.extractUrl(text);
      if (url.isNotEmpty) {
        try {
          final finalUrl = await http.resolveRedirect(
            url,
            ua: UA.dy,
            cookie: cookie,
          );
          webRid = core.dyExtractWebRid(finalUrl);
        } catch (_) {}
      }
    }
    return webRid;
  }
}
