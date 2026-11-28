import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../audio/audio_engine.dart';
import '../../services/settings_service.dart';

/// 频谱可视化。只绘制引擎返回的真实 FFT 数据；不支持／数据不可用时
/// 保持静止，不用包络或随机值伪造频谱。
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
    with WidgetsBindingObserver {
  Timer? _timer;
  void Function()? _releaseSpectrum;
  bool _tickerEnabled = true;
  bool _appVisible = true;
  late Float64List _values = Float64List(widget.bars);
  late Float64List _peaks = Float64List(widget.bars);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _appVisible =
        state != AppLifecycleState.hidden &&
        state != AppLifecycleState.paused &&
        state != AppLifecycleState.detached;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.of(context);
    _syncTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appVisible =
        state != AppLifecycleState.hidden &&
        state != AppLifecycleState.paused &&
        state != AppLifecycleState.detached;
    _syncTimer();
  }

  void _syncTimer() {
    final shouldSample =
        _tickerEnabled &&
        _appVisible &&
        widget.engine.supportsSpectrum &&
        widget.playing;
    if (shouldSample) {
      final engine = widget.engine;
      if (_releaseSpectrum == null && engine is SpectrumDemand) {
        _releaseSpectrum = (engine as SpectrumDemand).acquireSpectrum();
      }
      _timer ??= Timer.periodic(
        const Duration(milliseconds: 33),
        (_) => _onTick(),
      );
    } else {
      _timer?.cancel();
      _timer = null;
      _releaseSpectrum?.call();
      _releaseSpectrum = null;
    }
  }

  @override
  void didUpdateWidget(covariant SpectrumView old) {
    super.didUpdateWidget(old);
    if (old.engine != widget.engine) {
      _releaseSpectrum?.call();
      _releaseSpectrum = null;
    }
    if (old.bars != widget.bars || !widget.playing) {
      _values = Float64List(widget.bars);
      _peaks = Float64List(widget.bars);
    }
    _syncTimer();
  }

  void _onTick() {
    final real = widget.engine.readSpectrum(widget.bars);
    final next = Float64List(widget.bars);
    if (real != null && real.length == widget.bars) {
      for (var i = 0; i < widget.bars; i++) {
        final target = real[i].clamp(0.0, 1.0).toDouble();
        final prev = _values[i];
        next[i] = target > prev
            ? prev + (target - prev) * 0.5
            : prev + (target - prev) * widget.smoothing;
        _peaks[i] = math.max(next[i], _peaks[i] - 0.012);
      }
    } else {
      // MpvKit首帧~/暂停间隙 readSpectrum 可能为 null。
      // 原先直接清零→画 2px 矩形“假空白”，改为指数衰减保留上一帧，
      // 视觉上平滑淡出，避免间歇性空白。
      for (var i = 0; i < widget.bars; i++) {
        next[i] = _values[i] * 0.88;
        _peaks[i] = math.max(0, _peaks[i] - 0.02);
      }
    }
    _values = next;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _timer?.cancel();
    _releaseSpectrum?.call();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      // 每帧 setState 的 CustomPaint 必须自成一层，否则会把整窗（背景 / 列表 /
      // 歌词）一起标脏，4K 下相当于每帧重画 800 万像素。
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _SpectrumPainter(
            values: _values,
            peaks: widget.peakHold ? _peaks : null,
            color: widget.color ?? Theme.of(context).colorScheme.primary,
            style: widget.style,
          ),
          size: Size.infinite,
        ),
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
          colors: [
            color.withValues(alpha: 0.95),
            color.withValues(alpha: 0.35),
          ],
        ).createShader(rect.outerRect);
      canvas.drawRRect(rect, paint);
      if (mirror) {
        final down = RRect.fromRectAndRadius(
          Rect.fromLTWH(x, baseline, w, h * 0.72),
          Radius.circular(w / 2),
        );
        canvas.drawRRect(down, Paint()..color = color.withValues(alpha: 0.18));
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
        final py = size.height - math.max(1.5, values[i - 1] * size.height);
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
          colors: [
            color.withValues(alpha: 0.35),
            color.withValues(alpha: 0.02),
          ],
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
