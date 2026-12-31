import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import 'background_service.dart';
import 'foreground_keep_alive.dart';
import 'media_export.dart';
import 'media_library.dart';
import 'models.dart';
import 'native/mediadl.dart';
import 'platform_common.dart';
import 'platform_contract.dart';
import 'platform_service.dart';
import 'storage.dart';
import 'video_meta.dart';

typedef BackgroundKeepAliveInfo = ({
  bool supported,
  bool notification,
  bool battery,
  bool active,
  bool ok,
  String failureReason,
});

enum TaskStatus { queued, resolving, completed, failed, cancelled }

enum ItemStatus { queued, downloading, paused, completed, failed }

class DownloadTask {
  final String id;
  final String platform;
  final String input;

  final bool liveOnly;
  final bool hidden; // 后台解析任务，不在下载进度页显示为解析消息
  TaskStatus status = TaskStatus.queued;
  String title = '';
  String currentAction = '排队中';
  String error = '';
  int emitted = 0; // 解析出的条目数
  final List<String> logs = [];

  DownloadTask(this.id, this.platform, this.input,
      {this.liveOnly = false, this.hidden = false});

  bool get isRunning =>
      status == TaskStatus.queued || status == TaskStatus.resolving;
  bool get isFinished =>
      status == TaskStatus.completed ||
      status == TaskStatus.failed ||
      status == TaskStatus.cancelled;
}

class DownloadItem {
  final String id;
  final String platform;
  Work work; // 多P条目在下载阶段展开时会替换为单P视图
  final String kind; // normal / bili / hongguo / hls
  ItemStatus status = ItemStatus.queued;
  double progress = 0;
  String currentAction = '排队中';
  String error = '';
  final List<String> files = [];
  String note = '';
  bool pauseRequested = false;
  bool cancelRequested = false;
  bool removed = false;
  bool clearExisting = false; // 首次下载前清空旧目录与历史记录（重复链接替换）
  List<String> clearDirs = []; // 需要清空的旧输出目录

  int received = 0;
  int total = 0;
  bool replaceExisting = false; // 首次开始前检查并清空同作品旧文件与历史
  int _xferBase = 0; // 顺序多文件时已完成文件的累计字节
  int _xferLastBytes = 0;

  DownloadItem(this.id, this.platform, this.work, this.kind);

  Map<String, dynamic> toJson() => {
    'id': id,
    'platform': platform,
    'kind': kind,
    'work': work.toJson(),
    'status': status.name,
    'progress': progress,
    'error': error,
    'received': received,
    'total': total,
    if (clearExisting) 'clear_existing': true,
    if (replaceExisting) 'replace_existing': true,
    if (clearDirs.isNotEmpty) 'clear_dirs': clearDirs,
  };

  void updateTransfer(int receivedBytes, int totalBytes) {
    if (receivedBytes < _xferLastBytes) {
      _xferBase += _xferLastBytes;
    }
    _xferLastBytes = receivedBytes;
    received = _xferBase + receivedBytes;
    total = totalBytes > 0 ? _xferBase + totalBytes : 0;

  }

  bool get isRunning =>
      status == ItemStatus.queued || status == ItemStatus.downloading;
}

class TaskManager {
  TaskManager._() {
    _reloadSettings();
    _restoreItems();
    unawaited(_restoreKeepAlive());
    unawaited(_restoreForegroundKeepAlive());
  }

  static final TaskManager instance = TaskManager._();

  final _change = StreamController<void>.broadcast();
  Stream<void> get changes => _change.stream;
  final _backgroundChange = StreamController<void>.broadcast();
  Stream<void> get backgroundChanges => _backgroundChange.stream;

  final ValueNotifier<bool> foregroundKeepAlive = ValueNotifier(false);
  final ValueNotifier<bool> blackout = ValueNotifier(false);

  final List<DownloadTask> tasks = []; // 解析任务
  final List<DownloadItem> items = []; // 下载条目

  /// 条目完成戳：每完成一个条目 +1（媒体库据此触发重扫）
  int completedStamp = 0;

  /// 历史记录变更戳：完成下载或显式通知变更时 +1（下载记录页据此刷新）
  int historyStamp = 0;
  final Map<String, List<MediaAuthorGroup>> _mediaCache = {};
  final Map<String, int> _mediaCacheStamp = {};
  final Map<String, Future<List<MediaAuthorGroup>>> _mediaInflight = {};
  final Map<String, (List<HistoryItem>, Map<String, String>)> _historyCache = {};
  final Map<String, int> _historyCacheStamp = {};
  final Map<String, Future<(List<HistoryItem>, Map<String, String>)>>
      _historyInflight = {};
  final Map<String, Set<String>> _favoritesCache = {};
  int _activeTasks = 0;
  int _activeItems = 0;
  final Map<String, Completer<void>> _workLocks = {};
  Settings _settings = Settings();
  int _lastBackground = 0;

