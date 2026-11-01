import 'dart:async';
import 'dart:typed_data';

import 'package:mpv_audio_kit/mpv_audio_kit.dart';

import 'audio_engine.dart';

/// 真 FFT 引擎（mpv_audio_kit 0.5.3，libmpv 0.41）。
///
/// 复用 `AudioEngine` 接口，供 `PlayerService` 无缝切换：
/// * 没装 `mpv_audio_kit` 原生库时由 `PlayerService` 回落到 `MediaKitEngine`
/// * `supportsSpectrum == true` 时 `readSpectrum` 返回 `frame.bands`（0..1）
///   否则返回 `null`，`SpectrumView` 自动占位
class MpvKitEngine implements AudioEngine {
  MpvKitEngine();

  late final Player _player;
  final _completed = StreamController<void>.broadcast();
  final _subs = <StreamSubscription>[];

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _playing = false;
  int _sampleRate = 44100;
  int _channels = 0;
  int _bitsPerSample = 0;
  String _codec = '';
  double _volume = 100;

  // 真 FFT 最后一帧（lazy：stream.fft 有监听才跑）
  FftFrame? _lastFft;

  @override
  Future<void> init() async {
    // 全局初始化（幂等，子 isolate 也要调）
    MpvAudioKit.ensureInitialized();
    _player = Player(
      configuration: const PlayerConfiguration(
        autoPlay: true,
        initialVolume: 100,
      ),
    );
    // 默认 64 段频谱，与 SpectrumView 的 56 段接近，需重采样时插值
    _player.setSpectrum(const SpectrumSettings(
      bandCount: 64,
      fftSize: 2048,
      emitInterval: Duration(milliseconds: 33),
      minDb: -100,
      maxDb: -30,
      attackSmoothing: 0.5,
      releaseSmoothing: 0.12,
      overlapFactor: 4,
    ));

    _subs
      ..add(_player.stream.position.listen((e) => _position = e))
      ..add(_player.stream.duration.listen((e) => _duration = e))
      ..add(_player.stream.playing.listen((e) => _playing = e))
      ..add(_player.stream.audioParams.listen((p) {
        final r = p.sampleRate;
        if (r != null && r > 0) _sampleRate = r;
        _channels = p.channelCount ?? 0;
        _bitsPerSample = _bitsForFormat(p.format);
        final codec = (p.codecName ?? p.codec ?? '').trim();
        if (codec.isNotEmpty) _codec = codec;
      }))
      // mpv_audio_kit 完成通过 completed 流（非 endFile）
      ..add(_player.stream.completed.listen((done) {
        if (done) _completed.add(null);
      }))
      // 真 FFT：有监听才跑，空闲自动停
      ..add(_player.stream.fft.listen((frame) {
        _lastFft = frame;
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
    if (_sampleRate <= 0 && _channels <= 0 && _bitsPerSample <= 0 && _codec.isEmpty) {
      return null;
    }
    return EngineAudioInfo(
      sampleRate: _sampleRate,
      channels: _channels,
      bitsPerSample: _bitsPerSample,
      codec: _codec,
    );
  }

  static int _bitsForFormat(Format? format) => switch (format) {
        Format.u8 || Format.u8Planar => 8,
        Format.s16 || Format.s16Planar => 16,
        Format.s32 || Format.s32Planar || Format.float32 || Format.float32Planar => 32,
        Format.s64 || Format.s64Planar || Format.float64 || Format.float64Planar => 64,
        _ => 0,
      };

  // ----------------------------- EQ -----------------------------
  @override
  bool get supportsEq => true;

  @override
  Future<void> applyEq({
    required bool enabled,
    required List<double> gains,
    required double preamp,
  }) async {
    if (!enabled) {
      try {
        await _player.setRawProperty('af', '');
      } catch (_) {}
      try {
        await _player.setVolume(_volume);
      } catch (_) {}
      return;
    }
    final chain = buildMpvAudioFilterChain(
        enabled: true, gains: gains, preamp: preamp);
    try {
      await _player.setRawProperty('af', chain);
    } catch (_) {}
  }

  // --------------------------- 频谱 ---------------------------
  @override
  bool get supportsSpectrum => true;

  @override
  Spectrum? readSpectrum(int bars) {
    final frame = _lastFft;
    if (frame == null) return null;
    if (!_playing) return null;
    final src = frame.bands;
    if (src.isEmpty) return null;
    if (src.length == bars) {
      // 直接拷贝，避免 Float32→Float64 精度损失外露
      return Float64List.fromList(src);
    }
    // 目标 bars 与 64 段不等时线性重采样（最近邻+插值）
    final out = Float64List(bars);
    for (var i = 0; i < bars; i++) {
      final pos = i * (src.length - 1) / (bars - 1);
      final lo = pos.floor();
      final hi = pos.ceil();
      final t = pos - lo;
      final v = src[lo] * (1 - t) + src[hi] * t;
      out[i] = v.clamp(0.0, 1.0).toDouble();
    }
    return out;
  }
}
