import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'models.dart';

class Storage {
  Storage._(this.rootDir);

  final String rootDir;

  static const String outputDirName = 'downloads';
  static const String mediaDirName = 'media';

  static String mediaDirPath(String workDir) => '$workDir/$mediaDirName';

  String get settingsFile => '$rootDir/settings.json';
  String get outputDir => '$rootDir/$outputDirName';
  String platformDir(String platform) => '$rootDir/platforms/$platform';
  String cookieFile(String platform) => '${platformDir(platform)}/cookie.txt';
  String favoritesFile(String platform) =>
      '${platformDir(platform)}/favorites.json';
  String itemsFile(String platform) => '${platformDir(platform)}/items.json';
  String historyFile(String platform) => '${platformDir(platform)}/history.jsonl';
  String get backgroundFile => '$rootDir/background';
  String get logsDir => '$rootDir/logs';
  String get logFile => '$logsDir/app.log';

  static Storage? _instance;
  static Storage get instance {
    final s = _instance;
    if (s != null) return s;
    throw StateError('Storage 未初始化：先调用 Storage.init()');
  }

  /// 各平台规范的应用私有数据根目录：
  /// - Android / iOS：getApplicationSupportDirectory（filesDir / Library/Application Support）
  /// - Linux：$XDG_DATA_HOME/mediadownloader（默认 ~/.local/share/mediadownloader）
  /// - Windows：%LOCALAPPDATA%\MediaDownloader
  /// - macOS：~/Library/Application Support/MediaDownloader
  static Future<String> platformDataRoot() async {
    if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
      final support = await getApplicationSupportDirectory();
      return '${support.path}/MediaDownloader';
    }
    if (Platform.isWindows) {
      final local = Platform.environment['LOCALAPPDATA'];
      if (local == null || local.isEmpty) {
        throw StateError('LOCALAPPDATA 未设置');
      }
      return '$local\\MediaDownloader';
    }
    final xdg = Platform.environment['XDG_DATA_HOME'];
    final base = (xdg != null && xdg.isNotEmpty)
        ? xdg
        : '${Platform.environment['HOME'] ?? Directory.current.path}/.local/share';
    return '$base/mediadownloader';
  }

  static Future<Storage> init({String? rootDir, bool force = false}) async {
    if (_instance != null && !force) return _instance!;
    final root = rootDir ?? await platformDataRoot();
    final storage = Storage._(root);
    await Directory(root).create(recursive: true);
    await Directory(storage.logsDir).create(recursive: true);
    await Directory(storage.outputDir).create(recursive: true);
    final sf = File(storage.settingsFile);
    if (!sf.existsSync()) {
      await sf.writeAsString(
          const JsonEncoder.withIndent('  ').convert(Settings().toJson()));
    }
    _instance = storage;
    return storage;
  }

  Settings loadSettings() {
    final f = File(settingsFile);
    if (!f.existsSync()) return Settings();
    try {
      return Settings.fromJson(
          (jsonDecode(f.readAsStringSync()) as Map).cast<String, dynamic>());
    } catch (_) {
      return Settings();
    }
  }

  Future<void> saveSettings(Settings s) async {
    await File(settingsFile)
        .writeAsString(const JsonEncoder.withIndent('  ').convert(s.toJson()));
  }

  Future<String> loadCookieAsync(String platform) async {
    final f = File(cookieFile(platform));
    if (!await f.exists()) return '';
    try {
      return (await f.readAsString()).trim();
    } catch (_) {
      return '';
    }
  }

  Future<void> saveCookie(String platform, String cookie) async {
    final cleaned = _normalizeCookie(cookie);
    final f = File(cookieFile(platform));
    if (cleaned.isEmpty) {
      if (await f.exists()) await f.delete();
      return;
    }
    await Directory(platformDir(platform)).create(recursive: true);
    await f.writeAsString(cleaned, flush: true);
  }

  Future<Set<String>> loadFavoritesAsync(String platform) async {
    final f = File(favoritesFile(platform));
    if (!await f.exists()) return <String>{};
    try {
      final list = (jsonDecode(await f.readAsString()) as List).cast<String>();
      return list.toSet();
    } catch (_) {
      return <String>{};
    }
  }

  Future<void> toggleFavorite(String platform, String dir) async {
    final fav = await loadFavoritesAsync(platform);
    if (!fav.add(dir)) fav.remove(dir);
    await Directory(platformDir(platform)).create(recursive: true);
    await File(favoritesFile(platform))
        .writeAsString(const JsonEncoder.withIndent('  ').convert(fav.toList()));
  }

  static String _normalizeCookie(String c) {
    var s = c.trim();
    if (s.toLowerCase().startsWith('cookie:')) {
      s = s.substring(7);
    }
    s = s.trim();
    while (s.isNotEmpty && (s.startsWith('"') || s.startsWith("'"))) {
      s = s.substring(1).trim();
    }
    while (s.isNotEmpty && (s.endsWith('"') || s.endsWith("'"))) {
      s = s.substring(0, s.length - 1).trim();
    }
    return s.replaceAll('\n', ' ').replaceAll('\r', ' ');
  }

  Future<void> writeItemsState(String platform, String encoded) async {
    await Directory(platformDir(platform)).create(recursive: true);
    await File(itemsFile(platform)).writeAsString(encoded, flush: true);
  }

  List<Map<String, dynamic>> loadItemsState(String platform) {
    final f = File(itemsFile(platform));
    if (!f.existsSync()) return [];
    try {
      final v = jsonDecode(f.readAsStringSync());
      if (v is List) {
        return v.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      }
    } catch (_) {}
    return [];
  }

  Future<List<HistoryItem>> loadHistoryAsync(String platform) {
    final path = historyFile(platform);
    return Isolate.run(() => _readHistoryIsolate(path));
  }

  Future<Map<String, String>> resolveLocalCovers(Iterable<String> dirs) {
    final list = [
      for (final d in dirs)
        if (d.isNotEmpty) d,
    ];
    if (list.isEmpty) return Future.value(const <String, String>{});
    return Isolate.run(() => _resolveLocalCoversIsolate(list));
  }

  Future<bool> backgroundExists() => File(backgroundFile).exists();

  Future<int> backgroundStamp() async {
    final f = File(backgroundFile);
    if (!await f.exists()) return 0;
    try {
      return (await f.lastModified()).millisecondsSinceEpoch;
    } catch (_) {
      return 0;
    }
  }

  Future<Uint8List?> readBackgroundBytes() async {
    final f = File(backgroundFile);
    if (!await f.exists()) return null;
    try {
      return await f.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  Future<void> saveBackgroundBytes(List<int> bytes) async {
    await File(backgroundFile).writeAsBytes(bytes, flush: true);
  }

  Future<void> clearBackground() async {
    final f = File(backgroundFile);
    if (await f.exists()) await f.delete();
  }

  Future<void> appendHistory(HistoryItem item) async {
    await Directory(platformDir(item.platform)).create(recursive: true);
    await File(historyFile(item.platform))
        .writeAsString('${jsonEncode(item.toJson())}\n',
            mode: FileMode.append, flush: true);
  }

  Future<void> clearHistory(String platform) async {
    final f = File(historyFile(platform));
    if (await f.exists()) await f.writeAsString('');
  }

  /// 仅删除作品目录（含向上清理空父目录），不动 history.jsonl。
  /// 批量删除场景用 deleteWorkFilesOnly + removeHistoryByDirs，避免 O(n²) 历史重写
  Future<int> deleteWorkFilesOnly(String platform, String dirPath) async {
    var removed = 0;
    final dir = Directory(dirPath);
    if (await dir.exists()) {
      try {
        await dir.delete(recursive: true);
        removed++;
      } catch (_) {}
    }
    final norm = (String p) => p.replaceAll('\\', '/').toLowerCase();
    final rootNorm = norm(outputDir);
    var parent = dir.parent;
    for (var i = 0; i < 2; i++) {
      if (!await parent.exists()) break;
      final pn = norm(parent.path);
      if (pn == rootNorm || !pn.startsWith('$rootNorm/')) break;
      final rest = await parent.list().toList();
      final auxOnly = rest.isNotEmpty &&
          rest.every((e) =>
              e is Directory &&
              norm(e.path).split('/').last == '作者信息');
      if (rest.isNotEmpty && !auxOnly) break;
      try {
        await parent.delete(recursive: true);
      } catch (_) {
        break;
      }
      parent = parent.parent;
    }
    return removed;
  }

  Future<int> deleteWorkFiles(String platform, String dirPath) async {
    var removed = await deleteWorkFilesOnly(platform, dirPath);
    final f = File(historyFile(platform));
    if (!await f.exists()) return removed;
    final kept = <String>[];
    for (final line in (await f.readAsString()).split('\n')) {
      if (line.trim().isEmpty) continue;
      try {
        final it = HistoryItem.fromJson(
            (jsonDecode(line) as Map).cast<String, dynamic>());
        if (it.outputDir == dirPath) {
          removed++;
          continue;
        }
        kept.add(line);
      } catch (_) {
        kept.add(line);
      }
    }
    await f.writeAsString(kept.isEmpty ? '' : kept.join('\n') + '\n');
    return removed;
  }

  /// 一次性移除多个目录对应的历史记录（批量删除/重新下载用，单次读写 history.jsonl）
  Future<void> removeHistoryByDirs(
    String platform,
    Set<String> dirs,
  ) async {
    if (dirs.isEmpty) return;
    final f = File(historyFile(platform));
    if (!await f.exists()) return;
    final kept = <String>[];
    for (final line in (await f.readAsString()).split('\n')) {
      if (line.trim().isEmpty) continue;
      try {
        final it = HistoryItem.fromJson(
            (jsonDecode(line) as Map).cast<String, dynamic>());
        if (dirs.contains(it.outputDir)) continue;
        kept.add(line);
      } catch (_) {
        kept.add(line);
      }
    }
    await f.writeAsString(kept.isEmpty ? '' : kept.join('\n') + '\n');
  }


  Future<void> removeHistoryByWorkId(String platform, String workId) async {
    if (workId.isEmpty) return;
    final f = File(historyFile(platform));
    if (!await f.exists()) return;
    final kept = <String>[];
    for (final line in (await f.readAsString()).split('\n')) {
      if (line.trim().isEmpty) continue;
      try {
        final it = HistoryItem.fromJson(
            (jsonDecode(line) as Map).cast<String, dynamic>());
        if (it.workId == workId) continue;
        kept.add(line);
      } catch (_) {
        kept.add(line);
      }
    }
    await f.writeAsString(kept.isEmpty ? '' : kept.join('\n') + '\n');
  }

  void log(String level, String message) {
    final now = DateTime.now();
    final ts = now.toIso8601String().substring(0, 19);
    final line = '[$ts][$level] $message';
    // ignore: avoid_print
    print(line);
    synchronizedLog(line);
  }

  void synchronizedLog(String line) {
    // ignore: discarded_futures
    File(logFile).writeAsString('$line\n', mode: FileMode.append, flush: false);
  }
}

List<HistoryItem> _readHistoryIsolate(String path) {
  final f = File(path);
  if (!f.existsSync()) return <HistoryItem>[];
  final items = <HistoryItem>[];
  for (final line in f.readAsLinesSync()) {
    if (line.trim().isEmpty) continue;
    try {
      items.add(HistoryItem.fromJson(
          (jsonDecode(line) as Map).cast<String, dynamic>()));
    } catch (_) {}
  }
  items.sort((a, b) => b.finishedAt.compareTo(a.finishedAt));
  return items;
}

Map<String, String> _resolveLocalCoversIsolate(List<String> dirs) {
  const exts = {'jpg', 'jpeg', 'png', 'webp'};
  final result = <String, String>{};

  bool isImage(File f) {
    final ext = f.path.contains('.') ? f.path.split('.').last.toLowerCase() : '';
    return exts.contains(ext);
  }

  String? pickFrom(List<File> files) {
    if (files.isEmpty) return null;
    final covers = [
      for (final f in files)
        if (f.path.toLowerCase().contains('cover')) f.path,
    ]..sort();
    if (covers.isNotEmpty) return covers.first;
    final all = [for (final f in files) f.path]..sort();
    return all.first;
  }

  for (final d in dirs) {
    try {
      final dir = Directory(d);
      if (!dir.existsSync()) continue;
      final rootImages = <File>[];
      for (final f in dir.listSync()) {
        if (f is File && isImage(f)) rootImages.add(f);
      }
      var picked = pickFrom(rootImages);
      if (picked == null) {
        final mediaDir = Directory('$d/${Storage.mediaDirName}');
        if (mediaDir.existsSync()) {
          final mediaImages = <File>[];
          for (final f in mediaDir.listSync()) {
            if (f is File && isImage(f)) mediaImages.add(f);
          }
          picked = pickFrom(mediaImages);
        }
      }
      if (picked == null) {
        for (final p in [
          '$d/作者信息/avatar.jpg',
          '$d/作者信息/avatar.png',
          '$d/作者信息/avatar.jpeg',
        ]) {
          if (File(p).existsSync()) {
            picked = p;
            break;
          }
        }
      }
      if (picked != null) result[d] = picked;
    } catch (_) {}
  }
  return result;
}