  Settings get settings => _settings;
  Storage get _storage => Storage.instance;

  String get outputRoot => _storage.outputDir;

  void _reloadSettings() {
    _settings = _storage.loadSettings();
    _lastBackground = _settings.background;
    PlatformService.resetHttp();
  }

  void notifyChanges() {
    historyStamp++;
    _notify();
  }

  Future<void> updateSettings(Settings s) async {
    final backgroundChanged = s.background != _lastBackground;
    _lastBackground = s.background;
    _settings = s;
    await _storage.saveSettings(s);
    // 不再强制 resetHttp：共享 HttpClient 无每请求状态（代理恒为空），
    // force close 反而会掐断下载中的连接导致失败重试
    if (backgroundChanged) notifyBackgroundChanged();
    _notify();
  }

  void notifyBackgroundChanged() {
    if (!_backgroundChange.isClosed) _backgroundChange.add(null);
  }

  Future<void> saveBackgroundBytes(List<int> bytes) async {
    await _storage.saveBackgroundBytes(bytes);
    notifyBackgroundChanged();
  }

  Future<void> clearBackground() async {
    await _storage.clearBackground();
    notifyBackgroundChanged();
  }

  Future<bool> backgroundExists() => _storage.backgroundExists();

  Future<void> clearHistoryFor(String platform) async {
    await _storage.clearHistory(platform);
    notifyChanges();
  }

  Future<void> deleteWork(String platform, String dir) async {
    await _storage.deleteWorkFiles(platform, dir);
    _invalidateMediaLibrary(platform);
    notifyChanges();
  }

  Future<int> deleteWorks(String platform, Iterable<String> dirs) async {
    final dirSet = Set<String>.of(dirs);
    var removed = 0;
    for (final dir in dirSet) {
      removed += await _storage.deleteWorkFilesOnly(platform, dir);
    }
    await _storage.removeHistoryByDirs(platform, dirSet);
    _invalidateMediaLibrary(platform);
    notifyChanges();
    return removed;
  }

  Future<void> toggleFavorite(String platform, String dir) async {
    await _storage.toggleFavorite(platform, dir);
    _favoritesCache.remove(platform);
    notifyChanges();
  }

  Future<void> saveCookie(String platform, String cookie) async {
    await _storage.saveCookie(platform, cookie);
  }

  Future<int> redownloadWorks(
    String platform,
    List<({String dir, String url})> works,
  ) async {
    final dirSet = {for (final w in works) w.dir};
    for (final dir in dirSet) {
      await _storage.deleteWorkFilesOnly(platform, dir);
    }
    // 一次性移除历史记录，避免每条作品全量重写 history.jsonl（O(n²)）
    await _storage.removeHistoryByDirs(platform, dirSet);
    for (final w in works) {
      submit(platform, w.url, hidden: true);
    }
    _invalidateMediaLibrary(platform);
    notifyChanges();
    return works.length;
  }

  Future<String> cookieForAsync(String platform) =>
      _storage.loadCookieAsync(platform);

  (List<HistoryItem>, Map<String, String>)? cachedHistory(String platform) {
    if (_historyCacheStamp[platform] != historyStamp) return null;
    return _historyCache[platform];
  }

  Future<(List<HistoryItem>, Map<String, String>)> loadHistory(
    String platform, {
    bool force = false,
  }) async {
    if (!force) {
      final cached = cachedHistory(platform);
      if (cached != null) return cached;
    }
    final inflight = _historyInflight[platform];
    if (inflight != null) return inflight;
    final stamp = historyStamp;
    final fut = () async {
      final items = await _storage.loadHistoryAsync(platform);
      final covers = await _storage
          .resolveLocalCovers([for (final it in items) it.outputDir]);
      final result = (items, covers);
      _historyCache[platform] = result;
      _historyCacheStamp[platform] = stamp;
      return result;
    }()
        .whenComplete(() {
      _historyInflight.remove(platform);
    });
    _historyInflight[platform] = fut;
    return fut;
  }

  void _invalidateMediaLibrary(String platform) {
    _mediaCache.remove(platform);
    _mediaCacheStamp.remove(platform);
  }

  List<MediaAuthorGroup>? cachedMediaLibrary(String platform) {
    if (_mediaCacheStamp[platform] != completedStamp) return null;
    return _mediaCache[platform];
  }

  Future<List<MediaAuthorGroup>> scanMediaLibrary(
    String platform, {
    bool force = false,
  }) {
    if (!force) {
      final cached = cachedMediaLibrary(platform);
      if (cached != null) return Future.value(cached);
    }
    final inflight = _mediaInflight[platform];
    if (inflight != null) return inflight;
    final stamp = completedStamp;
    final fut = MediaLibrary.scan(platform, outputRoot)
        .then((groups) {
          _mediaCache[platform] = groups;
          _mediaCacheStamp[platform] = stamp;
          return groups;
        })
        .whenComplete(() {
      _mediaInflight.remove(platform);
    });
    _mediaInflight[platform] = fut;
    return fut;
  }

