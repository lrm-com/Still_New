import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// 预烘焙的封面模糊背景。
///
/// 为什么不再用 `ImageFiltered(ImageFilter.blur(...))`：
/// 那层模糊作用在**铺满整个窗口**的图层上（先 `BoxFit.cover` 放大，再按设备像素
/// 做可分离高斯），4K 窗口一次就是 800 万像素起步的多 pass 卷积；背景所在的
/// `RepaintBoundary` 一旦被别的动画连带重绘，模糊就会整块重算。
///
/// 这里的做法是把模糊**离线算一次**：
///   1. 解码时直接按 `width` 缩小（128px 左右），像素量降到千分之一；
///   2. 在小图上用一次 `PictureRecorder` + `ImageFilter.blur` 烘焙成新的 `ui.Image`；
///   3. 渲染期只做一次双线性/三线性放大，没有任何 runtime filter。
///
/// 缓存上限 4 张（128×128 ≈ 64KB），换歌只多一次几毫秒的离屏绘制。
class CoverBlurCache {
  CoverBlurCache._();

  static const int _maxEntries = 4;
  static final Map<String, ui.Image> _ready = <String, ui.Image>{};
  static final Map<String, Future<ui.Image?>> _pending =
      <String, Future<ui.Image?>>{};

  static String _key(String path, int width, double sigma) =>
      '$path|$width|${sigma.toStringAsFixed(2)}';

  /// 已经烘焙好的图（同步命中时避免一帧空白）。
  static ui.Image? peek(String? path, {int width = 128, double sigma = 6}) {
    if (path == null || path.isEmpty) return null;
    return _ready[_key(path, width, sigma)];
  }

  static Future<ui.Image?> load(
    String path, {
    int width = 128,
    double sigma = 6,
  }) {
    final key = _key(path, width, sigma);
    final cached = _ready[key];
    if (cached != null) return Future<ui.Image?>.value(cached);
    final pending = _pending[key];
    if (pending != null) return pending;

    final future = _bake(path, width: width, sigma: sigma);
    _pending[key] = future;
    return future.then((image) {
      _pending.remove(key);
      if (image != null) _put(key, image);
      return image;
    });
  }

  static void _put(String key, ui.Image image) {
    _ready[key] = image;
    while (_ready.length > _maxEntries) {
      final oldest = _ready.keys.first;
      if (oldest == key) break;
      // 只移除引用，不 dispose：还在 AnimatedSwitcher 里的旧背景可能仍然持有它。
      // ui.Image 带 NativeFinalizer，GC 之后原生内存会被释放。
      _ready.remove(oldest);
    }
  }

  static Future<ui.Image?> _bake(
    String path, {
    required int width,
    required double sigma,
  }) async {
    final file = File(path);
    if (!file.existsSync()) return null;

    ui.Image? decoded;
    try {
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: width);
      final frame = await codec.getNextFrame();
      decoded = frame.image;
      final w = decoded.width.toDouble();
      final h = decoded.height.toDouble();
      if (w < 1 || h < 1 || sigma <= 0.05) return decoded;

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final paint = Paint()
        ..filterQuality = FilterQuality.high
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: sigma,
          sigmaY: sigma,
          tileMode: TileMode.clamp,
        );
      canvas.drawImageRect(
        decoded,
        Rect.fromLTWH(0, 0, w, h),
        Rect.fromLTWH(0, 0, w, h),
        paint,
      );
      final picture = recorder.endRecording();
      final baked = await picture.toImage(decoded.width, decoded.height);
      picture.dispose();
      decoded.dispose();
      return baked;
    } catch (_) {
      // 解码/烘焙失败时退回「只缩小、不模糊」的图，背景仍然是柔和的。
      return decoded;
    }
  }
}

/// 全屏歌词的背景封面：异步取预烘焙图，取到之前保持上一张，避免闪白。
class BlurredCoverBackground extends StatefulWidget {
  const BlurredCoverBackground({
    super.key,
    required this.path,
    this.sigma = 6,
    this.fallbackColor,
  });

  final String? path;

  /// 烘焙时使用的模糊半径（作用在 128px 小图上，所以数值比设备像素小得多）。
  /// <= 0.05 表示不模糊，只缩小（用于「关闭封面模糊」）。
  final double sigma;
  final Color? fallbackColor;

  @override
  State<BlurredCoverBackground> createState() => _BlurredCoverBackgroundState();
}

class _BlurredCoverBackgroundState extends State<BlurredCoverBackground> {
  ui.Image? _image;
  int _token = 0;

  int get _width => widget.sigma > 0.05 ? 128 : 640;

  @override
  void initState() {
    super.initState();
    _image = CoverBlurCache.peek(widget.path,
        width: _width, sigma: widget.sigma);
    _load();
  }

  @override
  void didUpdateWidget(covariant BlurredCoverBackground old) {
    super.didUpdateWidget(old);
    if (old.path == widget.path && old.sigma == widget.sigma) return;
    _image = CoverBlurCache.peek(widget.path,
        width: _width, sigma: widget.sigma);
    _load();
  }

  Future<void> _load() async {
    final token = ++_token;
    final path = widget.path;
    if (path == null || path.isEmpty) {
      if (mounted) setState(() => _image = null);
      return;
    }
    final image = await CoverBlurCache.load(
      path,
      width: _width,
      sigma: widget.sigma,
    );
    if (!mounted || token != _token) return;
    if (image != null) setState(() => _image = image);
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    if (image == null) {
      return ColoredBox(color: widget.fallbackColor ?? Colors.transparent);
    }
    return RawImage(
      image: image,
      fit: BoxFit.cover,
      alignment: Alignment.center,
      // 源图只有 128px 宽、且已经糊过，双线性放大就够了；high（三次插值）
      // 在 4K 全屏上是纯粹的浪费。
      filterQuality: FilterQuality.medium,
    );
  }
}

/// Experimental renderer matching coriander_player's now-playing background:
/// a small cover stretched across the window, tinted for contrast, then a
/// full-window sigma-250 BackdropFilter. Keep this opt-in so the normal,
/// pre-baked background remains the default while GPU cost is compared.
class CorianderCoverBackground extends StatelessWidget {
  const CorianderCoverBackground({
    super.key,
    required this.path,
    required this.fallbackColor,
  });

  final String path;
  final Color fallbackColor;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.of(context).devicePixelRatio;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.file(
          File(path),
          fit: BoxFit.cover,
          cacheWidth: (48 * dpr).round().clamp(1, 1024).toInt(),
          filterQuality: FilterQuality.medium,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) => ColoredBox(color: fallbackColor),
        ),
        ColoredBox(color: dark ? Colors.black45 : Colors.white54),
        ClipRect(
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 250, sigmaY: 250),
            child: const ColoredBox(color: Colors.transparent),
          ),
        ),
      ],
    );
  }
}
