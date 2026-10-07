import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// 封面自动取色（对齐原项目：按像素 alpha 与饱和度加权的直方图量化）。
///
/// 原项目核心权重公式：`pixelWeight = alpha * (1 + saturation / 96)`，
/// 即越不透明、越鲜艳的像素对主色贡献越大；这里在 Dart 侧等价实现：
/// 1. 把封面解码并缩放到 48×48（足够稳且很快）
/// 2. 以 RGB 各 4bit（16×16×16）量化分桶，按权重累加
/// 3. 取权重最高的桶求加权平均色
/// 4. 过暗 / 过灰的结果做提亮与增艳，保证能当强调色用
class CoverAccent {
  CoverAccent._();

  static final Map<String, Color> _cache = {};

  /// 从封面文件提取强调色；失败返回 null。结果按路径缓存。
  static Future<Color?> fromFile(String path) async {
    final cached = _cache[path];
    if (cached != null) return cached;
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      final color = await fromBytes(bytes);
      if (color != null) _cache[path] = color;
      return color;
    } catch (e) {
      debugPrint('[CoverAccent] 取色失败：$e');
      return null;
    }
  }

  static Future<Color?> fromBytes(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: 48,
      targetHeight: 48,
    );
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
    frame.image.dispose();
    codec.dispose();
    if (data == null) return null;

    final pixels = data.buffer.asUint8List();
    final weights = <int, double>{};
    final sums = <int, List<double>>{};

    for (var i = 0; i + 3 < pixels.length; i += 4) {
      final r = pixels[i], g = pixels[i + 1], b = pixels[i + 2], a = pixels[i + 3];
      if (a < 24) continue;

      final hsl = HSLColor.fromColor(Color.fromARGB(255, r, g, b));
      // 近黑 / 近白 的像素几乎不携带色彩信息，直接跳过
      if (hsl.lightness < 0.08 || hsl.lightness > 0.94) continue;

      // 原项目：alpha * (1 + saturation / 96)，saturation 为 0–100
      final weight = (a / 255) * (1 + (hsl.saturation * 100) / 96);
      final key = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4);
      weights[key] = (weights[key] ?? 0) + weight;
      final sum = sums.putIfAbsent(key, () => [0, 0, 0]);
      sum[0] += r * weight;
      sum[1] += g * weight;
      sum[2] += b * weight;
    }
    if (weights.isEmpty) return null;

    var bestKey = weights.keys.first;
    var bestWeight = 0.0;
    weights.forEach((k, w) {
      if (w > bestWeight) {
        bestWeight = w;
        bestKey = k;
      }
    });

    final sum = sums[bestKey]!;
    final color = Color.fromARGB(
      255,
      (sum[0] / bestWeight).round().clamp(0, 255),
      (sum[1] / bestWeight).round().clamp(0, 255),
      (sum[2] / bestWeight).round().clamp(0, 255),
    );
    return _makeUsable(color);
  }

  /// 保证取出的颜色可以作为 M3 种子色：饱和度 ≥ 0.32，明度落在 0.34–0.70
  static Color _makeUsable(Color color) {
    var hsl = HSLColor.fromColor(color);
    if (hsl.saturation < 0.32) hsl = hsl.withSaturation(0.32);
    if (hsl.lightness < 0.34) hsl = hsl.withLightness(0.34);
    if (hsl.lightness > 0.70) hsl = hsl.withLightness(0.70);
    return hsl.toColor();
  }

  static void clearCache() => _cache.clear();
}
