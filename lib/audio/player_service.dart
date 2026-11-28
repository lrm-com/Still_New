import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Icons, IconData;
import 'package:path/path.dart' as p;

import '../core/cover_accent.dart';
import '../models/models.dart';
import '../services/lyrics_service.dart';
import '../services/settings_service.dart';
import 'audio_engine.dart';
import 'mpv_kit_engine.dart';

/// 播放模式（对齐原项目 PlayMode）
enum PlayMode {
  sequential('顺序播放', Icons.trending_flat_rounded),
  listLoop('列表循环', Icons.repeat_rounded),
  singleLoop('单曲循环', Icons.repeat_one_rounded),
  shuffle('随机播放', Icons.shuffle_rounded);

  const PlayMode(this.label, this.icon);
  final String label;
  final IconData icon;
}

class PlayerService extends ChangeNotifier {
  PlayerService(
    this._settings,
    this._lyricsService, {
    AudioEngine Function()? engineFactory,
  }) : _engineFactory = engineFactory ?? MpvKitEngine.new;

  final SettingsService _settings;
  final LyricsService _lyricsService;
  final AudioEngine Function() _engineFactory;
  bool _closing = false;
  bool _disposed = false;
  Future<void>? _initialization;
  Future<void>? _shutdown;
  Future<void> _commands = Future<void>.value();

  bool get isShuttingDown => _closing;

  Future<void> _command(Future<void> Function(AudioEngine) action) {
    if (_closing) return Future<void>.value();
    final result = _commands.then((_) async {
      final engine = _engine;
      if (_closing || engine == null) return;
      await action(engine);
    });
    // A failed command must not poison the next command or shutdown barrier.
    _commands = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return result;
  }

  @override
  void notifyListeners() {
    if (!_closing && !_disposed) super.notifyListeners();
  }

  AudioEngine? _engine;
  AudioEngine get engine => _engine!;

  final List<Song> _queue = [];
  List<int> _shuffleOrder = [];
  int _index = -1;

  Song? _current;
  List<LyricSource> _lyricSources = const [];
  LyricSource _lyrics = LyricSource.none;
  int _lyricIndex = -1;

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _playing = false;
  late PlayMode _mode = PlayMode.values[_settings.playMode.clamp(0, 3)];

  final _subs = <StreamSubscription>[];
  final ValueNotifier<LyricLine?> currentLine = ValueNotifier(null);

  /// 高频位置信号：进度条/频谱用它，不走 notifyListeners，避免全树重建
  final ValueNotifier<Duration> positionNotifier = ValueNotifier(Duration.zero);
  final ValueNotifier<double> progressNotifier = ValueNotifier(0.0);

  // ----------------------------------------------------------------- getter
  List<Song> get queue => List.unmodifiable(_queue);
  int get queueIndex => _index;
  Song? get current => _current;

  List<LyricSource> get lyricSources => _lyricSources;
  LyricSource get lyrics => _lyrics;
  bool get hasLyrics => _lyrics.lines.isNotEmpty;
  bool get hasLyricSources => _lyricSources.isNotEmpty;
  bool get hasTranslation => _lyrics.hasTranslation;

  /// 底栏/全屏翻译按钮的实际状态：没有翻译时恒为 false（按钮变灰）
  bool get translationEnabled =>
      hasTranslation && _settings.translationPreference;

  int get lyricIndex => _lyricIndex;
  Duration get position => _position;
  Duration get duration => _duration == Duration.zero
      ? (_current?.duration ?? Duration.zero)
      : _duration;
  bool get playing => _playing;
  PlayMode get mode => _mode;
  int get sampleRate => (_current?.sampleRate ?? 0) > 0
      ? _current!.sampleRate
      : (_engine?.sampleRate ?? 0);

  /// 当前解码流的位深/声道/编码兜底（文件探测失败时音轨页使用）。
  EngineAudioInfo? get engineAudioInfo =>
      _current == null ? null : _engine?.audioInfo;

  /// 带偏移后的歌词时间
  Duration get lyricPosition =>
      _position + Duration(milliseconds: _settings.lyricOffsetMs);

  double get progress {
    final d = duration.inMilliseconds;
    return d <= 0
        ? 0.0
        : (_position.inMilliseconds / d).clamp(0.0, 1.0).toDouble();
  }

  // ------------------------------------------------------------------ init
  Future<void> init() => _initialization ??= _bindEngine();

  Future<void> _bindEngine() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    await _engine?.dispose();

