import 'dart:convert';
import 'dart:io';

import 'models.dart';

class Storage {
  Storage._(this.rootDir);

  final String rootDir;

  static Storage? _instance;
  static Storage get instance {
    final s = _instance;
    if (s != null) return s;
    throw StateError('Storage 未初始化：先调用 Storage.init()');
  }

  static Future<Storage> init({String? baseDir, bool force = false}) async {
    if (_instance != null && !force) return _instance!;
    final home = Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        Directory.current.path;
    final root = baseDir != null && baseDir.isNotEmpty
        ? '$baseDir/MediaDownloader'
        : '$home/MediaDownloader';
    final storage = Storage._(root);
    await Directory(root).create(recursive: true);
    await Directory('$root/logs').create(recursive: true);
    await Directory('$root/output').create(recursive: true);
    final sf = File('$root/settings.json');
    if (!sf.existsSync()) {
      await sf.writeAsString(const JsonEncoder.withIndent('  ')
          .convert(Settings(outputDir: '$root/output').toJson()));
    }
    _instance = storage;
    return storage;
  }


  Settings loadSettings() {
    final f = File('$rootDir/settings.json');
    if (!f.existsSync()) return Settings(outputDir: '$rootDir/output');
    try {
      return Settings.fromJson(
          (jsonDecode(f.readAsStringSync()) as Map).cast<String, dynamic>());
    } catch (_) {
      return Settings(outputDir: '$rootDir/output');
    }
  }

  Future<void> saveSettings(Settings s) async {
    final f = File('$rootDir/settings.json');
    await f.writeAsString(const JsonEncoder.withIndent('  ').convert(s.toJson()));
  }


  Map<String, String> loadCookies() {
    final f = File('$rootDir/cookies.json');
    if (!f.existsSync()) return {};
    try {
      final m = jsonDecode(f.readAsStringSync()) as Map;
      return m.map((k, v) => MapEntry(k as String, v as String? ?? ''));
    } catch (_) {
      return {};
    }
  }


  Set<String> loadFavorites() {
    final f = File('$rootDir/favorites.json');
    if (!f.existsSync()) return <String>{};
    try {
      final list = (jsonDecode(f.readAsStringSync()) as List).cast<String>();
      return list.toSet();
    } catch (_) {
      return <String>{};
    }
  }

  Future<void> toggleFavorite(String dir) async {
    final fav = loadFavorites();
    if (!fav.add(dir)) fav.remove(dir);
    final f = File('$rootDir/favorites.json');
    await f.writeAsString(
        const JsonEncoder.withIndent('  ').convert(fav.toList()));
  }

  Future<void> saveCookie(String platform, String cookie) async {
    final cookies = loadCookies();
    final cleaned = _normalizeCookie(cookie);
    if (cleaned.isEmpty) {
      cookies.remove(platform);
    } else {
      cookies[platform] = cleaned;
    }
    final f = File('$rootDir/cookies.json');
    await f.writeAsString(const JsonEncoder.withIndent('  ').convert(cookies));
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


  void saveItemsState(List<Map<String, dynamic>> items) {
    File('$rootDir/items.json')
        .writeAsStringSync(jsonEncode(items), flush: true);
  }

  List<Map<String, dynamic>> loadItemsState() {
    final f = File('$rootDir/items.json');
    if (!f.existsSync()) return [];
    try {
      final v = jsonDecode(f.readAsStringSync());
      if (v is List) {
        return v.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      }
    } catch (_) {}
    return [];
  }


  List<HistoryItem> loadHistory() {
    final f = File('$rootDir/history.jsonl');
    if (!f.existsSync()) return [];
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

  Future<void> appendHistory(HistoryItem item) async {
    final f = File('$rootDir/history.jsonl');
    await f.writeAsString('${jsonEncode(item.toJson())}\n',
        mode: FileMode.append, flush: true);
  }

  Future<void> clearHistory() async {
    final f = File('$rootDir/history.jsonl');
    if (f.existsSync()) await f.writeAsString('');
  }

  Future<int> deleteWorkFiles(String outputDir) async {
    var removed = 0;
    final dir = Directory(outputDir);
    if (dir.existsSync()) {
      try {
        await dir.delete(recursive: true);
        removed++;
      } catch (_) {}
    }
    // 上层清理：作者目录只剩「作者信息」或为空 → 连同删除；平台目录为空 → 删除
    final norm = (String p) => p.replaceAll('\\', '/').toLowerCase();
    final rootNorm = norm('$rootDir/output');
    var parent = dir.parent;
    for (var i = 0; i < 2; i++) {
      if (!parent.existsSync()) break;
      final pn = norm(parent.path);
      if (pn == rootNorm || !pn.startsWith('$rootNorm/')) break;
      final rest = parent.listSync();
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
    final f = File('$rootDir/history.jsonl');
    if (!f.existsSync()) return removed;
    final kept = <String>[];
    for (final line in f.readAsLinesSync()) {
      if (line.trim().isEmpty) continue;
      try {
        final it = HistoryItem.fromJson(
            (jsonDecode(line) as Map).cast<String, dynamic>());
        if (it.outputDir == outputDir) {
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
    File('$rootDir/logs/app.log').writeAsString('$line\n',
        mode: FileMode.append, flush: false);
  }

  String logFilePath() => '$rootDir/logs/app.log';
}