  Set<String>? cachedFavorites(String platform) {
    final cached = _favoritesCache[platform];
    return cached == null ? null : Set.of(cached);
  }

  Future<Set<String>> favoritesFor(String platform) async {
    final cached = _favoritesCache[platform];
    if (cached != null) return Set.of(cached);
    final loaded = await _storage.loadFavoritesAsync(platform);
    _favoritesCache[platform] = loaded;
    return Set.of(loaded);
  }

  Future<int> backgroundStamp() => _storage.backgroundStamp();

  Future<Uint8List?> readBackgroundBytes() => _storage.readBackgroundBytes();

  void logEvent(String tag, String msg) => _storage.log(tag, msg);

  bool get keepAliveSupported => BackgroundService.isSupported;

  BackgroundKeepAliveInfo _keepAliveInfo(KeepAliveStatus st) => (
        supported: st.supported,
        notification: st.notification,
        battery: st.battery,
        active: st.active,
        ok: st.ok,
        failureReason: st.failureReason,
      );

  Future<BackgroundKeepAliveInfo> queryBackgroundKeepAlive() async =>
      _keepAliveInfo(await BackgroundService.queryKeepAlive());

  Future<BackgroundKeepAliveInfo> requestBackgroundKeepAlive() async =>
      _keepAliveInfo(await BackgroundService.requestKeepAlive());

  Future<void> disableBackgroundKeepAlive() =>
      BackgroundService.disableKeepAlive();

  bool get foregroundKeepAliveSupported => ForegroundKeepAlive.instance.supported;

  bool get foregroundKeepAliveActive => foregroundKeepAlive.value;

  bool get blackoutActive => blackout.value;

  void _syncForegroundState() {
    foregroundKeepAlive.value = ForegroundKeepAlive.instance.enabled;
    blackout.value = ForegroundKeepAlive.instance.blackout;
  }

  Future<void> _restoreForegroundKeepAlive() async {
    if (!ForegroundKeepAlive.instance.supported) return;
    if (_settings.foregroundKeepAlive) {
      final ok = await ForegroundKeepAlive.instance.setEnabled(true);
      if (!ok && _settings.foregroundKeepAlive) {
        _settings.foregroundKeepAlive = false;
        await _storage.saveSettings(_settings);
      }
    }
    _syncForegroundState();
  }

  Future<bool> setForegroundKeepAlive(bool enabled) async {
    if (enabled && !ForegroundKeepAlive.instance.supported) return false;
    final ok = await ForegroundKeepAlive.instance.setEnabled(enabled);
    if (enabled && !ok) {
      _syncForegroundState();
      return false;
    }
    if (_settings.foregroundKeepAlive != ForegroundKeepAlive.instance.enabled) {
      _settings.foregroundKeepAlive = ForegroundKeepAlive.instance.enabled;
      await _storage.saveSettings(_settings);
    }
    _syncForegroundState();
    return true;
  }

  Future<bool> enterBlackout() async {
    final ok = await ForegroundKeepAlive.instance.enterBlackout();
    if (!ok) {
      _syncForegroundState();
      return false;
    }
    if (!_settings.foregroundKeepAlive) {
      _settings.foregroundKeepAlive = true;
      await _storage.saveSettings(_settings);
    }
    _syncForegroundState();
    return true;
  }

  Future<void> exitBlackout() async {
    await ForegroundKeepAlive.instance.exitBlackout();
    _syncForegroundState();
  }

  bool usesHls(String platform) => PlatformService.usesHls(platform);

  bool isLiveMode(String platform, int mode) =>
      PlatformService.isLiveMode(platform, mode);

  bool looksLikeLive(String platform, String text) =>
      PlatformService.looksLikeLive(platform, text);

  Map<String, String> avatarHeaders(String platform) =>
      PlatformService.avatarHeaders(platform);

  Future<AccountInfo> accountInfo(String platform, String cookie) =>
      PlatformService.account(platform, cookie);

  Future<String> accountAvatar(String platform, String cookie) =>
      PlatformService.accountAvatar(platform, cookie);

  Future<String> extractAuthorLink({
    required String platform,
    required String input,
    required String cookie,
  }) =>
      PlatformService.extractAuthorLink(
        platform: platform,
        input: input,
        cookie: cookie,
      );

  Future<String> resolveLiveId({
    required String platform,
    required String text,
    required String cookie,
  }) =>
      PlatformService.resolveLiveId(
        platform: platform,
        text: text,
        cookie: cookie,
      );

  Future<PreviewResult> parsePreview({
    required String platform,
    required int mode,
    required String rawInput,
    required String outputRoot,
    required String cookie,
    required Settings settings,
    required bool Function() isCancelled,
    required void Function() onEmit,
  }) =>
      PlatformService.parsePreview(
        platform: platform,
        mode: mode,
        rawInput: rawInput,
        outputRoot: outputRoot,
        cookie: cookie,
        settings: settings,
        isCancelled: isCancelled,
        onEmit: onEmit,
      );

