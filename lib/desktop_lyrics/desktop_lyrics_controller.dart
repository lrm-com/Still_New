import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';

import '../audio/player_service.dart';
import '../models/models.dart';
import '../services/app_log.dart';
import '../services/settings_service.dart';
import '../ui/nav.dart';
import '../ui/shell.dart' show MainSection;
import 'lyrics_ipc.dart';

/// 主窗口侧的桌面歌词控制器。
///
/// 职责：
/// 1. **拉起并看护**歌词子进程（独立进程模式，默认）；
/// 2. 每 60ms 把「当前歌曲 + 当前歌词行 + 样式」推过去；
/// 3. 接收子进程回传的用户操作。
///
/// 启动被拆成四个有名字的阶段，每一步都写日志、失败都有各自的人话错误：
/// `bind`（起回环端口）→ `spawn`（拉起进程）→ `link`（握手）→ `ready`（首帧）。
/// 以前整个过程只有一句「启动失败」，Windows 上查了两轮才定位到是 stdio 的问题。
class DesktopLyricsController {
  DesktopLyricsController._();
  static final DesktopLyricsController instance = DesktopLyricsController._();

  // --- 独立进程模式 ---
  Process? _proc;
  LyricsIpcServer? _ipc;
  StreamSubscription<Map<String, dynamic>>? _ipcSub;

  // --- 兼容的同进程多窗口模式 ---
  int? _windowId;

  PlayerService? _player;
  SettingsService? _settings;
  Timer? _pump;
  String _lastPayload = '';

  /// 用户是不是希望它开着（看护逻辑据此决定要不要自动重启）
  bool _desiredOpen = false;

  /// 最近一次失败原因（UI 用来提示，而不是静默失败）
  String? lastError;

  /// 60 秒内的自动重启次数，防止「起不来 → 重启 → 再起不来」的死循环
  int _restarts = 0;
  DateTime _restartWindow = DateTime.fromMillisecondsSinceEpoch(0);

  bool get isOpen => _windowId != null || _proc != null;

  /// 供设置页 / 托盘判断是否处在「自动重启」中
  bool get isRestarting => _restarts > 0 && !isOpen && _desiredOpen;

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
        duration: const Duration(seconds: 8),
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
    _desiredOpen = true;
    lastError = null;

    try {
      if (settings.desktopLyricStandalone) {
        await _openProcess(settings);
      } else {
        await _openMultiWindow(settings);
      }
    } catch (e, st) {
      lastError = e is LyricsStartupException ? e.message : '$e';
      AppLog.write('[DesktopLyrics] 打开失败：$e\n$st');
      _desiredOpen = false;
      await close();
      return;
    }

