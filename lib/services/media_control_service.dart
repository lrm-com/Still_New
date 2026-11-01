import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:smtc_windows/smtc_windows.dart';

import '../audio/player_service.dart';

/// 系统媒体传输控制（SMTC）。
///
/// Windows：接入 System Media Transport Controls —— 媒体键、
/// Win+G 覆盖层、锁屏/音量浮层里的「正在播放」卡片都会显示曲目信息与封面，
/// 并可从系统侧控制 播放 / 暂停 / 上一首 / 下一首 / 停止 / 进度。
/// 其它平台当前为空实现。
class MediaControlService {
  MediaControlService._();
  static final MediaControlService instance = MediaControlService._();

  SMTCWindows? _smtc;
  PlayerService? _player;
  StreamSubscription<PressedButton>? _buttonSub;
  Timer? _timelineTimer;
  String _lastTrackKey = '';
  bool? _lastPlaying;

  bool get _supported => !kIsWeb && Platform.isWindows;

  Future<void> init(PlayerService player) async {
    _player = player;
    if (!_supported) return;
    try {
      // smtc_windows 1.1.0 的 Rust 桥接由 flutter_rust_bridge 2.11.1 生成；
      // pubspec 已直接钉住 2.11.1，否则这里会抛 codegen version 断言。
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
      _buttonSub = smtc.buttonPressStream.listen(
        _onButton,
        onError: (Object e) => debugPrint('[SMTC] button stream error: $e'),
      );
      player.addListener(_onPlayerChanged);
      _timelineTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _updateTimeline(),
      );
      _onPlayerChanged(force: true);
      debugPrint('[SMTC] 已接入系统媒体控制');
    } catch (e) {
      _smtc = null;
      debugPrint('[SMTC] 初始化失败（系统媒体控制降级）：$e');
    }
  }

  void _onButton(PressedButton button) {
    final player = _player;
    if (player == null) return;
    switch (button) {
      case PressedButton.play:
      case PressedButton.pause:
        player.toggle();
      case PressedButton.next:
        player.next();
      case PressedButton.previous:
        player.previous();
      case PressedButton.stop:
        player.stop();
      default:
        break;
    }
  }

  void _onPlayerChanged({bool force = false}) {
    final smtc = _smtc;
    final player = _player;
    if (smtc == null || player == null) return;

    final song = player.current;
    final trackKey = song == null
        ? ''
        : '${song.path}|${song.coverPath ?? ''}|${song.title}|${song.artist}|${song.album}';

    if (force || trackKey != _lastTrackKey) {
      _lastTrackKey = trackKey;
      if (song == null) {
        _run(smtc.clearMetadata, 'clearMetadata');
      } else {
        String? thumbnail;
        final cover = song.coverPath;
        if (cover != null && cover.isNotEmpty && File(cover).existsSync()) {
          try {
            thumbnail = Uri.file(cover).toString();
          } catch (_) {}
        }
        _run(
          () => smtc.updateMetadata(MusicMetadata(
            title: song.title,
            album: song.album,
            albumArtist:
                song.albumArtist.isEmpty ? song.artist : song.albumArtist,
            artist: song.artist,
            thumbnail: thumbnail,
          )),
          'updateMetadata',
        );
      }
    }

    final playing = player.current != null && player.playing;
    if (force || playing != _lastPlaying) {
      _lastPlaying = playing;
      _run(
        () => smtc.setPlaybackStatus(player.current == null
            ? PlaybackStatus.stopped
            : (playing ? PlaybackStatus.playing : PlaybackStatus.paused)),
        'setPlaybackStatus',
      );
    }
    _updateTimeline();
  }

  void _updateTimeline() {
    final smtc = _smtc;
    final player = _player;
    if (smtc == null || player == null) return;
    final song = player.current;
    if (song == null) return;
    final durationMs = player.duration.inMilliseconds;
    if (durationMs <= 0) return;
    _run(
      () => smtc.updateTimeline(PlaybackTimeline(
        startTimeMs: 0,
        endTimeMs: durationMs,
        positionMs: player.position.inMilliseconds.clamp(0, durationMs).toInt(),
      )),
      'updateTimeline',
    );
  }

  void _run(Future<void> Function() action, String label) {
    unawaited(action().catchError((Object e) {
      debugPrint('[SMTC] $label 失败：$e');
    }));
  }

  void dispose() {
    _buttonSub?.cancel();
    _buttonSub = null;
    _timelineTimer?.cancel();
    _timelineTimer = null;
    _player?.removeListener(_onPlayerChanged);
    _player = null;
    final smtc = _smtc;
    _smtc = null;
    if (smtc != null) {
      unawaited(smtc.disableSmtc().catchError((_) {}));
      unawaited(smtc.dispose());
    }
  }
}
