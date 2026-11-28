import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:still/ui/widgets/cover_art.dart';

void main() {
  testWidgets('cover hero flies between route bounds and reverses', (
    tester,
  ) async {
    final navKey = GlobalKey<NavigatorState>();
    final heroController = HeroController();

    await tester.pumpWidget(
      MaterialApp(
        home: Navigator(
          key: navKey,
          observers: [heroController],
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              body: Center(
                child: const CoverArt(
                  path: null,
                  size: 48,
                  radius: 8,
                  heroTag: 'cover:album:test',
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final source = find.byType(Hero);
    final sourceRect = tester.getRect(source);
    navKey.currentState!.push<void>(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 400),
        reverseTransitionDuration: const Duration(milliseconds: 400),
        pageBuilder: (_, __, ___) => const Scaffold(
          body: Center(
            child: CoverArt(
              path: null,
              size: 180,
              radius: 24,
              heroTag: 'cover:album:test',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(FadeTransition), findsWidgets);

    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(Hero), findsOneWidget);
    navKey.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getRect(find.byType(Hero)).width, sourceRect.width);
  });
}
