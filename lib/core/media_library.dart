import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'models.dart';
import 'platform_service.dart';
import 'storage.dart';

class MediaEntry {
  MediaEntry(this.history, this.images, this.videos, this.audios)
      : authorName = history.author,
        authorId = '',
        authorSecUid = '',
        authorAvatar = '',
        desc = '',
        createTime = '',
        comments = [];

  final HistoryItem history;
  final List<File> images;
  final List<File> videos;
  final List<File> audios;
  String authorName;
  String authorId; // 作者 ID（info.json author.id）
  String authorSecUid; // 抖音作者 sec_uid（可空）
  String authorAvatar; // 头像文件路径（可空）
  String desc; // 动态描述
  String createTime;
  String shareUrl = ''; // 作品链接（info.json 的 share_url）
  String coverPath = ''; // 本地封面文件路径（动态目录根部）
  List<Comment> comments; // 作品目录下 comments.jsonl（可空）

  String get title => history.title.isEmpty ? history.workId : history.title;
  String get dir => history.outputDir;

  bool get isImagePost => images.isNotEmpty;

  File? get cover {
    if (coverPath.isNotEmpty) return File(coverPath);
    if (images.isNotEmpty) return images.first;
    if (authorAvatar.isNotEmpty) return File(authorAvatar);
    return null;
  }

  File? liveVideoAt(int index) {
    if (index < 0 || index >= images.length || videos.isEmpty) return null;
    final stem = _fileStem(images[index].path);
    for (final v in videos) {
      if (_fileStem(v.path) == stem) return v;
    }
    return null;
  }

  int get total => images.length + videos.length + audios.length;

  String get mediaDir => Storage.mediaDirPath(dir);

  List<File> get mediaFiles => [...images, ...videos, ...audios];

  String get workUrl => PlatformService.workUrl(
        platform: history.platform,
        workId: history.workId,
        shareUrl: shareUrl,
      );

  String get authorUrl => PlatformService.authorUrl(
        platform: history.platform,
        authorId: authorId,
        authorSecUid: authorSecUid,
      );
}

class MediaAuthorGroup {
  final String platform;
  final String name;
  final String avatar;
  final List<MediaEntry> entries;

  MediaAuthorGroup({
    required this.platform,
    required this.name,
    required this.avatar,
    required this.entries,
  });

  String get key => '$platform/$name';
}

class MediaLibrary {
  MediaLibrary._();

  static Future<List<MediaAuthorGroup>> scan(
    String platform,
    String outputRoot,
  ) async {
    final historyPath = Storage.instance.historyFile(platform);
    final List<Map<String, dynamic>> raws;
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      raws = _scanWithHistory(platform, outputRoot, historyPath);
    } else {
      raws = await Isolate.run(
          () => _scanWithHistory(platform, outputRoot, historyPath));
    }

    final entries = <MediaEntry>[];
    for (final raw in raws) {
      try {
        final h = HistoryItem.fromJson(
            (raw['history'] as Map).cast<String, dynamic>());
        final e = MediaEntry(
            h,
            [for (final p in (raw['images'] as List)) File(p as String)],
            [for (final p in (raw['videos'] as List)) File(p as String)],
            [for (final p in (raw['audios'] as List)) File(p as String)]);
        e.authorAvatar = raw['avatar'] as String? ?? '';
        e.coverPath = raw['cover'] as String? ?? '';
        final info = raw['info'] as Map?;
        if (info != null) {
          e.desc = info['desc'] as String? ?? '';
          e.createTime = info['create_time'] as String? ?? '';
          e.shareUrl = info['share_url'] as String? ?? '';
          final author = (info['author'] as Map?)?.cast<String, dynamic>();
          if (author != null) {
            final name = author['name'] as String? ?? '';
            if (name.isNotEmpty) e.authorName = name;
            e.authorId = (author['id'] ?? '').toString();
            e.authorSecUid = author['sec_uid'] as String? ?? '';
          }
        }
        if (e.desc.isEmpty) e.desc = h.desc;
        e.comments = [
          for (final c in ((raw['comments'] as List?) ?? []))
            Comment.fromJson((c as Map).cast<String, dynamic>()),
        ];
        entries.add(e);
      } catch (err) {
        Storage.instance.log('SCAN', '条目数据异常，跳过: $err');
      }
    }

    final byDir = <String, MediaEntry>{};
    final mergedEntries = <MediaEntry>[];
    for (final e in entries) {
      final ex = byDir[e.dir];
      if (ex == null) {
        byDir[e.dir] = e;
        mergedEntries.add(e);
      } else {
        ex.videos.addAll(e.videos);
        ex.images.addAll(e.images);
        ex.audios.addAll(e.audios);
        ex.videos.sort((a, b) => a.path.compareTo(b.path));
        ex.images.sort((a, b) => a.path.compareTo(b.path));
        if (e.comments.length > ex.comments.length) ex.comments = e.comments;
      }
    }

