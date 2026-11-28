import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:still/ui/now_playing/cover_blur.dart';

void main() {
  testWidgets(
    'Coriander comparison uses a pre-blurred cover without backdrop filtering',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 480,
                height: 360,
                child: const CorianderCoverBackground(
                  path: '/missing-test-cover.png',
                  fallbackColor: Colors.black,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(BlurredCoverBackground), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(
        tester
            .widget<BlurredCoverBackground>(find.byType(BlurredCoverBackground))
            .sigma,
        8.3,
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
    },
  );
}
