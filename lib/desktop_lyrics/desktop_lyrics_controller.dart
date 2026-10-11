import 'dart:async';
import 'dart:convert';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../audio/player_service.dart';
import '../models/models.dart';
import '../services/settings_service.dart';

/// 主窗口侧的桌面歌词控制器：
/// 负责创建 / 销毁子窗口，并把「当前歌曲 + 当前歌词行 + 播放状态」推送过去；
/// 同时接收子窗口回传的播放控制指令。
class DesktopLyricsController {
  DesktopLyricsController._();
  static final DesktopLyricsController instance = DesktopLyricsController._();

  int? _windowId;
  PlayerService? _player;
  SettingsService? _settings;
  Timer? _pump;
  String _lastPayload = '';

  bool get isOpen => _windowId != null;

  Future<void> toggle(BuildContext context) async {
    final player = context.read<PlayerService>();
    final settings = context.read<SettingsService>();
    if (isOpen) {
      await close();
      settings.desktopLyricOpen = false;
    } else {
      await open(player, settings);
      settings.desktopLyricOpen = true;
    }
  }

  Future<void> open(PlayerService player, SettingsService settings) async {
    if (isOpen) return;
    _player = player;
    _settings = settings;

    final window = await DesktopMultiWindow.createWindow(jsonEncode({
      'type': 'desktop_lyrics',
      ..._style(settings),
    }));
    _windowId = window.windowId;

    await window.setFrame(
      Offset(settings.desktopLyricX, settings.desktopLyricY) &
          Size(settings.desktopLyricW, settings.desktopLyricH),
    );
    await window.setTitle('Still 桌面歌词');
    await window.show();

    DesktopMultiWindow.setMethodHandler(_handleFromChild);

    // 60ms 推送一次（内容未变则跳过）——逐字高亮需要较密的刷新
    _pump = Timer.periodic(const Duration(milliseconds: 60), (_) => _push());
    _push(force: true);
  }

  Future<void> close() async {
    _pump?.cancel();
    _pump = null;
    final id = _windowId;
    _windowId = null;
    if (id != null) {
      try {
        await WindowController.fromWindowId(id).close();
      } catch (e) {
        debugPrint('[DesktopLyrics] close failed: $e');
      }
    }
  }

  /// 外观参数（与设置页里的桌面歌词选项一一对应）
  Map<String, dynamic> _style(SettingsService s) => {
        'locked': s.desktopLyricLocked,
        'doubleLine': s.desktopLyricDoubleLine,
        'showTranslation': s.desktopLyricShowTranslation,
        'wordByWord': s.desktopLyricWordByWord,
        'switchAnimation': s.desktopLyricSwitchAnimation,
        'fontSize': s.desktopLyricFontSize,
        'secondLineScale': s.desktopLyricSecondLineScale,
        'fontWeight': s.desktopLyricFontWeight,
        'playedColor': s.desktopLyricPlayedColor,
        'pendingColor': s.desktopLyricPendingColor,
        'strokeColor': s.desktopLyricStrokeColor,
      };

  Future<void> _push({bool force = false}) async {
    final id = _windowId;
    final player = _player;
    final settings = _settings;
    if (id == null || player == null || settings == null) return;

    final idx = player.lyricIndex;
    final lines = player.lyrics.lines;
    final cur = idx >= 0 && idx < lines.length ? lines[idx] : null;
    final nextLine = idx + 1 < lines.length ? lines[idx + 1] : null;
    final position = player.lyricPosition;

    final lineStart = cur?.time ?? Duration.zero;
    final lineEnd = cur?.endTime ??
        nextLine?.time ??
        (cur == null ? Duration.zero : player.duration);

    final payload = jsonEncode({
      ..._style(settings),
      'title': player.current?.title ?? '',
      'artist': player.current?.artist ?? '',
      'cover': player.current?.coverPath,
      'lyric': cur?.text ?? (player.current == null ? 'Still' : '♪'),
      'translation': cur?.translation ?? '',
      'nextLyric': nextLine?.text ?? '',
      'hasTranslation': player.hasTranslation,
      'playing': player.playing,
      'positionMs': position.inMilliseconds,
      'lineStartMs': lineStart.inMilliseconds,
      'lineEndMs': lineEnd.inMilliseconds,
      // 行内整体进度（没有逐字数据时用它做卡拉OK染色）
      'progress': _lineProgress(player, idx),
      // 逐字数据（增强 LRC `<mm:ss.xx>`）
      'words': [
        for (final w in cur?.words ?? const <LyricWord>[])
          {
            'text': w.text,
            'startMs': w.time.inMilliseconds,
            'endMs': (w.endTime ?? w.time).inMilliseconds,
          }
      ],
    });
    if (!force && payload == _lastPayload) return;
    _lastPayload = payload;
    try {
      await DesktopMultiWindow.invokeMethod(id, 'update', payload);
    } catch (e) {
      debugPrint('[DesktopLyrics] push failed: $e');
    }
  }

  double _lineProgress(PlayerService player, int idx) {
    final lines = player.lyrics.lines;
    if (idx < 0 || idx >= lines.length) return 0;
    final start = lines[idx].time;
    final end = lines[idx].endTime ??
        (idx + 1 < lines.length ? lines[idx + 1].time : player.duration);
    final total = (end - start).inMilliseconds;
    if (total <= 0) return 0;
    return ((player.position - start).inMilliseconds / total).clamp(0.0, 1.0);
  }

  Future<dynamic> _handleFromChild(MethodCall call, int fromWindowId) async {
    final player = _player;
    if (player == null) return null;
    switch (call.method) {
      case 'toggle':
        await player.toggle();
      case 'next':
        await player.next();
      case 'previous':
        await player.previous();
      case 'lock':
        _settings?.desktopLyricLocked = call.arguments == true;
        await _push(force: true);
      case 'fontSize':
        final s = _settings;
        if (s != null) {
          // 18 → 24 → 28 → 34 → 42 循环
          const steps = [18.0, 24.0, 28.0, 34.0, 42.0];
          final i = steps.indexWhere((e) => e >= s.desktopLyricFontSize);
          s.desktopLyricFontSize = steps[(i + 1) % steps.length];
          await _push(force: true);
        }
      case 'translation':
        final s = _settings;
        if (s != null) {
          s.desktopLyricShowTranslation = !s.desktopLyricShowTranslation;
          await _push(force: true);
        }
      case 'close':
        await close();
        _settings?.desktopLyricOpen = false;
      case 'geometry':
        // 子窗口拖动 / 缩放结束后回传，记住下次打开的位置与尺寸
        final a = (call.arguments as List?)?.cast<num>();
        final s = _settings;
        if (a != null && a.length == 4 && s != null) {
          s.desktopLyricX = a[0].toDouble();
          s.desktopLyricY = a[1].toDouble();
          s.desktopLyricW = a[2].toDouble();
          s.desktopLyricH = a[3].toDouble();
        }
      case 'sync':
        debugPrint('[DesktopLyrics] child requested sync');
        await _push(force: true);
    }
    return null;
  }
}