    final byAuthor = <String, List<MediaEntry>>{};
    for (final e in mergedEntries) {
      final key =
          '${e.history.platform}/${e.authorName.isEmpty ? "未知作者" : e.authorName}';
      byAuthor.putIfAbsent(key, () => []).add(e);
    }
    final groups = <MediaAuthorGroup>[];
    for (final e in byAuthor.entries) {
      final list = e.value
        ..sort((a, b) => b.history.finishedAt.compareTo(a.history.finishedAt));
      final platform = list.first.history.platform;
      final slash = e.key.indexOf('/');
      final authorName = slash >= 0 ? e.key.substring(slash + 1) : e.key;
      groups.add(MediaAuthorGroup(
        platform: platform,
        name: authorName,
        avatar: list.firstWhere((x) => x.authorAvatar.isNotEmpty,
                orElse: () => list.first)
            .authorAvatar,
        entries: list,
      ));
    }
    groups.sort((a, b) => b.entries.first.history.finishedAt
        .compareTo(a.entries.first.history.finishedAt));
    return groups;
  }
}

String _normPath(String p) => p.replaceAll('\\', '/');
String _normSep(String p) => p.replaceAll('\\', '/');
String _pathBasename(String p) => _normPath(p).split('/').last;
String _fileStem(String p) {
  final name = _pathBasename(p);
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}
String _pathDirname(String p) {
  final segs = _normPath(p).split('/')..removeLast();
  return segs.join('/');
}

final _platformLabelToId = <String, String>{
  for (final id in PlatformId.all) PlatformId.label(id): id,
  'HLS': PlatformId.hls,
};

String _workIdFromDirName(String platform, String name) {
  if (name.startsWith('直播_')) return name.substring(3);
  final idx = name.lastIndexOf('_');
  if (idx < 0 || idx + 1 >= name.length) return '';
  final suffix = name.substring(idx + 1);
  switch (platform) {
    case PlatformId.douyin:
      return RegExp(r'^\d{10,}$').hasMatch(suffix) ? suffix : '';
    case PlatformId.bilibili:
      return RegExp(r'^BV[0-9A-Za-z]{8,}$').hasMatch(suffix) ? suffix : '';
    case PlatformId.xiaohongshu:
      return RegExp(r'^[0-9a-fA-F]{16,}$').hasMatch(suffix) ? suffix : '';
    case PlatformId.weibo:
      return RegExp(r'^[0-9A-Za-z]{6,20}$').hasMatch(suffix) ? suffix : '';
  }
  return '';
}

List<Map<String, dynamic>> _scanWithHistory(
    String platform, String outputRoot, String historyFile) {
  final hist = <HistoryItem>[];
  final f = File(historyFile);
  if (f.existsSync()) {
    try {
      for (final line in f.readAsLinesSync()) {
        if (line.trim().isEmpty) continue;
        try {
          hist.add(HistoryItem.fromJson(
              (jsonDecode(line) as Map).cast<String, dynamic>()));
        } catch (_) {}
      }
    } catch (_) {}
  }
  final histMaps = <String, Map<String, dynamic>>{
    for (final h in hist) h.outputDir: h.toJson(),
  };
  final roots = <String>[
    outputRoot,
    for (final h in hist)
      if (!_normSep(h.outputDir).startsWith(_normSep(outputRoot))) h.outputDir,
  ];
  return _scanIsolate(roots, histMaps);
}

List<Map<String, dynamic>> _scanIsolate(
    List<String> roots, Map<String, Map<String, dynamic>> histMaps) {
  const imageExts = {'jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp'};
  const videoExts = {'mp4', 'ts', 'mov', 'mkv', 'webm', 'm4v'};
  const audioExts = {'mp3', 'm4a', 'aac', 'flac', 'wav', 'ogg'};
  const maxDepth = 4;
  final out = <Map<String, dynamic>>[];
  final seen = <String>{};

  void scanDir(String dirPath, int depth) {
    if (depth > maxDepth || seen.contains(_normPath(dirPath))) return;
    List<FileSystemEntity> children;
    try {
      children = Directory(dirPath).listSync();
    } catch (_) {
      return;
    }
    String? mediaDir;
    final subDirs = <String>[];
    for (final f in children) {
      if (f is! Directory) continue;
      final name = _pathBasename(f.path);
      if (name == Storage.mediaDirName) {
        mediaDir = f.path;
      } else if (name != '作者信息') {
        subDirs.add(f.path);
      }
    }
    if (mediaDir != null) {
      List<File> media = [];
      try {
        media = Directory(mediaDir).listSync().whereType<File>().toList();
      } catch (_) {}
      if (media.isNotEmpty) {
        final key = _normPath(dirPath);
        if (!seen.contains(key)) {
          seen.add(key);
          final r = _entryFromDirIsolate(dirPath, media, imageExts,
              videoExts, audioExts, histMaps, roots);
          if (r != null) out.add(r);
        }
      }
      return;
    }
    for (final sub in subDirs) {
      scanDir(sub, depth + 1);
    }
  }

  for (final r in roots) {
    scanDir(r, 0);
  }
  return out;
}

