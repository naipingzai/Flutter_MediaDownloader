import 'dart:ui' show ImageByteFormat;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:media_downloader/ui/widgets.dart';

/// AdaptiveActionRow 行为：宽度足够 → 固有宽度单行；变窄 → 先按比例缩小
/// （不低于 minChildWidth），压破下限后 → 换行；NoShrink 子项不缩小。
void main() {
  Finder box(int i) => find.byKey(ValueKey('b$i'));

  Future<List<Rect>> pumpRow(
    WidgetTester tester, {
    required double width,
    required List<Widget> children,
  }) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: width,
          height: 400,
          child: AdaptiveActionRow(children: children),
        ),
      ),
    ));
    return [
      for (var i = 0; i < children.length; i++) tester.getRect(box(i)),
    ];
  }

  List<Widget> buttons(int n, {bool noShrinkFirst = false}) => [
        for (var i = 0; i < n; i++)
          if (noShrinkFirst && i == 0)
            NoShrink(
              key: ValueKey('b$i'),
              child: SizedBox(key: ValueKey('inner$i'), width: 80, height: 40),
            )
          else
            SizedBox(key: ValueKey('b$i'), width: 120, height: 40),
      ];

  testWidgets('宽度足够：固有宽度单行排列', (tester) async {
    final rects = await pumpRow(tester, width: 600, children: buttons(4));
    expect(rects.every((r) => r.top == 0), isTrue);
    expect(rects[0].width, 120);
    expect(rects[1].left, 128); // 120 + spacing 8
    expect(rects[3].width, 120);
  });

  testWidgets('放不下自然宽度：先缩小（不低于下限）再换行', (tester) async {
    // 350px：3 个一行放不下固有宽度（3*120+16=376 > 334），按余量缩小，
    // 但不低于 minChildWidth=108
    final rects = await pumpRow(tester, width: 350, children: buttons(4));
    for (final r in rects.take(3)) {
      expect(r.top, 0);
      expect(r.width, inInclusiveRange(108, 120));
    }
    // 第 4 个换行
    expect(rects[3].top, greaterThan(0));
    expect(rects[3].width, 120);
  });

  testWidgets('极窄：每个按钮独占一行，宽度不越界', (tester) async {
    final rects = await pumpRow(tester, width: 200, children: buttons(4));
    for (var i = 0; i < 4; i++) {
      expect(rects[i].top, i * 48.0); // 行高 40 + runSpacing 8
      expect(rects[i].width, lessThanOrEqualTo(200));
    }
  });

  testWidgets('NoShrink 子项保持固有宽度，缩小只发生在可缩小子项上', (tester) async {
    final rects = await pumpRow(
      tester,
      width: 200,
      children: buttons(2, noShrinkFirst: true),
    );
    // 单行可容纳（80 + 8 + 108 = 196 ≤ 192+8）？need=188 ≤ 192 ✓ 单行
    expect(rects[0].top, 0);
    expect(rects[1].top, 0);
    expect(rects[0].width, 80); // NoShrink 不缩小
    expect(rects[1].width, inInclusiveRange(108, 200));
  });

  testWidgets('回归：行内子项确实被绘制（否则按钮只占位不可见）', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: RepaintBoundary(
            key: const Key('rb'),
            child: AdaptiveActionRow(
              children: [
                Container(
                    key: const Key('b0'),
                    width: 120,
                    height: 40,
                    color: Colors.red),
                Container(
                    key: const Key('b1'),
                    width: 120,
                    height: 40,
                    color: Colors.blue),
              ],
            ),
          ),
        ),
      ),
    ));
    await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const Key('rb')));
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ImageByteFormat.rawRgba);
      final pixels = bytes!.buffer.asUint32List();
      // 存在非透明像素 = 子项被真实绘制（默认 paint 为空时全透明，可复现按钮消失）
      expect(pixels.any((p) => (p & 0xFF000000) != 0), isTrue);
    });
  });
}
