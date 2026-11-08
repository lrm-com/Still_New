import 'dart:math' as math;

/// Shared by fullscreen and desktop lyrics. Transport samples discipline a
/// monotonic local clock; small errors change speed briefly, never jump back.
class LyricClock {
  LyricClock({int Function()? nowMicroseconds}) {
    final watch = Stopwatch()..start();
    _now = nowMicroseconds ?? () => watch.elapsedMicroseconds;
    _epoch = _now();
  }

  late final int Function() _now;
  late int _epoch;
  double _base = 0;
  double _correction = 0;
  double _rate = 1;
  bool _playing = false;
  bool _initialized = false;
  int _last = 0;
  static const int snapThresholdMs = 240;
  static const int correctionWindowMs = 500;

  int get positionMs {
    if (!_playing) return _last;
    final elapsed = math.max(0, (_now() - _epoch) / 1000);
    final fraction = (elapsed / correctionWindowMs).clamp(0.0, 1.0);
    final estimate = (_base + elapsed * _rate + _correction * fraction).round();
    _last = math.max(_last, estimate);
    return _last;
  }

  void sync({required int positionMs, required bool playing,
      required double rate, bool force = false}) {
    final current = this.positionMs;
    final error = positionMs - current;
    final snap = force || !_initialized || !playing || playing != _playing ||
        (rate - _rate).abs() > 0.0001 || error.abs() > snapThresholdMs;
    _base = snap ? positionMs.toDouble() : current.toDouble();
    // At most +/-50% temporary speed correction, even at slow playback rates.
    final limit = correctionWindowMs * rate * 0.5;
    _correction = snap ? 0 : error.clamp(-limit, limit).toDouble();
    _last = snap ? positionMs : current;
    _epoch = _now();
    _playing = playing;
    _rate = rate;
    _initialized = true;
  }
}