Map<String, dynamic>? _entryFromDirIsolate(
    String dirPath,
    List<File> media,
    Set<String> imageExts,
    Set<String> videoExts,
    Set<String> audioExts,
    Map<String, Map<String, dynamic>> histMaps,
    List<String> roots) {
  final images = <String>[];
  final videos = <String>[];
  final audios = <String>[];
  var newest = 0;
  for (final f in media) {
    final ext =
        f.path.contains('.') ? f.path.split('.').last.toLowerCase() : '';
    if (imageExts.contains(ext)) {
      images.add(f.path);
    } else if (videoExts.contains(ext)) {
      videos.add(f.path);
    } else if (audioExts.contains(ext)) {
      audios.add(f.path);
    }
    try {
      final m = f.lastModifiedSync().millisecondsSinceEpoch;
      if (m > newest) newest = m;
    } catch (_) {}
  }
  images.sort();
  videos.sort();
  audios.sort();
  if (images.isEmpty && videos.isEmpty && audios.isEmpty) return null;

  final dirNorm = _normPath(dirPath);
  final parentDir = _pathDirname(dirNorm);

  final coverFiles = <String>[];
  try {
    for (final f in Directory(dirPath).listSync()) {
      if (f is! File) continue;
      final ext =
          f.path.contains('.') ? f.path.split('.').last.toLowerCase() : '';
      if (imageExts.contains(ext)) coverFiles.add(f.path);
    }
  } catch (_) {}
  coverFiles.sort();
  final cover = coverFiles.isEmpty ? '' : coverFiles.first;

  Map<String, dynamic>? info;
  final infoFile = File('$dirNorm/info.json');
  if (infoFile.existsSync()) {
    try {
      info =
          (jsonDecode(infoFile.readAsStringSync()) as Map).cast<String, dynamic>();
    } catch (_) {}
  }

  Map<String, dynamic> history;
  final hMap = histMaps[dirPath];
  if (hMap != null) {
    history = hMap;
  } else {
    final rootNorm = _normPath(roots.first);
    String platform = '';
    if (dirNorm.startsWith('$rootNorm/')) {
      final seg = dirNorm.substring(rootNorm.length + 1).split('/').first.trim();
      platform = _platformLabelToId[seg] ?? '';
    }
    if (platform.isEmpty) {
      platform = (info?['platform'] ?? '').toString().trim();
    }
    final parentName = _pathBasename(_pathDirname(dirNorm));
    String author = '';
    if (parentName.isNotEmpty &&
        parentName != _pathBasename(rootNorm) &&
        !_platformLabelToId.containsKey(parentName)) {
      author = parentName;
    }
    final infoAuthor =
        ((info?['author'] as Map?)?['name'] as String? ?? '').trim();
    if (infoAuthor.isNotEmpty) author = infoAuthor;
    final infoWorkId = (info?['work_id'] ?? '').toString().trim();
    final baseName = _pathBasename(dirNorm);
    final workId = infoWorkId.isNotEmpty
        ? infoWorkId
        : _workIdFromDirName(platform, baseName);
    final infoTitle = (info?['title'] ?? '').toString().trim();
    history = {
      'platform': platform,
      'work_id': workId,
      'title': infoTitle.isNotEmpty ? infoTitle : baseName,
      'author': author,
      'desc': (info?['desc'] ?? '').toString(),
      'output_dir': dirPath,
      'files': [for (final f in media) f.path],
      'finished_at': newest,
      'note': '',
    };
  }

  String avatar = '';
  for (final p in [
    '$dirNorm/作者信息/avatar.jpg',
    '$parentDir/作者信息/avatar.jpg',
  ]) {
    if (File(p).existsSync()) {
      avatar = p;
      break;
    }
  }
  final comments = <Map<String, dynamic>>[];
  final commentsFile = File('$dirNorm/comments.jsonl');
  if (commentsFile.existsSync()) {
    try {
      for (final line in commentsFile.readAsLinesSync()) {
        if (line.trim().isEmpty) continue;
        try {
          comments.add((jsonDecode(line) as Map).cast<String, dynamic>());
        } catch (_) {}
      }
    } catch (_) {}
  }
  return {
    'dir': dirPath,
    'images': images,
    'videos': videos,
    'audios': audios,
    'cover': cover,
    'history': history,
    'avatar': avatar,
    'info': info,
    'comments': comments,
  };
}
