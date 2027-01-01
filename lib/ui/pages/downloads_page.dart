import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/task_manager.dart';
import '../page_nav.dart';
import 'tasks_page.dart';
import '../glass/glass_components.dart';
import '../ui_utils.dart';
import '../popups/anchored_popup.dart';

class DownloadsView extends StatefulWidget {
  const DownloadsView({
    super.key,
    required this.platform,
    this.active = true,
  });

  final String platform;
  final bool active;

  @override
  State<DownloadsView> createState() => _DownloadsViewState();
}

class _DownloadsViewState extends State<DownloadsView> {
  late Settings _s;
  final _configPopup = AnchoredPopup();
  final _configButtonKey = GlobalKey();
  final _taskListCtrl = TaskListController();
  StreamSubscription<void>? _sub;
  bool _rebuildPending = false;
  int _lastFailed = -1;
  int _lastPending = -1;
  int _lastActive = -1;

  int get _failedCount => TaskManager.instance
      .itemsFor(widget.platform)
      .where((i) => i.status == ItemStatus.failed)
      .length;

  int get _activeCount => TaskManager.instance
      .itemsFor(widget.platform)
      .where((i) =>
          i.status == ItemStatus.downloading || i.status == ItemStatus.queued)
      .length;

  void _rememberSummary() {
    _lastFailed = _failedCount;
    _lastPending = TaskManager.instance.pendingCountFor(widget.platform);
    _lastActive = _activeCount;
  }

  bool get _isActive => widget.active && currentDest.value == Dest.progress;

  void _onDestChanged() {
    if (!_isActive || !mounted) return;
    _onChanges(null);
  }

  void _onChanges(void _) {
    if (!_isActive) return;
    final failed = _failedCount;
    final pending = TaskManager.instance.pendingCountFor(widget.platform);
    final active = _activeCount;
    if (failed == _lastFailed &&
        pending == _lastPending &&
        active == _lastActive) {
      return;
    }
    _lastFailed = failed;
    _lastPending = pending;
    _lastActive = active;
    if (_rebuildPending) return;
    _rebuildPending = true;
    Future.delayed(const Duration(milliseconds: 300), () {
      _rebuildPending = false;
      if (mounted && _isActive) setState(() {});
    });
  }

  void _retryFailed() {
    TaskManager.instance.retryFailedItems(widget.platform);
  }

  @override
  void initState() {
    super.initState();
    _s = TaskManager.instance.settings;
    _rememberSummary();
    _sub = TaskManager.instance.changes.listen(_onChanges);
    currentDest.addListener(_onDestChanged);
  }

  @override
  void didUpdateWidget(covariant DownloadsView old) {
    super.didUpdateWidget(old);
    if (old.platform != widget.platform) {
      _s = TaskManager.instance.settings;
      _rememberSummary();
    }
  }

  @override
  void dispose() {
    currentDest.removeListener(_onDestChanged);
    _sub?.cancel();
    _configPopup.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await TaskManager.instance.updateSettings(_s);
  }


  bool get _usesHls => TaskManager.instance.usesHls(widget.platform);

  void _toggleConfig() {
    _configPopup.toggle(
      context,
      anchorContext: _configButtonKey.currentContext,
      estimatedSize: Size(340, _usesHls ? 190 : 150),
      panelBuilder: (context) => _DownloadConfigPanel(
        platform: widget.platform,
        initial: _cfg,
        showHls: _usesHls,
        onChanged: (tasks, threads, hls) {
          setState(() => _writeCfg(
              taskConcurrency: tasks, threads: threads, hlsSegmentsConcurrency: hls));
          _save();
        },
      ),
    );
  }

  ({int taskConcurrency, int threads, int hlsSegmentsConcurrency}) get _cfg =>
      _s.concurrencyFor(widget.platform);