    // 60ms 推送一次（内容未变则跳过）——逐字高亮需要较密的刷新
    _pump = Timer.periodic(const Duration(milliseconds: 60), (_) => _push());
    _push(force: true);
  }

  // -------------------------------------------------------- 独立进程模式（默认）
  //
  // 歌词窗口 = 本程序的另一个进程（`still --desktop-lyrics`），
  // 控制通道 = 127.0.0.1 上的一条 TCP 连接（为什么不用 stdio 见 lyrics_ipc.dart）。
  Future<void> _openProcess(SettingsService settings) async {
    // ---- 阶段 1：bind ----
    late final LyricsIpcServer ipc;
    try {
      ipc = await LyricsIpcServer.bind();
    } catch (e) {
      throw LyricsStartupException('bind', '无法在 127.0.0.1 上开启控制端口：$e');
    }
    _ipc = ipc;
    AppLog.write('[DesktopLyrics] bind ok → 127.0.0.1:${ipc.port}');

    // ---- 阶段 2：spawn ----
    final frame = '--frame=${settings.desktopLyricX},${settings.desktopLyricY},'
        '${settings.desktopLyricW},${settings.desktopLyricH}';
    final reveal = '--reveal=${settings.desktopLyricRevealSeconds}';
    final args = [
      '--desktop-lyrics',
      frame,
      reveal,
      '--ipc=127.0.0.1:${ipc.port}',
      '--token=${ipc.token}',
    ];
    AppLog.write('[DesktopLyrics] spawn ${Platform.resolvedExecutable} '
        '${args.where((a) => !a.startsWith('--token=')).join(' ')} --token=***');

    final Process proc;
    try {
      proc = await Process.start(
        Platform.resolvedExecutable,
        args,
        environment: {'STILL_DESKTOP_LYRICS': '1'},
      );
    } catch (e) {
      await _disposeIpc();
      throw LyricsStartupException('spawn', '无法启动歌词进程：$e');
    }
    _proc = proc;

    // 子进程的 stdout/stderr 现在只是**日志**，不再承载协议 ——
    // 必须持续读走，否则管道写满会把子进程卡死。
    for (final (name, stream) in [
      ('stdout', proc.stdout),
      ('stderr', proc.stderr),
    ]) {
      stream.transform(utf8.decoder).transform(const LineSplitter()).listen(
        (l) {
          if (l.trim().isNotEmpty) {
            AppLog.write('[DesktopLyrics/child $name] $l');
          }
        },
        onError: (_) {},
      );
    }

    final exited = Completer<int>();
    unawaited(proc.exitCode.then((code) {
      AppLog.write('[DesktopLyrics] 子进程退出 code=$code '
          '(${LyricsExitCode.describe(code)})');
      if (!exited.isCompleted) exited.complete(code);
      if (_proc == proc) _onChildGone(code);
    }));

    // ---- 阶段 3：link（握手）----
    final linked = await Future.any([
      ipc.waitForClient(const Duration(seconds: 10)),
      exited.future.then((_) => false),
    ]);
    if (!linked) {
      final code = exited.isCompleted ? await exited.future : null;
      await _hardStop(proc);
      throw LyricsStartupException(
        'link',
        code != null
            ? '子进程启动后立即退出：${LyricsExitCode.describe(code)}'
            : '子进程 10 秒内没有连上控制通道（详见日志）',
      );
    }
    AppLog.write('[DesktopLyrics] link ok（子进程已握手）');

    // ---- 阶段 4：ready（首帧）----
    final ready = Completer<void>();
    _ipcSub = ipc.messages.listen((msg) {
      if (msg['t'] == LyricsMsg.ready) {
        if (!ready.isCompleted) ready.complete();
        return;
      }
      if (msg['t'] == LyricsMsg.cmd) {
        unawaited(_onCommand(msg['m'] as String? ?? '', msg['a']));
      }
    });
    ipc.onDisconnect = () {
      AppLog.write('[DesktopLyrics] 控制通道断开');
      if (!ready.isCompleted) ready.complete();
    };

    await Future.any([
      ready.future,
      exited.future,
      Future<void>.delayed(const Duration(seconds: 8)),
    ]);
    if (!ready.isCompleted) {
      final code = exited.isCompleted ? await exited.future : null;
      await _hardStop(proc);
      throw LyricsStartupException(
        'ready',
        code != null
            ? '子进程在显示窗口前退出：${LyricsExitCode.describe(code)}'
            : '子进程 8 秒内没有画出窗口（详见日志）',
      );
    }
    AppLog.write('[DesktopLyrics] 子进程就绪');
  }

  /// 子进程没了：清理，并在「用户还想要它开着」时自动重启一次
  void _onChildGone(int code) {
    _proc = null;
    _pump?.cancel();
    _pump = null;
    _lastPayload = '';
    unawaited(_disposeIpc());

    if (!_desiredOpen) {
      _settings?.desktopLyricOpen = false;
      return;
    }

    final now = DateTime.now();
    if (now.difference(_restartWindow) > const Duration(seconds: 60)) {
      _restartWindow = now;
      _restarts = 0;
    }
    if (_restarts >= 2) {
      AppLog.write('[DesktopLyrics] 子进程反复退出，放弃自动重启');
      lastError = '歌词窗口反复退出：${LyricsExitCode.describe(code)}';
      _desiredOpen = false;
      _settings?.desktopLyricOpen = false;
      return;
    }
    _restarts++;
    final delay = Duration(milliseconds: 400 * _restarts);
    AppLog.write('[DesktopLyrics] ${delay.inMilliseconds}ms 后自动重启'
        '（第 $_restarts 次）');
    Timer(delay, () async {
      final player = _player;
      final settings = _settings;
      if (!_desiredOpen || player == null || settings == null) return;
      try {
        await _openProcess(settings);
        _pump =
            Timer.periodic(const Duration(milliseconds: 60), (_) => _push());
        _push(force: true);
      } catch (e) {
        AppLog.write('[DesktopLyrics] 自动重启失败：$e');
      }
    });
  }

  Future<void> _hardStop(Process proc) async {
    try {
      proc.kill(ProcessSignal.sigkill);
    } catch (_) {}
    if (_proc == proc) _proc = null;
    await _disposeIpc();
  }

  Future<void> _disposeIpc() async {
    await _ipcSub?.cancel();
    _ipcSub = null;
    final ipc = _ipc;
    _ipc = null;
    // 主动收摊时不要再回调「通道断开」，免得日志里出现误导性的一行
    ipc?.onDisconnect = null;
    await ipc?.dispose();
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

    DesktopMultiWindow.setMethodHandler(
        (call, _) => _onCommand(call.method, call.arguments));
  }

  Future<void> close() async {
    _desiredOpen = false;
    _restarts = 0;
    _pump?.cancel();
    _pump = null;
    _lastPayload = '';

    final proc = _proc;
    _proc = null;
    final ipc = _ipc;
    if (proc != null) {
      ipc?.sendBye();
      // 给子进程 800ms 自己收尾，超时再强杀
      await Future.any([
        proc.exitCode,
        Future<int>.delayed(const Duration(milliseconds: 800), () {
          try {
            proc.kill(ProcessSignal.sigkill);
          } catch (_) {}
          return -1;
        }),
      ]);
    }
    await _disposeIpc();

    final id = _windowId;
    _windowId = null;
    if (id != null) {
      try {
        await WindowController.fromWindowId(id).close();
      } catch (e) {
        AppLog.write('[DesktopLyrics] 关闭多窗口失败: $e');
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
        'strokeWidth': s.desktopLyricStrokeWidth,
      };

  Future<void> _push({bool force = false}) async {
    final id = _windowId;
    final ipc = _ipc;
    final player = _player;
    final settings = _settings;
    if ((id == null && ipc == null) || player == null || settings == null) {
      return;
    }

    final idx = player.lyricIndex;
    final lines = player.lyrics.lines;
    final cur = idx >= 0 && idx < lines.length ? lines[idx] : null;
    final nextLine = idx + 1 < lines.length ? lines[idx + 1] : null;
    final afterNext = idx + 2 < lines.length ? lines[idx + 2] : null;
    final position = player.lyricPosition;

    final lineStart = cur?.time ?? Duration.zero;
    final lineEnd = cur?.endTime ??
        nextLine?.time ??
        (cur == null ? Duration.zero : player.duration);
    final nextStart = nextLine?.time ?? Duration.zero;
    final nextEnd = nextLine?.endTime ?? afterNext?.time ?? player.duration;

    final map = <String, Object?>{
      ..._style(settings),
      'title': player.current?.title ?? '',
      'artist': player.current?.artist ?? '',
      'album': player.current?.album ?? '',
      'cover': player.current?.coverPath,
      'lyric': cur?.text ?? (player.current == null ? 'Still' : '♪'),
      'translation': cur?.translation ?? '',
      'nextLyric': nextLine?.text ?? '',
      'hasTranslation': player.hasTranslation,
      'playing': player.playing,
      'positionMs': position.inMilliseconds,
      'lineStartMs': lineStart.inMilliseconds,
      'lineEndMs': lineEnd.inMilliseconds,
      'nextLineStartMs': nextStart.inMilliseconds,
      'nextLineEndMs': nextEnd.inMilliseconds,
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
    };
    final payload = jsonEncode(map);
    if (!force && payload == _lastPayload) return;
    _lastPayload = payload;
    try {
      if (ipc != null) {
        ipc.sendState(map);
      } else if (id != null) {
        await DesktopMultiWindow.invokeMethod(id, 'update', payload);
      }
    } catch (e) {
      AppLog.write('[DesktopLyrics] push failed: $e');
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
    return ((player.position - start).inMilliseconds / total)
        .clamp(0.0, 1.0)
        .toDouble();
  }

  /// 来自歌词窗口的用户操作。
  /// 方法名同时兼容原项目 `desktop_lyrics.html` 的命名（`play-pause` / `lock-toggle` …）。
  Future<dynamic> _onCommand(String method, dynamic args) async {
    final player = _player;
    if (player == null) return null;
    switch (method) {
      case 'toggle':
      case 'play-pause':
        await player.toggle();
      case 'next':
        await player.next();
      case 'previous':
        await player.previous();
      case 'lock':
        _settings?.desktopLyricLocked = args == true;
        await _push(force: true);
      case 'lock-toggle':
        final s = _settings;
        if (s != null) {
          s.desktopLyricLocked = !s.desktopLyricLocked;
          await _push(force: true);
        }
      case 'translation-toggle':
        final settings = _settings;
        if (player.hasTranslation && settings != null) {
          settings.desktopLyricShowTranslation =
              !settings.desktopLyricShowTranslation;
          await _push(force: true);
        }
      case 'opaque':
        // 子进程检测到桌面没有合成器时会发这条：透明窗口会被画成黑块，
        // 自动回退成不透明面板（不是用户点的按钮）。
        final s = _settings;
        if (s != null && !s.desktopLyricOpaque) {
          s.desktopLyricOpaque = true;
          await _push(force: true);
        }
      case 'desktop-settings':
        await _openSettings();
      case 'close':
        await close();
        _settings?.desktopLyricOpen = false;
      case 'geometry':
        // 子窗口拖动 / 缩放结束后回传，记住下次打开的位置与尺寸
        final a = (args as List?)?.cast<num>();
        final s = _settings;
        if (a != null && a.length == 4 && s != null) {
          s.desktopLyricX = a[0].toDouble();
          s.desktopLyricY = a[1].toDouble();
          s.desktopLyricW = a[2].toDouble();
          s.desktopLyricH = a[3].toDouble();
        }
      case 'sync':
        await _push(force: true);
    }
    return null;
  }

  /// 歌词窗口上的齿轮按钮：把主窗口叫到前台并翻到设置页
  Future<void> _openSettings() async {
    try {
      if (!await windowManager.isVisible()) await windowManager.show();
      if (await windowManager.isMinimized()) await windowManager.restore();
      await windowManager.focus();
    } catch (_) {}
    try {
      AppNav.openSection(MainSection.settings);
    } catch (_) {}
  }
}

/// 启动失败：带上失败阶段，错误提示能直接说清是哪一步挂的
class LyricsStartupException implements Exception {
  LyricsStartupException(this.stage, this.message);

  /// bind / spawn / link / ready
  final String stage;
  final String message;

  @override
  String toString() => '[$stage] $message';
}
