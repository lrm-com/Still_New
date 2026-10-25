import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:smtc_windows/smtc_windows.dart';
import 'package:window_manager/window_manager.dart';

import '../audio/player_service.dart';
import 'app_log.dart';

/// 跨平台系统媒体传输控制：
/// * **Windows**：System Media Transport Controls (`SMTCWindows`) + 本机回环封面服务。
///   WinRT 的 `RandomAccessStreamReference::CreateFromUri` 不支持 `file://` URI（会直接触发
///   `E_INVALIDARG` 并在插件 Rust 层 `unwrap` panic，导致 `DisplayUpdater.Update()` 从未提交、
///   系统媒体卡片不出现），因此通过 `127.0.0.1` 随机端口提供当前封面的内存/文件字节流，
///   并对无封面/坏封面做纯文本降级兜底。
/// * **Linux**：通过 `still/mpris` 原生通道接入 D-Bus `org.mpris.MediaPlayer2.still`，
///   支持 GNOME / KDE / Waybar / `playerctl` / 蓝牙耳机媒体键与进度控制。
class MediaControlService {
  MediaControlService._();
  static final MediaControlService instance = MediaControlService._();

  static const MethodChannel _mprisChannel = MethodChannel('still/mpris');

  SMTCWindows? _smtc;
  PlayerService? _player;
  final List<StreamSubscription<dynamic>> _subs = [];
  final _CoverLoopbackServer _coverServer = _CoverLoopbackServer();

  bool _linuxActive = false;
  Future<void> _syncChain = Future<void>.value();

  String _lastMetaKey = '';
  PlaybackStatus? _lastStatus;
  PlayMode? _lastMode;
  int _lastDurationMs = -1;
  int _lastTimelinePosMs = -1;
  int _lastTimelineAtMs = 0;
  bool _lastTimelinePlaying = false;
  double _lastVolume = -1;
  double _lastRate = -1;

  bool get _isWindows => !kIsWeb && Platform.isWindows;
  bool get _isLinux => !kIsWeb && Platform.isLinux;

  Future<void> init(PlayerService player) async {
    _player = player;
    if (_isWindows) {
      await _initWindows(player);
    } else if (_isLinux) {
      await _initLinux(player);
    }
  }

  Future<void> _initWindows(PlayerService player) async {
    try {
      await _coverServer.start();
    } catch (e) {
      AppLog.write('[SMTC] 封面回环服务启动失败（将仅显示曲目文字）：$e');
    }

    try {
      await SMTCWindows.initialize();
      final smtc = SMTCWindows(
        enabled: true,
        config: const SMTCConfig(
          playEnabled: true,
          pauseEnabled: true,
          prevEnabled: true,
          nextEnabled: true,
          stopEnabled: true,
          fastForwardEnabled: false,
          rewindEnabled: false,
        ),
      );
      _smtc = smtc;

      _subs
        ..add(smtc.buttonPressStream.listen((event) {
          final p = _player;
          if (p == null) return;
          switch (event) {
            case PressedButton.play:
              unawaited(p.play());
            case PressedButton.pause:
              unawaited(p.pause());
            case PressedButton.next:
              unawaited(p.next());
            case PressedButton.previous:
              unawaited(p.previous());
            case PressedButton.stop:
              unawaited(p.stop());
            default:
              break;
          }
        }))
        ..add(smtc.shuffleChangeStream.listen((shuffle) {
          final p = _player;
          if (p == null) return;
          if (shuffle) {
            p.setMode(PlayMode.shuffle);
          } else if (p.mode == PlayMode.shuffle) {
            p.setMode(PlayMode.listLoop);
          }
        }))
        ..add(smtc.repeatModeChangeStream.listen((repeat) {
          final p = _player;
          if (p == null) return;
          switch (repeat) {
            case RepeatMode.track:
              p.setMode(PlayMode.singleLoop);
            case RepeatMode.list:
              p.setMode(PlayMode.listLoop);
            case RepeatMode.none:
              p.setMode(PlayMode.sequential);
          }
        }));

      player.addListener(_onPlayerChanged);
      player.positionNotifier.addListener(_onPositionTick);
      _onPlayerChanged();
      AppLog.write('[SMTC] 系统媒体控制已就绪');
    } catch (e) {
      AppLog.write('[SMTC] 初始化失败：$e');
    }
  }

