import 'dart:convert';

import '../http_client.dart';
import '../models.dart';
import '../native/mediadl.dart';
import '../native/mediadl_isolate.dart';
import '../platform_common.dart';
import '../platform_contract.dart';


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

class WeiboAdapter extends PlatformAdapter {
  const WeiboAdapter();

  @override
  ({
    String ua,
    String referer,
  }) get net => (ua: UA.wb, referer: 'https://m.weibo.cn/');

  @override
  String workUrl(String workId, String shareUrl) {
    if (shareUrl.isNotEmpty) return shareUrl;
    if (workId.isEmpty) return '';
    return 'https://m.weibo.cn/status/$workId';
  }

  @override
  String authorUrl(String authorId, String authorSecUid) {
    if (authorId.isEmpty) return '';
    return 'https://weibo.com/u/$authorId';
  }

  @override
  Future<void> parse(ParseRequest req, PlatformRuntime rt) async {
    if (req.rawInput.trim().isEmpty) throw MediaDlException('请先粘贴链接');
    await WeiboPlatform.run(
      http: rt.http,
      outputRoot: req.outputRoot,
      rawInput: req.rawInput,
      mode: req.mode,
      cookie: req.cookie,
      settings: req.settings,
      ctx: req.ctx,
    );
  }

  @override
  Future<TaskOutcome> download(DownloadRequest req, PlatformRuntime rt) => downloadDefaultMedias(req, rt);

  @override
  Future<AccountInfo> account(HttpClientWrapper http, String cookie) async {
    if (cookie.isEmpty) return const AccountInfo();
    try {
      final mid =
          RegExp(r'DedeUserID=(\d+)').firstMatch(cookie)?.group(1) ?? '';
      if (mid.isNotEmpty) {
        final r = await http.getText(
          'https://weibo.com/ajax/profile/info?uid=$mid',
          ua: UA.wbpc,
          referer: 'https://weibo.com/',
          cookie: cookie,
          retries: 1,
        );
        if (r.ok) {
          final core = MediaDlCore.instance;
          var face = core.jsonGet(r.body, 'data.user.avatar_large');
          if (face.isEmpty) {
            face = core.jsonGet(r.body, 'data.user.profile_image_url');
          }
          return AccountInfo(
            name: core.jsonGet(r.body, 'data.user.screen_name'),
            avatar: face,
          );
        }
      }
      return AccountInfo(id: cookieValue(cookie, ['SUP', 'SUB']));
    } catch (e) {
      return AccountInfo(error: e.toString());
    }
  }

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
        await http.resolveRedirect(url, ua: UA.wb, cookie: cookie);
    final m = RegExp(r'weibo\.com/(?:u/)?(\d{6,})').firstMatch(finalUrl);
    if (m == null) throw MediaDlException('无法从链接中识别作者 UID');
    return 'https://weibo.com/u/${m.group(1)}';
  }
}
