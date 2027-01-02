import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/task_manager.dart';
import '../motion.dart';
import '../page_nav.dart';
import '../glass/glass_components.dart';
import '../ui_utils.dart';
import '../no_glass/no_glass_components.dart';

class TaskListController {
  _TaskListViewState? _state;

  void jumpToActive() => _state?._jumpToActive();

  void _attach(_TaskListViewState state) => _state = state;

  void _detach(_TaskListViewState state) {
    if (identical(_state, state)) _state = null;
  }
}

class TaskListView extends StatefulWidget {
  const TaskListView({
    super.key,
    this.platform,
    this.compact = false,
    this.controller,
    this.topPadding = 0,
    this.active = true,
  });

  final String? platform;
  final bool compact; // 紧凑模式（嵌入平台页）
  final TaskListController? controller;
  final double topPadding;
  final bool active;

  @override
  State<TaskListView> createState() => _TaskListViewState();
}

class _TaskListViewState extends State<TaskListView> {
  StreamSubscription<void>? _sub;
  final ScrollController _scrollCtrl = ScrollController();
  final GlobalKey _activeRowKey = GlobalKey();
  Timer? _refreshTimer;
  bool _rebuildPending = false;

  @override
  void initState() {
    super.initState();
    widget.controller?._attach(this);
    _sub = TaskManager.instance.changes.listen((_) => _scheduleRefresh());
    pageTopNotifier.addListener(_onTopRequest);
    currentDest.addListener(_onDestChanged);
  }

  bool get _isActive => widget.active && currentDest.value == Dest.progress;

  void _onDestChanged() {
    if (_isActive && mounted) _scheduleRefresh();
  }

  void _scheduleRefresh() {
    if (!_isActive || _rebuildPending) return;
    _rebuildPending = true;
    _refreshTimer = Timer(const Duration(milliseconds: 300), () {
      _rebuildPending = false;
      if (mounted && _isActive) setState(() {});
    });
  }

  @override
  void didUpdateWidget(covariant TaskListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?._detach(this);
      widget.controller?._attach(this);
    }
  }

  Future<void> _jumpToActive() async {
    if (!_scrollCtrl.hasClients) return;
    final manager = TaskManager.instance;
    final rawTasks = widget.platform == null
        ? manager.tasks
        : manager.tasksFor(widget.platform!);
    final tasks = rawTasks.where((t) => !t.hidden).toList();
    final items = widget.platform == null
        ? manager.items
        : manager.itemsFor(widget.platform!);
    final rowCount = (tasks.isNotEmpty ? 1 : 0) + tasks.length + items.length;
    if (rowCount == 0) return;

    var activeRow = -1;
    var base = tasks.isNotEmpty ? 1 : 0;
    for (var i = 0; i < items.length; i++) {
      if (items[i].status == ItemStatus.downloading) {
        activeRow = base + tasks.length + i;
        break;
      }
    }
    if (activeRow < 0) {
      for (var i = 0; i < tasks.length; i++) {
        if (tasks[i].isRunning) {
          activeRow = base + i;
          break;
        }
      }
    }
    if (activeRow < 0) {
      for (var i = 0; i < items.length; i++) {
        if (items[i].status == ItemStatus.queued) {
          activeRow = base + tasks.length + i;
          break;
        }
      }
    }
    if (activeRow < 0) return;

    final width = MediaQuery.sizeOf(context).width;
    var offset = 0.0;
    var idx = 0;
    if (tasks.isNotEmpty) {
      if (idx == activeRow) return;
      offset += 40;
      idx++;
    }
    for (final t in tasks) {
      if (idx == activeRow) break;
      offset += _cardHeight(t.error, width) + 8;
      idx++;
    }
    for (final it in items) {
      if (idx == activeRow) break;
      offset += _cardHeight(it.error, width) + 8;
      idx++;
    }
    final pos = _scrollCtrl.position;
    final target = (offset - pos.viewportDimension * 0.15)
        .clamp(0.0, pos.maxScrollExtent)
        .toDouble();
    await _scrollCtrl.animateTo(
      target,
      duration: AppMotion.layerIn,
      curve: Curves.easeOutCubic,
    );
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _activeRowKey.currentContext;
      if (!mounted || ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        alignment: 0.15,
      );
    });
  }

  double _cardHeight(String error, double width) {
    if (error.isEmpty) return 76;
    final maxWidth = (width - 32 - 20 - 16).clamp(40.0, double.infinity);
    final tp = TextPainter(
      text: TextSpan(
          text: error, style: const TextStyle(fontSize: 12, height: 1.35)),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: maxWidth);
    return 20 + 48 + 6 + tp.height + 12;
  }

  void _onTopRequest() {
    if (widget.platform != null && pageTopNotifier.page == Dest.progress) {
      scrollControllerToTop(_scrollCtrl);
    }
  }

  @override
  void dispose() {
    widget.controller?._detach(this);
    pageTopNotifier.removeListener(_onTopRequest);
    currentDest.removeListener(_onDestChanged);
    _sub?.cancel();
    _refreshTimer?.cancel();
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final manager = TaskManager.instance;
    final rawTasks = widget.platform == null
        ? manager.tasks
        : manager.tasksFor(widget.platform!);
    final tasks = rawTasks.where((t) => !t.hidden).toList();
    final items = widget.platform == null
        ? manager.items
        : manager.itemsFor(widget.platform!);
    if (tasks.isEmpty && items.isEmpty) return const SizedBox.shrink();
    final hasHeader = tasks.isNotEmpty;
    DownloadItem? activeItem;
    DownloadTask? activeTask;
    for (final it in items) {
      if (it.status == ItemStatus.downloading) {
        activeItem = it;
        break;
      }
    }
    if (activeItem == null) {
      for (final t in tasks) {
        if (t.isRunning) {
          activeTask = t;
          break;
        }
      }
    }
    if (activeItem == null && activeTask == null) {
      for (final it in items) {
        if (it.status == ItemStatus.queued) {
          activeItem = it;
          break;
        }
      }
    }
    final headerCount = hasHeader ? 1 : 0;
    final count = headerCount + tasks.length + items.length;
    return BackdropGroup(
      child: AppScrollbar(
      controller: _scrollCtrl,
      child: ListView.builder(
        controller: _scrollCtrl,
        padding: EdgeInsets.fromLTRB(
            kPageMargin, widget.topPadding, kPageMargin, 12 + DockSpace.of(context)),
        itemCount: count,
        itemBuilder: (context, index) {
          if (hasHeader && index == 0) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
              child: Row(
                children: [
                  const Spacer(),
                  GlassButton(
                    onPressed: () => TaskManager.instance.clearFinishedTasks(),
                    label: '清除已结束',
                    fontSize: 12,
                    minimumSize: const Size(0, kGlassButtonCompactHeight),
                    padding: const EdgeInsets.symmetric(
                        horizontal: kGlassButtonCompactPadding),
                  ),
                ],
              ),
            );
          }
          final i = index - headerCount;
          if (i < tasks.length) {
            final t = tasks[i];
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: KeyedSubtree(
                key: identical(t, activeTask) ? _activeRowKey : null,
                child: _ParseTaskCard(task: t),
              ),
            );
          }
          final it = items[i - tasks.length];
          return Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: KeyedSubtree(
              key: identical(it, activeItem) ? _activeRowKey : null,
              child: _ItemCard(item: it),
            ),
          );
        },
      ),
      ),
    );
  }
}

