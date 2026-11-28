import 'dart:ui' show PointerDeviceKind, SemanticsFlag;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SemanticsNode;
import 'package:flutter_test/flutter_test.dart';
import 'package:still/ui/widgets/still_slider.dart';
import 'package:still/ui/widgets/native_slider_indicator.dart';

void _ignoreSliderValue(double value) {}

void main() {
  testWidgets('slider keeps semantics during a pushed route transition', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => const Scaffold(
                    body: Center(
                      child: SizedBox(
                        width: 300,
                        child: StillSlider(
                          value: 0.3,
                          label: '30%',
                          onChanged: _ignoreSliderValue,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              child: const Text('Open slider'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open slider'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    final node = tester.getSemantics(find.byType(Slider));
    final children = <SemanticsNode>[];
    node.visitChildren((child) {
      children.add(child);
      return true;
    });
    final sliderNode = children.singleWhere(
      (child) => child.getSemanticsData().hasFlag(SemanticsFlag.isSlider),
    );
    expect(sliderNode.getSemanticsData().value, '30%');
    semantics.dispose();
  });

  testWidgets(
    'hovering the handle shows its current value; track does not preview',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: StillSlider(value: 0.5, label: '50%', onChanged: (_) {}),
              ),
            ),
          ),
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      expect(find.byType(NativeSliderIndicator), findsNothing);
      final center = tester.getCenter(find.byType(StillSlider));
      await mouse.moveTo(center);
      await tester.pump();
      expect(find.byType(NativeSliderIndicator), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 90));
      final partial = tester
          .widget<NativeSliderIndicator>(find.byType(NativeSliderIndicator))
          .progress;
      expect(partial, greaterThan(0));
      expect(partial, lessThan(1));
      await tester.pumpAndSettle();
      await mouse.moveTo(center + const Offset(100, 0));
      await tester.pump();
      expect(
        find.byType(NativeSliderIndicator),
        findsOneWidget,
      ); // Kept alive for exit.
      await tester.pumpAndSettle();
      expect(find.byType(NativeSliderIndicator), findsNothing);
      await mouse.removePointer();
    },
  );

  testWidgets('EQ opt-out and disabled sliders never display hover bubbles', (
    tester,
  ) async {
    for (final disabled in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: StillSlider(
                  value: 0.5,
                  label: 'excluded',
                  showValueIndicator: disabled,
                  onChanged: disabled ? null : (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.byType(StillSlider)));
      await tester.pump();
      expect(find.byType(NativeSliderIndicator), findsNothing);
      await mouse.removePointer();
    }
  });
}
