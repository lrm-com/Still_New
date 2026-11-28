import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:still/ui/now_playing/cover_blur.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('blur-cache eviction preserves consumer-owned image handles', () async {
    final dir = await Directory.systemTemp.createTemp('still_blur_');
    try {
      final file = await File('assets/tray.png').copy('${dir.path}/cover.png');
      final first = await CoverBlurCache.load(file.path, width: 16, sigma: 0);
      expect(first, isNotNull);
      final second = await CoverBlurCache.load(file.path, width: 16, sigma: 0);
      expect(identical(first, second), isFalse);
      second!.dispose();
      for (final width in [32, 48, 64, 80, 96]) {
        (await CoverBlurCache.load(
          file.path,
          width: width,
          sigma: 0,
        ))!.dispose();
      }
      expect(CoverBlurCache.peek(file.path, width: 16, sigma: 0), isNull);
      await Future<void>.delayed(Duration.zero);
      expect(first!.debugGetOpenHandleStackTraces(), hasLength(1));
      first.clone().dispose();
      first.dispose();
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
