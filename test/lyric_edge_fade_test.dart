import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:still/ui/widgets/lyric_edge_fade.dart';

void main() {
  testWidgets('row fades match the viewport mask before and after scrolling', (tester) async {
    final capture = GlobalKey(); final viewport = GlobalKey();
    final scroll = ScrollController();
    Widget view(bool rowFades) {
      Widget list = SizedBox(key: viewport, width: 200, height: 200,
        child: SingleChildScrollView(controller: scroll, child: Column(children: [
          for (var i = 0; i < 12; i++)
            if (rowFades) LyricEdgeFade(viewport: viewport, scroll: scroll, amount: .2,
              child: const SizedBox(width: 200, height: 40, child: ColoredBox(color: Colors.white)))
            else const SizedBox(width: 200, height: 40, child: ColoredBox(color: Colors.white)),
        ])));
      if (!rowFades) {
        list = ShaderMask(blendMode: BlendMode.dstIn, shaderCallback: (rect) =>
          const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
            colors: [Colors.transparent, Colors.white, Colors.white, Colors.transparent],
            stops: [0, .2, .8, 1]).createShader(rect), child: list);
      }
      return Directionality(textDirection: TextDirection.ltr, child: Center(
        child: RepaintBoundary(key: capture, child: SizedBox(width: 200, height: 200,
          child: list))));
    }
    Future<Uint8List> pixels() async {
      final boundary = capture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!
          .buffer.asUint8List();
      image.dispose(); return bytes;
    }
    for (final offset in [0.0, 73.0]) {
      await tester.pumpWidget(view(false)); scroll.jumpTo(offset); await tester.pump();
      final original = (await tester.runAsync(pixels))!;
      await tester.pumpWidget(view(true)); scroll.jumpTo(offset); await tester.pump();
      final rows = (await tester.runAsync(pixels))!;
      for (final y in [0, 10, 20, 39, 60, 100, 160, 180, 190, 199]) {
        final alpha = (y * 200 + 100) * 4 + 3;
        expect(rows[alpha], closeTo(original[alpha], 1), reason: 'y=$y offset=$offset');
      }
    }
    await tester.pumpWidget(const SizedBox()); scroll.dispose();
  });
}
