import 'dart:typed_data';

/// 10 段均衡器中心频率（Hz）—— 与 libmpv anequalizer 对齐
const kEqBands = <double>[31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];

/// 预设
/// 把 EQ 参数编译成 mpv `af` 属性字符串（纯函数，便于单测）。
///
/// * 关闭、或所有增益都在 ±0.05 dB 内且无前置增益 → 返回空串（等于拆掉滤镜链）
/// * 每个频段挂一条 FFmpeg `anequalizer`，左右声道各一条；带宽取 0.7×中心频率（下限 30Hz）
/// * 前置增益单独挂一条 `volume`
String buildMpvAudioFilterChain({
  required bool enabled,
  required List<double> gains,
  required double preamp,
}) {
  if (!enabled) return '';
  final filters = <String>[];
  for (var i = 0; i < kEqBands.length && i < gains.length; i++) {
    final g = gains[i];
    if (g.abs() < 0.05) continue;
    final f = kEqBands[i];
    final w = (f * 0.7 < 30 ? 30.0 : f * 0.7).toStringAsFixed(0);
    for (final c in const ['c0', 'c1']) {
      filters.add(
        '$c f=${f.toStringAsFixed(0)} w=$w g=${g.toStringAsFixed(2)} t=0',
      );
    }
  }
  final chain = <String>[];
  if (filters.isNotEmpty) chain.add('lavfi=[anequalizer=${filters.join('|')}]');
  if (preamp.abs() > 0.05) {
    chain.add('lavfi=[volume=${preamp.toStringAsFixed(2)}dB]');
  }
  return chain.join(',');
}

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

/// Optional capability: visible consumers lease FFT acquisition. This keeps
/// engines without FFT demand control compatible with the playback contract.
abstract interface class SpectrumDemand {
  void Function() acquireSpectrum();
}

/// 播放引擎当前解码流的技术参数。
/// 用于音轨信息页在文件探测失败时兜底（尤其是当前正在播放的歌）。
class EngineAudioInfo {
  const EngineAudioInfo({
    this.sampleRate = 0,
    this.channels = 0,
    this.bitsPerSample = 0,
    this.codec = '',
  });

  final int sampleRate;
  final int channels;
  final int bitsPerSample;
  final String codec;
}

/// 音频引擎接口。当前唯一后端是 libmpv：格式覆盖广，EQ 通过
/// `af=anequalizer` 实现。没有 FFT 数据时不得使用合成动画冒充频谱。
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

  /// 当前解码流参数（无音频/未就绪时为 null）
  EngineAudioInfo? get audioInfo;

  /// 均衡器
  bool get supportsEq;
  Future<void> applyEq({
    required bool enabled,
    required List<double> gains,
    required double preamp,
  });

  /// 频谱：返回 null 表示当前没有可用的真实 FFT 数据
  bool get supportsSpectrum;
  Spectrum? readSpectrum(int bars);
}
