import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import '../audio/player_service.dart';
import '../services/app_log.dart';
import '../services/settings_service.dart';
import '../ui/nav.dart';
import '../ui/shell.dart' show MainSection;
import 'lyrics_channel.dart';
import 'lyrics_ipc.dart';

/// 主窗口侧的桌面歌词控制器。
///
/// 核心可靠性与性能机制（对齐 `coriander_player` 与 `SPlayer`）：
/// 1. **串行操作互斥锁 (`_enqueue`)**：杜绝快速连点或启动恢复并发拉起多个子进程；
/// 2. **预挂载监听 + 状态记忆 `waitForReady` + CLI `--init=` 首帧直出**：
///    在 `Process.start` 前即挂载消息订阅，并通过 `LyricsIpcServer.waitForReady` 消除广播流丢包竞态；
///    子进程首帧直接渲染 `--init=` 快照，无需空等首轮轮询；
/// 3. **热驻留秒开复用 (`visibility`)**：日常关闭桌面歌词仅隐藏子窗口并停表（0% CPU），
///    再次点击 `<10ms` 瞬时恢复显示；仅在退出程序、切换窗口模式或重置默认时才销毁子进程；
/// 4. **事件驱动歌词推送 + 500ms 轻量时钟校准**：整首歌词（含逐字时间轴）仅在切歌/换源时发一次，
///    播放中每 500ms 发一次 ~80B 时钟包（跳转/倍速/暂停时即时触发），子进程本地 `Ticker` 跑满高刷。
class DesktopLyricsController {
  DesktopLyricsController._();
  static final DesktopLyricsController instance = DesktopLyricsController._();

  // --- 独立进程模式 ---
  Process? _proc;
  LyricsIpcServer? _ipc;
  StreamSubscription<Map<String, dynamic>>? _ipcSub;
  bool _warmVisible = false;

  // --- 兼容的同进程多窗口模式 ---
  int? _windowId;

  PlayerService? _player;
  SettingsService? _settings;
  Timer? _syncTimer;

  /// 串行化所有开关动作，避免并发竞态
  Future<void> _opChain = Future<void>.value();

  /// 变更追踪缓存
  String _pushedSongKey = '';
  bool _pushedPlaying = false;
  int _pushedOffsetMs = 0;
  double _pushedRate = 1.0;
  String _pushedStyleKey = '';
  int _lastPosMs = 0;
  int _lastPosWallMs = 0;

  /// 用户期望桌面歌词处于可见打开状态
  bool _desiredOpen = false;
  bool _shuttingDown = false;
  Future<void>? _shutdown;

  /// 最近一次失败原因
  String? lastError;

  /// 60 秒内的自动重启次数
  int _restarts = 0;
  DateTime _restartWindow = DateTime.fromMillisecondsSinceEpoch(0);

  bool get isOpen => _windowId != null || (_proc != null && _warmVisible);

  bool get isRestarting => _restarts > 0 && !isOpen && _desiredOpen;

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _opChain = _opChain.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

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

  Future<void> open(PlayerService player, SettingsService settings) =>
      _enqueue(() => _openInternal(player, settings));

  Future<void> _openInternal(
    PlayerService player,
    SettingsService settings,
  ) async {
    if (_shuttingDown || isOpen) return;
    _attachListeners(player, settings);
    _desiredOpen = true;
    lastError = null;

    // 热路径：常驻子进程仍存活且控制通道正常 → 下发最新快照并立刻唤醒窗口（<10ms 秒开）
    if (settings.desktopLyricStandalone &&
        _proc != null &&
        _ipc != null &&
        _ipc!.connected) {
      _warmVisible = true;
      await _pushFullSnapshot();
      _ipc!.sendVisibility(true);
      _startSyncTimer();
      AppLog.write('[DesktopLyrics] 热驻留窗口秒开恢复');
      return;
    }

    try {
      if (settings.desktopLyricStandalone) {
        await _openProcess(player, settings);
      } else {
        await _openMultiWindow(player, settings);
      }
    } catch (e, st) {
      lastError = e is LyricsStartupException ? e.message : '$e';
      AppLog.write('[DesktopLyrics] 打开失败：$e\n$st');
      _desiredOpen = false;
      await _closeInternal(terminate: true);
      return;
    }

    await _pushFullSnapshot();
    _startSyncTimer();
  }

