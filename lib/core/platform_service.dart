import 'dart:io';

import 'engines.dart';
import 'http_client.dart';
import 'models.dart';
import 'platform_common.dart';
import 'platform_contract.dart';
import 'platforms/bilibili.dart';
import 'platforms/douyin.dart';
import 'platforms/hls.dart';
import 'platforms/hongguo.dart';
import 'platforms/weibo.dart';
import 'platforms/xiaohongshu.dart';

class PreviewResult {
  const PreviewResult(this.works, this.error);

  final List<Work> works;
  final Object? error;
}

class PlatformService {
  PlatformService._();

  static const Map<String, PlatformAdapter> _adapters = {
    PlatformId.douyin: DouyinAdapter(),
    PlatformId.bilibili: BilibiliAdapter(),
    PlatformId.xiaohongshu: XhsAdapter(),
    PlatformId.weibo: WeiboAdapter(),
    PlatformId.hongguo: HongguoAdapter(),
    PlatformId.hls: HlsAdapter(),
  };

  static final HttpClientWrapper http = HttpClientWrapper();

  static Future<void> resetHttp() => http.close();

  static PlatformAdapter _of(String platform) {
    final adapter = _adapters[platform];
    if (adapter == null) {
      throw MediaDlException('不支持的平台：$platform');
    }
    return adapter;
  }

  static PlatformRuntime _runtime(
    PlatformAdapter adapter,
    int hlsSegmentsConcurrency,
  ) =>
      PlatformRuntime(
        http: http,
        hls: HlsEngine(http, segmentsConcurrency: hlsSegmentsConcurrency),
        net: adapter.net,
      );

  static Future<void> parse(ParseRequest req) {
    final adapter = _of(req.platform);
    return adapter.parse(
      req,
      _runtime(adapter, req.settings.hlsSegmentsConcurrency),
    );
  }

  static Future<PreviewResult> parsePreview({
    required String platform,
    required int mode,
    required String rawInput,
    required String outputRoot,
    required String cookie,
    required Settings settings,
    required bool Function() isCancelled,
    required void Function() onEmit,
  }) async {
    final ctx = PreviewContext(isCancelled: isCancelled, onEmit: onEmit);
    try {
      await parse(ParseRequest(
        platform: platform,
        mode: mode,
        rawInput: rawInput,
        outputRoot: outputRoot,
        cookie: cookie,
        settings: settings,
        ctx: ctx,
      ));
      return PreviewResult(ctx.works, null);
    } catch (err) {
      return PreviewResult(ctx.works, err);
    }
  }

  static Future<TaskOutcome> download(DownloadRequest req) {
    final adapter = _of(req.platform);
    final cc = req.settings.concurrencyFor(req.platform);
    return adapter.download(
      req,
      _runtime(adapter, cc.hlsSegmentsConcurrency),
    );
  }

  /// 重新解析作品来源链接，刷新会过期的 CDN 媒体地址
  static Future<Work?> refreshWork({
    required String platform,
    required String kind,
    required Work work,
    required String outputRoot,
    required String cookie,
    required Settings settings,
  }) async {
    final adapter = _adapters[platform];
    if (adapter == null) return null;
    final url = workUrl(
      platform: platform,
      workId: work.workId,
      shareUrl: work.shareUrl,
    ).trim();
    if (url.isEmpty) return null;
    final ctx = PreviewContext();
    try {
      await adapter.parse(
        ParseRequest(
          platform: platform,
          mode: 0,
          rawInput: url,
          outputRoot: outputRoot,
          cookie: cookie,
          settings: settings,
          ctx: ctx,
          liveOnly: kind == 'live',
        ),
        _runtime(adapter, settings.hlsSegmentsConcurrency),
      );
    } catch (_) {
      return null;
    }
    if (ctx.works.isEmpty) return null;
    if (work.workId.isNotEmpty) {
      for (final candidate in ctx.works) {
        if (candidate.workId == work.workId) return candidate;
      }
    }
    return ctx.works.first;
  }

  static Future<AccountInfo> account(String platform, String cookie) =>
      _of(platform).account(http, cookie);

  static Future<String> accountAvatar(String platform, String cookie) async {
    try {
      return (await account(platform, cookie)).avatar;
    } catch (_) {
      return '';
    }
  }

  static Map<String, String> avatarHeaders(String platform) =>
      _adapters[platform]?.avatarHeaders() ?? const {};

  static Future<String> extractAuthorLink({
    required String platform,
    required String input,
    required String cookie,
  }) =>
      _of(platform).extractAuthorLink(input: input, http: http, cookie: cookie);

  static String defaultKind(String platform) =>
      _adapters[platform]?.defaultKind ?? 'normal';

  static bool usesHls(String platform) =>
      _adapters[platform]?.usesHls ?? false;

  static Directory outputDirFor(
    String platform,
    String outputRoot,
    Work work,
    String kind,
  ) =>
      _adapters[platform]
          ?.outputDirFor(platform, outputRoot, work, kind) ??
      workDirFor(outputRoot, work, platform);

  static bool sharedOutputDir(String platform) =>
      _adapters[platform]?.sharedOutputDir ?? false;

  static List<Work> expandWork(String platform, String kind, Work work) =>
      _adapters[platform]?.expandWork(kind, work) ?? [work];

  static String workUrl({
    required String platform,
    required String workId,
    String shareUrl = '',
  }) =>
      _adapters[platform]?.workUrl(workId, shareUrl) ?? shareUrl;

  static String authorUrl({
    required String platform,
    required String authorId,
    required String authorSecUid,
  }) =>
      _adapters[platform]?.authorUrl(authorId, authorSecUid) ?? '';

  static bool isLiveMode(String platform, int mode) =>
      _adapters[platform]?.isLiveMode(mode) ?? false;

  static bool looksLikeLive(String platform, String text) =>
      _adapters[platform]?.extractLiveId(text).isNotEmpty ?? false;

  static Future<String> resolveLiveId({
    required String platform,
    required String text,
    required String cookie,
  }) =>
      _of(platform).resolveLiveId(text: text, http: http, cookie: cookie);
}