  Future<MediaExportResult> exportMedia(List<File> files) =>
      MediaExporter.export(files);

  Future<double?> videoAspect(File file) => VideoMeta.aspectOf(file);

  double? cachedVideoAspect(File file) => VideoMeta.cachedAspectOf(file);

  void rememberVideoAspect(File file, double aspect) =>
      VideoMeta.rememberAspect(file, aspect);

  Uint8List? cachedVideoCover(String path) => VideoMeta.cachedCover(path);

  void cacheVideoCover(String path, Uint8List bytes) =>
      VideoMeta.cacheCover(path, bytes);

  Future<bool> isAllBlackFrame(Uint8List bytes) =>
      VideoMeta.isAllBlackFrame(bytes);

  void _restoreItems() {
    final all = <Map<String, dynamic>>[
      for (final pid in PlatformId.all) ...Storage.instance.loadItemsState(pid),
    ];
    for (final j in all) {
      try {
        final work = Work.fromJson(
          ((j['work'] ?? {}) as Map).cast<String, dynamic>(),
        );
        final status = ItemStatus.values.firstWhere(
          (s2) => s2.name == j['status'],
          orElse: () => ItemStatus.queued,
        );
        final it = DownloadItem(
          (j['id'] as String?) ??
              'I${DateTime.now().millisecondsSinceEpoch}_${items.length}',
          j['platform'] as String? ?? PlatformId.bilibili,
          work,
          j['kind'] as String? ?? 'normal',
        );
        it.progress = (j['progress'] as num?)?.toDouble() ?? 0;
        it.error = j['error'] as String? ?? '';
        it.received = (j['received'] as num?)?.toInt() ?? 0;
        it.total = (j['total'] as num?)?.toInt() ?? 0;
        it.clearExisting = j['clear_existing'] == true;
        it.replaceExisting = j['replace_existing'] == true;
        it.clearDirs = ((j['clear_dirs'] as List?) ?? []).cast<String>();
        switch (status) {
          case ItemStatus.failed:
            it.status = ItemStatus.failed;
            it.currentAction = '失败（上次未完成，可重试）';
          default:
            it.status = ItemStatus.paused;
            it.currentAction = '已暂停（上次未完成，点「全部开始」继续）';
        }
        items.add(it);
      } catch (_) {}
    }
  }

  Future<void> _saveChain = Future<void>.value();
  Timer? _saveTimer;

