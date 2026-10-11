import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../audio/audio_engine.dart';

/// 频谱可视化。
/// * 引擎支持 FFT（SoLoud）时读取真实数据；
/// * 否则退化为一条随播放状态律动的包络动画（并在 UI 上标注）。
class SpectrumView extends StatefulWidget {
  const SpectrumView({
    super.key,
    required this.engine,
    required this.playing,
    this.bars = 48,
    this.height = 42,
    this.color,
  });

  final AudioEngine engine;
  final bool playing;
  final int bars;
  final double height;
  final Color? color;

  @override
  State<SpectrumView> createState() => _SpectrumViewState();
}

class _SpectrumViewState extends State<SpectrumView>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  late Float64List _values = Float64List(widget.bars);
  final math.Random _rng = math.Random();
  double _t = 0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
  }

  void _onTick(Duration elapsed) {
    _t = elapsed.inMilliseconds / 1000;
    final real = widget.engine.supportsSpectrum
        ? widget.engine.readSpectrum(widget.bars)
        : null;
    final next = Float64List(widget.bars);
    for (var i = 0; i < widget.bars; i++) {
      double target;
      if (real != null) {
        target = real[i];
      } else if (widget.playing) {
        // 包络模拟：低频高、高频低，叠加噪声与正弦律动
        final base = math.pow(1 - i / widget.bars, 1.6).toDouble();
        final wave = 0.5 + 0.5 * math.sin(_t * 3 + i * 0.35);
        target = (base * (0.45 + 0.55 * wave) + _rng.nextDouble() * 0.12)
            .clamp(0.0, 1.0);
      } else {
        target = 0.03;
      }
      // 平滑：上升快，下降慢
      final prev = _values[i];
      next[i] = target > prev ? prev + (target - prev) * 0.5 : prev + (target - prev) * 0.14;
    }
    _values = next;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      child: CustomPaint(
        painter: _SpectrumPainter(
          values: _values,
          color: widget.color ?? Theme.of(context).colorScheme.primary,
        ),
        size: Size.infinite,
      ),
    );
  }
}

class _SpectrumPainter extends CustomPainter {
  _SpectrumPainter({required this.values, required this.color});

  final Float64List values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    const gap = 2.0;
    final w = (size.width - gap * (values.length - 1)) / values.length;
    for (var i = 0; i < values.length; i++) {
      final h = math.max(2.0, values[i] * size.height);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(i * (w + gap), size.height - h, w, h),
        Radius.circular(w / 2),
      );
      final paint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [color.withOpacity(0.95), color.withOpacity(0.35)],
        ).createShader(rect.outerRect);
      canvas.drawRRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SpectrumPainter old) => true;
}
