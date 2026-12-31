import 'dart:async';

import 'package:flutter/material.dart';

import 'glass.dart';

/// 居中液态玻璃加载框：转圈 + 可选文字 + 可选取消按钮。
class GlassLoadingBox extends StatelessWidget {
  const GlassLoadingBox({
    super.key,
    this.label,
    this.onCancel,
    this.cancelLabel = '取消',
  });

  final String? label;
  final VoidCallback? onCancel;
  final String cancelLabel;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: GlassSurface(
        shape: GlassShape.panel,
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            if (label != null) ...[
              const SizedBox(height: 10),
              Text(label!, style: const TextStyle(fontSize: 13)),
            ],
            if (onCancel != null) ...[
              const SizedBox(height: 12),
              GlassTap(
                onTap: onCancel,
                child: GlassSurface(
                  shape: GlassShape.pill,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  child: Text(cancelLabel,
                      style: const TextStyle(fontSize: 13)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 页面级居中加载：铺满父级可用区域，统一页面加载时的位置与样式。
class GlassLoadingPage extends StatelessWidget {
  const GlassLoadingPage({super.key, this.label});

  final String? label;

  @override
  Widget build(BuildContext context) {
    return SizedBox.expand(
      child: Center(child: GlassLoadingBox(label: label)),
    );
  }
}

/// 在根 Overlay 上弹出居中玻璃转圈框，等待 task 完成/失败后自动移除。
/// [showDelay] 预估耗时阈值：任务在该时长内完成则不弹加载框，避免快操作闪一下；
/// 传 `Duration.zero` 立即弹出，传 `null` 表示该操作不需要加载框。
/// [timeout] 兜底：弹出后超过该时长自动移除加载框避免前台永久卡死（任务继续后台执行）；
/// 时长不可控的任务（如系统弹窗授权）可传 null 关闭兜底。
Future<T> runWithGlassLoading<T>(
  BuildContext context,
  Future<T> Function() task, {
  String? label,
  String cancelLabel = '取消',
  VoidCallback? onCancel,
  Duration? timeout = const Duration(seconds: 20),
  Duration? showDelay = const Duration(milliseconds: 300),
}) async {
  final overlay = Overlay.of(context, rootOverlay: true);
  var finished = false;
  var inserted = false;
  var removed = false;
  late final OverlayEntry entry;
  Timer? showTimer;
  Timer? guard;
  void removeEntry() {
    showTimer?.cancel();
    guard?.cancel();
    if (!inserted || removed) return;
    removed = true;
    // 不能用 entry.mounted 判断：insert 只是把条目登记到 Overlay，
    // 其 widget 要到下一帧才构建。若 task 在下一帧前就完成（如少量条目入队、
    // 快速文件删除等纯同步/微任务路径），mounted 仍为 false，跳过 remove 会让
    // 该条目在随后的帧被渲染出来并永久停留，表现为「加载框一直转圈无法结束」。
    // remove() 自身对尚未构建的条目是安全的，无需 mounted 守卫。
    entry.remove();
  }

  void insertEntry() {
    if (finished || inserted) return;
    inserted = true;
    overlay.insert(entry);
    if (timeout != null) {
      guard = Timer(timeout, removeEntry);
    }
  }

  entry = OverlayEntry(
    builder: (context) => Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {},
          ),
        ),
        Center(
          child: GlassLoadingBox(
            label: label,
            onCancel: onCancel,
            cancelLabel: cancelLabel,
          ),
        ),
      ],
    ),
  );
  if (showDelay != null) {
    if (showDelay <= Duration.zero) {
      insertEntry();
    } else {
      showTimer = Timer(showDelay, insertEntry);
    }
  }
  try {
    return await task();
  } finally {
    finished = true;
    removeEntry();
  }
}
