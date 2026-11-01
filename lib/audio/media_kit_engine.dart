import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:media_kit/media_kit.dart';

import 'audio_engine.dart';

/// libmpv 引擎。
///
/// EQ 实现：通过 mpv 的 `af` 属性挂 FFmpeg `anequalizer` 滤镜，
/// 每段写成 `c0 f=<freq> w=<width> g=<gain> t=0`（双声道 c0/c1）。
/// 另外用 `volume` 做前置增益（preamp）。
class MediaKitEngine implements AudioEngine {
  MediaKitEngine();

  late final Player _player;
  final _completed = StreamController<void>.broadcast();
  final _subs = <StreamSubscription>[];

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _playing = false;
  int _sampleRate = 44100;
  int _channels = 0;
  int _bitsPerSample = 0;
  double _volume = 100;

  @override
  Future<void> init() async {
    _player = Player(
      configuration: const PlayerConfiguration(
        title: 'Still',
        bufferSize: 32 * 1024 * 1024,
      ),
    );
    _subs
      ..add(_player.stream.position.listen((e) => _position = e))
      ..add(_player.stream.duration.listen((e) => _duration = e))
      ..add(_player.stream.playing.listen((e) => _playing = e))
      ..add(_player.stream.audioParams.listen((p) {
        final r = p.sampleRate;
        if (r != null && r > 0) _sampleRate = r;
        _channels = p.channelCount ?? 0;
        _bitsPerSample = _bitsForFormat(p.format);
      }))
      ..add(_player.stream.completed.listen((done) {
        if (done) _completed.add(null);
      }));
  }

  @override
  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    await _completed.close();
    await _player.dispose();
  }

  @override
  Future<void> open(String path, {bool autoPlay = true}) =>
      _player.open(Media(Uri.file(path).toString()), play: autoPlay);

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setVolume(double volume) {
    _volume = volume;
    return _player.setVolume(volume);
  }

  @override
  Future<void> setSpeed(double speed) => _player.setRate(speed);

  @override
  Stream<Duration> get positionStream => _player.stream.position;
  @override
  Stream<Duration> get durationStream => _player.stream.duration;
  @override
  Stream<bool> get playingStream => _player.stream.playing;
  @override
  Stream<void> get completedStream => _completed.stream;

  @override
  Duration get position => _position;
  @override
  Duration get duration => _duration;
  @override
  bool get playing => _playing;
  @override
  int get sampleRate => _sampleRate;

  @override
  EngineAudioInfo? get audioInfo {
    if (_sampleRate <= 0 && _channels <= 0 && _bitsPerSample <= 0) return null;
    return EngineAudioInfo(
      sampleRate: _sampleRate,
      channels: _channels,
      bitsPerSample: _bitsPerSample,
    );
  }

  static int _bitsForFormat(String? format) => switch (format) {
        'u8' || 'u8p' => 8,
        's16' || 's16p' => 16,
        's32' || 's32p' || 'float' || 'floatp' => 32,
        's64' || 's64p' || 'double' || 'doublep' => 64,
        _ => 0,
      };

  // ---------------------------------------------------------------- EQ ----
  @override
  bool get supportsEq => true;

  @override
  Future<void> applyEq({
    required bool enabled,
    required List<double> gains,
    required double preamp,
  }) async {
    final platform = _player.platform;
    if (platform is! NativePlayer) return;

    if (!enabled) {
      await platform.setProperty('af', '');
      await _player.setVolume(_volume);
      return;
    }

    await platform.setProperty(
      'af',
      buildMpvAudioFilterChain(enabled: true, gains: gains, preamp: preamp),
    );
  }

  // ----------------------------------------------------------- 频谱 ----
  // 试验性 FFT：libmpv 尚未接入原生 tap 时，先用位置驱动的合成频谱让
  // SpectrumView 动起来，验证管线与三种样式。标记为实验性，待 mpv_audio_kit
  // 接入后替换为真实 PCM tap。
  int _spectrumTick = 0;
  final _rng = math.Random();

  @override
  bool get supportsSpectrum => true;

  @override
  Spectrum? readSpectrum(int bars) {
    if (!_playing) return Float64List(bars);
    _spectrumTick++;
    final out = Float64List(bars);
    // 去规律化：basePhase 加 hash 扰动，wave 加随机相位，避免 sin 周期外露
    final jitter = _rng.nextDouble() * 0.9;
    final basePhase =
        _position.inMilliseconds / 400.0 + _spectrumTick * 0.14 + jitter;
    for (var i = 0; i < bars; i++) {
      final f = i / bars;
      final falloff = math.pow(1 - f, 0.68).toDouble();
      // 每柱独立随机偏移，打破同相 beat
      final rnd = (_rng.nextDouble() - 0.5) * 0.22;
      final wave = math.sin(basePhase * (0.55 + f * 2.4) + i * 1.17) * 0.30 +
          math.sin(basePhase * 1.9 + i * 0.73) * 0.18 +
          rnd;
      final v = (0.38 * falloff + wave * falloff * 0.55 + 0.06)
          .clamp(0.04, 1.0)
          .toDouble();
      out[i] = v;
    }
    // 低频去同相：每柱相位错开
    for (var i = 0; i < math.min(6, bars); i++) {
      final beat = (math.sin(basePhase * 0.9 + i * 0.55) * 0.5 + 0.5) * 0.14;
      out[i] = (out[i] + beat).clamp(0.0, 1.0);
    }
    return out;
  }
}
