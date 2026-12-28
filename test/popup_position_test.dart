import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:media_downloader/core/storage.dart';
import 'package:media_downloader/main.dart';

/// 锚定弹窗（平台切换/账号/下载配置/目录结构）可见性与位置回归：
/// 面板必须出现、完整落在窗口内且紧贴触发按钮。
void main() {
  Future<void> initStorage(WidgetTester tester) async {
    await tester.runAsync(() async {
      final tmp = await Directory.systemTemp.createTemp('mdl_popup_test');
      addTearDown(() => tmp.delete(recursive: true));
      await Storage.init(baseDir: tmp.path);
    });
  }

  void setSize(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  void expectInWindow(WidgetTester tester, Finder finder, Size window,
      {String? reason}) {
    final rect = tester.getRect(finder);
    expect(rect.top, greaterThanOrEqualTo(0), reason: reason);
    expect(rect.left, greaterThanOrEqualTo(0), reason: reason);
    expect(rect.bottom, lessThanOrEqualTo(window.height), reason: reason);
    expect(rect.right, lessThanOrEqualTo(window.width), reason: reason);
  }

  /// 面板必须紧贴触发按钮（矩形最小间距 ≤ 16px）。
  /// panelItem 用面板内任意文字定位，取其最近的 Material 祖先作为面板矩形。
  void expectNearTrigger(WidgetTester tester, Finder panelItem, Finder trigger,
      {String? reason}) {
    final material = find.ancestor(
        of: panelItem, matching: find.byType(Material), matchRoot: true);
    final panel = tester.getRect(material.first);
    final btn = tester.getRect(trigger);
    double axisGap(double aLo, double aHi, double bLo, double bHi) {
      if (aLo >= bHi) return aLo - bHi; // a 在 b 右/下
      if (bLo >= aHi) return bLo - aHi; // b 在 a 右/下
      return 0; // 区间重叠
    }

    final gapH = axisGap(panel.left, panel.right, btn.left, btn.right);
    final gapV = axisGap(panel.top, panel.bottom, btn.top, btn.bottom);
    expect(
        gapH <= 16 && gapV <= 16,
        isTrue,
        reason: '$reason 面板应紧贴按钮（水平间距 $gapH，垂直间距 $gapV，'
            'panel=$panel btn=$btn）');
  }

  testWidgets('桌面尺寸：平台切换弹窗在窗口内可见', (tester) async {
    await initStorage(tester);
    setSize(tester, const Size(1280, 900));
    await tester.pumpWidget(const MediaDownloaderApp());
    await tester.pumpAndSettle();
    // 首页平台按钮显示当前平台名（B站），点击弹出平台选择
    await tester.tap(find.byIcon(Icons.change_circle_outlined));
    await tester.pumpAndSettle();
    expect(find.text('短剧'), findsOneWidget, reason: '平台面板应打开');
    expectInWindow(tester, find.text('短剧'), const Size(1280, 900),
        reason: '平台面板应在窗口内');
    expectNearTrigger(
        tester,
        find.text('短剧'),
        find.ancestor(of: find.text('B站'), matching: find.byType(OutlinedButton)).first,
        reason: '平台面板');
  });

  testWidgets('桌面尺寸：账号弹窗在窗口内可见', (tester) async {
    await initStorage(tester);
    setSize(tester, const Size(1280, 900));
    await tester.pumpWidget(const MediaDownloaderApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.account_circle_outlined));
    await tester.pumpAndSettle();
    expect(find.text('未设置 Cookie'), findsOneWidget, reason: '账号面板应打开');
    expectInWindow(tester, find.text('未设置 Cookie'), const Size(1280, 900),
        reason: '账号面板应在窗口内');
    expectNearTrigger(
        tester,
        find.text('未设置 Cookie'),
        find.ancestor(
            of: find.byIcon(Icons.account_circle_outlined),
            matching: find.byType(IconButton)).first,
        reason: '账号面板');
  });

  testWidgets('设置页：网格列数设置仍在（目录结构配置已移除）', (tester) async {
    await initStorage(tester);
    setSize(tester, const Size(1280, 900));
    await tester.pumpWidget(const MediaDownloaderApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    expect(find.text('网格列数'), findsOneWidget,
        reason: '媒体库网格列数设置应保留');
    expect(find.text('目录结构'), findsNothing, reason: '目录结构配置已移除');
    expect(find.text('命名模板'), findsNothing, reason: '命名模板配置已移除');
  });

  testWidgets('窄屏：首页标题行集成 平台/账号/目录/设置 入口', (tester) async {
    await initStorage(tester);
    setSize(tester, const Size(400, 800));
    await tester.pumpWidget(const MediaDownloaderApp());
    await tester.pumpAndSettle();
    // 平台切换按钮（显示当前平台名）→ 单列选择弹窗
    await tester.tap(find.byIcon(Icons.change_circle_outlined));
    await tester.pumpAndSettle();
    expect(find.text('短剧'), findsOneWidget, reason: '平台选择弹窗应打开');
    expectInWindow(tester, find.text('短剧'), const Size(400, 800),
        reason: '平台选择弹窗应在窗口内');
    // 选抖音 → 弹窗关闭，功能页标题切换为抖音
    await tester.tap(find.text('抖音'));
    await tester.pumpAndSettle();
    expect(find.text('抖音'), findsWidgets, reason: '平台应切换为抖音');
    // 账号按钮 → 账号弹窗（跟随当前平台）
    await tester.tap(find.byIcon(Icons.account_circle_outlined));
    await tester.pumpAndSettle();
    expect(find.text('未设置 Cookie'), findsOneWidget, reason: '账号弹窗应打开');
    expectInWindow(tester, find.text('未设置 Cookie'), const Size(400, 800),
        reason: '账号弹窗应在窗口内');
    // 点遮罩关闭弹窗
    await tester.tapAt(const Offset(10, 400));
    await tester.pumpAndSettle();
    // 设置：进入后窄屏显示返回箭头，可退回首页
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    expect(find.text('外观'), findsOneWidget, reason: '应进入设置页');
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('作品链接'), findsOneWidget, reason: '应返回首页功能页');
  });
}
