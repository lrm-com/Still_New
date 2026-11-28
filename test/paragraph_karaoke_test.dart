import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:still/models/models.dart';
import 'package:still/ui/widgets/karaoke_text.dart';
import 'package:still/ui/widgets/paragraph_karaoke_text.dart';

void main() {
  testWidgets('clock reclips the text without rebuilding paragraph widgets', (tester) async {
    final clock = ValueNotifier(Duration.zero);
    const word = LyricWord(time: Duration.zero,
        endTime: Duration(seconds: 2), text: 'Hello');
    await tester.pumpWidget(MaterialApp(home: Center(child: ParagraphKaraokeText(
      text: 'Hello', words: const [word], clock: clock, lineStart: Duration.zero,
      style: const TextStyle(fontSize: 28), textAlign: TextAlign.left,
      playedColor: Colors.white, pendingColor: Colors.grey))));
    final paragraphs = tester.widgetList<Text>(find.text('Hello')).toList();
    final clip = tester.widget<ClipPath>(find.byType(ClipPath));
    clock.value = const Duration(seconds: 1); await tester.pump();
    expect(identical(clip, tester.widget<ClipPath>(find.byType(ClipPath))), isTrue);
    final after = tester.widgetList<Text>(find.text('Hello')).toList();
    expect(identical(paragraphs[0], after[0]), isTrue);
    expect(identical(paragraphs[1], after[1]), isTrue);
    final half = clip.clipper!.getClip(tester.getSize(find.byType(ClipPath))).getBounds().width;
    clock.value = const Duration(seconds: 2); await tester.pump();
    final full = clip.clipper!.getClip(tester.getSize(find.byType(ClipPath))).getBounds().width;
    expect(half, closeTo(full / 2, .1));
    await tester.pumpWidget(const SizedBox()); clock.dispose();
  });

  testWidgets('whole paragraph keeps exactly the same size and wrapping', (tester) async {
    const text = 'Little did I know Romeo you were throwing pebbles';
    const style = TextStyle(fontSize: 26, fontWeight: FontWeight.w700,
        height: 1.26, letterSpacing: 0.2);
    final line = LyricLine(time: Duration.zero, text: text,
        endTime: const Duration(seconds: 4));
    final words = KaraokeText.synthesizeWords(line);
    Widget build(bool active) => MaterialApp(home: Scaffold(
      body: Align(alignment: Alignment.topLeft, child: SizedBox(width: 150,
        child: active
            ? ParagraphKaraokeText(text: text, words: words,
                position: const Duration(seconds: 2), lineStart: Duration.zero,
                style: style, textAlign: TextAlign.left,
                pendingColor: Colors.grey, playedColor: Colors.white)
            : const Text(text, textAlign: TextAlign.left, style: style),
      )),
    ));
    await tester.pumpWidget(build(false));
    final plainSize = tester.getSize(find.text(text));
    expect(plainSize.height, greaterThan(40));
    await tester.pumpWidget(build(true));
    final highlightedSize = tester.getSize(find.byType(ParagraphKaraokeText));
    expect(highlightedSize.width, closeTo(plainSize.width, 0.01));
    expect(highlightedSize.height, closeTo(plainSize.height, 0.01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('sweep advances across a token without changing layout', (tester) async {
    const word = LyricWord(time: Duration.zero,
        endTime: Duration(seconds: 2), text: 'Hello');
    Widget build(Duration pos) => MaterialApp(home: Center(
      child: ParagraphKaraokeText(text: 'Hello', words: const [word],
        position: pos, lineStart: Duration.zero,
        style: const TextStyle(fontSize: 28), textAlign: TextAlign.left,
        playedColor: Colors.white, pendingColor: Colors.grey),
    ));
    await tester.pumpWidget(build(const Duration(seconds: 1)));
    final half = tester.widget<ClipPath>(find.byType(ClipPath)).clipper!
        .getClip(tester.getSize(find.byType(ClipPath))).getBounds().width;
    await tester.pumpWidget(build(const Duration(seconds: 2)));
    final full = tester.widget<ClipPath>(find.byType(ClipPath)).clipper!
        .getClip(tester.getSize(find.byType(ClipPath))).getBounds().width;
    expect(full, greaterThan(0));
    expect(half, closeTo(full / 2, 0.1));
    expect(tester.takeException(), isNull);
  });
}