  void _saveItemsState() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 120), _persistItemsState);
  }

  void _persistItemsState() {
    final payload = <String, List<Map<String, dynamic>>>{};
    for (final pid in PlatformId.all) {
      payload[pid] = [
        for (final it in items)
          if (it.platform == pid &&
              !it.removed &&
              it.status != ItemStatus.completed)
            it.toJson(),
      ];
    }
    _saveChain = _saveChain.then((_) async {
      // 主 isolate 编码失败时退回主线程同步编码，绝不让保存静默丢失
      var encoded = <String, String>{};
      try {
        encoded = await Isolate.run(() => {
              for (final e in payload.entries)
                e.key: jsonEncode(e.value),
            });
      } catch (_) {
        for (final e in payload.entries) {
          try {
            encoded[e.key] = jsonEncode(e.value);
          } catch (_) {}
        }
      }
      for (final e in encoded.entries) {
        try {
          await _storage.writeItemsState(e.key, e.value);
        } catch (err) {
          _storage.log('SAVE', '条目状态落盘失败(${e.key}): $err');
        }
      }
    }).catchError((e) {
      _storage.log('SAVE', '条目状态落盘链异常: $e');
    });
  }

  void _notify() {
    if (!_change.isClosed) {
      _change.add(null);
    }
    _syncBackgroundService();
  }

  /// 启动时按设置恢复后台保活：已授权则静默拉起服务；
  /// 权限已被系统回收则回退开关（不弹窗，用户在设置页可重新开启授权）
  Future<void> _restoreKeepAlive() async {
    if (!BackgroundService.isSupported || !_settings.backgroundKeepAlive) {
      return;
    }
    final st = await BackgroundService.resumeKeepAlive();
    if (st.ok) {
      _syncBackgroundService();
      return;
    }
    _settings.backgroundKeepAlive = false;
    await _storage.saveSettings(_settings);
    _notify();
  }

  static DateTime? _lastSvcText;

  void _syncBackgroundService() {
    if (!BackgroundService.isSupported) return;
    final dl = items
        .where((i) => !i.removed && i.status == ItemStatus.downloading)
        .length;
    final queue = items
        .where((i) => !i.removed && i.status == ItemStatus.queued)
        .length;
    final active = dl + queue;
    final keepAlive =
        _settings.backgroundKeepAlive && BackgroundService.keepAliveActive;

    if (active == 0 && !keepAlive) {
      if (BackgroundService.isRunning) {
        BackgroundService.setActive(active: false);
      }
      _lastSvcText = null;
      return;
    }

    var recv = 0;
    var total = 0;
    for (final i in items) {
      if (i.removed) continue;
      if (i.total > 0) {
        recv += i.received;
        total += i.total;
      }
    }
    final pct = total > 0
        ? ' · ${(recv / total * 100).clamp(0, 100).toStringAsFixed(0)}%'
        : '';
    // 无下载任务但保活开启时，前台服务改为常驻保活文案
    final text = active > 0 ? '下载中 $active 项$pct' : '后台保活中';
    final now = DateTime.now();
    final throttled = _lastSvcText != null &&
        now.difference(_lastSvcText!).inMilliseconds < 1500;
    if (!BackgroundService.isRunning) {
      BackgroundService.setActive(active: true, text: text);
      _lastSvcText = now;
    } else if (!throttled) {
      BackgroundService.update(text);
      _lastSvcText = now;
    }
  }

  void logTask(DownloadTask t, String msg) {
    t.logs.add(msg);
    if (t.logs.length > 200) {
      t.logs.removeAt(0);
    }
    _storage.log('TASK', '[${t.platform}] $msg');
  }

  DownloadTask submitLive(String platform, String input) {
    final task = DownloadTask(
      'T${DateTime.now().millisecondsSinceEpoch}_${tasks.length}',
      platform,
      input,
      liveOnly: true,
      hidden: true,
    );
    tasks.insert(0, task);
    _notify();
    _pump();
    return task;
  }

  DownloadTask submit(String platform, String input, {bool hidden = false}) {
    final task = DownloadTask(
      'T${DateTime.now().millisecondsSinceEpoch}_${tasks.length}',
      platform,
      input,
      hidden: hidden,
    );
    tasks.insert(0, task);
    _notify();
    _pump();
    return task;
  }

  List<DownloadTask> tasksFor(String platform) =>
      tasks.where((t) => t.platform == platform).toList();

  List<DownloadItem> itemsFor(String platform) =>
      items.where((t) => t.platform == platform).toList();

  int pendingCountFor(String pid) => items
      .where(
        (it) =>
            !it.removed &&
            it.platform == pid &&
            it.status != ItemStatus.completed,
      )
      .length;

  void startPlatform(String pid) {
    var started = 0;
    for (final it in items) {
      if (it.removed || it.platform != pid) continue;
      if (it.status == ItemStatus.paused || it.status == ItemStatus.failed) {
        it.status = ItemStatus.queued;
        it.pauseRequested = false;
        it.cancelRequested = false;
        it.error = '';
        it.currentAction = '排队中';
        started++;
      }
    }
    if (started > 0) {
      _saveItemsState();
      _notify();
      _pumpItems();
    }
  }

  void removeAllItems(String pid) {
    for (final it in items) {
      if (it.platform != pid) continue;
      if (it.status == ItemStatus.downloading) {
        it.cancelRequested = true;
        it.removed = true;
      }
    }
    items.removeWhere(
      (it) => it.platform == pid && it.status != ItemStatus.downloading,
    );
    _saveItemsState();
    _notify();
  }

  void pausePlatform(String pid) {
    var changed = false;
    for (final t in tasks) {
      if (t.platform != pid || !t.isRunning) continue;
      t.status = TaskStatus.cancelled;
      t.currentAction = '已取消（切换平台）';
      changed = true;
    }
    for (final it in items) {
      if (it.platform != pid || it.removed) continue;
      if (it.status == ItemStatus.queued) {
        it.status = ItemStatus.paused;
        it.currentAction = '已暂停';
        changed = true;
      } else if (it.status == ItemStatus.downloading) {
        it.pauseRequested = true;
        changed = true;
      }
    }
    if (changed) {
      _saveItemsState();
      _notify();
    }
  }

  void cancelTask(String taskId) {
    final t = tasks.firstWhere((x) => x.id == taskId);
    if (t.isRunning) {
      t.status = TaskStatus.cancelled;
      t.currentAction = '已取消';
      _notify();
    }
  }

  void removeTask(String taskId) {
    final t = tasks.firstWhere((x) => x.id == taskId);
    if (!t.isRunning) {
      tasks.remove(t);
      _notify();
    }
  }

  void clearFinishedTasks() {
    tasks.removeWhere((t) => t.isFinished);
    _notify();
  }


  void pauseItem(String itemId) {
    final it = items.firstWhere((x) => x.id == itemId);
    if (it.status == ItemStatus.queued) {
      it.status = ItemStatus.paused;
      it.currentAction = '已暂停';
    } else if (it.status == ItemStatus.downloading) {
      it.pauseRequested = true;
    }
    _saveItemsState();
    _notify();
  }

  int retryFailedItems(String platform) {
    final failed = itemsFor(platform)
        .where((i) => i.status == ItemStatus.failed)
        .toList();
    for (final i in failed) {
      startItem(i.id);
    }
    return failed.length;
  }

  void startItem(String itemId) {
    final it = items.firstWhere((x) => x.id == itemId);
    if (it.status == ItemStatus.paused ||
        it.status == ItemStatus.failed ||
        it.status == ItemStatus.completed) {
      it.status = ItemStatus.queued;
      it.pauseRequested = false;
      it.cancelRequested = false;
      it.error = '';
      it.currentAction = '排队中';
      if (it.status == ItemStatus.queued) {
        _saveItemsState();
        _notify();
        _pumpItems();
      }
    }
  }

  void removeItem(String itemId) {
    final it = items.firstWhere((x) => x.id == itemId);
    if (it.isRunning) {
      it.cancelRequested = true;
      it.removed = true;
    } else {
      items.remove(it);
      _saveItemsState();
    }
    _notify();
  }

  String _workKey(String platform, Work w) {
    if (w.workId.isNotEmpty) return '$platform|${w.workId}';
    final url = w.medias.isNotEmpty ? w.medias.first.url : '';
    return '$platform|$url';
  }

  DownloadItem _newItem(String platform, Work work, String kind, bool shared) {
    final key = _workKey(platform, work);
    final stale = items
        .where((x) => x.platform == platform && _workKey(platform, x.work) == key)
        .toList();
    return _newItemWithStale(platform, work, kind, shared, stale);
  }

  /// 批量添加时用预分组 stale 列表避免 O(n²) 扫描（解析作者全部作品可能上千条）
  DownloadItem _newItemWithStale(
    String platform,
    Work work,
    String kind,
    bool shared,
    List<DownloadItem> stale,
  ) {
    var hadOld = false;
    final clearDirs = <String>{};
    for (final old in stale) {
      hadOld = true;
      if (!shared) {
        clearDirs.add(PlatformService.outputDirFor(
                old.platform, outputRoot, old.work, old.kind)
            .path);
      }
      if (old.status == ItemStatus.downloading) {
        old.cancelRequested = true;
        old.removed = true;
      } else {
        items.remove(old);
      }
    }
    return DownloadItem(
      'I${DateTime.now().millisecondsSinceEpoch}_${items.length}',
      platform,
      work,
      kind,
    )
      ..clearExisting = hadOld
      ..clearDirs = clearDirs.toList()
      ..replaceExisting = !shared;
  }

  void _addItem(String platform, Work work, String kind) {
    final shared = PlatformService.sharedOutputDir(platform);
    items.insert(0, _newItem(platform, work, kind, shared));
    _saveItemsState();
    _notify();
    _pumpItems();
  }

  String kindFor(String platform) => PlatformService.defaultKind(platform);

  DownloadItem addItemManually(String platform, Work work) {
    _addItem(platform, work, kindFor(platform));
    return items.first;
  }

  Future<void> addItemsManually(String platform, List<Work> works) async {
    if (works.isEmpty) return;
    final kind = kindFor(platform);
    final shared = PlatformService.sharedOutputDir(platform);
    // 预分组现有条目，避免每条作品都对全列表做 O(n) 扫描（总量 O(n²)；
    // 批量插入时列表随插入增长，本地无旧条目时同样会退化）
    final staleByKey = <String, List<DownloadItem>>{};
    for (final x in items) {
      if (x.platform != platform) continue;
      staleByKey.putIfAbsent(_workKey(platform, x.work), () => []).add(x);
    }
    // 先收集到独立列表再一次性 insertAll(0)，避免逐条 insert(0) 的 O(n²) 内存搬移；
    // 集合过程中 stale 会从 items 移除旧条目，故不能用「记录 start 下标再 setRange」。
    final added = <DownloadItem>[];
    for (var i = 0; i < works.length; i++) {
      final stale =
          staleByKey.remove(_workKey(platform, works[i])) ?? const [];
      added.add(_newItemWithStale(platform, works[i], kind, shared, stale));
      // 每批让出一帧，极端量级下加载框 spinner 不冻结
      if ((i + 1) % 200 == 0) {
        await Future<void>.delayed(Duration.zero);
      }
    }
    items.insertAll(0, added.reversed);
    _saveItemsState();
    _notify();
    _pumpItems();
  }

  /// 应用退后台/被系统回收前立即落盘下载条目（120ms debounce 期间被杀会丢任务）
  Future<void> flushItemsState() async {
    _saveTimer?.cancel();
    _persistItemsState();
    await _saveChain;
  }

  Future<void> _pump() async {
    while (_activeTasks < _settings.taskConcurrency) {
      final next = tasks.lastWhere(
        (t) => t.status == TaskStatus.queued,
        orElse: () => DownloadTask('', '', ''),
      );
      if (next.id.isEmpty) return;
      _runTask(next);
    }
  }

  Future<void> _pumpItems() async {
    var started = true;
    while (started) {
      started = false;
      for (final it in items.reversed) {
        if (it.removed || it.status != ItemStatus.queued) continue;
        if (_activeItems <
            _settings.concurrencyFor(it.platform).taskConcurrency) {
          _runItem(it);
          started = true;
          break;
        }
      }
    }
  }

  Future<void> _runTask(DownloadTask task) async {
    _activeTasks++;
    task.status = TaskStatus.resolving;
    task.currentAction = '解析中';
    _notify();
    try {
      final ctx = _TaskCtx(task, this);
      final cookie = await _storage.loadCookieAsync(task.platform);
      await Directory(outputRoot).create(recursive: true);
      final countBefore = items.length;

      await PlatformService.parse(ParseRequest(
        platform: task.platform,
        mode: 0,
        liveOnly: task.liveOnly,
        rawInput: task.input,
        outputRoot: outputRoot,
        cookie: cookie,
        settings: _settings,
        ctx: ctx,
      ));
      final produced = items.length - countBefore;
      if (produced > 0) {
        task.status = TaskStatus.completed;
        task.currentAction = '解析完成 $produced 项';
        task.emitted = produced;
      } else {
        task.status = TaskStatus.completed;
        task.currentAction = '完成';
      }
    } on MediaDlException catch (e) {
      if (task.status == TaskStatus.cancelled) {
        task.currentAction = '已取消';
      } else {
        task.status = TaskStatus.failed;
        task.error = e.message;
        task.currentAction = '解析失败';
      }
    } catch (e) {
      task.status = TaskStatus.failed;
      task.error = e.toString();
      task.currentAction = '解析失败';
    } finally {
      _activeTasks--;
      _notify();
      await _pump();
    }
  }

  Future<void> _lockWork(String key) async {
    while (_workLocks.containsKey(key)) {
      await _workLocks[key]!.future;
    }
    _workLocks[key] = Completer<void>();
  }

  void _unlockWork(String key) {
    final c = _workLocks.remove(key);
    if (c != null && !c.isCompleted) c.complete();
  }

  bool _isExpiredUrlError(MediaDlException e) {
    final m = e.message;
    return m.contains('HTTP=403') ||
        m.contains('HTTP=401') ||
        m.contains('HTTP=410') ||
        m.contains('HTTP=404');
  }

  Future<void> _runItem(DownloadItem item) async {
    _activeItems++;
    item.status = ItemStatus.downloading;
    item.currentAction = '下载中';
    _notify();
    var lockedKey = '';
    try {
      final ctx = _ItemCtx(item, this);
      final cookie = await _storage.loadCookieAsync(item.platform);
      await Directory(outputRoot).create(recursive: true);
      final cc = _settings.concurrencyFor(item.platform);
      final expanded =
          PlatformService.expandWork(item.platform, item.kind, item.work);
      if (expanded.length > 1) {
        final idx = items.indexOf(item);
        for (var i = 1; i < expanded.length; i++) {
          items.insert(
            idx + i,
            DownloadItem(
              'I${DateTime.now().millisecondsSinceEpoch}_${items.length}',
              item.platform,
              expanded[i],
              item.kind,
            ),
          );
        }
        item.work = expanded.first;
        _saveItemsState();
        _notify();
      }
      final work = item.work;
      final shared = PlatformService.sharedOutputDir(item.platform);
      final dir =
          PlatformService.outputDirFor(item.platform, outputRoot, work, item.kind);
      lockedKey = shared
          ? '${item.platform}|${work.title}|${work.medias.isNotEmpty ? work.medias.first.url : ''}'
          : dir.path;
      await _lockWork(lockedKey);
      if (item.removed || item.cancelRequested) {
        throw MediaDlException('已取消');
      }
      if (!shared && (item.clearExisting || item.replaceExisting)) {
        final explicit = item.clearExisting;
        final dirs = <String>{...item.clearDirs};
        item.clearExisting = false;
        item.replaceExisting = false;
        item.clearDirs = [];
        var matchedHistory = false;
        if (explicit) dirs.add(dir.path);
        if (!explicit) {
          final hist = await _storage.loadHistoryAsync(item.platform);
          for (final h in hist) {
            if (h.outputDir == dir.path ||
                (work.workId.isNotEmpty && h.workId == work.workId)) {
              matchedHistory = true;
              if (h.outputDir.isNotEmpty) dirs.add(h.outputDir);
            }
          }
          try {
            if (await dir.exists() && !await dir.list().isEmpty) {
              dirs.add(dir.path);
            }
          } catch (_) {}
        }
        for (final d in dirs) {
          if (d.isEmpty) continue;
          await _storage.deleteWorkFiles(item.platform, d);
        }
        if (matchedHistory || dirs.isNotEmpty) {
          await _storage.removeHistoryByWorkId(item.platform, work.workId);
        }
      }

      TaskOutcome? outcome;
      var activeWork = work;
      var refreshed = false;
      while (outcome == null) {
        try {
          outcome = await PlatformService.download(DownloadRequest(
            platform: item.platform,
            kind: item.kind,
            work: activeWork,
            outputRoot: outputRoot,
            cookie: cookie,
            settings: _settings,
            threads: cc.threads,
            ctx: ctx,
          ));
        } on MediaDlException catch (e) {
          if (!refreshed &&
              !item.removed &&
              !item.cancelRequested &&
              !item.pauseRequested &&
              _isExpiredUrlError(e)) {
            ctx.log('下载链接已过期，重新解析来源链接后重试');
            ctx.status('链接已过期，重新解析中');
            final fresh = await PlatformService.refreshWork(
              platform: item.platform,
              kind: item.kind,
              work: activeWork,
              outputRoot: outputRoot,
              cookie: cookie,
              settings: _settings,
            );
            if (fresh != null && !item.removed && !item.cancelRequested) {
              refreshed = true;
              var merged = fresh;
              if (item.kind == 'bili' &&
                  activeWork.pages.length == 1 &&
                  activeWork.groupTitle.isNotEmpty) {
                merged = fresh.copyWith(
                  cid: activeWork.cid,
                  pages: activeWork.pages,
                  groupTitle: activeWork.groupTitle,
                  groupIndex: activeWork.groupIndex,
                );
              }
              item.work = merged;
              activeWork = merged;
              item.currentAction = '排队中';
              _saveItemsState();
              _notify();
              continue;
            }
          }
          rethrow;
        }
      }
      item.status = ItemStatus.completed;
      item.currentAction = '完成';
      item.progress = 1;
      item.note = outcome.note;
      item.files.addAll(outcome.files);
      completedStamp++;
      historyStamp++;
      await _storage.appendHistory(
        HistoryItem(
          platform: item.platform,
          workId: outcome.workId,
          title: outcome.title,
          author: outcome.author,
          cover: item.work.cover,
          desc: item.work.desc,
          outputDir: outcome.outputDir,
          files: outcome.files,
          finishedAt: DateTime.now().millisecondsSinceEpoch,
          note: outcome.note,
        ),
      );
    } on MediaDlException catch (e) {
      if (item.removed || item.cancelRequested) {
        item.status = ItemStatus.failed;
        item.currentAction = '已删除';
      } else if (item.pauseRequested) {
        item.status = ItemStatus.paused;
        item.currentAction = '已暂停（可继续）';
        } else {
        item.status = ItemStatus.failed;
        item.error = e.message;
        item.currentAction = '失败';
        }
    } catch (e) {
      item.status = ItemStatus.failed;
      item.error = e.toString();
      item.currentAction = '失败';
    } finally {
      if (lockedKey.isNotEmpty) _unlockWork(lockedKey);
      _activeItems--;
      if (item.removed) {
        items.remove(item);
      }
      _saveItemsState();
      _notify();
      await _pumpItems();
    }
  }
}

