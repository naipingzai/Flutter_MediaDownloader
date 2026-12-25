import 'dart:convert';
import 'dart:math' show Random;
import 'dart:io';

import 'engines.dart';
import 'http_client.dart';
import 'models.dart';
import 'native/mediadl_isolate.dart';
import 'native/mediadl.dart';
import 'storage.dart';

abstract class TaskContext {
  void log(String msg);
  void progress(double v); // 总进度 0..1
  bool get cancelled;

  void status(String msg) {}

  void transfer(int received, int total) {}

  void emit(Work work, {String kind = 'normal'});
}

class TaskOutcome {
  final String title;
  final String author;
  final String workId;
  final String outputDir;
  final List<String> files;
  final String note;

  TaskOutcome({
    required this.title,
    required this.author,
    required this.workId,
    required this.outputDir,
    required this.files,
    this.note = '',
  });
}

({String ua, String referer}) platformNet(String platform) {
  switch (platform) {
    case PlatformId.weibo:
      return (ua: UA.wb, referer: 'https://m.weibo.cn/');
    case PlatformId.bilibili:
      return (ua: UA.bili, referer: 'https://www.bilibili.com/');
    case PlatformId.xiaohongshu:
      return (ua: UA.xhs, referer: 'https://www.xiaohongshu.com/');
    case PlatformId.hongguo:
      return (ua: UA.hg, referer: 'https://hongguoduanju.com');
    default:
      return (ua: UA.dy, referer: 'https://www.douyin.com/');
  }
}

String workBaseName(Work w, String platform, [String? template]) {
  final core = MediaDlCore.instance;
  final t = '{author}_{title}';
  String sub(String from, String fallback) =>
      core.sanitizeFilename(from.isEmpty ? fallback : from, maxBytes: 60);
  final vars = <String, String>{
    'author': sub(w.author.name, 'unknown'),
    'title': sub(w.title, 'untitled'),
    'work_id': sub(w.workId, ''),
    'date': sub(w.createTime, ''),
    'platform': sub(platform, ''),
  };
  var out = t;
  for (final e in vars.entries) {
    out = out.replaceAll('{${e.key}}', e.value);
  }
  out = out.replaceAll(RegExp(r'[/\\:*?"<>|]'), '_');
  out = out.replaceAll(RegExp(r'^[ .]+|[ .]+$'), '');
  if (out.length > 120) {
    out = out.substring(0, 120);
  }
  return out.isEmpty ? 'untitled' : out;
}

Directory workDirFor(
  String outputRoot,
  Work w,
  String platform,
) {
  final core = MediaDlCore.instance;
  final platformRoot = '$outputRoot/${PlatformId.label(platform)}';
  final authorDir = core.sanitizeFilename(
    w.author.name.isEmpty ? '未知名' : w.author.name,
    maxBytes: 60,
  );
  Directory(platformRoot).createSync(recursive: true);
  final dir = '$platformRoot/$authorDir';
  Directory(dir).createSync(recursive: true);
  if (w.groupTitle.isNotEmpty) {
    final sub = '$dir/${core.sanitizeFilename(w.groupTitle, maxBytes: 60)}';
    Directory(sub).createSync(recursive: true);
    return Directory(sub);
  }
  final base = workBaseName(w, platform);
  final sub = w.workId.isEmpty ? dir : '$dir/${base}_${w.workId}';
  Directory(sub).createSync(recursive: true);
  return Directory(sub);
}

Directory namedDir(
  String outputRoot,
  String platform,
  String name,
) {
  final dirName = MediaDlCore.instance.sanitizeFilename(name, maxBytes: 60);
  final platformRoot = '$outputRoot/${PlatformId.label(platform)}';
  Directory(platformRoot).createSync(recursive: true);
  final dir = '$platformRoot/$dirName';
  Directory(dir).createSync(recursive: true);
  return Directory(dir);
}

void saveInfoJson(Directory dir, Work w, String platform) {
  File('${dir.path}/info.json').writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert({
      'platform': platform,
      'work_id': w.workId,
      'title': w.title,
      'desc': w.desc,
      'share_url': w.shareUrl,
      'cover': w.cover,
      'media_type': w.mediaType,
      'create_time': w.createTime,
      'location': w.location,
      'duration': w.duration,
      'stat': {
        'digg': w.digg,
        'comment': w.comment,
        'view': w.view,
        'share': w.share,
        'collected': w.collected,
        'danmaku': w.danmaku,
      },
      'author': {
        'id': w.author.id,
        'sec_uid': w.author.secUid,
        'name': w.author.name,
        'avatar': w.author.avatar,
        'signature': w.author.signature,
        'followers': w.author.followers,
      },
      'medias': [
        for (final m in w.medias)
          {'url': m.url, 'type': m.type, 'ext': m.ext, 'quality': m.quality},
      ],
      'saved_at': DateTime.now().toIso8601String(),
    }),
    flush: true,
  );
}

