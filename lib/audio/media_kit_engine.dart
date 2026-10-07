import 'dart:async';
import 'dart:math' as math;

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

    final filters = <String>[];
    for (var i = 0; i < kEqBands.length && i < gains.length; i++) {
      final g = gains[i];
      if (g.abs() < 0.05) continue;
      final f = kEqBands[i];
      final w = math.max(f * 0.7, 30).toStringAsFixed(0);
      // 立体声两个通道
      filters.add('c0 f=${f.toStringAsFixed(0)} w=$w g=${g.toStringAsFixed(2)} t=0');
      filters.add('c1 f=${f.toStringAsFixed(0)} w=$w g=${g.toStringAsFixed(2)} t=0');
    }

    final chain = <String>[];
    if (filters.isNotEmpty) {
      chain.add("lavfi=[anequalizer=${filters.join('|')}]");
    }
    if (preamp.abs() > 0.05) {
      chain.add('lavfi=[volume=${preamp.toStringAsFixed(2)}dB]');
    }
    await platform.setProperty('af', chain.join(','));
  }

  // ----------------------------------------------------------- 频谱 ----
  /// libmpv 不向外暴露 PCM / FFT 数据，这里返回 null，
  /// UI 会退化为「按音量包络驱动的律动条」。要真频谱请切换到 SoLoud 引擎。
  @override
  bool get supportsSpectrum => false;

  @override
  Spectrum? readSpectrum(int bars) => null;
}
