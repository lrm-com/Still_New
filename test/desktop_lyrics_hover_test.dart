import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:still/desktop_lyrics/desktop_lyrics_window.dart';
import 'package:still/desktop_lyrics/lyrics_channel.dart';

class _Channel implements LyricsChannel {
  final controller = StreamController<Map<String, dynamic>>.broadcast();
  @override
  Stream<Map<String, dynamic>> get updates => controller.stream;
  @override
  bool get ownsWindow => false;
  @override
  void send(String method, [dynamic args]) {}
}

void main() {
  testWidgets('unlocked hover shows panel during reveal and does not shift lyrics', (tester) async {
    final channel = _Channel();
    await tester.pumpWidget(DesktopLyricsWindow(channel: channel,
      initialState: const {'_kind': 'full', 'style': {'locked': false, 'panelOpacity': 0.32}}));
    await tester.pump();
    final stage = find.byType(DesktopLyricsStage);
    final before = tester.getRect(stage);
    final panel = find.byKey(const ValueKey('desktop-lyrics-panel'));
    Color panelColor() => (tester.widget<AnimatedContainer>(panel).decoration! as BoxDecoration).color!;
    expect(panelColor().alpha, 0);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(300, 200));
    await mouse.moveTo(const Offset(301, 201));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(panelColor().alpha, greaterThan(0));
    expect(tester.getRect(stage), before);
    await tester.pump(const Duration(seconds: 2));
    expect(panelColor().alpha, greaterThan(0));
    await mouse.moveTo(const Offset(-10, -10));
    await tester.pump();
    expect(panelColor().alpha, 0);
    expect(tester.getRect(stage), before);
    await mouse.removePointer();
    await tester.pumpWidget(const SizedBox());
    await channel.controller.close();
    expect(tester.takeException(), isNull);
  });
}