  void _attachListeners(PlayerService player, SettingsService settings) {
    if (!identical(_player, player)) {
      _player?.removeListener(_onPlayerChanged);
      _player?.positionNotifier.removeListener(_onPositionChanged);
      _player = player;
      player.addListener(_onPlayerChanged);
      player.positionNotifier.addListener(_onPositionChanged);
    }
    if (!identical(_settings, settings)) {
      _settings?.removeListener(_onSettingsChanged);
      _settings = settings;
      settings.addListener(_onSettingsChanged);
    }
  }

  void _detachListeners() {
    _player?.removeListener(_onPlayerChanged);
    _player?.positionNotifier.removeListener(_onPositionChanged);
    _settings?.removeListener(_onSettingsChanged);
  }

  // -------------------------------------------------------- 独立进程模式（默认）

  /// 把持久化几何夹到当前屏幕工作区内。
  ///
  /// 关键：必须“完整包含”，而不是只判断有重叠——旧版本 1080p 下
  /// y=964、高 224 的窗口底边 1188 已经出屏，但仍被当成可见。
  Future<Rect> _clampToVisibleScreen(SettingsService settings) async {
    final w = math.min(settings.desktopLyricW, 760.0);
    final h = settings.desktopLyricH.clamp(96.0, 420.0);
    try {
      final displays = await screenRetriever.getAllDisplays();
      if (displays.isEmpty) return Rect.fromLTWH(settings.desktopLyricX, settings.desktopLyricY, w, h);
      final main = await windowManager.getBounds();

      Rect areaOf(Display d) {
        final pos = d.visiblePosition ?? Offset.zero;
        final size = d.visibleSize ?? d.size;
        return pos & size;
      }

      Display target = displays.first;
      for (final d in displays) {
        if (areaOf(d).contains(main.center)) {
          target = d;
          break;
        }
      }
      final area = areaOf(target);
      final maxW = math.max(160.0, area.width - 16);
      final maxH = math.max(96.0, area.height - 16);
      final width = w.clamp(math.min(360.0, maxW), maxW).toDouble();
      final height = h.clamp(math.min(96.0, maxH), maxH).toDouble();
      final minX = area.left + 8;
      final maxX = math.max(minX, area.right - width - 8);
      final minY = area.top + 8;
      final maxY = math.max(minY, area.bottom - height - 8);
      final x = settings.desktopLyricX.clamp(minX, maxX).toDouble();
      final y = settings.desktopLyricY.clamp(minY, maxY).toDouble();
      return Rect.fromLTWH(x, y, width, height);
    } catch (e) {
      AppLog.write('[DesktopLyrics] 坐标夹紧失败，使用原值：$e');
      return Rect.fromLTWH(settings.desktopLyricX, settings.desktopLyricY, w, h);
    }
  }