void saveComments(Directory dir, List<Comment> comments) {
  if (comments.isEmpty) return;
  final f = File('${dir.path}/comments.jsonl');
  final buf = StringBuffer();
  for (final c in comments) {
    buf.write(
      jsonEncode({
        'user_id': c.userId,
        'nickname': c.nickname,
        'avatar': c.avatar,
        'text': c.text,
        'digg': c.digg,
      }),
    );
    buf.write('\n');
  }
  f.writeAsStringSync(buf.toString(), flush: true);
}

List<Comment> parseCommentsJson(String json) {
  final root = (jsonDecode(json) as Map).cast<String, dynamic>();
  return ((root['comments'] as List?) ?? [])
      .whereType<Map>()
      .map((c) => Comment.fromJson(c.cast<String, dynamic>()))
      .toList();
}

Future<TaskOutcome> downloadWork({
  required HttpClientWrapper http,
  required DownloadEngine engine,
  HlsEngine? hls,
  required String outputRoot,
  required String platform,
  required Work work,
  required Settings settings,
  required TaskContext ctx,
}) async {
  final core = MediaDlCore.instance;
  final dir = workDirFor(outputRoot, work, platform);
  final files = <String>[];
  final net = platformNet(platform);

  saveInfoJson(dir, work, platform);
  if (work.author.avatar.isNotEmpty) {
    final avatarDir = Directory('${dir.parent.path}/作者信息');
    if (!avatarDir.existsSync()) avatarDir.createSync(recursive: true);
    final avatarPath = '${avatarDir.path}/avatar.jpg';
    if (!File(avatarPath).existsSync()) {
      try {
        await http.downloadToFile(
          work.author.avatar,
          avatarPath,
          ua: net.ua,
          referer: net.referer,
        );
        files.add(avatarPath);
      } catch (_) {}
    }
  }

  final base = workBaseName(work, platform);
  if (work.cover.isNotEmpty) {
    final coverPath =
        '${dir.path}/${core.sanitizeFilename(base, maxBytes: 100)}_cover.jpg';
    if (!File(coverPath).existsSync()) {
      try {
        await http.downloadToFile(
          work.cover,
          coverPath,
          ua: net.ua,
          referer: net.referer,
        );
        files.add(coverPath);
        final pngCover = await unifyImageToPng(coverPath);
        if (pngCover != coverPath) files[files.length - 1] = pngCover;
      } catch (_) {}
    }
  }

  final medias = work.medias;
  final multi = medias.length > 1;
  var doneFiles = 0;
  for (var i = 0; i < medias.length; i++) {
    if (ctx.cancelled) {
      throw MediaDlException('已暂停');
    }
    final media = medias[i];
    final suffix = multi ? '_${i + 1}' : '';
    final target = '${dir.path}/$base$suffix.${media.ext}';
    try {
      if (media.type == 'hls') {
        if (hls == null) {
          throw MediaDlException('HLS 引擎不可用');
        }
        await hls.download(
          media.url,
          target,
          ua: net.ua,
          referer: net.referer,
          onProgress: (p) => ctx.progress((doneFiles + p) / medias.length),
          isCancelled: () => ctx.cancelled,
        );
      } else {
        await http.downloadToFile(
          media.url,
          target,
          ua: net.ua,
          referer: net.referer,
          onProgress: (r, t) {
            ctx.transfer(r, t);
            ctx.progress((doneFiles + (t > 0 ? r / t : 0)) / medias.length);
          },
          isCancelled: () => ctx.cancelled,
        );
      }
      files.add(target);
      if (media.type == 'image') {
        final png = await unifyImageToPng(target);
        if (png != target) files[files.length - 1] = png;
      }
      doneFiles++;
      ctx.log('已保存 ${media.ext} ${i + 1}/${medias.length}');
    } on MediaDlException {
      rethrow;
    } catch (e) {
      ctx.log('媒体下载失败 ${i + 1}/${medias.length}（$e）');
    }
    if (i + 1 < medias.length) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
  }
  ctx.log('媒体保存 $doneFiles/${medias.length}');

  return TaskOutcome(
    title: work.title.isEmpty ? work.workId : work.title,
    author: work.author.name,
    workId: work.workId,
    outputDir: dir.path,
    files: files,
  );
}


List<String> splitInputLines(String rawInput) {
  return rawInput
      .split(RegExp(r'[\n\r]+'))
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
}

class DouyinPlatform {

