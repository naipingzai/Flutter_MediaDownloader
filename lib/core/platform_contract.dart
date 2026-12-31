import 'dart:io';

import 'engines.dart';
import 'http_client.dart';
import 'models.dart';
import 'platform_common.dart';

class ParseRequest {
  const ParseRequest({
    required this.platform,
    required this.mode,
    required this.rawInput,
    required this.outputRoot,
    required this.cookie,
    required this.settings,
    required this.ctx,
    this.liveOnly = false,
  });

  final String platform;
  final int mode;
  final String rawInput;
  final String outputRoot;
  final String cookie;
  final Settings settings;
  final TaskContext ctx;
  final bool liveOnly;
}

class DownloadRequest {
  const DownloadRequest({
    required this.platform,
    required this.kind,
    required this.work,
    required this.outputRoot,
    required this.cookie,
    required this.settings,
    required this.threads,
    required this.ctx,
  });

  final String platform;
  final String kind;
  final Work work;
  final String outputRoot;
  final String cookie;
  final Settings settings;
  final int threads;
  final TaskContext ctx;
}

class PlatformRuntime {
  const PlatformRuntime({
    required this.http,
    required this.hls,
    required this.net,
  });

  final HttpClientWrapper http;
  final HlsEngine hls;
  final ({String ua, String referer}) net;
}

class AccountInfo {
  const AccountInfo({this.name = '', this.id = '', this.avatar = '', this.error = ''});

  final String name;
  final String id;
  final String avatar;
  final String error;
}

abstract class PlatformAdapter {
  const PlatformAdapter();

  Future<void> parse(ParseRequest req, PlatformRuntime rt);

  Future<TaskOutcome> download(DownloadRequest req, PlatformRuntime rt);

  Future<AccountInfo> account(HttpClientWrapper http, String cookie);

  ({String ua, String referer}) get net;

  bool get usesHls => false;

  bool get sharedOutputDir => false;

  Directory outputDirFor(String platform, String outputRoot, Work work, String kind) =>
      workDirFor(outputRoot, work, platform);

  Map<String, String> avatarHeaders() => const {};

  Future<String> extractAuthorLink({
    required String input,
    required HttpClientWrapper http,
    required String cookie,
  });

  String get defaultKind => 'normal';

  List<Work> expandWork(String kind, Work work) => [work];

  String workUrl(String workId, String shareUrl) => shareUrl;

  String authorUrl(String authorId, String authorSecUid) => '';

  String extractLiveId(String text) => '';

  bool isLiveMode(int mode) => false;

  Future<String> resolveLiveId({
    required String text,
    required HttpClientWrapper http,
    required String cookie,
  }) async {
    return extractLiveId(text);
  }
}

Future<TaskOutcome> downloadDefaultMedias(
  DownloadRequest req,
  PlatformRuntime rt,
) {
  return downloadWork(
    http: rt.http,
    hls: rt.hls,
    net: rt.net,
    outputRoot: req.outputRoot,
    platform: req.platform,
    work: req.work,
    settings: req.settings,
    ctx: req.ctx,
  );
}

String cookieValue(String cookie, List<String> keys) {
  for (final k in keys) {
    final m = RegExp('${RegExp.escape(k)}=([^;]+)').firstMatch(cookie);
    if (m != null) return m.group(1)!;
  }
  return '';
}
