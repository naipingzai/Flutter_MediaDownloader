// 媒体库交互自测：作者行可点击 → 作品页（AppBar 按钮：作者信息/动态模式/收藏/刷新）
// → 动态模式进出 → 返回箭头可用（回归“按钮失效/返回失效”）
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_downloader/core/models.dart';
import 'package:media_downloader/core/storage.dart';
import 'package:media_downloader/core/task_manager.dart';
import 'package:media_downloader/main.dart';
import 'package:media_downloader/ui/pages/media_detail.dart' show PostDetailPage;
import 'package:media_downloader/ui/pages/media_feed.dart';

/// 测试环境没有 media_kit 的原生插件端：mock 视频输出通道，
/// 在 Create 后模拟 native 回调（VideoOutput.Resize）完成控制器创建
void mockMediaKitVideo() {
  const channel = MethodChannel('com.alexmercerind/media_kit_video');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async {
    if (call.method == 'VideoOutputManager.Create') {
      final args = call.arguments as Map;
      final handle = int.tryParse('${args['handle']}') ?? 0;
      final codec = const StandardMethodCodec();
      final data = codec.encodeMethodCall(MethodCall('VideoOutput.Resize', {
        'handle': handle,
        'rect': {'left': 0, 'top': 0, 'width': 320, 'height': 180},
        'id': 1,
      }));
      Future<void>.microtask(() async {
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(channel.name, data, (_) {});
      });
    }
    return null;
  });
}

