import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../audio/player_service.dart';
import '../models/models.dart';
import '../services/app_log.dart';
import '../services/settings_service.dart';
import 'lyrics_channel.dart';

/// 主窗口侧的桌面歌词控制器：
/// 负责创建 / 销毁子窗口，并把「当前歌曲 + 当前歌词行 + 播放状态」推送过去；
/// 同时接收子窗口回传的播放控制指令。
class DesktopLyricsController {
  DesktopLyricsController._();
  static final DesktopLyricsController instance = DesktopLyricsController._();

  int? _windowId;
  Process? _proc;
  StreamSubscription<String>? _procOut;
  PlayerService? _player;
  SettingsService? _settings;
  Timer? _pump;
  String _lastPayload = '';

  /// 子进程是否已完成握手（真的把窗口显示出来了）
  bool _childReady = false;
  Completer<void>? _readyWaiter;

  /// 最近一次失败原因（UI 用来提示，而不是像以前那样静默失败）
  String? lastError;

  bool get isOpen => _windowId != null || _proc != null;

  Future<void> toggle(BuildContext context) async {
    final player = context.read<PlayerService>();
    final settings = context.read<SettingsService>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (isOpen) {
      await close();
      settings.desktopLyricOpen = false;
      return;
    }
    await open(player, settings);
    settings.desktopLyricOpen = isOpen;
    final err = lastError;
    if (err != null && messenger != null) {
      messenger.showSnackBar(SnackBar(
        content: Text('桌面歌词启动失败：$err'),
        duration: const Duration(seconds: 6),
        action: AppLog.path == null
            ? null
            : SnackBarAction(
                label: '日志位置',
                onPressed: () => messenger.showSnackBar(
                  SnackBar(content: Text(AppLog.path!)),
                ),
              ),
      ));
    }
  }

  Future<void> open(PlayerService player, SettingsService settings) async {
    if (isOpen) return;
    _player = player;
    _settings = settings;
    lastError = null;

    try {
      if (settings.desktopLyricStandalone) {
        await _openProcess(settings);
      } else {
        await _openMultiWindow(settings);
      }
    } catch (e, st) {
      lastError = '$e';
      AppLog.write('[DesktopLyrics] 打开失败：$e\n$st');
      await close();
      return;
    }

    // 60ms 推送一次（内容未变则跳过）——逐字高亮需要较密的刷新
    _pump = Timer.periodic(const Duration(milliseconds: 60), (_) => _push());
    _push(force: true);
  }

  // -------------------------------------------------------- 独立进程模式（默认）
  //
  // 歌词窗口 = 本程序的另一个进程（`still --desktop-lyrics`）。
  // 这样每个进程只有一个 Flutter 引擎、一个窗口：
  // * Linux 不会出现两个引擎抢 GL 上下文导致的 `BadAccess (GLX)` 闪退；
  // * Windows 的 window_manager 不会误把主窗口设成无边框 / 透明 / 置顶；
  // * 子进程万一崩了也只是歌词窗口没了，主窗口不受牵连。
  Future<void> _openProcess(SettingsService settings) async {
    final frame = '--frame=${settings.desktopLyricX},${settings.desktopLyricY},'
        '${settings.desktopLyricW},${settings.desktopLyricH}';
    final reveal = '--reveal=${settings.desktopLyricRevealSeconds}';
    AppLog.write('[DesktopLyrics] spawn ${Platform.resolvedExecutable} '
        '--desktop-lyrics $frame $reveal');

    final proc = await Process.start(
      Platform.resolvedExecutable,
      ['--desktop-lyrics', frame, reveal],
      environment: {'STILL_DESKTOP_LYRICS': '1'},
    );
    _proc = proc;
    _childReady = false;
    _readyWaiter = Completer<void>();

    _procOut = proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_onProcessLine);
    // stderr 不再直接丢弃：子进程的 Dart 异常 / 插件报错都在这里，
    // 以前 drain 掉等于把「为什么没反应」的唯一线索扔了。
    proc.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((l) {
      if (l.trim().isNotEmpty) AppLog.write('[DesktopLyrics/child stderr] $l');
    });

    unawaited(proc.exitCode.then((code) {
      AppLog.write('[DesktopLyrics] 子进程退出 code=$code');
      if (_proc == proc) {
        _proc = null;
        _childReady = false;
        _pump?.cancel();
        _pump = null;
        _settings?.desktopLyricOpen = false;
        if (!(_readyWaiter?.isCompleted ?? true)) {
          _readyWaiter?.complete();
        }
      }
    }));

    // 握手：子进程显示窗口后会回 `ready`。4 秒内收不到就当失败，
    // 而不是留一个「看不见也关不掉」的幽灵进程。
    await Future.any([
      _readyWaiter!.future,
      Future<void>.delayed(const Duration(seconds: 4)),
    ]);
    if (!_childReady) {
      final alive = _proc != null;
      lastError = alive ? '子进程 4 秒内没有完成握手' : '子进程启动后立即退出（详见日志）';
      AppLog.write('[DesktopLyrics] 握手失败：$lastError');
      if (alive) {
        proc.kill();
        _proc = null;
      }
      throw StateError(lastError!);
    }
    AppLog.write('[DesktopLyrics] 子进程就绪');
  }

  void _onProcessLine(String line) {
    if (!line.startsWith(kLyricsLinePrefix)) {
      if (line.trim().isNotEmpty) debugPrint('[DesktopLyrics/child] $line');
      return;
    }
    try {
      final map = (jsonDecode(line.substring(kLyricsLinePrefix.length)) as Map)
          .cast<String, dynamic>();
      final method = map['method'] as String? ?? '';
      if (method == 'ready') {
        _childReady = true;
        if (!(_readyWaiter?.isCompleted ?? true)) _readyWaiter?.complete();
        return;
      }
      _handleFromChild(MethodCall(method, map['args']), -1);
    } catch (e) {
      debugPrint('[DesktopLyrics] 解析子进程消息失败: $e');
    }
  }

  // ------------------------------------------- 同进程多窗口模式（兼容保留，不推荐）
  Future<void> _openMultiWindow(SettingsService settings) async {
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
  }

  Future<void> close() async {
    _pump?.cancel();
    _pump = null;
    _lastPayload = '';
    _childReady = false;

    final proc = _proc;
    _proc = null;
    if (proc != null) {
      try {
        proc.stdin.writeln('$kLyricsLinePrefix{"__close":true}');
        await proc.stdin.flush();
      } catch (_) {}
      // 给子进程 600ms 自己退出，超时再强杀
      await Future.any([
        proc.exitCode,
        Future<int>.delayed(const Duration(milliseconds: 600), () {
          proc.kill();
          return -1;
        }),
      ]);
      await _procOut?.cancel();
      _procOut = null;
    }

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
        'opaque': s.desktopLyricOpaque,
        'panelOpacity': s.desktopLyricPanelOpacity,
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
    final proc = _proc;
    final player = _player;
    final settings = _settings;
    if ((id == null && proc == null) || player == null || settings == null) {
      return;
    }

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
      if (proc != null) {
        proc.stdin.writeln('$kLyricsLinePrefix$payload');
      } else if (id != null) {
        await DesktopMultiWindow.invokeMethod(id, 'update', payload);
      }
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
      case 'opaque':
        final s = _settings;
        if (s != null) {
          s.desktopLyricOpaque = !s.desktopLyricOpaque;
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