    if (_closing) return;
    final engine = _engineFactory();
    try {
      await engine.init();
      _engine = engine;
    } catch (e) {
      try {
        await engine.dispose();
      } catch (_) {
        // Initialization may fail before the native player has been created.
      }
      rethrow;
    }
    if (_closing) return;
    await _command((e) => e.setVolume(_settings.muted ? 0 : _settings.volume));
    await _command((e) => e.setSpeed(_settings.playbackRate));
    await applyEq();
    if (_closing) return;

    _subs
      ..add(_engine!.positionStream.listen(_onPosition))
      ..add(
        _engine!.durationStream.listen((d) {
          if (_closing) return;
          _duration = d;
          notifyListeners();
        }),
      )
      ..add(
        _engine!.playingStream.listen((p) {
          if (_closing) return;
          _playing = p;
          notifyListeners();
        }),
      )
      ..add(_engine!.completedStream.listen((_) => _onCompleted()));
  }

  void _onPosition(Duration p) {
    if (_closing) return;
    _position = p;
    positionNotifier.value = p;
    final dMs = duration.inMilliseconds;
    progressNotifier.value = dMs <= 0
        ? 0.0
        : (p.inMilliseconds / dMs).clamp(0.0, 1.0).toDouble();
    final idx = _lyrics.indexAt(lyricPosition);
    if (idx != _lyricIndex) {
      _lyricIndex = idx;
      currentLine.value = idx >= 0 && idx < _lyrics.lines.length
          ? _lyrics.lines[idx]
          : null;
    }
    // 位置本身不 notify，进度条/频谱走 positionNotifier/progressNotifier，避免全屏歌词每 100ms 全重建
  }

  Future<void> _onCompleted() async {
    if (_closing) return;
    switch (_mode) {
      case PlayMode.singleLoop:
        await seek(Duration.zero);
        await _command((e) => e.play());
      case PlayMode.sequential:
        if (_index + 1 < _queue.length) {
          await _playAt(_index + 1);
        } else {
          await stop();
        }
      case PlayMode.listLoop:
      case PlayMode.shuffle:
        await next(auto: true);
    }
  }

  // --------------------------------------------------------------- 播放控制
  Future<void> playQueue(
    List<Song> songs, {
    int startIndex = 0,
    bool shuffle = false,
  }) async {
    if (_closing || songs.isEmpty) return;
    _queue
      ..clear()
      ..addAll(songs);
    if (shuffle) setMode(PlayMode.shuffle);
    _regenerateShuffle(startIndex);
    await _playAt(startIndex);
  }

  Future<void> playSong(Song song, {List<Song>? context}) async {
    final list = context ?? [song];
    final target = p.normalize(song.path).toLowerCase();
    final idx = list.indexWhere(
      (e) => p.normalize(e.path).toLowerCase() == target,
    );
    await playQueue(list, startIndex: idx < 0 ? 0 : idx);
  }

  /// 每次切歌自增；异步任务（开流 / 载歌词 / 取色）回来后比对它，
  /// 过期的结果直接丢弃，否则快速连续切歌会把上一首的歌词贴到当前歌上。
  int _playToken = 0;

  Future<void> _playAt(int index) async {
    if (_closing || index < 0 || index >= _queue.length) return;
    final token = ++_playToken;
    _index = index;
    _current = _queue[index];
    _position = Duration.zero;
    positionNotifier.value = Duration.zero;
    progressNotifier.value = 0.0;
    _duration = _current!.duration;
    _lyrics = LyricSource.none;
    _lyricSources = const [];
    _lyricIndex = -1;
    currentLine.value = null;
    notifyListeners();

    try {
      final path = _current!.path;
      await _command((e) async {
        if (token != _playToken) return;
        await e.open(path);
      });
    } catch (_) {
      if (token != _playToken) return;
      // 打开失败（文件占用/不支持编码）时保持可点，避免“点不动”假象
      return;
    }
    if (token != _playToken) return;
    await _command((e) => e.setSpeed(_settings.playbackRate));
    if (token != _playToken) return;
    await _loadLyrics(token: token);
    if (token != _playToken) return;
    unawaited(_updateCoverAccent(token: token));
  }

  /// 封面自动取色 → 写入设置，主题随当前封面变化（AccentMode.cover）
  Future<void> _updateCoverAccent({int? token}) async {
    if (_closing) return;
    if (_settings.accentMode != AccentMode.cover) return;
    final path = _current?.coverPath;
    if (path == null) {
      _settings.coverAccent = null;
      return;
    }
    final color = await CoverAccent.fromFile(path);
    if (_closing || (token != null && token != _playToken)) return;
    if (color != null) _settings.coverAccent = color;
  }

  Future<void> _loadLyrics({int? token}) async {
    if (_closing) return;
    final song = _current;
    if (song == null) return;
    final sources = await _lyricsService.load(song);
    // 载入期间已经切歌 → 丢弃这次结果，避免把别的歌的歌词贴上来
    if (_closing || (token != null && token != _playToken)) return;
    if (_current?.path != song.path) return;
    _lyricSources = sources;
    final preferred = _settings.lyricSourceOf(song.path);
    _lyrics = _lyricSources.firstWhere(
      (s) => s.id == preferred,
      orElse: () =>
          _lyricSources.isEmpty ? LyricSource.none : _lyricSources.first,
    );
    _lyricIndex = -1;
    _onPosition(_position);
    notifyListeners();
  }

  void selectLyricSource(LyricSource source) {
    if (_closing) return;
    _lyrics = source;
    _lyricIndex = -1;
    _onPosition(_position);
    if (_current != null) {
      _settings.setLyricSourceOf(_current!.path, source.id);
    }
    notifyListeners();
  }

  Future<void> reloadLyrics() async {
    if (_current == null) return;
    _lyricsService.invalidate(_current!.path);
    await _loadLyrics(token: _playToken);
  }

  Future<void> toggle() async {
    if (_closing) return;
    if (_current == null) {
      if (_queue.isNotEmpty) return _playAt(0);
      return;
    }
    await _command((e) => _playing ? e.pause() : e.play());
  }

  /// 停止播放（对齐原项目底栏的「停止」按钮）
  Future<void> stop() async {
    if (_closing) return;
    await _command((e) => e.pause());
    await _command((e) => e.seek(Duration.zero));
    if (_closing) return;
    _position = Duration.zero;
    positionNotifier.value = Duration.zero;
    progressNotifier.value = 0.0;
    _lyricIndex = -1;
    currentLine.value = null;
    notifyListeners();
  }

  Future<void> next({bool auto = false}) async {
    if (_closing || _queue.isEmpty) return;
    if (_mode == PlayMode.shuffle) {
      final pos = _shuffleOrder.indexOf(_index);
      if (pos + 1 < _shuffleOrder.length) {
        return _playAt(_shuffleOrder[pos + 1]);
      }
      _regenerateShuffle(null);
      return _playAt(_shuffleOrder.first);
    }
    if (_index + 1 < _queue.length) return _playAt(_index + 1);
    if (_mode == PlayMode.sequential && auto) return stop();
    return _playAt(0);
  }

  Future<void> previous() async {
    if (_closing || _queue.isEmpty) return;
    if (_position > const Duration(seconds: 3)) return seek(Duration.zero);
    if (_mode == PlayMode.shuffle) {
      final pos = _shuffleOrder.indexOf(_index);
      return _playAt(
        _shuffleOrder[pos - 1 < 0 ? _shuffleOrder.length - 1 : pos - 1],
      );
    }
    return _playAt(_index - 1 < 0 ? _queue.length - 1 : _index - 1);
  }

  Future<void> seek(Duration position) async {
    if (_closing) return;
    _onPosition(position);
    await _command((e) => e.seek(position));
  }

  /// 点击歌词跳转（凭歌词调进度）
  Future<void> seekToLine(int index) async {
    if (index < 0 || index >= _lyrics.lines.length) return;
    var target =
        _lyrics.lines[index].time -
        Duration(milliseconds: _settings.lyricOffsetMs);
    if (target.isNegative) target = Duration.zero;
    await seek(target);
    if (!_playing) await _command((e) => e.play());
  }

  void setMode(PlayMode mode) {
    if (_closing) return;
    _mode = mode;
    _settings.playMode = mode.index;
    if (mode == PlayMode.shuffle) _regenerateShuffle(_index);
    notifyListeners();
  }

  void cycleMode() => setMode(PlayMode.values[(_mode.index + 1) % 4]);

  void _regenerateShuffle(int? first) {
    _shuffleOrder = List.generate(_queue.length, (i) => i)..shuffle(Random());
    if (first != null && first >= 0) {
      _shuffleOrder.remove(first);
      _shuffleOrder.insert(0, first);
    }
  }

  // ----------------------------------------------------------- 音量 / 倍速
  Future<void> setVolume(double v) async {
    if (_closing) return;
    _settings.volume = v;
    if (v > 0) _settings.muted = false;
    await _command((e) => e.setVolume(_settings.muted ? 0 : v));
    notifyListeners();
  }

  Future<void> toggleMute() async {
    if (_closing) return;
    _settings.muted = !_settings.muted;
    await _command((e) => e.setVolume(_settings.muted ? 0 : _settings.volume));
    notifyListeners();
  }

  Future<void> setRate(double rate) async {
    if (_closing) return;
    _settings.playbackRate = rate;
    await _command((e) => e.setSpeed(rate));
    notifyListeners();
  }

  // ------------------------------------------------------------- 播放队列
  /// 上一次「插播」插入到的位置，用于原项目的「插播（上次插播后）」
  int _lastInsertIndex = -1;

  void addToQueueNext(Song song) {
    if (_closing) return;
    final at = (_index + 1).clamp(0, _queue.length);
    _queue.insert(at, song);
    _lastInsertIndex = at;
    notifyListeners();
  }

  /// 插播（当前播放之后）：多首保持原顺序
  void insertAfterCurrent(List<Song> songs) {
    if (_closing) return;
    if (songs.isEmpty) return;
    final at = (_index + 1).clamp(0, _queue.length);
    _queue.insertAll(at, songs);
    _lastInsertIndex = at + songs.length - 1;
    notifyListeners();
  }

  /// 插播（上次插播之后）：连续插播时保持点击顺序
  void insertAfterLastInsert(List<Song> songs) {
    if (_closing) return;
    if (songs.isEmpty) return;
    final base = _lastInsertIndex >= 0 && _lastInsertIndex < _queue.length
        ? _lastInsertIndex + 1
        : (_index + 1).clamp(0, _queue.length);
    _queue.insertAll(base, songs);
    _lastInsertIndex = base + songs.length - 1;
    notifyListeners();
  }

  void appendToQueue(List<Song> songs) {
    if (_closing) return;
    _queue.addAll(songs);
    notifyListeners();
  }

  void removeFromQueue(int index) {
    if (_closing) return;
    if (index == _index || index < 0 || index >= _queue.length) return;
    _queue.removeAt(index);
    if (index < _index) _index--;
    notifyListeners();
  }

  /// 队列拖拽排序（播放列表面板里直接拖动调整顺序）
  void reorderQueue(int oldIndex, int newIndex) {
    if (_closing) return;
    if (oldIndex < 0 || oldIndex >= _queue.length) return;
    var target = newIndex;
    if (target > oldIndex) target--;
    target = target.clamp(0, _queue.length - 1);
    if (target == oldIndex) return;
    final song = _queue.removeAt(oldIndex);
    _queue.insert(target, song);
    // 维持"当前播放项"指针
    if (_index == oldIndex) {
      _index = target;
    } else {
      if (oldIndex < _index) _index--;
      if (target <= _index) _index++;
    }
    notifyListeners();
  }

  /// 真清空：包含正在播放的那首，停止播放并归零
  void clearQueue() {
    if (_closing) return;
    _queue.clear();
    _shuffleOrder.clear();
    _lastInsertIndex = -1;
    _index = -1;
    _current = null;
    _position = Duration.zero;
    positionNotifier.value = Duration.zero;
    progressNotifier.value = 0.0;
    _duration = Duration.zero;
    _lyricIndex = -1;
    currentLine.value = null;
    _lyricSources = const [];
    _lyrics = LyricSource.none;
    unawaited(
      _command((e) async {
        await e.pause();
        await e.seek(Duration.zero);
      }),
    );
    notifyListeners();
  }

  // --------------------------------------------------------------- 翻译
  void toggleTranslation() {
    if (_closing) return;
    if (!hasTranslation) return;
    _settings.translationPreference = !_settings.translationPreference;
    notifyListeners();
  }

  // ------------------------------------------------------------------- EQ
  Future<void> applyEq() => _command(
    (e) => e.applyEq(
      enabled: _settings.eqEnabled,
      gains: _settings.eqGains,
      preamp: _settings.preamp,
    ),
  );

  void beginShutdown() {
    _closing = true;
    ++_playToken;
  }

  Future<void> shutdown() {
    beginShutdown();
    return _shutdown ??= _releaseEngine();
  }

  Future<void> _releaseEngine() async {
    try {
      await _initialization;
    } catch (_) {
      // Failed initialization already disposes its partially created engine.
    }
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
    await _commands;
    final engine = _engine;
    _engine = null;
    await engine?.dispose();
  }

  @override
  void dispose() {
    if (_disposed) return;
    unawaited(shutdown());
    _disposed = true;
    currentLine.dispose();
    positionNotifier.dispose();
    progressNotifier.dispose();
    super.dispose();
  }
}
