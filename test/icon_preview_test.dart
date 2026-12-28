import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

// 全工程图标清单：图标 → 使用位置
const Map<String, IconData> _icons = {
  '返回': Icons.arrow_back,
  '瀑布流入口': Icons.view_stream,
  '详情入口': Icons.article,
  '随机': Icons.shuffle,
  '顺序': Icons.format_list_numbered,
  '平台切换': Icons.swap_horiz,
  '收藏(未收藏)': Icons.favorite_border,
  '收藏(已收藏)': Icons.favorite,
  '删除(单作品)': Icons.delete_outline,
  '删除(批量/清空)': Icons.delete_sweep_outlined,
  '清空记录': Icons.clear_all,
  '复制链接': Icons.link,
  '复制': Icons.copy,
  '刷新': Icons.refresh,
  '重新下载': Icons.restart_alt,
  '重新解析': Icons.my_location,
  '打开目录': Icons.folder_open,
  '下载配置': Icons.tune,
  '账号': Icons.account_circle_outlined,
  '设置': Icons.settings_outlined,
  '搜索': Icons.search,
  '搜索作者': Icons.person_search,
  '探索': Icons.travel_explore,
  '播放': Icons.play_circle_outline,
  '暂停': Icons.pause_circle_outline,
  '播放中': Icons.play_circle_fill,
  '暂停中': Icons.pause_circle_filled,
  '播放小图标': Icons.play_arrow,
  '停止': Icons.stop_circle_outlined,
  '快进': Icons.fast_forward,
  '快退': Icons.fast_rewind,
  '音频': Icons.music_note,
  '均衡器': Icons.graphic_eq,
  '显示': Icons.visibility,
  '隐藏': Icons.visibility_off,
  '确认': Icons.check,
  '完成': Icons.check_circle_rounded,
  '关闭': Icons.close,
  '加': Icons.add,
  '减': Icons.remove,
  '加(圆)': Icons.add_circle_outline,
  '减(圆)': Icons.remove_circle_outline,
  '下拉箭头': Icons.arrow_drop_down,
  '直播计时': Icons.timelapse,
  '错误': Icons.error_outline,
  '占位图': Icons.theaters,
  '无记录': Icons.history_outlined,
  '历史': Icons.history,
  '媒体库': Icons.collections,
  '下载': Icons.download,
  '下载(侧栏)': Icons.download_outlined,
  '首页(侧栏)': Icons.home_outlined,
  '首页(实心)': Icons.home,
  '用户头像兜底': Icons.person,
};

Future<void> _loadFonts() async {
  const flutterRoot = '/opt/flutter';
  final iconFont = File(
      '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (iconFont.existsSync()) {
    final bytes = iconFont.readAsBytesSync();
    final loader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.view(bytes.buffer)));
    await loader.load();
  }
  for (final cand in [
    '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
    '/usr/share/fonts/truetype/wqy/wqy-microhei.ttc',
    '/usr/share/fonts/truetype/wqy/wqy-zenhei.ttc',
  ]) {
    final f = File(cand);
    if (f.existsSync()) {
      final bytes = f.readAsBytesSync();
      final data = ByteData.view(bytes.buffer);
      for (final family in ['Roboto', 'MaterialIcons']) {
        final loader = FontLoader(family)
          ..addFont(Future.value(
              ByteData.sublistView(data)));
        try {
          await loader.load();
        } catch (_) {}
      }
      break;
    }
  }
}

void main() {
  testWidgets('全工程图标对照表', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(780, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final cells = <Widget>[];
    _icons.forEach((usage, icon) {
      cells.add(SizedBox(
        width: 108,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: const Color(0xFFF3F3F6),
                borderRadius: BorderRadius.circular(10),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 36, color: const Color(0xFF333333)),
            ),
            const SizedBox(height: 6),
            Text(usage,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11, color: Color(0xFF333333))),
          ],
        ),
      ));
    });
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: SingleChildScrollView(
          child: Container(
            color: Colors.white,
            padding: const EdgeInsets.all(20),
            child: Wrap(spacing: 18, runSpacing: 20, children: cells),
          ),
        ),
      ),
    ));
    await expectLater(
        find.byType(Wrap), matchesGoldenFile('goldens/icon_preview.png'));
  }, skip: Platform.environment['ICON_PREVIEW'] != '1'); // 仅 ICON_PREVIEW=1 时运行
}
