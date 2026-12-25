import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/storage.dart';
import '../../core/task_manager.dart';
import 'media_page.dart' show mediaJumpRequest;
import '../widgets.dart';

class HistoryListView extends StatefulWidget {
  const HistoryListView({super.key});

  @override
  State<HistoryListView> createState() => _HistoryListViewState();
}

class _HistoryListViewState extends State<HistoryListView> {
  List<HistoryItem> _items = [];
  StreamSubscription<void>? _sub;
  final ScrollController _scrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    _reload();
    _sub = TaskManager.instance.changes.listen((_) {
      if (mounted) _reload();
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _reload() {
    setState(() => _items = Storage.instance.loadHistory());
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    if (items.isEmpty) {
      return const EmptyPlaceholder(
          icon: Icons.history_outlined, text: '暂无下载记录');
    }
    return AppScrollbar(
      controller: _scrollCtrl,
      child: ListView.builder(
        controller: _scrollCtrl,
        padding: EdgeInsets.fromLTRB(16, 0, 16, 12 + DockSpace.of(context)),
        itemCount: items.length,
        itemBuilder: (context, i) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _historyCard(context, items[i]),
          );
        },
      ),
    );
  }

  Widget _historyCard(BuildContext context, HistoryItem it) {
    final scheme = Theme.of(context).colorScheme;
    final dt = DateTime.fromMillisecondsSinceEpoch(it.finishedAt);
    final date =
        '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    return CardBox(
      height: 76,
      padding: const EdgeInsets.all(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(kRadiusButton),
        onTap: () => mediaJumpRequest.value = it,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Builder(builder: (context) {
              final local = _localCover(it);
              return ClipRRect(
                borderRadius: BorderRadius.circular(kRadiusMedia),
                child: SizedBox(
                  width: 64,
                  height: 48,
                  child: local != null
                      ? Image.file(
                          local,
                          fit: BoxFit.cover,
                          cacheWidth: 200,
                          errorBuilder: (_, __, ___) =>
                              _networkCover(it, scheme),
                        )
                      : _networkCover(it, scheme),
                ),
              );
            }),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    it.title.isEmpty ? it.workId : it.title,
                    style: const TextStyle(fontSize: 14),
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

  File? _localCover(HistoryItem it) {
    try {
      final dir = Directory(it.outputDir);
      if (!dir.existsSync()) return null;
      for (final f in dir.listSync()) {
        if (f is! File) continue;
        final ext =
            f.path.contains('.') ? f.path.split('.').last.toLowerCase() : '';
        if (['jpg', 'jpeg', 'png', 'webp'].contains(ext)) return f;
      }
      return null;
    } catch (_) {
      return null; // 目录不可读等情况：不抛异常，走网络封面兜底
    }
  }

  Widget _networkCover(HistoryItem it, ColorScheme scheme) {
    return it.cover.isNotEmpty
        ? Image.network(
            it.cover,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => _coverFallback(scheme),
          )
        : _coverFallback(scheme);
  }

  Widget _coverFallback(ColorScheme scheme) {
    return Container(
      color: scheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(Icons.theaters, size: 18, color: scheme.outline),
    );
  }

}
