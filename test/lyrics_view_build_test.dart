import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:still/audio/player_service.dart';
import 'package:still/models/models.dart';
import 'package:still/services/lyrics_service.dart';
import 'package:still/services/settings_service.dart';
import 'package:still/ui/now_playing/lyrics_view.dart';
import 'package:still/ui/widgets/lyric_edge_fade.dart';

class _LyricsPlayer extends PlayerService {
  _LyricsPlayer(SettingsService settings) : super(settings, LyricsService());
  @override
  LyricSource get lyrics => source;
  LyricSource source = LyricSource(id: 'sample', label: 'sample', kind: 'local', lines: [
    LyricLine(time: Duration.zero, text: 'Short line', translation: '短句',
      words: const [LyricWord(time: Duration.zero, endTime: Duration(seconds: 2), text: 'Short line')]),
  ]);
  @override
  bool get translationEnabled => true;
  @override
  bool get playing => true;
  @override
  Duration get position => const Duration(milliseconds: 500);
}

void main() {
  testWidgets('solid background avoids the full viewport feather mask', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsService.create();
    settings.lyricsBackgroundStyle = LyricsBackgroundStyle.solid;
    settings.lyricEdgeFeather = 0.1;
    final player = _LyricsPlayer(settings);
    await tester.pumpWidget(MultiProvider(providers: [
      ChangeNotifierProvider<SettingsService>.value(value: settings),
      ChangeNotifierProvider<PlayerService>.value(value: player),
    ], child: const MaterialApp(home: Scaffold(body: SizedBox(
      width: 600, height: 500, child: LyricsView())))));
    await tester.pump();
    expect(find.byType(ShaderMask), findsNothing);
    settings.lyricsBackgroundStyle = LyricsBackgroundStyle.gradient;
    await tester.pump();
    expect(find.byType(ShaderMask), findsNothing);
    expect(tester.widget<LyricEdgeFade>(find.byType(LyricEdgeFade)).amount, 0.1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    player.dispose();
    settings.dispose();
  });

  testWidgets('opening lyrics and changing offset/source does not setState during layout', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsService.create();
    final player = _LyricsPlayer(settings);
    await tester.pumpWidget(MultiProvider(providers: [
      ChangeNotifierProvider<SettingsService>.value(value: settings),
      ChangeNotifierProvider<PlayerService>.value(value: player),
    ], child: const MaterialApp(home: Scaffold(body: SizedBox(width: 600,
      height: 500, child: LyricsView())))));
    await tester.pump(const Duration(milliseconds: 20));
    expect(tester.takeException(), isNull);
    settings.lyricOffsetMs = 200;
    await tester.pump();
    expect(tester.takeException(), isNull);
    player.source = LyricSource(id: 'new', label: 'new', kind: 'local',
        lines: [LyricLine(time: Duration.zero, text: 'New line')]);
    player.notifyListeners();
    await tester.pump();
    expect(tester.takeException(), isNull);
    final text = find.text('New line');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(text));
    await tester.pump();
    final backgrounds = find.ancestor(of: text, matching: find.byType(DecoratedBox));
    expect(tester.getSize(backgrounds.first).width, lessThan(500));
    await mouse.removePointer();
    await tester.pumpWidget(const SizedBox());
  });
}
