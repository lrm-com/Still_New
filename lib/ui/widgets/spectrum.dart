import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../audio/audio_engine.dart';
import '../../services/settings_service.dart';

/// 频谱可视化。
/// * 引擎支持 FFT（SoLoud）时读取真实数据；
/// * 否则退化为一条随播放状态律动的包络动画（调用方应在 UI 上标注）。
///
/// 样式 / 柱数 / 下落平滑 / 峰值保持均由设置页控制，调用方直接把
/// [SettingsService] 中的值传进来即可。
class SpectrumView extends StatefulWidget {
  const SpectrumView({
    super.key,
    required this.engine,
    required this.playing,
    this.bars = 48,
    this.height = 42,
    this.color,
    this.style = SpectrumStyle.bars,
    this.smoothing = 0.14,
    this.peakHold = true,
  });

  final AudioEngine engine;
  final bool playing;
  final int bars;
  final double height;
  final Color? color;
  final SpectrumStyle style;

  /// 下落速度系数（越小落得越慢）
  final double smoothing;

  /// 是否绘制峰值小帽
  final bool peakHold;

  @override
  State<SpectrumView> createState() => _SpectrumViewState();
}

class _SpectrumViewState extends State<SpectrumView>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  late Float64List _values = Float64List(widget.bars);
  late Float64List _peaks = Float64List(widget.bars);
  final math.Random _rng = math.Random();
  double _t = 0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void didUpdateWidget(covariant SpectrumView old) {
    super.didUpdateWidget(old);
    if (old.bars != widget.bars) {
      _values = Float64List(widget.bars);
      _peaks = Float64List(widget.bars);
    }
  }

  void _onTick(Duration elapsed) {
    _t = elapsed.inMilliseconds / 1000;
    final real = widget.engine.supportsSpectrum
        ? widget.engine.readSpectrum(widget.bars)
        : null;
    final next = Float64List(widget.bars);
    for (var i = 0; i < widget.bars; i++) {
      double target;
      if (real != null && real.length == widget.bars) {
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
      // 上升快、下降按平滑系数慢慢落
      final prev = _values[i];
      next[i] = target > prev
          ? prev + (target - prev) * 0.5
          : prev + (target - prev) * widget.smoothing;
      // 峰值小帽：跟随上冲，之后匀速下落
      _peaks[i] = math.max(next[i], _peaks[i] - 0.012);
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
          peaks: widget.peakHold ? _peaks : null,
          color: widget.color ?? Theme.of(context).colorScheme.primary,
          style: widget.style,
        ),
        size: Size.infinite,
      ),
    );
  }
}

class _SpectrumPainter extends CustomPainter {
  _SpectrumPainter({
    required this.values,
    required this.peaks,
    required this.color,
    required this.style,
  });

  final Float64List values;
  final Float64List? peaks;
  final Color color;
  final SpectrumStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    switch (style) {
      case SpectrumStyle.bars:
        _paintBars(canvas, size, baseline: size.height, maxH: size.height);
      case SpectrumStyle.mirror:
        final half = size.height / 2;
        _paintBars(canvas, size, baseline: half, maxH: half, mirror: true);
      case SpectrumStyle.line:
        _paintLine(canvas, size);
    }
  }

  void _paintBars(
    Canvas canvas,
    Size size, {
    required double baseline,
    required double maxH,
    bool mirror = false,
  }) {
    const gap = 2.0;
    final w = (size.width - gap * (values.length - 1)) / values.length;
    if (w <= 0) return;
    for (var i = 0; i < values.length; i++) {
      final h = math.max(2.0, values[i] * maxH);
      final x = i * (w + gap);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, baseline - h, w, h),
        Radius.circular(w / 2),
      );
      final paint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [color.withValues(alpha: 0.95), color.withValues(alpha: 0.35)],
        ).createShader(rect.outerRect);
      canvas.drawRRect(rect, paint);
      if (mirror) {
        final down = RRect.fromRectAndRadius(
          Rect.fromLTWH(x, baseline, w, h * 0.72),
          Radius.circular(w / 2),
        );
        canvas.drawRRect(
          down,
          Paint()..color = color.withValues(alpha: 0.18),
        );
      }
      final pk = peaks;
      if (pk != null && !mirror) {
        final py = baseline - math.max(2.0, pk[i] * maxH) - 3;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, py, w, 2.5),
            const Radius.circular(2),
          ),
          Paint()..color = color.withValues(alpha: 0.75),
        );
      }
    }
  }

  void _paintLine(Canvas canvas, Size size) {
    final path = Path();
    final fill = Path();
    final dx = size.width / math.max(1, values.length - 1);
    for (var i = 0; i < values.length; i++) {
      final x = i * dx;
      final y = size.height - math.max(1.5, values[i] * size.height);
      if (i == 0) {
        path.moveTo(x, y);
        fill.moveTo(x, size.height);
        fill.lineTo(x, y);
      } else {
        final px = (i - 1) * dx;
        final py =
            size.height - math.max(1.5, values[i - 1] * size.height);
        final cx = (px + x) / 2;
        path.cubicTo(cx, py, cx, y, x, y);
        fill.cubicTo(cx, py, cx, y, x, y);
      }
    }
    fill
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0.35), color.withValues(alpha: 0.02)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..color = color.withValues(alpha: 0.95),
    );
  }

  @override
  bool shouldRepaint(covariant _SpectrumPainter old) => true;
}
