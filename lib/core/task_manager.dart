import 'dart:async';
import 'dart:io';

import 'background_service.dart';
import 'engines.dart';
import 'http_client.dart';
import 'models.dart';
import 'native/mediadl.dart';
import 'platforms_douyin_bili.dart';
import 'platforms_other.dart';
import 'storage.dart';

enum TaskStatus { queued, resolving, completed, failed, cancelled }

enum ItemStatus { queued, downloading, paused, completed, failed }

class DownloadTask {
  final String id;
  final String platform;
  final String input;

  final bool liveOnly;
  TaskStatus status = TaskStatus.queued;
  String title = '';
  String currentAction = '排队中';
  String error = '';
  int emitted = 0; // 解析出的条目数
  final List<String> logs = [];
  DateTime createdAt = DateTime.now();

  DownloadTask(this.id, this.platform, this.input, {this.liveOnly = false});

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

  int received = 0;
  int total = 0;
  double speed = 0;
  int _xferBase = 0; // 顺序多文件时已完成文件的累计字节
  int _xferLastBytes = 0;
  int _speedLastTs = 0;
  int _speedLastBytes = 0;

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
  };

  void updateTransfer(int receivedBytes, int totalBytes) {
    if (receivedBytes < _xferLastBytes) {
      _xferBase += _xferLastBytes;
    }
    _xferLastBytes = receivedBytes;
    received = _xferBase + receivedBytes;
    total = totalBytes > 0 ? _xferBase + totalBytes : 0;

    final now = DateTime.now().millisecondsSinceEpoch;
    if (_speedLastTs == 0) {
      _speedLastTs = now;
      _speedLastBytes = received;
      return;
    }
    final dt = now - _speedLastTs;
    if (dt >= 300) {
      final inst = (received - _speedLastBytes) * 1000 / dt;
      speed = speed <= 0 ? inst : speed * 0.7 + inst * 0.3;
      _speedLastTs = now;
      _speedLastBytes = received;
    }
  }

  void resetTransferSpeed() {
    speed = 0;
    _speedLastTs = 0;
    _speedLastBytes = 0;
  }

  bool get isRunning =>
      status == ItemStatus.queued || status == ItemStatus.downloading;
}

class TaskManager {
  TaskManager._() {
    _reloadSettings();
    _restoreItems();
  }

  static final TaskManager instance = TaskManager._();

  final _change = StreamController<void>.broadcast();
  Stream<void> get changes => _change.stream;

  final List<DownloadTask> tasks = []; // 解析任务
  final List<DownloadItem> items = []; // 下载条目

  /// 条目完成戳：每完成一个条目 +1（媒体库据此精准触发重扫，
  /// 而不是跟随每条进度广播反复扫描）
  int completedStamp = 0;
  final HttpClientWrapper _http = HttpClientWrapper();
  int _activeTasks = 0;
  int _activeItems = 0;
  Settings _settings = Settings();

  Settings get settings => _settings;
  Storage get _storage => Storage.instance;

  HttpClientWrapper get http => _http;

  void _reloadSettings() {
    _settings = _storage.loadSettings();
    _http.close();
  }

  void notifyChanges() => _notify();

  Future<void> updateSettings(Settings s) async {
    _settings = s;
    await _storage.saveSettings(s);
    await _http.close();
    _notify();
  }

  String cookieFor(String platform) => _storage.loadCookies()[platform] ?? '';