class _TaskCtx implements TaskContext {
  _TaskCtx(this.task, this.manager);

  final DownloadTask task;
  final TaskManager manager;

  @override
  void log(String msg) {
    manager.logTask(task, msg);
  }

  @override
  void progress(double v) {
    task.currentAction = '解析中';
    manager._notify();
  }

  @override
  void status(String msg) {
    task.currentAction = msg;
    manager._notify();
  }

  @override
  void transfer(int received, int total) {}

  @override
  bool get cancelled => task.status == TaskStatus.cancelled;

  @override
  void emit(Work work, {String kind = 'normal'}) {
    manager._addItem(task.platform, work, kind);
    task.emitted++;
    task.currentAction = '解析中 · 已解析 ${task.emitted} 个';
  }
}

class _ItemCtx implements TaskContext {
  _ItemCtx(this.item, this.manager);

  final DownloadItem item;
  final TaskManager manager;
  int _lastNotifyTs = 0;

  @override
  void log(String msg) {
    Storage.instance.log('ITEM', '[${item.platform}] ${item.work.title}: $msg');
  }

  @override
  void progress(double v) {
    item.progress = v.clamp(0.0, 1.0);
    item.currentAction = '下载中 ${(item.progress * 100).toStringAsFixed(0)}%';
    _notifyThrottled();
  }

  @override
  void status(String msg) {
    item.currentAction = msg;
    manager._notify();
  }

  @override
  void transfer(int received, int total) {
    item.updateTransfer(received, total);
    _notifyThrottled();
  }

  void _notifyThrottled() {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastNotifyTs >= 200) {
      _lastNotifyTs = now;
      manager._notify();
    }
  }

  @override
  bool get cancelled => item.cancelRequested || item.pauseRequested;

  @override
  void emit(Work work, {String kind = 'normal'}) {
    throw UnsupportedError('条目下载阶段不能再 emit');
  }
}

Future<void> bootstrapCore() async {
  await Storage.init();
  MediaDlCore.load();
}
