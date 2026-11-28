import 'dart:io';

import 'package:flutter/painting.dart';

/// Stable keys avoid a separate decoded image for every resize/animation frame.
int coverDecodePixels(double logicalSize, double devicePixelRatio) {
  final pixels = (logicalSize * devicePixelRatio).ceil();
  for (final bucket in const [64, 128, 256, 512, 1024, 1600]) {
    if (pixels <= bucket) return bucket;
  }
  return 1600;
}

ImageProvider coverImageProvider(String path, int pixels) => ResizeImage(
  FileImage(File(path)),
  width: pixels,
  height: pixels,
  policy: ResizeImagePolicy.fit,
);
