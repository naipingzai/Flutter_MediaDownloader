import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:media_downloader/core/models.dart';
import 'package:media_downloader/core/task_manager.dart';
import 'package:media_downloader/core/storage.dart';
import 'package:media_downloader/main.dart';

void main() {
  testWidgets('框架烟测：功能页 → 下载进度（配置展开） → 首页保状态 → 设置', (tester) async {
    // fakeAsync 区域内 dart:io 异步不会完成，真实 IO 必须放进 runAsync
    await tester.runAsync(() async {
      final tmp = await Directory.systemTemp.createTemp('mdl_widget_test');
      addTearDown(() => tmp.delete(recursive: true));
      await Storage.init(baseDir: tmp.path);
    });

    await tester.pumpWidget(const MediaDownloaderApp());
    // 放大测试窗口，保证设置页所有区块都被构建
    tester.view.physicalSize = const Size(1280, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // 默认功能页（B站）
    expect(find.text('解析显示动态'), findsOneWidget);
    expect(find.text('单个视频'), findsOneWidget);

    // 切到下载进度（rail 图标）：配置按钮存在（图标化），配置区默认收起
    await tester.tap(find.byIcon(Icons.download_outlined));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.miscellaneous_services_outlined), findsOneWidget);
    expect(find.text('文件线程'), findsNothing);
    // 点「下载配置」图标 → 按钮附近弹小窗（含并发配置）
    await tester.tap(find.byIcon(Icons.miscellaneous_services_outlined));
    await tester.pumpAndSettle();
    expect(find.text('文件线程'), findsOneWidget);
    // 再点一次（弹窗拦截层关闭小窗）
    await tester.tap(find.byIcon(Icons.miscellaneous_services_outlined), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('文件线程'), findsNothing);

    // 切回首页：状态保留（模式 chips 与解析按钮仍在）
    await tester.tap(find.byIcon(Icons.home_outlined));
    await tester.pumpAndSettle();
    expect(find.text('解析显示动态'), findsOneWidget);

    // 切到设置：代理与命名/目录配置已移除，仅 外观/存储/媒体库/通用/关于
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    expect(find.text('外观'), findsOneWidget);
    expect(find.text('存储'), findsOneWidget);
    expect(find.text('通用'), findsOneWidget);
    expect(find.text('关于'), findsOneWidget);
    expect(find.text('网络'), findsNothing, reason: '代理配置已移除');
    expect(find.text('命名模板'), findsNothing, reason: '命名模板配置已移除');
    expect(find.text('目录结构'), findsNothing, reason: '目录结构配置已移除');
    expect(find.text('平台'), findsNothing);
  });

  testWidgets('设置：默认打开平台可选并持久化', (tester) async {
    await tester.runAsync(() async {
      final tmp = await Directory.systemTemp.createTemp('mdl_default_plat');
      addTearDown(() => tmp.delete(recursive: true));
      // force：Storage 单例已被上一个测试初始化，需重置到本测试的临时目录
      await Storage.init(baseDir: tmp.path, force: true);
    });
    tester.view.physicalSize = const Size(1280, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MediaDownloaderApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    // 通用区「默认打开平台」按钮 → 单列弹窗 → 选抖音
    await tester.tap(find.text('B站').last);
    await tester.pumpAndSettle();
    expect(find.text('短剧'), findsOneWidget, reason: '默认平台弹窗应打开');
    await tester.tap(find.text('抖音'));
    await tester.pumpAndSettle();
    // UI 已把内存设置切到抖音（fakeAsync 区内真实 IO 不完成），
    // 在真实 async 区落盘后回读，验证写入的是 defaultPlatform 字段且序列化往返正确
    await tester.runAsync(() async {
      await Storage.instance.saveSettings(TaskManager.instance.settings);
      final s = Storage.instance.loadSettings();
      expect(s.defaultPlatform, PlatformId.douyin);
    });
  });

  testWidgets('下载进度：三操作按钮同行，下载配置在标题行最右', (tester) async {
    await tester.runAsync(() async {
      final tmp = await Directory.systemTemp.createTemp('mdl_dlrow');
      addTearDown(() => tmp.delete(recursive: true));
      await Storage.init(baseDir: tmp.path, force: true);
    });
    // 窄屏（dock 布局），内容宽 400-32=368
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MediaDownloaderApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.download_outlined));
    await tester.pumpAndSettle();
    final a = tester.getRect(find.text('全部开始'));
    final b = tester.getRect(find.text('全部暂停'));
    final c = tester.getRect(find.text('全部删除'));
    expect(a.top, b.top, reason: '三个操作按钮应在同一行');
    expect(b.top, c.top, reason: '三个操作按钮应在同一行');
    // 三等分均匀分布：三个按钮宽度一致（相邻按钮左缘间距相等）
    expect((b.left - a.left), closeTo((c.left - b.left), 0.5),
        reason: '三个按钮应均匀分开');
    expect((b.width - a.width).abs(), lessThan(1.0), reason: '按钮应等宽');
    // 配置按钮（图标）在标题行（AppBar）右上
    final cfg = tester.getRect(find.byIcon(Icons.miscellaneous_services_outlined));
    expect(cfg.top, lessThan(a.top), reason: '下载配置应在标题行（AppBar）');
    expect(cfg.left, greaterThan(250), reason: '下载配置应靠窗口右侧');
  });

  testWidgets('宽窄布局切换不丢页面状态（输入/解析结果保留）', (tester) async {
    await tester.runAsync(() async {
      final tmp = await Directory.systemTemp.createTemp('mdl_resize');
      addTearDown(() => tmp.delete(recursive: true));
      await Storage.init(baseDir: tmp.path, force: true);
    });
    tester.view.physicalSize = const Size(1280, 900); // 宽屏（侧栏布局）
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MediaDownloaderApp());
    await tester.pumpAndSettle();
    // 功能页输入框（IndexedStack 首页第一个 TextField）
    await tester.enterText(find.byType(TextField).first, 'hello-link');
    await tester.pump();
    // 缩小窗口 → 窄屏（底栏布局）：页面子树应重挂父级而非重建
    tester.view.physicalSize = const Size(400, 800);
    await tester.pumpAndSettle();
    expect(find.text('hello-link'), findsOneWidget, reason: '跨布局切换输入应保留');
    // 拉宽回横屏
    tester.view.physicalSize = const Size(1280, 900);
    await tester.pumpAndSettle();
    expect(find.text('hello-link'), findsOneWidget, reason: '切回宽屏输入应保留');
  });

  testWidgets('功能模式切换清空输入框与结果（内容不跨功能残留）', (tester) async {
    await tester.runAsync(() async {
      final tmp = await Directory.systemTemp.createTemp('mdl_mode_switch');
      addTearDown(() => tmp.delete(recursive: true));
      await Storage.init(baseDir: tmp.path, force: true);
      // 全局单例的默认平台可能被上一条用例改成抖音：复位为默认（B站）
      TaskManager.instance.settings.defaultPlatform = PlatformId.bilibili;
    });
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MediaDownloaderApp());
    await tester.pumpAndSettle();

    // 功能模式 0（单个视频）输入链接
    await tester.enterText(find.byType(TextField).first, 'BV1xxxxxx');
    await tester.pump();
    expect(find.text('BV1xxxxxx'), findsOneWidget);

    // 切到「UP主全部投稿」：输入框应清空（各模式要求的输入不同）
    await tester.tap(find.text('UP主全部投稿'));
    await tester.pumpAndSettle();
    expect(find.text('BV1xxxxxx'), findsNothing,
        reason: '切换功能后上一模式的输入不应残留');
    expect(find.text('每行一个空间链接（space.bilibili.com/数字）'),
        findsOneWidget, reason: '提示文字应跟随新模式');

    // 切到「收藏夹整夹」再切回「单个视频」：仍不残留旧输入/旧结果
    await tester.tap(find.text('收藏夹整夹'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('单个视频'));
    await tester.pumpAndSettle();
    expect(find.text('BV1xxxxxx'), findsNothing,
        reason: '切回原功能后旧输入同样不应残留');
    expect(find.text('贴链接解析后，动态会显示在这里'), findsOneWidget,
        reason: '结果区不应显示其他功能的内容');
  });
}
