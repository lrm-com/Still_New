import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:still/ui/widgets/playback_shortcuts.dart';

void main() {
  testWidgets('space toggles once, repeats/modifiers/text editing do not toggle', (tester) async {
    var toggles = 0;
    final input = TextEditingController();
    await tester.pumpWidget(MaterialApp(home: PlaybackShortcuts(
      onToggle: () => toggles++,
      child: Scaffold(body: Column(children: [
        const Focus(autofocus: true, child: Text('player')),
        TextField(controller: input),
      ])),
    )));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    expect(toggles, 1);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
    expect(toggles, 1);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(toggles, 1);
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(toggles, 1);
    await tester.enterText(find.byType(TextField), 'hello world');
    expect(input.text, 'hello world');
    await tester.pumpWidget(const SizedBox());
    input.dispose();
  });
}