class _ErrorDetail extends StatelessWidget {
  const _ErrorDetail({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GlassSurface(
      shape: GlassShape.inner,
      tintColor: scheme.error,
      blur: false,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: SizedBox(
        width: double.infinity,
        child: SelectableText(
          message,
          style: TextStyle(fontSize: 12, height: 1.35, color: scheme.error),
        ),
      ),
    );
  }
}

class _ParseTaskCard extends StatelessWidget {
  const _ParseTaskCard({required this.task});

  final DownloadTask task;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (label, color) = _status(context, task);
    final mainRow = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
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
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(task.input,
                  style: const TextStyle(fontSize: 14),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
              Text(
                task.isRunning && task.emitted > 0
                    ? '${task.currentAction}（已送下载 ${task.emitted}）'
                    : task.currentAction,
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
    );
    return CardBox(
      height: task.error.isEmpty ? 64 : null,
      padding: const EdgeInsets.all(8),
      child: task.error.isEmpty
          ? mainRow
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                mainRow,
                const SizedBox(height: 6),
                _ErrorDetail(message: task.error),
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
    final mainRow = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(kRadiusMedia),
          child: SizedBox(
            width: 52,
            height: 38,
            child: w.cover.isNotEmpty
                ? Image.network(
                    w.cover,
                    fit: BoxFit.cover,
                    cacheWidth: 128,
                    gaplessPlayback: true,
                    errorBuilder: (_, __, ___) => _coverPlaceholder(context),
                  )
                : _coverPlaceholder(context),
          ),
        ),
        const SizedBox(width: 8),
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
                      style: const TextStyle(fontSize: 13, height: 1.2),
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
    );
    return CardBox(
      height: item.error.isEmpty ? 68 : null,
      padding: const EdgeInsets.all(8),
      child: item.error.isEmpty
          ? mainRow
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                mainRow,
                const SizedBox(height: 6),
                _ErrorDetail(message: item.error),
              ],
            ),
    );
  }

  String _transferText() {
    if (item.error.isNotEmpty) {
      return '';
    }
    if (item.status == ItemStatus.completed) {
      final parts = <String>[
        item.files.isNotEmpty ? '完成 · ${item.files.length} 个文件' : '完成',
        if (item.note.isNotEmpty) item.note,
      ];
      return parts.join(' · ');
    }
    final parts = <String>[
      if (item.kind == 'live' && item.work.author.id.isNotEmpty)
        '主播ID ${item.work.author.id}',
      item.currentAction,
    ];
    if (item.received > 0) {
      parts.add(item.total > 0
          ? '${formatBytes(item.received)} / ${formatBytes(item.total)}'
          : formatBytes(item.received));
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
    return NoGlass.placeholder(
      context,
      icon: Icons.theaters,
      iconSize: 18,
      radius: 0,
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