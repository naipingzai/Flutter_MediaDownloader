import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../media/media_models.dart';
import '../../core/task_manager.dart';
import '../page_nav.dart';
import '../ui_utils.dart';
import '../glass/glass_components.dart';
import '../no_glass/no_glass_components.dart';

class HistoryListView extends StatefulWidget {
  const HistoryListView({
    super.key,
    required this.platform,
    this.active = true,
  });

  final String platform;
  final bool active;

  @override
  State<HistoryListView> createState() => _HistoryListViewState();
}

class _HistoryListViewState extends State<HistoryListView> {
  List<HistoryItem> _items = [];
  Map<String, String> _covers = {};
  StreamSubscription<void>? _sub;
  final ScrollController _scrollCtrl = ScrollController();
  Timer? _reloadDebounce;
  int _lastHistoryStamp = -1;
  bool _reloading = false;
  bool _reloadPending = false;
  bool _loaded = false;

  bool _applyCached(String platform) {
    final cached = TaskManager.instance.cachedHistory(platform);
    if (cached == null) return false;
    _items = cached.$1;
    _covers = cached.$2;
    _loaded = true;
    return true;
  }

  bool get _isActive => widget.active && currentDest.value == Dest.history;

  void _onDestChanged() {
    if (!_isActive) return;
    if (!_loaded || _lastHistoryStamp != TaskManager.instance.historyStamp) {
      _lastHistoryStamp = TaskManager.instance.historyStamp;
      _reload();
    }
  }

  @override
  void initState() {
    super.initState();
    _lastHistoryStamp = TaskManager.instance.historyStamp;
    currentDest.addListener(_onDestChanged);
    if (_isActive && !_applyCached(widget.platform)) _reload();
    _sub = TaskManager.instance.changes.listen((_) {
      final stamp = TaskManager.instance.historyStamp;
      if (stamp == _lastHistoryStamp) return;
      if (!_isActive) return;
      _lastHistoryStamp = stamp;
      _reloadDebounce?.cancel();
      _reloadDebounce = Timer(const Duration(milliseconds: 250), _reload);
    });
    pageTopNotifier.addListener(_onTopRequest);
  }

  void _onTopRequest() {
    if (pageTopNotifier.page == Dest.history) {
      scrollControllerToTop(_scrollCtrl);
    }
  }

  @override
  void dispose() {
    currentDest.removeListener(_onDestChanged);
    pageTopNotifier.removeListener(_onTopRequest);
    _reloadDebounce?.cancel();
    _sub?.cancel();
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant HistoryListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.platform != widget.platform) {
      _items = const [];
      _covers = const {};
      _loaded = false;
      if (_isActive) {
        if (_applyCached(widget.platform)) {
          _lastHistoryStamp = TaskManager.instance.historyStamp;
        } else {
          _reload();
        }
      }
    } else if (!oldWidget.active && widget.active) {
      if (_loaded && _lastHistoryStamp == TaskManager.instance.historyStamp) {
        return;
      }
      _reload();
    }
  }

  Future<void> _reload() async {
    if (_reloading) {
      _reloadPending = true;
      return;
    }
    _reloading = true;
    try {
      do {
        _reloadPending = false;
        final platform = widget.platform;
        final (items, covers) = await TaskManager.instance.loadHistory(platform);
        if (!mounted) break;
        if (platform != widget.platform) {
          _reloadPending = true;
          continue;
        }
        setState(() {
          _items = items;
          _covers = covers;
          _loaded = true;
        });
      } while (_reloadPending);
    } catch (e) {
      TaskManager.instance.logEvent('HISTORY', '加载下载记录失败: $e');
      if (mounted && !_loaded) setState(() => _loaded = true);
    } finally {
      _reloading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const GlassLoadingPage(label: '正在加载下载记录');
    }
    final items = _items;
    if (items.isEmpty) return const SizedBox.shrink();
    return BackdropGroup(
      child: AppScrollbar(
        controller: _scrollCtrl,
        child: ListView.builder(
          controller: _scrollCtrl,
          padding: EdgeInsets.fromLTRB(
              kPageMargin,
              kToolbarHeight + PageInset.topOf(context),
              kPageMargin,
              12 + DockSpace.of(context)),
          itemCount: items.length,
          itemBuilder: (context, i) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _historyCard(context, items[i]),
            );
          },
        ),
      ),
    );
  }

  Widget _historyCard(BuildContext context, HistoryItem it) {
    final dt = DateTime.fromMillisecondsSinceEpoch(it.finishedAt);
    final date =
        '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    return CardBox(
      height: 64,
      padding: const EdgeInsets.all(8),
      child: NoGlass.tapArea(
        borderRadius: BorderRadius.circular(kRadiusButton),
        onTap: () => mediaJumpRequest.value = it,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(kRadiusMedia),
              child: SizedBox(
                width: 52,
                height: 38,
                child: _covers[it.outputDir] != null
                    ? Image.file(
                        File(_covers[it.outputDir]!),
                        fit: BoxFit.cover,
                        cacheWidth: 200,
                        errorBuilder: (_, __, ___) => it.cover.isNotEmpty
                            ? Image.network(
                                it.cover,
                                fit: BoxFit.cover,
                                cacheWidth: 200,
                                headers: TaskManager.instance
                                    .avatarHeaders(it.platform),
                                errorBuilder: (_, __, ___) =>
                                    _coverFallback(context),
                              )
                            : _coverFallback(context),
                      )
                    : it.cover.isNotEmpty
                        ? Image.network(
                            it.cover,
                            fit: BoxFit.cover,
                            cacheWidth: 200,
                            headers: TaskManager.instance
                                .avatarHeaders(it.platform),
                            errorBuilder: (_, __, ___) =>
                                _coverFallback(context),
                          )
                        : _coverFallback(context),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    it.title.isEmpty ? it.workId : it.title,
                    style: const TextStyle(fontSize: 13),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      StatusChip(label: '${it.files.length} 文件'),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(date,
                            style: Theme.of(context).textTheme.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _coverFallback(BuildContext context) {
    return NoGlass.placeholder(
      context,
      icon: Icons.theaters,
      iconSize: 18,
      radius: 0,
    );
  }

}
