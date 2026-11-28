import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:still/audio/player_service.dart';
import 'package:still/services/lyrics_service.dart';
import 'package:still/services/settings_service.dart';
import 'package:still/ui/now_playing/cover_layer.dart';
import 'package:still/ui/now_playing/now_playing_controller.dart';
import 'package:still/ui/widgets/hud_visibility.dart';

void main() {
  testWidgets('shared cover survives overlay insertion and reverses continuously', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsService.create();
    settings.lyricsLayout = LyricsLayout.cover;
    final np = NowPlayingController(settings);
    final player = PlayerService(settings, LyricsService());
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<NowPlayingController>.value(value: np),
        ChangeNotifierProvider<PlayerService>.value(value: player),
      ],
      child: MaterialApp(home: Scaffold(body: Consumer<NowPlayingController>(
        builder: (_, controller, __) {
          controller.syncShellSize(const Size(800, 600));
          return Stack(children: [
            const Positioned.fill(key: ValueKey('shell-content'), child: SizedBox()),
            if (controller.isOpen)
              const Positioned.fill(key: ValueKey('fullscreen-lyrics'), child: SizedBox()),
            const Positioned(key: ValueKey('shell-footer'), bottom: 0,
                child: SizedBox(width: 100, height: 94)),
            const CoverLayer(key: ValueKey('shared-cover')),
          ]);
        },
      ))),
    ));
    final cover = find.byType(CoverLayer);
    final state = tester.state(cover);
    Rect rect() => tester.getRect(find.descendant(of: cover,
        matching: find.byType(GestureDetector)).first);
    final start = rect();
    np.open();
    await tester.pump();
    expect(tester.state(cover), same(state));
    await tester.pump(); // Start the post-frame cover animation clock.
    await tester.pump(const Duration(milliseconds: 100));
    final midway = rect();
    expect(midway.width, greaterThan(start.width));
    expect(midway.width, lessThan(np.placement.rect.width));
    expect(np.footerVacancy.value, inExclusiveRange(0, 1));
    np.close();
    await tester.pump();
    expect(rect().width, closeTo(midway.width, 0.01));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(rect().width, lessThan(midway.width));
    await tester.pumpAndSettle();
    expect(rect().width, start.width);
    expect(np.footerVacancy.value, 0);
    np.setLayout(LyricsLayout.lyrics);
    np.open();
    await tester.pumpAndSettle();
    expect(np.footerVacancy.value, 0);
    await tester.pumpWidget(const SizedBox());
    np.dispose();
  });

  testWidgets('hidden HUD keeps state/layout but disables hit testing', (tester) async {
    var taps = 0;
    Widget view(bool visible) => MaterialApp(home: Center(child: HudVisibility(
      visible: visible,
      child: GestureDetector(onTap: () => taps++,
          child: const SizedBox(width: 100, height: 100, child: Text('HUD'))),
    )));
    await tester.pumpWidget(view(true));
    await tester.tap(find.text('HUD'));
    expect(taps, 1);
    await tester.pumpWidget(view(false));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.text('HUD')), const Size(100, 100));
    expect(tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity, 0);
    expect(tester.widget<IgnorePointer>(find.descendant(
      of: find.byType(HudVisibility), matching: find.byType(IgnorePointer)).first).ignoring, isTrue);
    await tester.pumpWidget(view(true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('HUD'));
    expect(taps, 2);
  });
}