  Future<void> _openProcess(
    PlayerService player,
    SettingsService settings,
  ) async {
    await _closeInternal(terminate: true);

    // ---- 阶段 1：bind ----
    late final LyricsIpcServer ipc;
    try {
      ipc = await LyricsIpcServer.bind();
    } catch (e) {
      throw LyricsStartupException('bind', '无法在 127.0.0.1 上开启控制端口：$e');
    }
    _ipc = ipc;
    AppLog.write('[DesktopLyrics] bind ok → 127.0.0.1:${ipc.port}');

    // 关键修复：在拉起子进程**之前**先订阅广播流，避免 hello 与 ready 同包到达时丢失 ready！
    _ipcSub = ipc.messages.listen((msg) {
      if (msg['t'] == LyricsMsg.cmd) {
        unawaited(_onCommand(msg['m'] as String? ?? '', msg['a']));
      }
    });
    ipc.onDisconnect = () {
      AppLog.write('[DesktopLyrics] 控制通道断开');
    };

    // ---- 阶段 2：spawn（附带 `--init=` 首帧快照）----
    final initSnapshot = LyricsPayloadCodec.encodeFullSnapshot(
      song: player.current,
      lyrics: player.lyrics,
      hasTranslation: player.hasTranslation,
      playing: player.playing,
      position: player.position,
      settings: settings,
    );
    // 先按当前屏幕工作区夹紧坐标，避免把旧 DPI/旧分辨率下保存的
    // 窗口位置直接传给原生 CreateWindow，导致窗口落在屏幕外。
    final frameRect = await _clampToVisibleScreen(settings);
    settings.desktopLyricX = frameRect.left;
    settings.desktopLyricY = frameRect.top;
    settings.desktopLyricW = frameRect.width;
    settings.desktopLyricH = frameRect.height;
    final frame = '--frame=${frameRect.left},${frameRect.top},'
        '${frameRect.width},${frameRect.height}';
    final reveal = '--reveal=${settings.desktopLyricRevealSeconds}';
    final initArg = '--init=${LyricsWire.encodeInitArg(initSnapshot)}';
    final args = [
      '--desktop-lyrics',
      frame,
      reveal,
      '--ipc=127.0.0.1:${ipc.port}',
      '--token=${ipc.token}',
      initArg,
    ];
    AppLog.write('[DesktopLyrics] spawn ${Platform.resolvedExecutable} '
        '--desktop-lyrics $frame $reveal --ipc=127.0.0.1:${ipc.port}');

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
      if (identical(_proc, proc)) _onChildGone(code);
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

    // ---- 阶段 4：ready（首帧，带状态记忆，绝不丢事件）----
    final gotReady = await Future.any([
      ipc.waitForReady(const Duration(seconds: 8)),
      exited.future.then((_) => false),
    ]);
    if (!gotReady) {
      final code = exited.isCompleted ? await exited.future : null;
      await _hardStop(proc);
      throw LyricsStartupException(
        'ready',
        code != null
            ? '子进程在显示窗口前退出：${LyricsExitCode.describe(code)}'
            : '子进程 8 秒内没有画出窗口（详见日志）',
      );
    }
    _warmVisible = true;
    AppLog.write('[DesktopLyrics] 子进程就绪');
  }

