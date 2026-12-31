import 'dart:convert';

import '../http_client.dart';
import '../models.dart';
import '../native/mediadl.dart';
import '../native/mediadl_isolate.dart';
import '../platform_common.dart';
import '../platform_contract.dart';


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

class XhsAdapter extends PlatformAdapter {
  const XhsAdapter();

  @override
  ({
    String ua,
    String referer,
  }) get net => (ua: UA.xhs, referer: 'https://www.xiaohongshu.com/');

  @override
  String workUrl(String workId, String shareUrl) {
    if (shareUrl.isNotEmpty) return shareUrl;
    if (workId.isEmpty) return '';
    return 'https://www.xiaohongshu.com/explore/$workId';
  }

  @override
  String authorUrl(String authorId, String authorSecUid) {
    if (authorId.isEmpty) return '';
    return 'https://www.xiaohongshu.com/user/profile/$authorId';
  }

  @override
  Future<void> parse(ParseRequest req, PlatformRuntime rt) async {
    if (req.rawInput.trim().isEmpty) throw MediaDlException('请先粘贴链接');
    await XhsPlatform.run(
      http: rt.http,
      outputRoot: req.outputRoot,
      rawInput: req.rawInput,
      cookie: req.cookie,
      settings: req.settings,
      ctx: req.ctx,
    );
  }

  @override
  Future<TaskOutcome> download(DownloadRequest req, PlatformRuntime rt) => downloadDefaultMedias(req, rt);

  @override
  Future<AccountInfo> account(HttpClientWrapper http, String cookie) async {
    return AccountInfo(
        id: cookieValue(cookie, ['customer-sso-sso-id', 'xsecappid']));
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
        await http.resolveRedirect(url, ua: UA.xhs, cookie: cookie);
    if (finalUrl.contains('/user/profile/')) {
      final uid = core.xhsExtractUserId(finalUrl);
      if (uid.isNotEmpty) {
        return 'https://www.xiaohongshu.com/user/profile/$uid';
      }
    }
    var noteId = core.xhsExtractNoteId(finalUrl);
    if (noteId.isEmpty) noteId = core.xhsExtractNoteId(input);
    if (noteId.isEmpty) {
      throw MediaDlException('无法从链接中识别笔记 ID 或作者链接');
    }
    final work = await XhsPlatform.fetchNote(
      http: http,
      noteId: noteId,
      cookie: cookie,
      ua: UA.xhs,
      referer: XhsPlatform.site,
    );
    if (work.author.id.isEmpty) throw MediaDlException('未获取到作者 ID');
    return 'https://www.xiaohongshu.com/user/profile/${work.author.id}';
  }
}
