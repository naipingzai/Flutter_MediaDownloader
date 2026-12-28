import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/task_manager.dart';
import 'tasks_page.dart';
import '../widgets.dart';
import '../popups/anchored_popup.dart';

class DownloadsView extends StatefulWidget {
  const DownloadsView({super.key, required this.platform});

  final String platform; // 当前选中平台（页面数据与操作都跟随它）

  @override
  State<DownloadsView> createState() => _DownloadsViewState();
}

class _DownloadsViewState extends State<DownloadsView> {
  late Settings _s;
  final _configPopup = AnchoredPopup();
  final _configButtonKey = GlobalKey();
  GlobalKey? _failedItemKey;
  StreamSubscription<void>? _sub;
  bool _rebuildPending = false; // 进度事件节流（）

  void _onChanges(void _) {
    if (_rebuildPending) return;
    _rebuildPending = true;
    Future.delayed(const Duration(milliseconds: 300), () {
      _rebuildPending = false;
      if (mounted) setState(() {});
    });
  }

  int get _failedCount => TaskManager.instance
      .itemsFor(widget.platform)
      .where((i) => i.status == ItemStatus.failed)
      .length;

  void _jumpToFailed() {
    setState(() => _failedItemKey = GlobalKey());
  }

  void _retryFailed() {
    TaskManager.instance.retryFailedItems(widget.platform);
  }
  late String _cfgPlatform = widget.platform; // 配置跟随当前平台

  @override
  void initState() {
    super.initState();
    _s = TaskManager.instance.settings;
    _sub = TaskManager.instance.changes.listen(_onChanges);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _configPopup.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await TaskManager.instance.updateSettings(_s);
  }


  static const _hlsPlatforms = {'douyin', 'bilibili', 'hongguo', 'hls'};
  bool get _usesHls => _hlsPlatforms.contains(widget.platform);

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
      _cfgPlatform.isEmpty
          ? (
              taskConcurrency: _s.taskConcurrency,
              threads: _s.threads,
              hlsSegmentsConcurrency: _s.hlsSegmentsConcurrency,
            )
          : _s.concurrencyFor(_cfgPlatform);

  void _writeCfg(
      {int? taskConcurrency, int? threads, int? hlsSegmentsConcurrency}) {
    if (_cfgPlatform.isEmpty) {
      if (taskConcurrency != null) _s.taskConcurrency = taskConcurrency;
      if (threads != null) _s.threads = threads;
      if (hlsSegmentsConcurrency != null) {
        _s.hlsSegmentsConcurrency = hlsSegmentsConcurrency;
      }
      return;
    }
    _s.setConcurrencyFor(_cfgPlatform,
        taskConcurrency: taskConcurrency,
        threads: threads,
        hlsSegmentsConcurrency: hlsSegmentsConcurrency);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final manager = TaskManager.instance;
    final pending = manager.pendingCountFor(widget.platform);
    final speed = manager.totalSpeed;
    final speedText = Text(
      speed > 0
          ? '${formatSpeed(speed)}'
          : (pending > 0 ? '待下载 $pending' : ''),
      style: TextStyle(
          fontSize: 13,
          color: speed > 0 ? scheme.primary : scheme.onSurfaceVariant),
    );
    final configButton = CompositedTransformTarget(
      link: _configPopup.link,
      child: IconButton(
        key: _configButtonKey,
        icon: const Icon(Icons.miscellaneous_services_outlined),
        tooltip: '下载配置',
        onPressed: _toggleConfig,
      ),
    );
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        automaticallyImplyLeading: false,
        centerTitle: false,
        title: const Text('下载进度',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Center(child: speedText),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: configButton,
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Row(
              children: [
                Expanded(
                  child: IconTextButton(
                    icon: Icons.play_circle_outline,
                    label: '全部开始',
                    color: scheme.primary,
                    onTap: manager.pendingCountFor(widget.platform) > 0
                        ? () => manager.startPlatform(widget.platform)
                        : null,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: IconTextButton(
                    icon: Icons.pause_circle_outline,
                    label: '全部暂停',
                    color: scheme.primary,
                    onTap: manager.pendingCountFor(widget.platform) > 0
                        ? () => manager.pausePlatform(widget.platform)
                        : null,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: IconTextButton(
                    icon: Icons.delete_sweep_outlined,
                    label: '全部删除',
                    color: scheme.error,
                    onTap: manager.pendingCountFor(widget.platform) > 0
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
                ),
              ],
            ),
          ),
          if (_failedCount > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                decoration: BoxDecoration(
                  color: scheme.error.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(kRadiusButton),
                  border:
                      Border.all(color: scheme.error.withValues(alpha: 0.5)),
                ),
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
                    const SizedBox(width: 8),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.my_location, size: 18),
                      color: scheme.error,
                      tooltip: '定位到失败条目',
                      onPressed: _jumpToFailed,
                    ),
                    TextButton.icon(
                      onPressed: _retryFailed,
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('一键重试',
                          style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: TaskListView(
              platform: widget.platform,
              failedItemKey: _failedItemKey,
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
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: value - step >= min ? () => onChanged(value - step) : null,
            icon: const Icon(Icons.remove, size: 16),
          ),
          SizedBox(
              width: 28,
              child: Text('$value',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 14))),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: value + step <= max ? () => onChanged(value + step) : null,
            icon: const Icon(Icons.add, size: 16),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: popupSurface(context),
      borderRadius: BorderRadius.circular(kRadiusCard),
      elevation: 6,
      child: Container(
        width: 340,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(kRadiusCard),
          border: Border.all(color: scheme.outlineVariant),
        ),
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
            if (widget.showHls) ...[
              _stepper('HLS 分片并发', _hls, 1, 32, 1, (v) => _update(hls: v)),
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 6),
                child: Text('HLS = 直播/流媒体的切片下载协议，仅影响流媒体下载速度',
                    style: TextStyle(
                        fontSize: 11,
                        color: scheme.onSurfaceVariant)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
