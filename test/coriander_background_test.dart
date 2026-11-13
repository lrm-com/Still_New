import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:still/ui/now_playing/cover_blur.dart';

void main() {
  testWidgets('Coriander comparison uses a small cover and full-area blur',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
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
    ));
    await tester.pumpAndSettle();

    final image = tester.widget<Image>(find.byType(Image));
    expect(image.cacheWidth, 48);
    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(tester.getSize(find.byType(BackdropFilter)), const Size(480, 360));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
  });
}
