import 'dart:io' show Platform;

/// Temporary, opt-in rendering probes. Production defaults stay unchanged.
class PerformanceDiagnostics {
  PerformanceDiagnostics._();

  /// Bypass only the non-solid lyric viewport ShaderMask for a GPU A/B test.
  static bool get disableLyricsEdgeMask =>
      Platform.isWindows &&
      Platform.environment['STILL_TEST_DISABLE_LYRICS_EDGE_MASK'] == '1';
}
