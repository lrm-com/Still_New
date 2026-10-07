import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:smtc_windows/smtc_windows.dart';

import '../audio/player_service.dart';

/// 系统媒体传输控制（SMTC）。
///
/// Windows：接入 System Media Transport Controls —— 媒体键、
/// Win+G 覆盖层、锁屏/音量浮层里的「正在播放」卡片都会显示曲目信息与封面，
/// 并可从系统侧控制 播放 / 暂停 / 上一首 / 下一首 / 停止 / 进度。
/// 其它平台当前为空实现（Linux MPRIS / macOS NowPlaying 可后续接入）。
class MediaControlService {
  MediaControlService._();
  static final MediaControlService instance = MediaControlService._();

  SMTCWindows? _smtc;
  PlayerService? _player;
  String _lastKey = '';

  bool get _supported => !kIsWeb && Platform.isWindows;

  Future<void> init(PlayerService player) async {
    _player = player;
    if (!_supported) return;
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

      smtc.buttonPressStream.listen((event) {
        switch (event) {
          case PressedButton.play:
          case PressedButton.pause:
            _player?.toggle();
          case PressedButton.next:
            _player?.next();
          case PressedButton.previous:
            _player?.previous();
          case PressedButton.stop:
            _player?.stop();
          default:
            break;
        }
      });

      player.addListener(_sync);
      _sync();
    } catch (e) {
      debugPrint('[SMTC] 初始化失败：$e');
    }
  }

  void _sync() {
    final smtc = _smtc;
    final player = _player;
    if (smtc == null || player == null) return;

    final song = player.current;
    final key = '${song?.path}|${player.playing}';
    if (key != _lastKey) {
      _lastKey = key;
      if (song == null) {
        smtc.setPlaybackStatus(PlaybackStatus.stopped);
      } else {
        smtc.updateMetadata(MusicMetadata(
          title: song.title,
          album: song.album,
          albumArtist: song.albumArtist.isEmpty ? song.artist : song.albumArtist,
          artist: song.artist,
          thumbnail: song.coverPath == null ? null : Uri.file(song.coverPath!).toString(),
        ));
        smtc.setPlaybackStatus(
            player.playing ? PlaybackStatus.playing : PlaybackStatus.paused);
      }
    }

    // 进度（系统侧时间轴）
    if (song != null) {
      smtc.updateTimeline(PlaybackTimeline(
        startTimeMs: 0,
        endTimeMs: player.duration.inMilliseconds,
        positionMs: player.position.inMilliseconds,
      ));
    }
  }

  void dispose() {
    _player?.removeListener(_sync);
    _smtc?.disableSmtc();
    _smtc?.dispose();
  }
}