  static const apiBase = 'https://www.douyin.com';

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
      final pageWorks = Work.listFromResultJson(core.dyParseAwemeList(r.body));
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
    for (var page = 0; page < 10; page++) {
      if (ctx != null && ctx.cancelled) throw MediaDlException('已取消');
      final q =
          'keyword=${core.urlEncode(keyword)}&search_channel=aweme_general'
          '&sort_type=0&publish_time=0&offset=${page * 20}&count=20'
          '&device_platform=webapp&aid=6383&channel=channel_pc_web'
          '&version_code=170400&version_name=17.4.0&cookie_enabled=true'
          '&screen_width=1920&screen_height=1080&browser_language=zh-CN'
          '&browser_platform=Win32&browser_name=Chrome&browser_version=146.0.0.0';
      final signed = await mediadlParse((c) => c.dySignSearch(q, ua, cookie));
      final r = await http.getText(
        '$apiBase/aweme/v1/web/search/item/?$signed',
        ua: ua,
        referer: 'https://www.douyin.com/',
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
    final root = (jsonDecode(core.dyParseLive(r.body)) as Map)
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
    final ownerAvatar = owner['avatar'] as String? ?? '';
    final dir = namedDir(outputRoot, PlatformId.douyin, '直播_$rid');
    File('${dir.path}/info.json').writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({
        'room_id': liveIdIsRoom ? webRid : rid,
        'web_rid': rid,
        'title': title,
        'author': {
          'name': ownerName.isEmpty ? '直播' : ownerName,
          'id': (owner['id'] ?? '').toString(),
          'sec_uid': owner['sec_uid'] ?? '',
        },
        'share_url': 'https://live.douyin.com/$rid',
        'avatar_url': ownerAvatar,
        'hls_url': hlsUrl,
        'flv_url': flvUrl,
        'stream_url': streamUrl,
      }),
      flush: true,
    );
    if (settings.saveAvatar && ownerAvatar.isNotEmpty) {
      try {
        final avatarDir = Directory('${dir.path}/作者信息');
        if (!avatarDir.existsSync()) avatarDir.createSync(recursive: true);
        final avatarPath = '${avatarDir.path}/avatar.jpg';
        if (!File(avatarPath).existsSync()) {
          final net = platformNet(PlatformId.douyin);
          await http.downloadToFile(ownerAvatar, avatarPath,
              ua: net.ua, referer: net.referer);
        }
      } catch (_) {} // 头像失败不影响录制
    }
    ctx.log('直播间: $title  主播: ${ownerName.isEmpty ? "未知" : ownerName}');
    if (hlsUrl.isEmpty) {
      throw MediaDlException('未找到 HLS 直播流（FLV 录制需要 ffmpeg，当前环境不可用）');
    }
    // 交给下载条目阶段录制：进度条/暂停/取消/封面/历史都在条目上
    ctx.emit(
      Work(
        workId: rid,
        title: title.isEmpty ? '直播_$rid' : title,
        cover: ownerAvatar,
        shareUrl: 'https://live.douyin.com/$rid',
        author: Author(
          name: ownerName.isEmpty ? '直播' : ownerName,
          id: (owner['id'] ?? '').toString(),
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
    final dir = namedDir(outputRoot, PlatformId.douyin, '直播_$rid');
    final hlsUrl = work.medias.first.url;
    final duration = settings.douyinLiveDuration;
    final safe =
        MediaDlCore.instance.sanitizeFilename(work.title, maxBytes: 60);
    final out = '${dir.path}/${safe}_$rid.ts';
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
        work.author.name);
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
  ) async {
    try {
      await Storage.instance.appendHistory(
        HistoryItem(
          platform: PlatformId.douyin,
          workId: webRid,
          title: title,
          author: authorName.isEmpty ? '直播' : authorName,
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
      final root = (jsonDecode(core.dyParseComments(r.body)) as Map)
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
    final files = <String>[];

    if (settings.saveMeta) saveInfoJson(dir, view, PlatformId.bilibili);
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
        files.add(coverPath);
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
      final videoPath = '${dir.path}/$base.video.m4s';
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
      files.add(videoPath);
      var audioPath = '';
      if (audioUrl.isNotEmpty) {
        audioPath = '${dir.path}/$base.audio.m4s';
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
      final outMp4 = '${dir.path}/$base.mp4';
      if (await FfmpegUtil.merge(videoPath, audioPath, outMp4)) {
        try {
          File(videoPath).deleteSync();
        } catch (_) {}
        if (audioPath.isNotEmpty) {
          try {
            File(audioPath).deleteSync();
          } catch (_) {}
        }
        files.add(outMp4);
        ctx.log('已保存: $outMp4');
      } else {
        mergedAll = false;
        ctx.log('ffmpeg 不可用或合并失败，分离流改存 mp4/m4a');
        try {
          final newVideo = '${dir.path}/$base.mp4';
          File(videoPath).renameSync(newVideo);
          final vIdx = files.indexOf(videoPath);
          if (vIdx >= 0) files[vIdx] = newVideo;
          if (audioPath.isNotEmpty) {
            final newAudio = '${dir.path}/$base.m4a';
            File(audioPath).renameSync(newAudio);
            final aIdx = files.indexOf(audioPath);
            if (aIdx >= 0) files[aIdx] = newAudio;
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
          saveComments(dir, parseCommentsJson(core.biliParseComments(r.body)));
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
      final root = (jsonDecode(core.biliParseSpace(r.body)) as Map)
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
