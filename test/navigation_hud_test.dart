import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:still/audio/player_service.dart';
import 'package:still/services/library_service.dart';
import 'package:still/services/lyrics_service.dart';
import 'package:still/services/settings_service.dart';
import 'package:still/ui/now_playing/fullscreen_lyrics.dart';
import 'package:still/ui/now_playing/now_playing_controller.dart';
import 'package:still/ui/pages/settings_page.dart';

void main() {
  testWidgets('settings use labeled Material rail and retain audio tab', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsService.create();
    final player = PlayerService(settings, LyricsService());
    final library = LibraryService();
    await tester.pumpWidget(MultiProvider(providers: [
      ChangeNotifierProvider<SettingsService>.value(value: settings),
      ChangeNotifierProvider<PlayerService>.value(value: player),
      ChangeNotifierProvider<LibraryService>.value(value: library),
    ], child: const MaterialApp(home: Scaffold(body: SettingsPage()))));
    final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
    expect(rail.labelType, NavigationRailLabelType.all);
    expect(rail.destinations.length, 4);
    expect(find.text('音频'), findsOneWidget);
    await tester.tap(find.text('关于'));
    await tester.pump();
    expect(tester.widget<NavigationRail>(find.byType(NavigationRail)).selectedIndex, 3);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    player.dispose();
    library.dispose();
    settings.dispose();
  });

  testWidgets('lyrics HUD uses Still_NEXT icons and mode controls remain clickable', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsService.create();
    settings.showSpectrum = false;
    settings.lyricHudHideDelayMs = 0;
    final player = PlayerService(settings, LyricsService());
    final np = NowPlayingController(settings);
    np.syncShellSize(const Size(800, 600));
    np.open();
    await tester.pumpWidget(MultiProvider(providers: [
      ChangeNotifierProvider<SettingsService>.value(value: settings),
      ChangeNotifierProvider<PlayerService>.value(value: player),
      ChangeNotifierProvider<NowPlayingController>.value(value: np),
    ], child: const MaterialApp(home: Scaffold(body: FullscreenLyrics()))));
    expect(find.byIcon(Icons.lyrics_outlined), findsWidgets);
    expect(find.byIcon(Icons.view_column_outlined), findsOneWidget);
    expect(find.byIcon(Icons.layers_outlined), findsOneWidget);
    expect(find.byIcon(Icons.translate), findsOneWidget);
    expect(find.byIcon(Icons.tune), findsOneWidget);
    await tester.tap(find.byTooltip('纯封面'));
    await tester.pump();
    expect(settings.lyricsLayout, LyricsLayout.cover);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    np.dispose();
    player.dispose();
    settings.dispose();
  });
}
