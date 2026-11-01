import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:still/ui/widgets/still_slider.dart';

void main() {
  testWidgets('hovering the handle shows its current value; track does not preview', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(
      child: SizedBox(width: 300, child: StillSlider(value: 0.5,
          label: '50%', onChanged: (_) {})),
    ))));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    expect(find.text('50%'), findsNothing);
    final center = tester.getCenter(find.byType(StillSlider));
    await mouse.moveTo(center);
    await tester.pump();
    expect(find.text('50%'), findsOneWidget);
    await mouse.moveTo(center + const Offset(100, 0));
    await tester.pump();
    expect(find.text('50%'), findsNothing);
    await mouse.removePointer();
  });

  testWidgets('EQ opt-out and disabled sliders never display hover bubbles', (tester) async {
    for (final disabled in [false, true]) {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(
        child: SizedBox(width: 300, child: StillSlider(value: 0.5,
          label: 'excluded', showValueIndicator: disabled,
          onChanged: disabled ? null : (_) {})),
      ))));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.byType(StillSlider)));
      await tester.pump();
      expect(find.text('excluded'), findsNothing);
      await mouse.removePointer();
    }
  });
}
