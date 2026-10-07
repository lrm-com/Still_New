import 'dart:typed_data';

/// 10 段均衡器中心频率（Hz）—— 与 mpv anequalizer / SoLoud EQ 对齐
const kEqBands = <double>[31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];

/// 预设
const kEqPresets = <String, List<double>>{
  '关闭': [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  '流行': [-1, 0, 2, 4, 3, 1, -1, -1, 0, 1],
  '摇滚': [4, 3, 1, -1, -2, 0, 2, 3, 4, 4],
  '爵士': [3, 2, 1, 2, -1, -1, 0, 1, 2, 3],
  '古典': [4, 3, 2, 0, -1, -1, 0, 2, 3, 4],
  '人声': [-2, -1, 0, 2, 4, 4, 3, 1, 0, -1],
  '低音增强': [6, 5, 4, 2, 0, 0, 0, 0, 0, 0],
  '高音增强': [0, 0, 0, 0, 0, 1, 3, 4, 5, 6],
  '电子': [4, 3, 0, -2, -2, 0, 1, 2, 4, 5],
};

/// 频谱数据（0..1 的能量值）
typedef Spectrum = Float64List;

/// 统一的音频引擎抽象：
/// * [MediaKitEngine]  —— libmpv，格式覆盖最广，EQ 通过 `af=anequalizer` 实现，
///                        不提供 FFT（频谱降级为包络动画）
/// * [SoLoudEngine]    —— 提供真实 FFT 频谱与内建 EQ 滤镜
abstract class AudioEngine {
  Future<void> init();
  Future<void> dispose();

  Future<void> open(String path, {bool autoPlay = true});
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> seek(Duration position);

  /// 0..100
  Future<void> setVolume(double volume);
  Future<void> setSpeed(double speed);

  Stream<Duration> get positionStream;
  Stream<Duration> get durationStream;
  Stream<bool> get playingStream;
  Stream<void> get completedStream;

  Duration get position;
  Duration get duration;
  bool get playing;

  /// 采样率（UI 右下角显示）
  int get sampleRate;

  /// 均衡器
  bool get supportsEq;
  Future<void> applyEq({
    required bool enabled,
    required List<double> gains,
    required double preamp,
  });

  /// 频谱：返回 null 表示引擎不支持真实 FFT
  bool get supportsSpectrum;
  Spectrum? readSpectrum(int bars);
}
