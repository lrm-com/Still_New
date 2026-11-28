import 'dart:async';
import 'dart:io' show Platform, ProcessInfo;

import 'package:flutter/painting.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/foundation.dart' show kDebugMode, kProfileMode;

import 'app_log.dart';

/// Opt-in, bounded frame/memory samples, usable in both debug and release.
class PerformanceDiagnostics {
  PerformanceDiagnostics._();

  /// Bypass only the non-solid lyric viewport ShaderMask for a GPU A/B test.
  static bool get disableLyricsEdgeMask =>
      Platform.isWindows &&
      Platform.environment['STILL_TEST_DISABLE_LYRICS_EDGE_MASK'] == '1';

  static Timer? _timer;
  static final _build = <int>[];
  static final _raster = <int>[];

  static void start() {
    if (_timer != null || Platform.environment['STILL_PERF_LOG'] != '1') return;
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _report());
    AppLog.write(
      '[perf] enabled: 5s samples; frame times in ms, memory in MiB',
    );
    AppLog.write(
      '[perf] executable=${Platform.resolvedExecutable} '
      'mode=${kDebugMode
          ? 'debug'
          : kProfileMode
          ? 'profile'
          : 'release'}',
    );
  }

  static void _onTimings(List<FrameTiming> frames) {
    for (final frame in frames) {
      if (_build.length >= 4096) break;
      _build.add(frame.buildDuration.inMicroseconds);
      _raster.add(frame.rasterDuration.inMicroseconds);
    }
  }

  static void _report() {
    final build = List<int>.of(_build)..sort();
    final raster = List<int>.of(_raster)..sort();
    _build.clear();
    _raster.clear();
    String percentile(List<int> values, double p) => values.isEmpty
        ? '0'
        : (values[((values.length - 1) * p).round()] / 1000).toStringAsFixed(2);
    final cache = PaintingBinding.instance.imageCache;
    AppLog.write(
      '[perf] frames=${build.length} '
      'build_p95=${percentile(build, .95)} build_max=${percentile(build, 1)} '
      'raster_p95=${percentile(raster, .95)} raster_max=${percentile(raster, 1)} '
      'build_over16ms=${build.where((us) => us > 16667).length} '
      'raster_over16ms=${raster.where((us) => us > 16667).length} '
      'rss=${(ProcessInfo.currentRss / 1048576).toStringAsFixed(1)} '
      'image_cache=${(cache.currentSizeBytes / 1048576).toStringAsFixed(1)} '
      'live_images=${cache.liveImageCount} pending_images=${cache.pendingImageCount}',
    );
  }

  static void stop() {
    if (_timer == null) return;
    _timer?.cancel();
    _timer = null;
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    _report();
  }
}