  Future<void> _initLinux(PlayerService player) async {
    _mprisChannel.setMethodCallHandler(_handleMprisCall);
    try {
      await _mprisChannel.invokeMethod<void>('init');
      _linuxActive = true;
      player.addListener(_onPlayerChanged);
      player.positionNotifier.addListener(_onPositionTick);
      _onPlayerChanged();
    } catch (e) {
      debugPrint('[MPRIS] 初始化跳过：$e');
    }
  }

  Future<dynamic> _handleMprisCall(MethodCall call) async {
    final p = _player;
    if (p == null) return null;
    switch (call.method) {
      case 'raise':
        try {
          await windowManager.setSkipTaskbar(false);
          await windowManager.show();
          await windowManager.focus();
        } catch (_) {}
      case 'quit':
        exit(0);
      case 'play':
        await p.play();
      case 'pause':
        await p.pause();
      case 'playPause':
        await p.toggle();
      case 'next':
        await p.next();
      case 'previous':
        await p.previous();
      case 'stop':
        await p.stop();
      case 'seek':
        final deltaUs = (call.arguments as num?)?.toInt() ?? 0;
        final targetMs = (p.position.inMicroseconds + deltaUs) ~/ 1000;
        final clampedMs = targetMs.clamp(0, p.duration.inMilliseconds);
        await p.seek(Duration(milliseconds: clampedMs));
      case 'setPosition':
        final posUs = (call.arguments as num?)?.toInt() ?? 0;
        final clampedMs = (posUs ~/ 1000).clamp(0, p.duration.inMilliseconds);
        await p.seek(Duration(milliseconds: clampedMs));
      case 'setLoopStatus':
        final status = call.arguments as String? ?? 'None';
        switch (status) {
          case 'Track':
            p.setMode(PlayMode.singleLoop);
          case 'Playlist':
            p.setMode(PlayMode.listLoop);
          default:
            p.setMode(PlayMode.sequential);
        }
      case 'setShuffle':
        final shuffle = call.arguments == true;
        if (shuffle) {
          p.setMode(PlayMode.shuffle);
        } else if (p.mode == PlayMode.shuffle) {
          p.setMode(PlayMode.listLoop);
        }
      case 'setVolume':
        final vol01 = ((call.arguments as num?)?.toDouble() ?? 1.0).clamp(0.0, 1.0);
        await p.setVolume((vol01 * 100).clamp(0.0, 100.0).toDouble());
    }
    return null;
  }

  void _onPlayerChanged() {
    _enqueueSync(forceTimeline: false);
  }

  void _onPositionTick() {
    final player = _player;
    if (player == null || player.current == null) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final posMs = player.position.inMilliseconds;
    final elapsedMs = (nowMs - _lastTimelineAtMs).clamp(0, 600000);
    final expectedPosMs = _lastTimelinePlaying
        ? _lastTimelinePosMs + elapsedMs
        : _lastTimelinePosMs;
    final jumped = (posMs - expectedPosMs).abs() > 1500;
    final periodicDue = player.playing && elapsedMs >= 5000;
    if (jumped || periodicDue) {
      _enqueueSync(forceTimeline: true, seeked: jumped);
    }
  }

  void _enqueueSync({required bool forceTimeline, bool seeked = false}) {
    _syncChain = _syncChain
        .then((_) => _performSync(forceTimeline: forceTimeline, seeked: seeked))
        .catchError((Object e) {
      debugPrint('[MediaControl] 同步异常：$e');
    });
  }

  Future<void> _performSync({
    required bool forceTimeline,
    required bool seeked,
  }) async {
    final player = _player;
    if (player == null) return;
    if (_isWindows) {
      await _syncWindows(player, forceTimeline: forceTimeline);
    } else if (_linuxActive) {
      await _syncLinux(player, forceTimeline: forceTimeline, seeked: seeked);
    }
  }

