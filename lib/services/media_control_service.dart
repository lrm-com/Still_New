import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../audio/player_service.dart';
import 'app_log.dart';

/// Windows SMTC: native file-stream artwork and bidirectional seek requests.
class MediaControlService {
  MediaControlService._();
  static final instance = MediaControlService._();
  static const _channel = MethodChannel('still/media_controls');
  PlayerService? _player;
  Timer? _timer;
  Timer? _initRetry;
  bool _ready = false;
  bool _updating = false;
  bool _dirty = false;
  Future<void>? _flushFuture;
  Future<void>? _shutdown;
  String? _lastTrackKey;
  String? _lastStatus;
  int _initRetryCount = 0;

  Future<void> init(PlayerService player) async {
    if (kIsWeb || !Platform.isWindows) return;
    _player = player;
    _channel.setMethodCallHandler(_onCommand);
    await _initializeNative();
  }

  Future<void> _initializeNative() async {
    if (_ready || _shutdown != null || _player == null) return;
    try {
      await _channel.invokeMethod<void>('init');
      _ready = true;
      AppLog.write('[SMTC] 原生媒体传输控件初始化成功');
      _initRetryCount = 0;
      _initRetry?.cancel();
      _player!.addListener(_onChanged);
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => _onChanged());
      _onChanged();
    } catch (e) {
      AppLog.write('[SMTC] 初始化失败（退避重试）: $e');
      _initRetry?.cancel();
      _initRetryCount++;
      final exponent = (_initRetryCount - 1).clamp(0, 4).toInt();
      final seconds = (1 << exponent).clamp(1, 16).toInt();
      _initRetry = Timer(Duration(seconds: seconds), () {
        unawaited(_initializeNative());
      });
    }
  }

  Future<void> _onCommand(MethodCall call) async {
    final player = _player;
    if (!_ready || player == null) return;
    switch (call.method) {
      case 'play':
        if (!player.playing) await player.toggle();
      case 'pause':
        if (player.playing) await player.toggle();
      case 'next':
        await player.next();
      case 'previous':
        await player.previous();
      case 'stop':
        await player.stop();
      case 'seek':
        final ms = call.arguments;
        if (ms is int &&
            player.current != null &&
            player.duration > Duration.zero) {
          await player.seek(
            Duration(
              milliseconds: ms.clamp(0, player.duration.inMilliseconds).toInt(),
            ),
          );
        }
    }
    _onChanged();
  }

  // Serialize channel updates so rapid track changes cannot publish stale artwork.
  // Cache keys are committed only on success; the timer retries transient failures.
  void _onChanged() {
    if (!_ready) return;
    _dirty = true;
    if (!_updating) _flushFuture = _flush();
  }

  Future<void> _flush() async {
    _updating = true;
    try {
      while (_dirty && _ready) {
        _dirty = false;
        final player = _player!;
        final song = player.current;
        final key = song == null
            ? ''
            : '${song.path}|${song.coverPath}|${song.title}|${song.artist}|${song.album}|${song.albumArtist}';
        if (key != _lastTrackKey) {
          if (song == null) {
            await _channel.invokeMethod<void>('clear');
          } else {
            final cover = song.coverPath;
            await _channel.invokeMethod<void>('metadata', {
              'title': song.title,
              'artist': song.artist,
              'album': song.album,
              'albumArtist': song.albumArtist.isEmpty
                  ? song.artist
                  : song.albumArtist,
              'cover': cover != null && File(cover).existsSync() ? cover : '',
            });
          }
          _lastTrackKey = key;
        }
        if (!_ready) break;
        final status = song == null
            ? 'stopped'
            : player.playing
            ? 'playing'
            : 'paused';
        if (status != _lastStatus) {
          await _channel.invokeMethod<void>('status', status);
          _lastStatus = status;
        }
        if (!_ready) break;
        final duration = player.duration.inMilliseconds;
        if (song != null && duration > 0) {
          await _channel.invokeMethod<void>('timeline', {
            'duration': duration,
            'position': player.position.inMilliseconds
                .clamp(0, duration)
                .toInt(),
          });
        }
      }
    } catch (e) {
      AppLog.write('[SMTC] 更新失败（下次同步重试）: $e');
    } finally {
      _updating = false;
    }
  }

  Future<void> shutdown() => _shutdown ??= _disable();

  Future<void> _disable() async {
    _ready = false;
    _initRetry?.cancel();
    _timer?.cancel();
    _player?.removeListener(_onChanged);
    _player = null;
    _channel.setMethodCallHandler(null);
    await _flushFuture;
    if (!kIsWeb && Platform.isWindows) {
      await _channel.invokeMethod<void>('disable').catchError((Object e) {
        AppLog.write('[SMTC] 停用失败: $e');
      });
    }
  }

  void dispose() => unawaited(shutdown());
}
