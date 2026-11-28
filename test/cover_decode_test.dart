import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:still/core/cover_decode.dart';

void main() {
  test('cover sizes use stable bounded buckets and preserve aspect ratio', () {
    expect(coverDecodePixels(48, 1), 64);
    expect(coverDecodePixels(49, 1), 64);
    expect(coverDecodePixels(48, 2), 128);
    expect(coverDecodePixels(340, 1.5), 512);
    expect(coverDecodePixels(4000, 3), 1600);
    final provider = coverImageProvider('cover.png', 512) as ResizeImage;
    expect(provider.width, 512); expect(provider.height, 512);
    expect(provider.policy, ResizeImagePolicy.fit);
  });
}
