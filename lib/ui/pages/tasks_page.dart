import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/task_manager.dart';
import '../platforms.dart';
import '../widgets.dart';

class TaskListView extends StatefulWidget {
  const TaskListView(
      {super.key,
      this.platform,
      this.compact = false,
      this.failedItemKey});

  final String? platform;
  final bool compact; // 紧凑模式（嵌入平台页）

  final GlobalKey? failedItemKey;

  @override
  State<TaskListView> createState() => _TaskListViewState();
}

class _TaskListViewState extends State<TaskListView> {
  StreamSubscription<void>? _sub;
  final ScrollController _scrollCtrl = ScrollController();

  static const _topRowH = 23.0; // 顶部说明行
  static const _groupHeaderH = 38.0; // 平台分组头
  static const _cardRowH = 84.0; // 条目/任务卡 76 + 间距 8

  final _rowHeights = <double>[];
  int _failedRowIndex = -1;

  @override
  void initState() {
    super.initState();
    _sub = TaskManager.instance.changes.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(covariant TaskListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.failedItemKey != null &&
        widget.failedItemKey != oldWidget.failedItemKey) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToFailed());
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scrollToFailed() {
    if (!_scrollCtrl.hasClients || _failedRowIndex < 0) return;
    var est = _topRowH;
    for (var i = 0; i < _failedRowIndex && i < _rowHeights.length; i++) {
      est += _rowHeights[i];
    }
    final pos = _scrollCtrl.position;
    final target =
        (est - pos.viewportDimension * 0.35).clamp(0.0, pos.maxScrollExtent);
    _scrollCtrl.jumpTo(target);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = widget.failedItemKey?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx,
            duration: const Duration(milliseconds: 300), alignment: 0.15);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final manager = TaskManager.instance;
    final tasks = widget.platform == null
        ? manager.tasks
        : manager.tasksFor(widget.platform!);
    final items = widget.platform == null
        ? manager.items
        : manager.itemsFor(widget.platform!);
    if (tasks.isEmpty && items.isEmpty) {
      return const SizedBox.expand(
        child: Center(
          child: EmptyPlaceholder(
              icon: Icons.inventory_2_outlined, text: '暂无任务'),
        ),
      );
    }
    return AppScrollbar(
      controller: _scrollCtrl,
      child: ListView(
        controller: _scrollCtrl,
        padding: EdgeInsets.fromLTRB(16, 0, 16, 12 + DockSpace.of(context)),
        children: _buildRows(context, tasks, items),
      ),
    );
  }

  List<Widget> _buildRows(
      BuildContext context, List<DownloadTask> tasks, List<DownloadItem> items) {
    _rowHeights.clear();
    _failedRowIndex = -1;
    final pids = <String>{
      ...tasks.map((t) => t.platform),
      ...items.map((i) => i.platform),
    };
    final ordered = <String>[
      for (final p in PlatformUI.all)
        if (pids.contains(p.id)) p.id,
      ...pids.where((p) => !PlatformUI.all.any((x) => x.id == p)),
    ];
    final rows = <Widget>[];
    var failedKeyUsed = false;
    rows.add(Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
      child: Row(
        children: [
          Text('按平台分组展示', style: Theme.of(context).textTheme.bodySmall),
          const Spacer(),
          if (tasks.isNotEmpty)
            TextButton(
              onPressed: () => TaskManager.instance.clearFinishedTasks(),
              child: const Text('清除已结束', style: TextStyle(fontSize: 13)),
            ),
        ],
      ),
    ));
    _rowHeights.add(_topRowH);
    for (final pid in ordered) {
      final platTasks = tasks.where((t) => t.platform == pid).toList();
      final platItems = items.where((i) => i.platform == pid).toList();
      final ui = PlatformUI.byId(pid);
      rows.add(Padding(
        padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
        child: Row(
          children: [
            Text(ui.label,
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(width: 8),
            Text(
              [
                if (platTasks.isNotEmpty) '${platTasks.length} 任务',
                if (platItems.isNotEmpty) '${platItems.length} 条目',
              ].join(' · '),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ));
      _rowHeights.add(_groupHeaderH);
      for (final t in platTasks) {
        rows.add(_ParseTaskCard(task: t));
        rows.add(const SizedBox(height: 8));
        _rowHeights.add(_cardRowH);
      }
      for (final it in platItems) {
        final card = _ItemCard(item: it);
        if (!failedKeyUsed &&
            it.status == ItemStatus.failed &&
            widget.failedItemKey != null) {
          rows.add(KeyedSubtree(key: widget.failedItemKey, child: card));
          _failedRowIndex = rows.length - 1;
          failedKeyUsed = true;
        } else {
          rows.add(card);
        }
        rows.add(const SizedBox(height: 8));
        _rowHeights.add(_cardRowH);
      }
    }
    return rows;
  }
}

class _ParseTaskCard extends StatelessWidget {
  const _ParseTaskCard({required this.task});

  final DownloadTask task;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (label, color) = _status(context, task);
    return CardBox(
      height: 76,
      padding: const EdgeInsets.all(10),
      child: Row(
        children: [
          SizedBox(
            width: 20,
            height: 20,
            child: task.isRunning
                ? const CircularProgressIndicator(strokeWidth: 2)
                : Icon(task.status == TaskStatus.completed
                    ? Icons.check
                    : Icons.search),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(task.input,
                    style: const TextStyle(fontSize: 14),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
                Text(
                  task.error.isNotEmpty
                      ? '${task.currentAction}：${task.error}'
                      : (task.isRunning && task.emitted > 0
                          ? '${task.currentAction}（已送下载 \${task.emitted}）'
                          : task.currentAction),
                  style: TextStyle(
                      fontSize: 12,
                      color: task.error.isNotEmpty ? scheme.error : null),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          StatusChip(label: label, color: color),
          const SizedBox(width: 4),
          if (task.isRunning)
            CompactIconButton(
              onPressed: () => TaskManager.instance.cancelTask(task.id),
              icon: Icons.stop_circle_outlined,
              tooltip: '停止',
            )
          else
            CompactIconButton(
              onPressed: () => TaskManager.instance.removeTask(task.id),
              icon: Icons.delete_outline,
              tooltip: '移除',
            ),
        ],
      ),
    );
  }

  (String, Color) _status(BuildContext context, DownloadTask t) {
    final scheme = Theme.of(context).colorScheme;
    switch (t.status) {
      case TaskStatus.queued:
        return ('排队', scheme.outline);
      case TaskStatus.resolving:
        return ('解析中', Colors.orange);
      case TaskStatus.completed:
        return ('完成', Colors.green);
      case TaskStatus.failed:
        return ('失败', scheme.error);
      case TaskStatus.cancelled:
        return ('取消', scheme.outline);
    }
  }
}

class _ItemCard extends StatelessWidget {
  const _ItemCard({required this.item});

  final DownloadItem item;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (statusLabel, statusColor) = _status(context, item);
    final w = item.work;
    return CardBox(
      height: 76,
      padding: const EdgeInsets.all(10),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(kRadiusMedia),
            child: SizedBox(
              width: 64,
              height: 48,
              child: w.cover.isNotEmpty
                  ? Image.network(
                      w.cover,
                      fit: BoxFit.cover,
                      cacheWidth: 128, // 缩略图解码（）
                      gaplessPlayback: true,
                      errorBuilder: (_, __, ___) => _coverPlaceholder(context),
                    )
                  : _coverPlaceholder(context),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        w.title.isEmpty ? w.workId : w.title,
                        style: const TextStyle(fontSize: 14, height: 1.2),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                if (item.status == ItemStatus.downloading) ...[
                  const SizedBox(height: 3),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: SizedBox(
                      height: 6,
                      child: LinearProgressIndicator(
                        value: item.progress <= 0 ? null : item.progress,
                        backgroundColor: scheme.surfaceContainerHighest,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 3),
                Row(
                  children: [
                    StatusChip(label: statusLabel, color: statusColor),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _transferText(),
                        style: TextStyle(
                            fontSize: 12,
                            height: 1.2,
                            color:
                                item.error.isNotEmpty ? scheme.error : null),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _primaryAction(context),
              CompactIconButton(
                onPressed: () => TaskManager.instance.removeItem(item.id),
                icon: Icons.delete_outline,
                tooltip: '删除',
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _transferText() {
    if (item.error.isNotEmpty) {
      return '${item.status == ItemStatus.failed ? "失败：" : ""}${item.error}';
    }
    if (item.status == ItemStatus.completed) {
      final parts = <String>[
        item.files.isNotEmpty ? '完成 · ${item.files.length} 个文件' : '完成',
        if (item.note.isNotEmpty) item.note,
      ];
      return parts.join(' · ');
    }
    final parts = <String>[
      // 直播条目显示主播 ID
      if (item.kind == 'live' && item.work.author.id.isNotEmpty)
        '主播ID ${item.work.author.id}',
      item.currentAction,
    ];
    if (item.received > 0) {
      parts.add(item.total > 0
          ? '${formatBytes(item.received)} / ${formatBytes(item.total)}'
          : formatBytes(item.received));
    }
    if (item.status == ItemStatus.downloading && item.speed > 0) {
      parts.add(formatSpeed(item.speed));
    }
    return parts.join(' · ');
  }

  Widget _primaryAction(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    switch (item.status) {
      case ItemStatus.downloading:
      case ItemStatus.queued:
        return CompactIconButton(
          onPressed: () => TaskManager.instance.pauseItem(item.id),
          icon: Icons.pause_circle_outline,
          color: scheme.primary,
          tooltip: '暂停',
        );
      case ItemStatus.paused:
      case ItemStatus.failed:
        return CompactIconButton(
          onPressed: () => TaskManager.instance.startItem(item.id),
          icon: Icons.play_circle_outline,
          color: scheme.primary,
          tooltip: item.status == ItemStatus.paused ? '继续' : '重试',
        );
      case ItemStatus.completed:
        return const SizedBox(
          width: 32,
          height: 40,
          child: Center(
            child:
                Icon(Icons.check_circle_rounded, size: 22, color: Colors.green),
          ),
        );
    }
  }
  Widget _coverPlaceholder(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      color: scheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(Icons.theaters, size: 18, color: scheme.outline),
    );
  }

  (String, Color) _status(BuildContext context, DownloadItem it) {
    final scheme = Theme.of(context).colorScheme;
    switch (it.status) {
      case ItemStatus.queued:
        return ('排队', scheme.outline);
      case ItemStatus.downloading:
        return ('下载中', scheme.primary);
      case ItemStatus.paused:
        return ('已暂停', Colors.orange);
      case ItemStatus.completed:
        return ('完成', Colors.green);
      case ItemStatus.failed:
        return ('失败', scheme.error);
    }
  }
}