  Future<void> _syncWindows(
    PlayerService player, {
    required bool forceTimeline,
  }) async {
    final smtc = _smtc;
    if (smtc == null) return;

    final song = player.current;
    final coverKey = song?.coverPath ?? '';
    final metaKey = song == null
        ? '__empty__'
        : '${song.path}|${song.title}|${song.artist}|${song.album}|$coverKey';
    final nextStatus = song == null
        ? PlaybackStatus.stopped
        : (player.playing ? PlaybackStatus.playing : PlaybackStatus.paused);
    final durMs = math.max(0, player.duration.inMilliseconds);
    final posMs = player.position.inMilliseconds.clamp(0, math.max(durMs, 0));

    var needTimeline = forceTimeline;

    if (metaKey != _lastMetaKey) {
      _lastMetaKey = metaKey;
      needTimeline = true;
      if (song == null) {
        _coverServer.clear();
        try {
          await smtc.clearMetadata();
        } catch (_) {}
      } else {
        try {
          if (!smtc.enabled) await smtc.enableSmtc();
        } catch (_) {}
        final title = song.title.isEmpty ? 'Still' : song.title;
        final artist = song.artist.isEmpty ? '未知艺术家' : song.artist;
        final album = song.album;
        final albumArtist =
            song.albumArtist.isEmpty ? artist : song.albumArtist;
        final thumbUrl = _coverServer.urlFor(song.coverPath);
        try {
          await smtc.updateMetadata(MusicMetadata(
            title: title,
            artist: artist,
            album: album,
            albumArtist: albumArtist,
            thumbnail: thumbUrl,
          ));
        } catch (e) {
          AppLog.write('[SMTC] 封面元数据提交失败，降级无图提交：$e');
          try {
            await smtc.updateMetadata(MusicMetadata(
              title: title,
              artist: artist,
              album: album,
              albumArtist: albumArtist,
            ));
          } catch (_) {}
        }
      }
    }

    if (nextStatus != _lastStatus) {
      _lastStatus = nextStatus;
      needTimeline = true;
      try {
        await smtc.setPlaybackStatus(nextStatus);
      } catch (_) {}
    }

    if (player.mode != _lastMode) {
      _lastMode = player.mode;
      try {
        await smtc.setShuffleEnabled(player.mode == PlayMode.shuffle);
        final repeat = switch (player.mode) {
          PlayMode.singleLoop => RepeatMode.track,
          PlayMode.listLoop || PlayMode.shuffle => RepeatMode.list,
          PlayMode.sequential => RepeatMode.none,
        };
        await smtc.setRepeatMode(repeat);
      } catch (_) {}
    }

    if (durMs != _lastDurationMs) {
      _lastDurationMs = durMs;
      needTimeline = true;
    }

    if (song != null && needTimeline) {
      _lastTimelinePosMs = posMs;
      _lastTimelineAtMs = DateTime.now().millisecondsSinceEpoch;
      _lastTimelinePlaying = player.playing;
      try {
        await smtc.updateTimeline(PlaybackTimeline(
          startTimeMs: 0,
          endTimeMs: durMs,
          positionMs: posMs,
          minSeekTimeMs: 0,
          maxSeekTimeMs: durMs,
        ));
      } catch (_) {}
    }
  }

  Future<void> _syncLinux(
    PlayerService player, {
    required bool forceTimeline,
    required bool seeked,
  }) async {
    final song = player.current;
    final coverKey = song?.coverPath ?? '';
    final metaKey = song == null
        ? '__empty__'
        : '${song.path}|${song.title}|${song.artist}|${song.album}|$coverKey';
    final nextStatus = song == null
        ? PlaybackStatus.stopped
        : (player.playing ? PlaybackStatus.playing : PlaybackStatus.paused);
    final durMs = math.max(0, player.duration.inMilliseconds);
    final posMs = player.position.inMilliseconds.clamp(0, math.max(durMs, 0));
    final vol01 = (player.volume / 100.0).clamp(0.0, 1.0).toDouble();

    final changed = forceTimeline ||
        seeked ||
        metaKey != _lastMetaKey ||
        nextStatus != _lastStatus ||
        player.mode != _lastMode ||
        durMs != _lastDurationMs ||
        (vol01 - _lastVolume).abs() > 0.005;
    if (!changed && (_lastRate - 1.0).abs() < 0.001) return;

    _lastMetaKey = metaKey;
    _lastStatus = nextStatus;
    _lastMode = player.mode;
    _lastDurationMs = durMs;
    _lastVolume = vol01;
    _lastRate = 1.0;
    _lastTimelinePosMs = posMs;
    _lastTimelineAtMs = DateTime.now().millisecondsSinceEpoch;
    _lastTimelinePlaying = player.playing;

    final loopStatus = switch (player.mode) {
      PlayMode.singleLoop => 'Track',
      PlayMode.listLoop || PlayMode.shuffle => 'Playlist',
      PlayMode.sequential => 'None',
    };
    final playbackStatus = switch (nextStatus) {
      PlaybackStatus.playing => 'Playing',
      PlaybackStatus.paused => 'Paused',
      _ => 'Stopped',
    };

    String artUrl = '';
    if (song?.coverPath != null && song!.coverPath!.isNotEmpty) {
      try {
        artUrl = Uri.file(song.coverPath!).toString();
      } catch (_) {}
    }

    try {
      await _mprisChannel.invokeMethod<void>('updateState', {
        'hasTrack': song != null,
        'trackNo': song == null ? 0 : (player.queueIndex + 1).clamp(1, 999999),
        'title': song?.title ?? '',
        'artist': song?.artist ?? '',
        'artists': song?.artists ?? const <String>[],
        'album': song?.album ?? '',
        'artUrl': artUrl,
        'durationUs': durMs * 1000,
        'positionUs': posMs * 1000,
        'playbackStatus': playbackStatus,
        'loopStatus': loopStatus,
        'shuffle': player.mode == PlayMode.shuffle,
        'volume': vol01,
        'seeked': seeked,
      });
    } catch (_) {}
  }

