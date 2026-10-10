import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_soloud/flutter_soloud.dart';

import 'audio_engine.dart';

/// SoLoud 引擎：支持实时 FFT 频谱与内建 EQ。
/// 格式支持较 libmpv 窄（mp3 / wav / flac / ogg），适合需要可视化的场景。
class SoLoudEngine implements AudioEngine {
  final SoLoud _soloud = SoLoud.instance;

  AudioSource? _source;
  SoundHandle? _handle;
  Timer? _ticker;

  /// flutter_soloud 2.1.7 的频谱读取句柄（替代旧的 SoLoud.getFft()）
  AudioData? _audioData;

  final _position = StreamController<Duration>.broadcast();
  final _duration = StreamController<Duration>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final _completed = StreamController<void>.broadcast();

  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;
  bool _isPlaying = false;
  double _volume = 100;

  @override
  Future<void> init() async {
    await _soloud.init();
    _soloud.setVisualizationEnabled(true);
    _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
  }

  void _tick() {
    final h = _handle;
    if (h == null) return;
    try {
      final pos = _soloud.getPosition(h);
      _pos = pos;
      _position.add(pos);
      final valid = _soloud.getIsValidVoiceHandle(h);
      if (!valid && _isPlaying) {
        _isPlaying = false;
        _playing.add(false);
        _completed.add(null);
      }
    } catch (_) {}
  }

  @override
  Future<void> dispose() async {
    _ticker?.cancel();
    _audioData?.dispose();
    _audioData = null;
    await _position.close();
    await _duration.close();
    await _playing.close();
    await _completed.close();
    _soloud.deinit();
  }

  @override
  Future<void> open(String path, {bool autoPlay = true}) async {
    if (_source != null) {
      await _soloud.disposeSource(_source!);
      _source = null;
    }
    _source = await _soloud.loadFile(path);
    _dur = _soloud.getLength(_source!);
    _duration.add(_dur);
    _handle = await _soloud.play(_source!, volume: _volume / 100, paused: !autoPlay);
    _isPlaying = autoPlay;
    _playing.add(_isPlaying);
  }

  @override
  Future<void> play() async {
    final h = _handle;
    if (h == null) return;
    _soloud.setPause(h, false);
    _isPlaying = true;
    _playing.add(true);
  }

  @override
  Future<void> pause() async {
    final h = _handle;
    if (h == null) return;
    _soloud.setPause(h, true);
    _isPlaying = false;
    _playing.add(false);
  }

  @override
  Future<void> stop() async {
    final h = _handle;
    if (h != null) await _soloud.stop(h);
    _isPlaying = false;
    _playing.add(false);
  }

  @override
  Future<void> seek(Duration position) async {
    final h = _handle;
    if (h == null) return;
    _soloud.seek(h, position);
    _pos = position;
    _position.add(position);
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume;
    final h = _handle;
    if (h != null) _soloud.setVolume(h, volume / 100);
  }

  @override
  Future<void> setSpeed(double speed) async {
    final h = _handle;
    if (h != null) _soloud.setRelativePlaySpeed(h, speed);
  }

  @override
  Stream<Duration> get positionStream => _position.stream;
  @override
  Stream<Duration> get durationStream => _duration.stream;
  @override
  Stream<bool> get playingStream => _playing.stream;
  @override
  Stream<void> get completedStream => _completed.stream;

  @override
  Duration get position => _pos;
  @override
  Duration get duration => _dur;
  @override
  bool get playing => _isPlaying;
  @override
  int get sampleRate => 44100;

  @override
  bool get supportsEq => true;

  @override
  Future<void> applyEq({
    required bool enabled,
    required List<double> gains,
    required double preamp,
  }) async {
    try {
      final eq = _soloud.filters.equalizerFilter;
      if (!enabled) {
        if (eq.isActive) eq.deactivate();
        return;
      }
      if (!eq.isActive) eq.activate();
      // flutter_soloud 2.1.7：8 段固定 band1..band8（不再有 queryBand(i)）
      // SoLoud 的 band 增益范围 0..4，1 为原始
      double toBand(int i) => (1 + gains[i + 1] / 12).clamp(0.0, 4.0);
      eq.band1.value = toBand(0);
      eq.band2.value = toBand(1);
      eq.band3.value = toBand(2);
      eq.band4.value = toBand(3);
      eq.band5.value = toBand(4);
      eq.band6.value = toBand(5);
      eq.band7.value = toBand(6);
      eq.band8.value = toBand(7);
    } catch (e) {
      debugPrint('[SoLoud] eq failed: $e');
    }
  }

  @override
  bool get supportsSpectrum => true;

  @override
  Spectrum? readSpectrum(int bars) {
    try {
      // flutter_soloud 2.1.7：getFft() 已移除，改为 AudioData + getLinearFft()
      final audioData = _audioData ??= AudioData(GetSamplesKind.linear);
      audioData.updateSamples();
      const bins = 256;
      final fft = Float64List(bins);
      for (var i = 0; i < bins; i++) {
        fft[i] = audioData.getLinearFft(SampleLinear(i)).clamp(0.0, 1.0);
      }
      final out = Float64List(bars);
      // 对数分桶，低频分辨率更高
      for (var i = 0; i < bars; i++) {
        final start = (math.pow(bins, i / bars) - 1).floor().clamp(0, bins - 1);
        final end = (math.pow(bins, (i + 1) / bars) - 1).ceil().clamp(start + 1, bins);
        var sum = 0.0;
        for (var j = start; j < end; j++) {
          sum += fft[j];
        }
        out[i] = (sum / (end - start)).clamp(0.0, 1.0);
      }
      return out;
    } catch (_) {
      return null;
    }
  }
}
