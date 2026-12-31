import 'dart:convert';
import 'dart:io';

import 'engines.dart';
import 'http_client.dart';
import 'models.dart';
import 'storage.dart';
import 'native/mediadl.dart';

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
  final dir = '$platformRoot/$authorDir';
  if (w.groupTitle.isNotEmpty) {
    final sub = '$dir/${core.sanitizeFilename(w.groupTitle, maxBytes: 60)}';
    return Directory(sub);
  }
  final base = workBaseName(w, platform);
  final sub = w.workId.isEmpty ? dir : '$dir/${base}_${w.workId}';
  return Directory(sub);
}

Directory namedDir(
  String outputRoot,
  String platform,
  String name,
) {
  final dirName = MediaDlCore.instance.sanitizeFilename(name, maxBytes: 60);
  final platformRoot = '$outputRoot/${PlatformId.label(platform)}';
  return Directory('$platformRoot/$dirName');
}

Future<Directory> ensureMediaDir(Directory dir) async {
  final media = Directory(Storage.mediaDirPath(dir.path));
  if (!await media.exists()) await media.create(recursive: true);
  return media;
}

Future<void> saveInfoJson(Directory dir, Work w, String platform) async {
  await File('${dir.path}/info.json').writeAsString(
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

Future<void> saveComments(Directory dir, List<Comment> comments) async {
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
  await f.writeAsString(buf.toString(), flush: true);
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
  HlsEngine? hls,
  required ({String ua, String referer}) net,
  required String outputRoot,
  required String platform,
  required Work work,
  required Settings settings,
  required TaskContext ctx,
}) async {
  final core = MediaDlCore.instance;
  final dir = workDirFor(outputRoot, work, platform);
  await dir.create(recursive: true);
  final mediaDir = await ensureMediaDir(dir);
  final files = <String>[];

  await saveInfoJson(dir, work, platform);
  if (work.author.avatar.isNotEmpty) {
    final avatarDir = Directory('${dir.parent.path}/作者信息');
    if (!await avatarDir.exists()) await avatarDir.create(recursive: true);
    final avatarPath = '${avatarDir.path}/avatar.jpg';
    if (!await File(avatarPath).exists()) {
      try {
        await http.downloadToFile(
          work.author.avatar,
          avatarPath,
          ua: net.ua,
          referer: net.referer,
        );
      } catch (_) {}
    }
  }

  final base = workBaseName(work, platform);
  if (work.cover.isNotEmpty) {
    final coverPath =
        '${dir.path}/${core.sanitizeFilename(base, maxBytes: 100)}_cover.jpg';
    if (!await File(coverPath).exists()) {
      try {
        await http.downloadToFile(
          work.cover,
          coverPath,
          ua: net.ua,
          referer: net.referer,
        );
        await unifyImageToPng(coverPath);
      } catch (_) {}
    }
  }

  final medias = work.medias;
  final multi = medias.length > 1;
  final imagePost =
      work.mediaType != 'video' && medias.any((m) => m.type == 'image');
  var imageIndex = 0;
  var currentImageSuffix = '';
  var doneFiles = 0;
  for (var i = 0; i < medias.length; i++) {
    if (ctx.cancelled) {
      throw MediaDlException('已暂停');
    }
    final media = medias[i];
    String suffix;
    if (imagePost) {
      if (media.type == 'image') {
        imageIndex++;
        suffix = multi ? '_$imageIndex' : '';
        currentImageSuffix = suffix;
      } else if (media.type == 'video') {
        suffix = currentImageSuffix;
      } else {
        suffix = multi ? '_${i + 1}' : '';
      }
    } else {
      suffix = multi ? '_${i + 1}' : '';
    }
    final target = '${mediaDir.path}/$base$suffix.${media.ext}';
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

bool _neverCancelled() => false;

class PreviewContext implements TaskContext {
  PreviewContext({this.isCancelled = _neverCancelled, this.onEmit});

  final bool Function() isCancelled;
  final void Function()? onEmit;
  final List<Work> works = [];
  final List<String> logs = [];

  @override
  void log(String msg) => logs.add(msg);

  @override
  void progress(double v) {}

  @override
  void status(String msg) {}

  @override
  void transfer(int received, int total) {}

  @override
  bool get cancelled => isCancelled();

  @override
  void emit(Work work, {String kind = 'normal'}) {
    works.add(work);
    onEmit?.call();
  }
}