  /// 子进程意外退出：清理并在用户仍期望打开时有限自动拉起
  void _onChildGone(int code) {
    _proc = null;
    _warmVisible = false;
    _syncTimer?.cancel();
    _syncTimer = null;
    _pushedSongKey = '';
    unawaited(_disposeIpc());

    if (!_desiredOpen) {
      _settings?.desktopLyricOpen = false;
      return;
    }

    // Windows 访问违例（0xC0000005）：重试通常只会再次崩溃，直接放弃并留下原因。
    if (code == -1073741819) {
      lastError = '歌词窗口渲染崩溃（0xC0000005）。可尝试关闭“桌面歌词透明/锁定”后重开，或更新显卡驱动。';
      AppLog.write('[DesktopLyrics] 子进程访问违例，停止自动重启');
      _desiredOpen = false;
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
    final delay = Duration(milliseconds: 350 * _restarts);
    AppLog.write('[DesktopLyrics] ${delay.inMilliseconds}ms 后自动重启'
        '（第 $_restarts 次）');
    Timer(delay, () async {
      final player = _player;
      final settings = _settings;
      if (!_desiredOpen || player == null || settings == null) return;
      await _enqueue(() async {
        if (!_desiredOpen || isOpen) return;
        try {
          await _openProcess(player, settings);
          await _pushFullSnapshot();
          _startSyncTimer();
        } catch (e) {
          AppLog.write('[DesktopLyrics] 自动重启失败：$e');
        }
      });
    });
  }

  Future<void> _hardStop(Process proc) async {
    try {
      proc.kill(ProcessSignal.sigkill);
    } catch (_) {}
    if (identical(_proc, proc)) {
      _proc = null;
      _warmVisible = false;
    }
    await _disposeIpc();
  }

  Future<void> _disposeIpc() async {
    await _ipcSub?.cancel();
    _ipcSub = null;
    final ipc = _ipc;
    _ipc = null;
    ipc?.onDisconnect = null;
    await ipc?.dispose();
  }

  // ------------------------------------------- 同进程多窗口模式（兼容保留）
  Future<void> _openMultiWindow(
    PlayerService player,
    SettingsService settings,
  ) async {
    final initSnapshot = LyricsPayloadCodec.encodeFullSnapshot(
      song: player.current,
      lyrics: player.lyrics,
      hasTranslation: player.hasTranslation,
      playing: player.playing,
      position: player.position,
      settings: settings,
    );
    final window = await DesktopMultiWindow.createWindow(jsonEncode({
      'type': 'desktop_lyrics',
      ...initSnapshot,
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

  /// 关闭桌面歌词。
  /// * `terminate == false`（默认）：隐藏常驻热子进程窗口并停止渲染，下次点击 `<10ms` 瞬时重开；
  /// * `terminate == true`：彻底结束子进程（用于主程序退出、切换窗口模式、恢复默认设置）。
  Future<void> close({bool terminate = false}) =>
      _enqueue(() => _closeInternal(terminate: terminate));

  Future<void> shutdown() {
    _shuttingDown = true;
    _desiredOpen = false;
    _syncTimer?.cancel();
    return _shutdown ??= close(terminate: true);
  }

  Future<void> _closeInternal({required bool terminate}) async {
    _desiredOpen = false;
    _restarts = 0;
    _syncTimer?.cancel();
    _syncTimer = null;

    if (!terminate &&
        _proc != null &&
        _ipc != null &&
        _ipc!.connected &&
        _windowId == null) {
      _warmVisible = false;
      _ipc!.sendVisibility(false);
      AppLog.write('[DesktopLyrics] 隐藏窗口（保持热进程待命）');
      return;
    }

    _warmVisible = false;
    _pushedSongKey = '';
    if (terminate) {
      _detachListeners();
    }

    final proc = _proc;
    _proc = null;
    final ipc = _ipc;
    if (proc != null) {
      ipc?.sendBye();
      await Future.any([
        proc.exitCode,
        Future<int>.delayed(const Duration(milliseconds: 500), () {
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

  // ---------------------------------------------------------------- 状态推送

  String _computeSongKey(PlayerService p) =>
      '${p.current?.path ?? ''}|${p.lyrics.id}|${p.lyrics.lines.length}|${p.hasTranslation}';

  void _startSyncTimer() {
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) {
        // SettingsService 的 notify 可能被高频 UI 覆盖/漏掉；用轻量样式指纹
        // 兜底，保证颜色/字号/透明度在 500ms 内到达歌词窗口。
        final s = _settings;
        if (s != null && isOpen && _styleKey(s) != _pushedStyleKey) {
          unawaited(_pushStyle());
        }
        unawaited(_pushSync());
      },
    );
  }

  Future<void> _sendFrame(Map<String, Object?> payload) async {
    final ipc = _ipc;
    final id = _windowId;
    if (ipc != null && ipc.connected) {
      ipc.sendState(payload);
    } else if (id != null) {
      try {
        await DesktopMultiWindow.invokeMethod(id, 'update', jsonEncode(payload));
      } catch (e) {
        AppLog.write('[DesktopLyrics] multi_window push failed: $e');
      }
    }
  }

  Future<void> _pushFullSnapshot() async {
    final player = _player;
    final settings = _settings;
    if (!isOpen || player == null || settings == null) return;
    _pushedSongKey = _computeSongKey(player);
    _pushedPlaying = player.playing;
    _pushedOffsetMs = settings.lyricOffsetMs;
    _pushedRate = settings.playbackRate;
    _pushedStyleKey = _styleKey(settings);
    _lastPosMs = player.position.inMilliseconds;
    _lastPosWallMs = DateTime.now().millisecondsSinceEpoch;

    await _sendFrame(LyricsPayloadCodec.encodeFullSnapshot(
      song: player.current,
      lyrics: player.lyrics,
      hasTranslation: player.hasTranslation,
      playing: player.playing,
      position: player.position,
      settings: settings,
    ));
  }

  Future<void> _pushSong() async {
    final player = _player;
    if (!isOpen || player == null) return;
    _pushedSongKey = _computeSongKey(player);
    await _sendFrame(LyricsPayloadCodec.encodeSong(
      song: player.current,
      lyrics: player.lyrics,
      hasTranslation: player.hasTranslation,
    ));
    await _pushSync();
  }

  Future<void> _pushSync() async {
    final player = _player;
    final settings = _settings;
    if (!isOpen || player == null || settings == null) return;
    _pushedPlaying = player.playing;
    _pushedOffsetMs = settings.lyricOffsetMs;
    _pushedRate = settings.playbackRate;
    _lastPosMs = player.position.inMilliseconds;
    _lastPosWallMs = DateTime.now().millisecondsSinceEpoch;

    await _sendFrame(LyricsPayloadCodec.encodeSync(
      playing: player.playing,
      position: player.position,
      offsetMs: settings.lyricOffsetMs,
      playbackRate: settings.playbackRate,
    ));
  }

  Future<void> _pushStyle() async {
    final settings = _settings;
    if (!isOpen || settings == null) return;
    _pushedStyleKey = _styleKey(settings);
    await _sendFrame(LyricsPayloadCodec.encodeStyle(settings));
  }

  String _styleKey(SettingsService s) => [
        s.desktopLyricLocked,
        s.desktopLyricOpaque,
        s.desktopLyricPanelOpacity,
        s.desktopLyricBackdropBlur,
        s.desktopLyricDoubleLine,
        s.desktopLyricShowTranslation,
        s.desktopLyricWordByWord,
        s.desktopLyricSwitchAnimation,
        s.desktopLyricAlign.name,
        s.desktopLyricFontSize,
        s.desktopLyricSecondLineScale,
        s.desktopLyricFontWeight,
        s.desktopLyricPlayedColor,
        s.desktopLyricPendingColor,
        s.desktopLyricStrokeColor,
        s.desktopLyricStrokeWidth,
      ].join('|');

  void _onPlayerChanged() {
    final player = _player;
    if (!isOpen || player == null) return;
    final key = _computeSongKey(player);
    if (key != _pushedSongKey) {
      unawaited(_pushSong());
      return;
    }
    if (player.playing != _pushedPlaying) {
      unawaited(_pushSync());
    }
  }

  void _onPositionChanged() {
    final player = _player;
    if (!isOpen || player == null) return;
    final nowWall = DateTime.now().millisecondsSinceEpoch;
    final actualMs = player.position.inMilliseconds;
    final wallDelta = (nowWall - _lastPosWallMs).clamp(0, 5000);
    final expectedMs = _pushedPlaying
        ? _lastPosMs + (wallDelta * _pushedRate).round()
        : _lastPosMs;
    _lastPosMs = actualMs;
    _lastPosWallMs = nowWall;

    // 发生拖拽进度条或点击歌词跳转时立刻同步，零感知延迟
    if ((actualMs - expectedMs).abs() > 260) {
      unawaited(_pushSync());
    }
  }

  void _onSettingsChanged() {
    final settings = _settings;
    if (!isOpen || settings == null) return;
    unawaited(_pushStyle());
    if (settings.lyricOffsetMs != _pushedOffsetMs ||
        (settings.playbackRate - _pushedRate).abs() > 0.0001) {
      unawaited(_pushSync());
    }
  }

  /// 来自歌词窗口的用户操作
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
      case 'prev':
        await player.previous();
      case 'lock':
        _settings?.desktopLyricLocked = args == true;
      case 'lock-toggle':
        final s = _settings;
        if (s != null) {
          s.desktopLyricLocked = !s.desktopLyricLocked;
        }
      case 'translation-toggle':
        final s = _settings;
        if (player.hasTranslation && s != null) {
          s.desktopLyricShowTranslation = !s.desktopLyricShowTranslation;
        }
      case 'opaque':
        final s = _settings;
        if (s != null && !s.desktopLyricOpaque) {
          s.desktopLyricOpaque = true;
        }
      case 'main':
        await _focusMainWindow();
      case 'desktop-settings':
        await _openSettings();
      case 'close':
        await close();
        _settings?.desktopLyricOpen = false;
      case 'geometry':
        final a = (args as List?)?.cast<num>();
        final s = _settings;
        if (a != null && a.length == 4 && s != null) {
          s.desktopLyricX = a[0].toDouble();
          s.desktopLyricY = a[1].toDouble();
          s.desktopLyricW = a[2].toDouble();
          s.desktopLyricH = a[3].toDouble();
        }
      case 'sync':
        await _pushFullSnapshot();
    }
    return null;
  }

  Future<void> _focusMainWindow() async {
    try {
      await windowManager.setSkipTaskbar(false);
      if (!await windowManager.isVisible()) await windowManager.show();
      if (await windowManager.isMinimized()) await windowManager.restore();
      await windowManager.focus();
    } catch (_) {}
  }

  Future<void> _openSettings() async {
    await _focusMainWindow();
    try {
      AppNav.openSection(MainSection.settings);
    } catch (_) {}
  }
}

/// 启动失败：带上失败阶段（bind / spawn / link / ready）
class LyricsStartupException implements Exception {
  LyricsStartupException(this.stage, this.message);

  final String stage;
  final String message;

  @override
  String toString() => '[$stage] $message';
}