  void _restoreItems() {
    for (final j in Storage.instance.loadItemsState()) {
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

  void _saveItemsState() {
    try {
      final list = [
        for (final it in items)
          if (it.status != ItemStatus.completed) it.toJson(),
      ];
      Storage.instance.saveItemsState(list);
    } catch (_) {}
  }

  void _notify() {
    if (!_change.isClosed) {
      _change.add(null);
    }
    _syncBackgroundService();
  }

  static DateTime? _lastSvcText;

  void _syncBackgroundService() {
    if (!Platform.isAndroid) return;
    final dl = items
        .where((i) => !i.removed && i.status == ItemStatus.downloading)
        .length;
    final queue = items
        .where((i) => !i.removed && i.status == ItemStatus.queued)
        .length;
    final active = dl + queue;
    if (active > 0) {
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
      final text = '下载中 $active 项$pct';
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
    } else if (BackgroundService.isRunning) {
      BackgroundService.setActive(active: false);
      _lastSvcText = null;
    }
  }

  void logTask(DownloadTask t, String msg) {
    t.logs.add(msg);
    if (t.logs.length > 200) {
      t.logs.removeAt(0);
    }
    _storage.log('TASK', '[${t.platform}] $msg');
  }

  int submitInput(String platform, String rawText) {
    final lines = rawText
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty && !l.startsWith('#'))
        .toList();
    for (final line in lines) {
      submit(platform, line);
    }
    return lines.length;
  }

  DownloadTask submitLive(String platform, String input) {
    final task = DownloadTask(
      'T${DateTime.now().millisecondsSinceEpoch}_${tasks.length}',
      platform,
      input,
      liveOnly: true,
    );
    tasks.insert(0, task);
    _notify();
    _pump();
    return task;
  }

  DownloadTask submit(String platform, String input) {
    final task = DownloadTask(
      'T${DateTime.now().millisecondsSinceEpoch}_${tasks.length}',
      platform,
      input,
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

  int get pendingCount => items
      .where((it) => !it.removed && it.status != ItemStatus.completed)
      .length;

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

  double get totalSpeed {
    var s = 0.0;
    for (final it in items) {
      if (it.status == ItemStatus.downloading) {
        s += it.speed;
      }
    }
    return s;
  }

  void startAll() {
    var started = 0;
    for (final it in items) {
      if (it.removed) continue;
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
        it.resetTransferSpeed();
        changed = true;
      }
    }
    if (changed) {
      _saveItemsState();
      _notify();
    }
  }

  void pauseAll() {
    var paused = 0;
    for (final it in items) {
      if (it.removed) continue;
      if (it.status == ItemStatus.queued) {
        it.status = ItemStatus.paused;
        it.currentAction = '已暂停';
        paused++;
      } else if (it.status == ItemStatus.downloading) {
        it.pauseRequested = true;
        paused++;
      }
    }
    if (paused > 0) {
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
      it.resetTransferSpeed();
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

  void _addItem(String platform, Work work, String kind) {
    // ── 同作品去重：排队中/下载中的同平台同 ID 作品不重复入队 ──
    if (work.workId.isNotEmpty &&
        items.any((x) =>
            x.platform == platform &&
            x.work.workId == work.workId &&
            (x.status == ItemStatus.queued ||
                x.status == ItemStatus.downloading))) {
      return;
    }
    // ── 已下载检测：全部预期媒体文件均已存在（曾完整下载过）→ 直接标记
    //    完成并补下载记录；部分缺失则正常发起下载，由文件级断点续传补齐。
    //    图片下载后会统一转存为 .png（原 ext 文件删除），两种落盘都算存在 ──
    final outputRoot = _settings.outputDir.isEmpty
        ? '${_storage.rootDir}/output'
        : _settings.outputDir;
    final dir = workDirFor(outputRoot, work, platform);
    final base = workBaseName(work, platform);
    final multi = work.medias.length > 1;
    final mediaFiles = <File>[];
    var allMediaExist = work.medias.isNotEmpty;
    for (var i = 0; i < work.medias.length; i++) {
      final media = work.medias[i];
      final suffix = multi ? '_${i + 1}' : '';
      final exts = media.type == 'image' ? ['png', media.ext] : [media.ext];
      File? found;
      for (final ext in exts) {
        final f = File('${dir.path}/$base$suffix.$ext');
        if (f.existsSync() && f.lengthSync() > 0) {
          found = f;
          break;
        }
      }
      if (found == null) {
        allMediaExist = false;
      } else {
        mediaFiles.add(found);
      }
    }
    if (allMediaExist) {
      final item = DownloadItem(
        'I${DateTime.now().millisecondsSinceEpoch}_${items.length}',
        platform,
        work,
        kind,
      )
        ..status = ItemStatus.completed
        ..progress = 1
        ..currentAction = '完成（本地已存在，跳过下载）'
        ..note = '本地已有文件，跳过下载'
        ..files.addAll([for (final f in mediaFiles) f.path]);
      var bytes = 0;
      for (final f in mediaFiles) {
        try {
          bytes += f.lengthSync();
        } catch (_) {}
      }
      item.received = bytes;
      item.total = bytes;
      items.insert(0, item);
      // 补下载记录：按输出目录去重，已有记录不重复写
      final hasRecord =
          Storage.instance.loadHistory().any((h) => h.outputDir == dir.path);
      if (!hasRecord) {
        unawaited(Storage.instance.appendHistory(HistoryItem(
          platform: platform,
          workId: work.workId,
          title: work.title,
          author: work.author.name,
          cover: work.cover,
          desc: work.desc,
          outputDir: dir.path,
          files: [for (final f in mediaFiles) f.path],
          finishedAt: DateTime.now().millisecondsSinceEpoch,
          note: '本地已有文件，跳过下载',
        )));
      }
      _saveItemsState();
      _notify();
      _pumpItems();
      return;
    }
    final item = DownloadItem(
      'I${DateTime.now().millisecondsSinceEpoch}_${items.length}',
      platform,
      work,
      kind,
    );
    items.insert(0, item);
    _notify();
    _pumpItems();
  }

  String kindFor(String platform) => switch (platform) {
    PlatformId.bilibili => 'bili',
    PlatformId.hongguo => 'hongguo',
    PlatformId.hls => 'hls',
    _ => 'normal',
  };

  DownloadItem addItemManually(String platform, Work work) {
    _addItem(platform, work, kindFor(platform));
    return items.first;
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
        if (it.status != ItemStatus.queued) continue;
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
      final cookie = cookieFor(task.platform);
      final outputRoot = _settings.outputDir.isEmpty
          ? '${_storage.rootDir}/output'
          : _settings.outputDir;
      Directory(outputRoot).createSync(recursive: true);
      final hls = HlsEngine(
        _http,
        segmentsConcurrency: _settings.hlsSegmentsConcurrency,
      );
      final countBefore = items.length;

      switch (task.platform) {
        case PlatformId.douyin:
          await DouyinPlatform.run(
            http: _http,
            hls: hls,
            outputRoot: outputRoot,
            rawInput: task.input,
            cookie: cookie,
            settings: _settings,
            ctx: ctx,
            liveOnly: task.liveOnly,
          );
        case PlatformId.bilibili:
          await BiliPlatform.run(
            http: _http,
            outputRoot: outputRoot,
            rawInput: task.input,
            cookie: cookie,
            settings: _settings,
            ctx: ctx,
          );
        case PlatformId.xiaohongshu:
          await XhsPlatform.run(
            http: _http,
            outputRoot: outputRoot,
            rawInput: task.input,
            cookie: cookie,
            settings: _settings,
            ctx: ctx,
          );
        case PlatformId.weibo:
          await WeiboPlatform.run(
            http: _http,
            outputRoot: outputRoot,
            rawInput: task.input,
            mode: 0, // 队列里重新解析的微博任务都是单条微博（mode 0 = 单条）
            cookie: cookie,
            settings: _settings,
            ctx: ctx,
          );
        case PlatformId.hongguo:
          await HongguoPlatform.run(
            http: _http,
            hls: hls,
            outputRoot: outputRoot,
            rawInput: task.input,
            cookie: cookie,
            settings: _settings,
            ctx: ctx,
          );
        case PlatformId.hls:
          await HlsPlatform.run(
            http: _http,
            hls: hls,
            outputRoot: outputRoot,
            rawInput: task.input,
            cookie: cookie,
            ctx: ctx,
          );
      }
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

  Future<void> _runItem(DownloadItem item) async {
    _activeItems++;
    item.status = ItemStatus.downloading;
    item.currentAction = '下载中';
    _notify();
    try {
      final ctx = _ItemCtx(item, this);
      final cookie = cookieFor(item.platform);
      final outputRoot = _settings.outputDir.isEmpty
          ? '${_storage.rootDir}/output'
          : _settings.outputDir;
      Directory(outputRoot).createSync(recursive: true);
      final cc = _settings.concurrencyFor(item.platform);
      final engine = DownloadEngine(_http, threads: cc.threads);
      final hls = HlsEngine(
        _http,
        segmentsConcurrency: cc.hlsSegmentsConcurrency,
      );
      final work = item.work;

      if (item.kind == 'bili' && work.pages.length > 1) {
        final idx = items.indexOf(item);
        for (var i = 1; i < work.pages.length; i++) {
          final page = work.pages[i];
          items.insert(
            idx + i,
            DownloadItem(
              'I${DateTime.now().millisecondsSinceEpoch}_${items.length}',
              item.platform,
              work.copyWith(
                cid: page.cid,
                pages: [page],
                groupTitle: work.title,
                groupIndex: i + 1,
              ),
              'bili',
            ),
          );
        }
        item.work = work.copyWith(
          cid: work.pages.first.cid,
          pages: [work.pages.first],
          groupTitle: work.title,
          groupIndex: 1,
        );
        _saveItemsState();
        _notify();
      }

      TaskOutcome outcome;
      switch (item.kind) {
        case 'bili':
          outcome = await BiliPlatform.downloadView(
            http: _http,
            view: work,
            outputRoot: outputRoot,
            cookie: cookie,
            settings: _settings,
            ctx: ctx,
          );
        case 'hongguo':
          outcome = await HongguoPlatform.downloadSeries(
            http: _http,
            hls: hls,
            work: work,
            outputRoot: outputRoot,
            cookie: cookie,
            settings: _settings,
            ctx: ctx,
          );
        case 'live':
          outcome = await DouyinPlatform.downloadLiveRecording(
            http: _http,
            hls: hls,
            work: work,
            outputRoot: outputRoot,
            cookie: cookie,
            settings: _settings,
            ctx: ctx,
          );
        case 'hls':
          final name =
              MediaDlCore.instance
                  .sanitizeFilename(work.title, maxBytes: 60)
                  .isEmpty
              ? 'video'
              : MediaDlCore.instance.sanitizeFilename(work.title, maxBytes: 60);
          final out =
              '${namedDir(outputRoot, PlatformId.hls, '直链下载').path}/$name.mp4';
          await hls.download(
            work.medias.first.url,
            out,
            ua: UA.hls,
            referer: work.medias.first.url,
            cookie: cookie,
            onProgress: (p) => ctx.progress(p),
            isCancelled: () => ctx.cancelled,
          );
          outcome = TaskOutcome(
            title: work.title,
            author: 'HLS',
            workId: '',
            outputDir: File(out).parent.path,
            files: [out],
          );
        default:
          outcome = await downloadWork(
            http: _http,
            engine: engine,
            outputRoot: outputRoot,
            platform: item.platform,
            work: work,
            settings: _settings,
            ctx: ctx,
          );
          if (item.platform == PlatformId.douyin) {
            try {
              final comments = await DouyinPlatform.fetchComments(
                _http,
                work.workId,
                cookie,
                UA.dy,
                1,
                ctx,
              );
              saveComments(Directory(outcome.outputDir), comments);
            } catch (_) {}
          }
      }
      item.status = ItemStatus.completed;
      item.currentAction = '完成';
      item.progress = 1;
      item.note = outcome.note;
      item.files.addAll(outcome.files);
      item.resetTransferSpeed();
      completedStamp++;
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
        item.resetTransferSpeed();
      } else {
        item.status = ItemStatus.failed;
        item.error = e.message;
        item.currentAction = '失败';
        item.resetTransferSpeed();
      }
    } catch (e) {
      item.status = ItemStatus.failed;
      item.error = e.toString();
      item.currentAction = '失败';
      item.resetTransferSpeed();
    } finally {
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
    item.currentAction = item.total > 0
        ? '下载中 ${(item.progress * 100).toStringAsFixed(0)}%'
        : '下载中 ${(item.progress * 100).toStringAsFixed(0)}%';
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

Future<void> bootstrapCore({String? baseDir}) async {
  await Storage.init(baseDir: baseDir);
  MediaDlCore.load();
}