  void dispose() {
    _player?.positionNotifier.removeListener(_onPositionTick);
    _player?.removeListener(_onPlayerChanged);
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    _coverServer.stop();
    try {
      _smtc?.disableSmtc();
      _smtc?.dispose();
    } catch (_) {}
  }
}

/// 仅监听 `127.0.0.1` 的极简封面字节流服务（对齐原项目 `media_server.rs` 思路），
/// 供 Windows WinRT SMTC `RandomAccessStreamReference::CreateFromUri` 安全读取本地封面。
class _CoverLoopbackServer {
  HttpServer? _server;
  late final String _token = _randomHex(16);
  String? _activeCoverPath;
  int _revision = 0;

  Future<void> start() async {
    if (_server != null) return;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    server.listen(_handleRequest, onError: (_) {});
  }

  String? urlFor(String? coverPath) {
    final server = _server;
    if (server == null || coverPath == null || coverPath.isEmpty) {
      _activeCoverPath = null;
      return null;
    }
    final file = File(coverPath);
    if (!file.existsSync()) {
      _activeCoverPath = null;
      return null;
    }
    if (_activeCoverPath != coverPath) {
      _activeCoverPath = coverPath;
      _revision++;
    }
    return Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: server.port,
      pathSegments: ['cover', _token, '$_revision'],
    ).toString();
  }

  void clear() {
    _activeCoverPath = null;
  }

  Future<void> _handleRequest(HttpRequest req) async {
    try {
      final segs = req.uri.pathSegments;
      final coverPath = _activeCoverPath;
      if ((req.method != 'GET' && req.method != 'HEAD') ||
          segs.length != 3 ||
          segs[0] != 'cover' ||
          segs[1] != _token ||
          coverPath == null) {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        return;
      }

      final file = File(coverPath);
      if (!await file.exists()) {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        return;
      }

      final bytes = await file.readAsBytes();
      req.response.statusCode = HttpStatus.ok;
      req.response.headers
        ..set(HttpHeaders.contentTypeHeader, _mimeForPath(coverPath))
        ..set(HttpHeaders.cacheControlHeader, 'no-store')
        ..contentLength = bytes.length;
      if (req.method == 'GET') {
        req.response.add(bytes);
      }
      await req.response.close();
    } catch (_) {
      try {
        await req.response.close();
      } catch (_) {}
    }
  }

  static String _mimeForPath(String filePath) {
    switch (p.extension(filePath).toLowerCase()) {
      case '.png':
        return 'image/png';
      case '.webp':
        return 'image/webp';
      case '.bmp':
        return 'image/bmp';
      case '.gif':
        return 'image/gif';
      default:
        return 'image/jpeg';
    }
  }

  static String _randomHex(int length) {
    final rng = math.Random.secure();
    final buf = StringBuffer();
    for (var i = 0; i < length; i++) {
      buf.write(rng.nextInt(16).toRadixString(16));
    }
    return buf.toString();
  }

  void stop() {
    final s = _server;
    _server = null;
    _activeCoverPath = null;
    if (s != null) {
      unawaited(s.close(force: true));
    }
  }
}
