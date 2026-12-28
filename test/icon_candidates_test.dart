import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

// 待细化位置的候选图标
const Map<String, Map<String, IconData>> _candidates = {
  '详情入口': {
    'article 文档': Icons.article,
    'description 页面': Icons.description,
    'open_in_new 新窗': Icons.open_in_new,
    'info 信息': Icons.info_outline,
  },
  '随机': {
    'shuffle 交叉箭头': Icons.shuffle,
    'casino 骰子': Icons.casino,
    'casino_outlined 骰子描边': Icons.casino_outlined,
    'shuffle_on 实底交叉': Icons.shuffle_on,
  },
  '顺序': {
    'format_list_numbered 数字列表': Icons.format_list_numbered,
    'sort 排序条': Icons.sort,
    'south 向下箭头': Icons.south,
    'format_list_bulleted 圆点列表': Icons.format_list_bulleted,
  },
  '平台切换': {
    'swap_horiz 横双向': Icons.swap_horiz,
    'sync_alt 细双向': Icons.sync_alt,
    'compare_arrows 对向箭头': Icons.compare_arrows,
    'change_circle 圆形换': Icons.change_circle_outlined,
  },
  '清空记录': {
    'clear_all 三横线': Icons.clear_all,
    'playlist_remove 列表移除': Icons.playlist_remove,
    'delete_forever 永久删除': Icons.delete_forever,
    'auto_delete 定时清': Icons.auto_delete,
  },
  '下载配置': {
    'tune 滑杆': Icons.tune,
    'build 扳手': Icons.build_outlined,
    'misc_services 齿轮组': Icons.miscellaneous_services_outlined,
    'settings_suggest 齿轮加滑杆': Icons.settings_suggest_outlined,
  },
  '媒体库': {
    'collections 图片堆': Icons.collections,
    'photo_library 照片库': Icons.photo_library_outlined,
    'video_library 视频库': Icons.video_library_outlined,
    'perm_media 媒体文件夹': Icons.perm_media_outlined,
  },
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
  ]) {
    final f = File(cand);
    if (f.existsSync()) {
      final bytes = f.readAsBytesSync();
      final data = ByteData.view(bytes.buffer);
      for (final family in ['Roboto', 'MaterialIcons']) {
        final loader = FontLoader(family)
          ..addFont(Future.value(ByteData.sublistView(data)));
        try {
          await loader.load();
        } catch (_) {}
      }
      break;
    }
  }
}

Widget _cell(String label, IconData icon) {
  return SizedBox(
    width: 120,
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
        Text(label,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11, color: Color(0xFF333333))),
      ],
    ),
  );
}

void main() {
  testWidgets('候选图标对照', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(780, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final sections = <Widget>[];
    _candidates.forEach((slot, candidates) {
      sections.add(Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 4),
        child: Text('【$slot】',
            style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: Color(0xFF111111))),
      ));
      sections.add(Wrap(
        spacing: 18,
        runSpacing: 18,
        children: [for (final e in candidates.entries) _cell(e.key, e.value)],
      ));
    });
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: SingleChildScrollView(
          child: Container(
            color: Colors.white,
            padding: const EdgeInsets.all(20),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: sections),
          ),
        ),
      ),
    ));
    await expectLater(find.byType(SingleChildScrollView),
        matchesGoldenFile('goldens/icon_candidates.png'));
  }, skip: Platform.environment['ICON_PREVIEW'] != '1'); // 仅 ICON_PREVIEW=1 时运行
}