  void _writeCfg(
      {int? taskConcurrency, int? threads, int? hlsSegmentsConcurrency}) {
    _s.setConcurrencyFor(widget.platform,
        taskConcurrency: taskConcurrency,
        threads: threads,
        hlsSegmentsConcurrency: hlsSegmentsConcurrency);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final manager = TaskManager.instance;
    final pending = manager.pendingCountFor(widget.platform);
    final items =
        manager.itemsFor(widget.platform).where((i) => !i.removed).toList();
    final active = items
        .where((i) =>
            i.status == ItemStatus.downloading ||
            i.status == ItemStatus.queued)
        .length;
    final configButton = CompositedTransformTarget(
      link: _configPopup.link,
      child: CompactIconButton(
        key: _configButtonKey,
        icon: Icons.miscellaneous_services_outlined,
        tooltip: '下载配置',
        glass: false,
        onPressed: _toggleConfig,
      ),
    );
    final hasPending = pending > 0;
    final hasFailedBanner = _failedCount > 0;
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        automaticallyImplyLeading: false,
        centerTitle: false,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: GlassToolbar(
              children: [
                CompactIconButton(
                  icon: Icons.play_circle_outline,
                  tooltip: '全部开始',
                  glass: false,
                  color: scheme.primary,
                  onPressed: hasPending
                      ? () => manager.startPlatform(widget.platform)
                      : null,
                ),
                CompactIconButton(
                  icon: Icons.pause_circle_outline,
                  tooltip: '全部暂停',
                  glass: false,
                  color: scheme.primary,
                  onPressed: hasPending
                      ? () => manager.pausePlatform(widget.platform)
                      : null,
                ),
                CompactIconButton(
                  icon: Icons.delete_sweep_outlined,
                  tooltip: '全部删除',
                  glass: false,
                  color: scheme.error,
                  onPressed: hasPending
                      ? () async {
                          final ok = await showConfirmDialog(
                            context,
                            title: '全部删除',
                            content:
                                '将移除当前平台所有下载条目（含下载中），已下载文件保留在磁盘。',
                            confirmLabel: '删除',
                            destructive: true,
                          );
                          if (ok) {
                            manager.removeAllItems(widget.platform);
                          }
                        }
                      : null,
                ),
                CompactIconButton(
                  icon: Icons.my_location,
                  tooltip: '定位当前下载',
                  glass: false,
                  color: scheme.primary,
                  onPressed: active > 0 ? _taskListCtrl.jumpToActive : null,
                ),
                CompactIconButton(
                  icon: Icons.refresh,
                  tooltip: '重试失败',
                  glass: false,
                  color: scheme.primary,
                  onPressed: _failedCount > 0 ? _retryFailed : null,
                ),
                configButton,
              ],
            ),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasFailedBanner)
            Padding(
              padding: EdgeInsets.fromLTRB(
                  kPageMargin, kToolbarHeight + PageInset.topOf(context), kPageMargin, 6),
              child: GlassSurface(
                shape: GlassShape.inner,
                tintColor: scheme.error,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: Row(
                  children: [
                    Icon(Icons.error_outline,
                        size: 16, color: scheme.error),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text('$_failedCount 条下载失败',
                          style: TextStyle(
                              fontSize: 13, color: scheme.error),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                    ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: TaskListView(
              platform: widget.platform,
              controller: _taskListCtrl,
              topPadding: hasFailedBanner
                  ? 0
                  : kToolbarHeight + PageInset.topOf(context),
            ),
          ),
        ],
      ),
    );
  }
}


class _DownloadConfigPanel extends StatefulWidget {
  const _DownloadConfigPanel({
    required this.platform,
    required this.initial,
    required this.showHls,
    required this.onChanged,
  });

  final String platform;
  final ({int taskConcurrency, int threads, int hlsSegmentsConcurrency})
      initial;
  final bool showHls;
  final void Function(int taskConcurrency, int threads, int hlsSegmentsConcurrency)
      onChanged;

  @override
  State<_DownloadConfigPanel> createState() => _DownloadConfigPanelState();
}

class _DownloadConfigPanelState extends State<_DownloadConfigPanel> {
  late int _tasks = widget.initial.taskConcurrency;
  late int _threads = widget.initial.threads;
  late int _hls = widget.initial.hlsSegmentsConcurrency;

  void _update({int? tasks, int? threads, int? hls}) {
    setState(() {
      if (tasks != null) _tasks = tasks;
      if (threads != null) _threads = threads;
      if (hls != null) _hls = hls;
    });
    widget.onChanged(_tasks, _threads, _hls);
  }

  Widget _stepper(String label, int value, int min, int max, int step,
      ValueChanged<int> onChanged) {
    return SizedBox(
      height: 40,
      child: Row(
        children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
          CompactIconButton(
            icon: Icons.remove,
            tooltip: '减少',
            onPressed: value - step >= min ? () => onChanged(value - step) : null,
          ),
          SizedBox(
              width: 28,
              child: Text('$value',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 14))),
          CompactIconButton(
            icon: Icons.add,
            tooltip: '增加',
            onPressed: value + step <= max ? () => onChanged(value + step) : null,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: GlassSurface(
        shape: GlassShape.panel,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${PlatformId.label(widget.platform)} 下载配置',
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              _stepper('同时任务数', _tasks, 1, 8, 1,
                  (v) => _update(tasks: v)),
              _stepper('文件线程', _threads, 1, 16, 1,
                  (v) => _update(threads: v)),
              if (widget.showHls)
                _stepper('HLS 分片并发', _hls, 1, 32, 1, (v) => _update(hls: v)),
            ],
          ),
        ),
      ),
    );
  }
}
