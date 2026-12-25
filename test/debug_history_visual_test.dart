// 临时视觉验证：下载记录页渲染（查完删除）
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui show ImageByteFormat;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_downloader/core/storage.dart';
import 'package:media_downloader/ui/pages/history_page.dart';
import 'package:media_downloader/main.dart';

final GlobalKey _shotKey = GlobalKey();

void main() {
  testWidgets('下载记录页渲染（真实数据）', (tester) async {
    await tester.runAsync(() async {
      // 真实数据根（只读）
      await Storage.init();
      // 深色背景预设（模拟手机端深色设置）
      final s0 = Storage.instance.loadSettings();
      s0.background = 8;
      await Storage.instance.saveSettings(s0);
    });
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      RepaintBoundary(key: _shotKey, child: const MediaDownloaderApp()),
    );
    await tester.pump();
    // 切到下载记录
    await tester.tap(find.text('下载记录'));
    await tester.pumpAndSettle();
    final boundary2 =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_shotKey));
    await tester.runAsync(() async {
      final image = await boundary2.toImage(pixelRatio: 1.0);
      final ByteData? d2 = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('/tmp/history_dark.png').writeAsBytes(d2!.buffer.asUint8List());
    });
    // 切到媒体库对比
    await tester.tap(find.text('媒体库'));
    await tester.pumpAndSettle();
    final boundary3 =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_shotKey));
    await tester.runAsync(() async {
      final image = await boundary3.toImage(pixelRatio: 1.0);
      final ByteData? d3 = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('/tmp/library_dark.png').writeAsBytes(d3!.buffer.asUint8List());
    });

    // ignore: avoid_print
    print('=== 下载记录文本: ${find.text('下载记录').evaluate().length}');
    // ignore: avoid_print
    print('=== 清空按钮: ${find.byIcon(Icons.clear_all).evaluate().length}');
    // ignore: avoid_print
    print('=== HistoryListView: ${find.byType(HistoryListView).evaluate().length}');
    // ignore: avoid_print
    print('=== takeException: ${tester.takeException()}');
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_shotKey));
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1.0);
      final ByteData? data =
          await image.toByteData(format: ui.ImageByteFormat.png);
      await File('/tmp/history_page.png')
          .writeAsBytes(data!.buffer.asUint8List());
    });
    // ignore: avoid_print
    print('=== 截图已保存 /tmp/history_page.png');
  }, timeout: const Timeout(Duration(minutes: 2)));
}