void main() {
  setUpAll(() {
    // 详情/动态模式会创建播放器；测试环境初始化失败不阻塞列表类用例
    try {
      MediaKit.ensureInitialized();
    } catch (_) {}
    mockMediaKitVideo();
  });

  testWidgets('媒体库：作者行/作品行可点击，AppBar 按钮与返回可用', (tester) async {
    // 造一条本地媒体记录（真实 IO；默认平台为 B站，种子落在 B站下）
    late Directory tmp;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('mdl_media_test');
      addTearDown(() => tmp.delete(recursive: true));
      await Storage.init(baseDir: tmp.path, force: true);
      final dir = Directory('${tmp.path}/MediaDownloader/output/B站/作者A/作品1');
      dir.createSync(recursive: true);
      // 1x1 有效 PNG（假字节会让 Image 解码抛异常干扰断言）
      File('${dir.path}/a.png').writeAsBytesSync(base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='));
      File('${dir.path}/info.json').writeAsStringSync(jsonEncode({
        'desc': '这是描述',
        'create_time': '',
        'share_url': 'https://www.bilibili.com/video/BV1AbCdeFgHi',
        'author': {'name': '作者A', 'id': '10086'},
      }));
      await Storage.instance.appendHistory(HistoryItem(
        platform: PlatformId.bilibili,
        workId: 'w1',
        title: '标题1',
        author: '作者A',
        outputDir: dir.path,
        files: ['${dir.path}/a.jpg'],
        finishedAt: DateTime.now().millisecondsSinceEpoch,
      ));
    });

    // 真机逻辑分辨率（1200x2670 @ 520dpi ≈ 369x821dp）
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MediaDownloaderApp());
    await tester.pump();

    // 切到媒体库：后台 isolate 扫描需要真实时间完成（runAsync 内等待）
    await tester.tap(find.text('媒体库'));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 800));
      await tester.pump();
    });
    await tester.pump();
    expect(find.text('作者A'), findsOneWidget, reason: '作者列表应显示作者行');

    // 作者列表页 AppBar 按钮：只看收藏（切换过滤）、刷新可用
    // （种子数据未收藏 → 开启只看收藏后应为空列表）
    await tester.tap(find.byIcon(Icons.favorite_border));
    await tester.pumpAndSettle();
    expect(find.text('作者A'), findsNothing,
        reason: '未收藏的条目在「只看收藏」下应被过滤');
    expect(find.text('当前平台暂无已下载媒体'), findsOneWidget,
        reason: '过滤后应显示空状态提示');
    await tester.tap(find.byIcon(Icons.favorite));
    await tester.pumpAndSettle();
    expect(find.text('作者A'), findsOneWidget, reason: '取消只看收藏后应重新显示作者行');

    // 点作者行 → 作者作品页
    await tester.tap(find.text('作者A'));
    await tester.pumpAndSettle();
    expect(find.text('标题1'), findsOneWidget, reason: '点击作者行应进入作品页');

    // 左下角悬浮作者条（头像 + 昵称）→ 点击直接复制作者主页链接
    await tester.tap(find.byKey(const Key('author_bar')));
    await tester.pump();
    expect(find.text('作者链接已复制'), findsOneWidget,
        reason: '点击作者条应提示已复制');
    expect(find.text('标题1'), findsOneWidget, reason: '页面应保持不变');

    // 动态模式（瀑布流）：进入后返回可用
    // （pump 必须在 fake-async 区：runAsync 内 pump 不处理指针事件队列）
    await tester.tap(find.text('流'));
    await tester.pump();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    // 等推入转场动画结束：转场中页面仍在平移，此时取坐标/点击会命中窗口外
    await tester.pumpAndSettle();
    // 动态模式已打开：底部唯一区域（昵称/描述 + 评论/收藏）就位
    // （限定 feed 页内：下层作者页也有「作者A」「这是描述」文本）
    expect(find.descendant(
        of: find.byType(MediaFeedPage), matching: find.text('作者A')),
        findsOneWidget, reason: '信息行应显示作者昵称');
    expect(find.descendant(
        of: find.byType(MediaFeedPage), matching: find.text('这是描述')),
        findsOneWidget, reason: '信息行应显示动态描述');
    expect(find.descendant(
        of: find.byType(MediaFeedPage), matching: find.byIcon(Icons.comment_outlined)),
        findsOneWidget, reason: '评论按钮就位');
    // 点收藏 → 图标切换为实心
    await tester.tap(find.descendant(
        of: find.byType(MediaFeedPage), matching: find.byIcon(Icons.favorite_border)));
    await tester.pumpAndSettle();
    expect(find.descendant(
        of: find.byType(MediaFeedPage), matching: find.byIcon(Icons.favorite)),
        findsOneWidget, reason: '收藏后应为实心图标');

    // 返回退出动态模式（限定 feed 页内的返回箭头：下方作者页也有一枚）
    await tester.tap(find.descendant(
        of: find.byType(MediaFeedPage), matching: find.byIcon(Icons.arrow_back)));
    await tester.pumpAndSettle();
    expect(find.text('标题1'), findsOneWidget, reason: '动态模式返回应回到作品页');

    // 返回箭头 → 作者列表
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('作者A'), findsOneWidget, reason: '返回箭头应回到作者列表');

    // 系统返回键退出作者页 → 再次进入仍可用（回归：第二次返回失效）
    await tester.tap(find.text('作者A'));
    await tester.pumpAndSettle();
    expect(find.text('标题1'), findsOneWidget, reason: '再次进入作者作品页');
    await tester.binding.handlePopRoute(); // 模拟系统返回键
    await tester.pumpAndSettle();
    expect(find.text('作者A'), findsOneWidget, reason: '系统返回键应退出作者页');
    await tester.tap(find.text('作者A'));
    await tester.pumpAndSettle();
    expect(find.text('标题1'), findsOneWidget, reason: '系统返回后再次进入应正常');

    // 作品行点击 → 详情页「复制作品链接」按钮直接复制
    await tester.tap(find.text('标题1'));
    await tester.pumpAndSettle();
    expect(find.text('1 个媒体'), findsOneWidget, reason: '应进入作品详情页');
    await tester.tap(find.byIcon(Icons.link));
    await tester.pump();
    expect(find.text('作品链接已复制'), findsOneWidget,
        reason: '点击链接按钮应提示已复制');
    await tester.pumpAndSettle();
    // 详情页返回箭头（限定详情页内：下方媒体库页也有一枚）
    await tester.tap(find.descendant(
        of: find.byType(PostDetailPage), matching: find.byIcon(Icons.arrow_back)));
    await tester.pumpAndSettle();
    expect(find.text('标题1'), findsOneWidget, reason: '详情页返回应回到作品页');
    // 推进假时钟：让提示条自动消失等定时器走完，避免测试收尾时残留
    await tester.pump(const Duration(seconds: 5));
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('记录清空后文件仍在 → 媒体库仍显示（以文件为准扫描 + 平台隔离）',
      (tester) async {
    late Directory tmp;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('mdl_nohistory_test');
      addTearDown(() => tmp.delete(recursive: true));
      await Storage.init(baseDir: tmp.path, force: true);
      // TaskManager 全局单例的设置仍指向上一用例（已删）的目录：同步到本用例
      TaskManager.instance.settings.outputDir = '${tmp.path}/MediaDownloader/output';
      // 只放文件，不写历史记录：模拟「记录被清空但文件还在」
      final dir = Directory('${tmp.path}/MediaDownloader/output/B站/作者B/作品2');
      dir.createSync(recursive: true);
      File('${dir.path}/a.png').writeAsBytesSync(base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='));
      // 另一个平台的数据：不应出现在 B站 视图里（平台隔离）
      final dir2 = Directory('${tmp.path}/MediaDownloader/output/抖音/作者C/作品3');
      dir2.createSync(recursive: true);
      File('${dir2.path}/b.png').writeAsBytesSync(base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='));
    });

    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MediaDownloaderApp());
    await tester.pump();
    await tester.tap(find.text('媒体库'));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 800));
      await tester.pump();
    });
    await tester.pump();

    // 无历史记录的文件也要显示：平台从目录名（B站）推断、作者从父目录推断
    expect(find.text('作者B'), findsOneWidget,
        reason: '没有历史记录的本地文件应在媒体库显示');
    // 平台隔离：当前平台 B站 → 抖音的作者C不可见
    expect(find.text('作者C'), findsNothing,
        reason: '媒体库按平台过滤，其他平台数据不显示');
  }, timeout: const Timeout(Duration(minutes: 2)));
}
