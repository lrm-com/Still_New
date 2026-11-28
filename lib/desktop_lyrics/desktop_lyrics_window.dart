import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import '../models/models.dart';
import '../core/lyric_clock.dart';
import '../services/app_log.dart';
import '../services/settings_service.dart';
import '../ui/widgets/karaoke_text.dart';
import '../ui/widgets/tooltip_semantics_boundary.dart';
import 'lyrics_channel.dart';
import 'lyrics_ipc.dart';
import 'lyrics_native.dart';

/// SPlayer 同款缓动曲线：`cubic-bezier(0.55, 0, 0.1, 1)`，过渡时长 600ms
const Cubic kSPlayerLyricCurve = Cubic(0.55, 0.0, 0.1, 1.0);
const Duration kSPlayerSwitchDuration = Duration(milliseconds: 600);

/// 行索引与逐字高亮使用相同的歌词时间，不提前切换当前行。
const int kSPlayerLookaheadMs = 0;

double _revealSeconds = 3;

/// 独立进程模式的入口：`still --desktop-lyrics --ipc=… --token=… --init=…`。
///
/// 对齐 `coriander_player` 子窗口启动范式，彻底根除慢启动与首帧死锁：
/// 1. 解析命令行（含 `--init=` 首帧完整数据快照）；
/// 2. **立即调用 `runApp(...)`** —— 绝不在 `runApp` 之前 `await windowManager.waitUntilReadyToShow`
///    （Windows / Linux 原生层需等 Dart 渲染首帧才会触发 `ReadyToShow`，在 `runApp` 前等待必死锁或超时）；
/// 3. 控制通道握手与原生窗口无边框/置顶/越界校正并行异步执行，首帧渲染完成即上报 `ready`。
Future<void> runDesktopLyricsProcess(List<String> args) async {
  AppLog.write('[lyrics] stage=args');
  final ipcArgs = LyricsIpcArgs.parse(args);
  if (ipcArgs == null) {
    AppLog.write('[lyrics] 缺少 --ipc/--token，退出');
    exit(LyricsExitCode.badArgs);
  }

  _revealSeconds = _parseReveal(args);
  final channel = SocketLyricsChannel();
  final windowConfigured = Completer<void>();

  // 立即启动 Flutter 渲染树（首帧即渲染 `--init=` 中的真实歌词与样式）
  runApp(
    DesktopLyricsWindow(
      channel: channel,
      initialState: ipcArgs.initPayload,
      windowConfigured: windowConfigured.future,
    ),
  );

  // 并行完成控制通道握手与原生窗口属性配置
  unawaited(_connectControlChannel(ipcArgs, channel));
  unawaited(
    _configureLyricsWindow(args).whenComplete(() {
      if (!windowConfigured.isCompleted) windowConfigured.complete();
    }),
  );
}

Future<void> _connectControlChannel(
  LyricsIpcArgs ipcArgs,
  SocketLyricsChannel channel,
) async {
  AppLog.write('[lyrics] stage=connect → ${ipcArgs.host}:${ipcArgs.port}');
  try {
    final client = await LyricsIpcClient.connect(
      host: ipcArgs.host,
      port: ipcArgs.port,
      token: ipcArgs.token,
      onStage: (s) => AppLog.write('[lyrics] ipc: $s'),
    );
    channel.attach(client);
    unawaited(
      client.closed.then((code) async {
        AppLog.write(
          '[lyrics] 通道结束 code=$code '
          '(${LyricsExitCode.describe(code)})，退出',
        );
        await channel.dispose();
        await AppLog.dispose();
        exit(code);
      }),
    );
  } on LyricsIpcException catch (e) {
    AppLog.write('[lyrics] 控制通道建立失败：${e.message}');
    await AppLog.dispose();
    exit(e.exitCode);
  } catch (e, st) {
    AppLog.write('[lyrics] 控制通道未知异常：$e\n$st');
    await AppLog.dispose();
    exit(LyricsExitCode.connectFailed);
  }
}

Future<void> _configureLyricsWindow(List<String> args) async {
  try {
    AppLog.write('[lyrics] stage=window');
    await windowManager.ensureInitialized();
    // 必须先走一次 waitUntilReadyToShow：window_manager 的 Windows 实现
    // 会在这里创建 ITaskbarList COM 对象；否则随后 setSkipTaskbar 解引用
    // 空 taskbar_ 指针，直接 0xC0000005。
    await windowManager.waitUntilReadyToShow();
    // 坐标已由主进程按当前屏幕工作区夹紧；子进程不再重新查显示器。
    final rect = _parseFrame(args);
    AppLog.write('[lyrics] frame=$rect reveal=$_revealSeconds');

    await windowManager.setAsFrameless();
    await windowManager.setBackgroundColor(Colors.transparent);
    try {
      await windowManager.setHasShadow(false);
    } catch (_) {}
    await windowManager.setMinimumSize(const Size(360, 56));
    await windowManager.setBounds(rect);
    await windowManager.setSkipTaskbar(true);
    await LyricsNative.setKeepAbove(true);
    await windowManager.show();
    AppLog.write('[lyrics] stage=window-shown');
  } catch (e, st) {
    AppLog.write('[lyrics] 建窗失败：$e\n$st');
    await AppLog.dispose();
    exit(LyricsExitCode.startupError);
  }
}

double _parseReveal(List<String> args) {
  for (final a in args) {
    if (a.startsWith('--reveal=')) {
      return double.tryParse(a.substring(9))?.clamp(0.0, 30.0).toDouble() ?? 3;
    }
  }
  return 3;
}

/// `--frame=x,y,w,h`
Rect _parseFrame(List<String> args) {
  for (final a in args) {
    if (!a.startsWith('--frame=')) continue;
    final n = a.substring(8).split(',').map(double.tryParse).toList();
    if (n.length == 4 && !n.contains(null)) {
      return Rect.fromLTWH(n[0]!, n[1]!, n[2]!, n[3]!);
    }
  }
  return const Rect.fromLTWH(240, 680, 960, 180);
}

// ============================================================================
// 桌面歌词窗口主体
// ============================================================================

const double _kPanelRadius = 12;

/// 锁定状态的临时控制栏在空闲后收起。
const Duration _kHoverIdle = Duration(milliseconds: 1000);
const Color _kPanelBase = Color(0xFF0A0D16);

class DesktopLyricsWindow extends StatefulWidget {
  const DesktopLyricsWindow({
    super.key,
    required this.channel,
    this.initialState,
    this.windowConfigured,
  });

  final LyricsChannel channel;
  final Map<String, dynamic>? initialState;
  final Future<void>? windowConfigured;

  @override
  State<DesktopLyricsWindow> createState() => _DesktopLyricsWindowState();
}

class _DesktopLyricsWindowState extends State<DesktopLyricsWindow>
    with WindowListener {
  Timer? _frameTimer;
  int? _frameIntervalMs;
  final LyricClock _timeline = LyricClock();
  final ValueNotifier<Duration> _clock = ValueNotifier(Duration.zero);

  StreamSubscription<Map<String, dynamic>>? _sub;
  Timer? _cursorTimer;
  Timer? _revealTimer;
  Timer? _hoverTimer;
  Timer? _geometryDebounce;

  bool _visible = true;
  bool _hovering = false;
  bool _cursorInside = false;
  bool? _windowsIgnoreMouse;
  bool _revealing = true;
  bool _windowListenerAttached = false;
  bool _windowConfigured = false;

  /// 顶栏矩形（锁定时在穿透区里为顶栏「挖洞」保留解锁按钮可点击）
  final GlobalKey _topBarKey = GlobalKey();
  String _lastRegion = '';

  // ---- 歌曲与整首歌词数据 ----
  String _title = '';
  String _artist = '';
  String _album = '';
  String? _cover;
  bool _pureMusic = false;
  bool _synced = false;
  List<LyricLine> _lines = const [];

  // ---- 本地高精度播放时钟 ----
  bool _playing = false;
  int _offsetMs = 0;
  double _rate = 1.0;

  // ---- 外观与行为设置 ----
  bool _locked = false;
  bool _opaque = false;
  double _panelOpacity = 0.32;
  double _backdropBlur = 0;
  bool _doubleLine = true;
  bool _showTranslation = true;
  bool _wordByWord = true;
  bool _switchAnimation = true;
  DesktopLyricAlign _align = DesktopLyricAlign.both;
  double _fontSize = 30;
  double _secondLineScale = 0.80;
  int _fontWeight = 900;
  int _playedColor = 0xFF22FF66;
  int _pendingColor = 0xFFFFFFFF;
  int _strokeColor = 0xCC000000;
  double _strokeWidth = 3.0;

  bool get _canDriveWindow => widget.channel.ownsWindow;

  @override
  void initState() {
    super.initState();
    if (widget.initialState != null) {
      _ingestFrame(widget.initialState!, initial: true);
    }
    _sub = widget.channel.updates.listen(_ingestFrame);
    _send('sync');
    _checkCompositor();
    _attachWindowListener();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _finishStartup();
    });

    if (_revealSeconds <= 0) {
      _revealing = false;
    } else {
      _revealTimer = Timer(
        Duration(milliseconds: (_revealSeconds * 1000).round()),
        () {
          if (!mounted) return;
          setState(() => _revealing = false);
          _applyLock();
        },
      );
    }
    _syncTicker();
  }

  Future<void> _attachWindowListener() async {
    if (!_canDriveWindow) return;
    try {
      await windowManager.ensureInitialized();
      windowManager.addListener(this);
      _windowListenerAttached = true;
    } catch (_) {}
  }

  /// 等窗口配置完成 + show 之后再发 ready/应用穿透，避免在
  /// setBounds / setAsFrameless / show 过程中切换 WS_EX_LAYERED 造成竞态崩溃。
  Future<void> _finishStartup() async {
    try {
      await widget.windowConfigured;
    } catch (_) {}
    if (!mounted) return;
    _windowConfigured = true;
    _send('ready');
    AppLog.write('[lyrics] stage=ready（首帧已出）');
    _syncCursorWatcher();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (mounted) _applyLock();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _cursorTimer?.cancel();
    _revealTimer?.cancel();
    _hoverTimer?.cancel();
    _geometryDebounce?.cancel();
    if (_windowListenerAttached) {
      windowManager.removeListener(this);
    }
    _frameTimer?.cancel();
    _clock.dispose();
    super.dispose();
  }

  @override
  void onWindowMoved() => _scheduleReportGeometry();

  @override
  void onWindowResized() => _scheduleReportGeometry();

  void _scheduleReportGeometry() {
    if (!_canDriveWindow) return;
    _geometryDebounce?.cancel();
    _geometryDebounce = Timer(
      const Duration(milliseconds: 220),
      _reportGeometry,
    );
  }

  bool get _chromeVisible => _hovering || (_revealing && !_locked);

  Future<void> _checkCompositor() async {
    if (!_canDriveWindow) return;
    final ok = await LyricsNative.isComposited();
    if (!ok && !_opaque) _send('opaque');
  }

  // ------------------------------------------------------------ 消息解析与本地时钟

  void _ingestFrame(Map<String, dynamic> data, {bool initial = false}) {
    if (!mounted && !initial) return;
    final kind = data['_kind'] as String?;

    if (kind == 'visibility') {
      final vis = data['visible'] == true;
      if (_visible != vis) {
        setState(() {
          _visible = vis;
          if (!vis) {
            _hoverTimer?.cancel();
            _hovering = false;
            _revealing = false;
          }
        });
        _syncTicker();
        _syncCursorWatcher();
      }
      if (_canDriveWindow) {
        unawaited(_applyWindowVisibility(vis));
      }
      return;
    }

    final prevLocked = _locked;

    void applyUpdate() {
      switch (kind) {
        case 'full':
          final songMap = data['song'];
          final styleMap = data['style'];
          final syncMap = data['sync'];
          if (songMap is Map) _applySongMap(songMap.cast<String, dynamic>());
          if (styleMap is Map) _applyStyleMap(styleMap.cast<String, dynamic>());
          if (syncMap is Map) {
            _applySyncMap(syncMap.cast<String, dynamic>(), forceSnap: true);
          }
        case 'song':
          _applySongMap(data);
        case 'style':
          _applyStyleMap(data);
        case 'sync':
          _applySyncMap(data);
        default:
          // 兼容旧版平铺状态帧
          _applyLegacyMap(data);
      }
    }

    if (initial) {
      applyUpdate();
    } else if (kind == 'sync') {
      final wasPlaying = _playing;
      applyUpdate();
      if (wasPlaying != _playing && mounted) {
        setState(() {});
      }
    } else {
      setState(applyUpdate);
    }

    if (!initial) {
      if (_locked != prevLocked) _syncCursorWatcher();
      _applyLock();
      _syncTicker();
    }
  }

  Future<void> _applyWindowVisibility(bool vis) async {
    try {
      if (vis) {
        await windowManager.show();
        await LyricsNative.setKeepAbove(true);
        _applyLock();
        if (_revealSeconds > 0 && !_locked) {
          _revealTimer?.cancel();
          setState(() => _revealing = true);
          _revealTimer = Timer(
            Duration(milliseconds: (_revealSeconds * 1000).round()),
            () {
              if (!mounted) return;
              setState(() => _revealing = false);
              _applyLock();
            },
          );
        }
      } else {
        await windowManager.hide();
      }
    } catch (_) {}
  }

  void _applySongMap(Map<String, dynamic> m) {
    _title = (m['title'] ?? '').toString();
    _artist = (m['artist'] ?? '').toString();
    _album = (m['album'] ?? '').toString();
    _cover = m['cover'] as String?;
    _pureMusic = m['pureMusic'] == true;
    _synced = m['synced'] == true;
    final rawLines = m['lines'];
    if (rawLines is List) {
      _lines = [
        for (final item in rawLines)
          if (item is Map)
            LyricsPayloadCodec.decodeLine(item.cast<String, dynamic>()),
      ];
    } else {
      _lines = const [];
    }
  }

  void _applyStyleMap(Map<String, dynamic> m) {
    _locked = m['locked'] == true;
    _opaque = m['opaque'] == true;
    _panelOpacity = ((m['panelOpacity'] as num?)?.toDouble() ?? _panelOpacity)
        .clamp(0.0, 1.0)
        .toDouble();
    _backdropBlur = ((m['backdropBlur'] as num?)?.toDouble() ?? _backdropBlur)
        .clamp(0.0, 24.0)
        .toDouble();
    _doubleLine = m['doubleLine'] != false;
    _showTranslation = m['showTranslation'] != false;
    _wordByWord = m['wordByWord'] != false;
    _switchAnimation = m['switchAnimation'] != false;
    final alignName = m['align'] as String?;
    if (alignName != null) {
      _align = DesktopLyricAlign.values.firstWhere(
        (e) => e.name == alignName,
        orElse: () => DesktopLyricAlign.both,
      );
    }
    _fontSize = ((m['fontSize'] as num?)?.toDouble() ?? _fontSize)
        .clamp(20.0, 72.0)
        .toDouble();
    _secondLineScale =
        ((m['secondLineScale'] as num?)?.toDouble() ?? _secondLineScale)
            .clamp(0.4, 1.0)
            .toDouble();
    _fontWeight = (m['fontWeight'] as num?)?.toInt() ?? _fontWeight;
    _playedColor = (m['playedColor'] as num?)?.toInt() ?? _playedColor;
    _pendingColor = (m['pendingColor'] as num?)?.toInt() ?? _pendingColor;
    _strokeColor = (m['strokeColor'] as num?)?.toInt() ?? _strokeColor;
    _strokeWidth = ((m['strokeWidth'] as num?)?.toDouble() ?? _strokeWidth)
        .clamp(0.0, 10.0)
        .toDouble();
  }

  void _applySyncMap(Map<String, dynamic> m, {bool forceSnap = false}) {
    final oldOffset = _offsetMs;
    _playing = m['playing'] == true;
    _offsetMs = (m['offsetMs'] as num?)?.toInt() ?? _offsetMs;
    _rate = (m['rate'] as num?)?.toDouble() ?? _rate;
    var rawPos = (m['posMs'] as num?)?.toInt() ?? 0;
    final sentAt = (m['sentAt'] as num?)?.toInt();
    if (_playing && sentAt != null) {
      final transit = (DateTime.now().millisecondsSinceEpoch - sentAt).clamp(
        0,
        120,
      );
      rawPos += (transit * _rate).round();
    }
    _reanchorClock(rawPos, forceSnap: forceSnap || oldOffset != _offsetMs);
  }

  void _applyLegacyMap(Map<String, dynamic> m) {
    _applyStyleMap(m);
    _title = (m['title'] ?? '').toString();
    _artist = (m['artist'] ?? '').toString();
    _album = (m['album'] ?? '').toString();
    _cover = m['cover'] as String?;
    _playing = m['playing'] == true;
    final curText = m['lyric'] as String? ?? '';
    final tran = m['translation'] as String?;
    final nextText = m['nextLyric'] as String? ?? '';
    final startMs = (m['lineStartMs'] as num?)?.toInt() ?? 0;
    final endMs = (m['lineEndMs'] as num?)?.toInt() ?? (startMs + 4000);
    final nextStartMs = (m['nextLineStartMs'] as num?)?.toInt() ?? endMs;
    final nextEndMs =
        (m['nextLineEndMs'] as num?)?.toInt() ?? (nextStartMs + 4000);
    final words = <LyricWord>[
      for (final w in (m['words'] as List? ?? const []))
        if (w is Map)
          LyricWord(
            text: w['text']?.toString() ?? '',
            time: Duration(milliseconds: (w['startMs'] as num?)?.toInt() ?? 0),
            endTime: Duration(milliseconds: (w['endMs'] as num?)?.toInt() ?? 0),
          ),
    ];
    _lines = [
      if (curText.isNotEmpty)
        LyricLine(
          time: Duration(milliseconds: startMs),
          endTime: Duration(milliseconds: endMs),
          text: curText,
          translation: (tran != null && tran.isNotEmpty) ? tran : null,
          words: words,
        ),
      if (nextText.isNotEmpty)
        LyricLine(
          time: Duration(milliseconds: nextStartMs),
          endTime: Duration(milliseconds: nextEndMs),
          text: nextText,
        ),
    ];
    _synced = _lines.isNotEmpty;
    _reanchorClock((m['positionMs'] as num?)?.toInt() ?? 0, forceSnap: true);
  }

  void _reanchorClock(int rawPosMs, {bool forceSnap = false}) {
    _timeline.sync(
      positionMs: rawPosMs + _offsetMs,
      playing: _playing,
      rate: _rate,
      force: forceSnap,
    );
    _clock.value = Duration(milliseconds: _timeline.positionMs);
  }

  void _syncTicker() {
    final shouldTick = _visible && _playing && _synced && _lines.isNotEmpty;
    final interval = _wordByWord ? 16 : 100;
    if (!shouldTick || _frameIntervalMs != interval) {
      _frameTimer?.cancel();
      _frameTimer = null;
      _frameIntervalMs = null;
    }
    if (shouldTick && _frameTimer == null) {
      _frameIntervalMs = interval;
      _frameTimer = Timer.periodic(
        Duration(milliseconds: interval),
        (_) => _onTick(),
      );
    }
  }

  void _onTick() {
    if (!_visible || !_playing) return;
    final ms = _timeline.positionMs;
    if (ms == _clock.value.inMilliseconds) return;
    _clock.value = Duration(milliseconds: ms);
  }

  // ------------------------------------------------------------ 悬停与鼠标穿透

  /// 解锁态悬停期间始终显示背景；锁定态只短暂露出解锁按钮。
  void _poke() {
    if (!mounted) return;
    if (!_hovering) {
      setState(() {
        _hovering = true;
        _revealing = false;
      });
      _applyLock();
    }
    _hoverTimer?.cancel();
    // In the unlocked window hover means pointer presence, not mouse motion.
    // Keep the background visible until exit; only locked mode uses idle timeout.
    if (_locked) {
      _hoverTimer = Timer(_kHoverIdle, () {
        if (!mounted) return;
        _hideChrome();
      });
    }
  }

  void _hideChrome() {
    if (!mounted) return;
    _hoverTimer?.cancel();
    if (_hovering || _revealing) {
      setState(() {
        _hovering = false;
        _revealing = false;
      });
    }
    _applyLock();
  }

  void _syncCursorWatcher() {
    _cursorTimer?.cancel();
    if (!_visible || !_locked || !_canDriveWindow) {
      if (_visible && !_locked) _refreshHoverOnce();
      return;
    }
    _cursorTimer = Timer.periodic(
      const Duration(milliseconds: 160),
      (_) => _pollCursor(),
    );
  }

  Future<void> _refreshHoverOnce() async {
    if (!_canDriveWindow) return;
    try {
      final cursor = await screenRetriever.getCursorScreenPoint();
      final bounds = await windowManager.getBounds();
      if (bounds.contains(cursor)) _poke();
    } catch (_) {}
  }

  Future<void> _pollCursor() async {
    if (!mounted || !_locked || !_visible) return;
    try {
      final cursor = await screenRetriever.getCursorScreenPoint();
      final bounds = await windowManager.getBounds();
      final inside = bounds.contains(cursor);
      if (inside != _cursorInside) {
        _cursorInside = inside;
        if (inside) {
          _poke();
        } else {
          _hideChrome();
        }
      }
      if (Platform.isWindows) {
        await _applyLock(cursor: cursor, bounds: bounds);
      }
    } catch (_) {}
  }

  Future<void> _applyLock({Offset? cursor, Rect? bounds}) async {
    if (!_canDriveWindow || !_windowConfigured) return;

    if (Platform.isWindows) {
      var ignoreMouse = _locked;
      if (_locked && _hovering) {
        try {
          cursor ??= await screenRetriever.getCursorScreenPoint();
          bounds ??= await windowManager.getBounds();
          final topBar = _topBarScreenRect(bounds);
          ignoreMouse = topBar == null || !topBar.contains(cursor);
        } catch (_) {
          ignoreMouse = true;
        }
      }
      if (_windowsIgnoreMouse != ignoreMouse) {
        _windowsIgnoreMouse = ignoreMouse;
        await LyricsNative.setClickThrough(ignoreMouse);
      }
      return;
    }

    if (!_locked) {
      if (_lastRegion == 'normal') return;
      _lastRegion = 'normal';
      await LyricsNative.setInputRegion(null);
      return;
    }

    final holes = <Rect>[];
    if (_hovering) {
      final rect = _topBarRect();
      if (rect == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _locked && _hovering) _applyLock();
        });
      } else {
        holes.add(rect);
      }
    }
    final key = holes.isEmpty
        ? 'through'
        : 'hole:${holes.first.left.round()},${holes.first.top.round()},'
              '${holes.first.width.round()},${holes.first.height.round()}';
    if (key == _lastRegion) return;
    _lastRegion = key;
    await LyricsNative.setInputRegion(holes);
  }

  Rect? _topBarRect() {
    final ctx = _topBarKey.currentContext;
    if (ctx == null) return null;
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final origin = box.localToGlobal(Offset.zero);
    final dpr =
        MediaQuery.maybeOf(ctx)?.devicePixelRatio ??
        View.of(ctx).devicePixelRatio;
    final r = Rect.fromLTWH(
      origin.dx - 6,
      origin.dy - 6,
      box.size.width + 12,
      box.size.height + 12,
    );
    return Rect.fromLTWH(
      r.left * dpr,
      r.top * dpr,
      r.width * dpr,
      r.height * dpr,
    );
  }

  Rect? _topBarScreenRect(Rect bounds) {
    final ctx = _topBarKey.currentContext;
    if (ctx == null) return null;
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final origin = box.localToGlobal(Offset.zero);
    return Rect.fromLTWH(
      bounds.left + origin.dx - 6,
      bounds.top + origin.dy - 6,
      box.size.width + 12,
      box.size.height + 12,
    );
  }

  Future<void> _reportGeometry() async {
    if (!_canDriveWindow) return;
    try {
      final pos = await windowManager.getPosition();
      final size = await windowManager.getSize();
      _send('geometry', [pos.dx, pos.dy, size.width, size.height]);
    } catch (_) {}
  }

  void _send(String method, [dynamic args]) =>
      widget.channel.send(method, args);

  // ------------------------------------------------------------ UI 构建

  @override
  Widget build(BuildContext context) {
    // 悬停才出现的「淡淡一层」背景；锁定态只露出顶栏与解锁按钮。
    // 打开后的 3s 自动展示只显示顶栏，不再整块变暗。
    final showPanel = (_hovering && !_locked) || _opaque;
    final showTopBar = _chromeVisible;

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
      home: Scaffold(
        backgroundColor: Colors.transparent,
        body: MouseRegion(
          onEnter: (_) => _poke(),
          onHover: (_) => _poke(),
          onExit: (_) => _hideChrome(),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: SizedBox(
                  height: double.infinity,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(_kPanelRadius),
                    child: _BackdropBlurLayer(
                      sigma: showPanel && !_opaque ? _backdropBlur : 0,
                      child: AnimatedContainer(
                        key: const ValueKey('desktop-lyrics-panel'),
                        duration: const Duration(milliseconds: 250),
                        curve: Curves.easeOut,
                        decoration: BoxDecoration(
                          color: _opaque
                              ? _kPanelBase
                              : (showPanel
                                    ? _kPanelBase.withOpacity(_panelOpacity)
                                    : Colors.transparent),
                          borderRadius: BorderRadius.circular(_kPanelRadius),
                          // Keep the same inset in both states so the lyric
                          // stage cannot jump when the border fades in.
                          border: Border.all(
                            color: showPanel
                                ? Colors.white.withOpacity(0.10)
                                : Colors.transparent,
                          ),
                        ),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            // 1. 拖拽层 + SPlayer 同款双行/逐字歌词舞台
                            GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onPanStart: (_locked || !_canDriveWindow)
                                  ? null
                                  : (_) => windowManager.startDragging(),
                              onPanEnd: (_locked || !_canDriveWindow)
                                  ? null
                                  : (_) => _reportGeometry(),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  14,
                                  60,
                                  14,
                                  12,
                                ),
                                child: RepaintBoundary(
                                  child: DesktopLyricsStage(
                                    title: _title,
                                    artist: _artist,
                                    pureMusic: _pureMusic,
                                    synced: _synced,
                                    lines: _lines,
                                    clock: _clock,
                                    doubleLine: _doubleLine,
                                    showTranslation: _showTranslation,
                                    wordByWord: _wordByWord,
                                    switchAnimation: _switchAnimation,
                                    align: _align,
                                    fontSize: _fontSize,
                                    secondLineScale: _secondLineScale,
                                    fontWeight: _fontWeight,
                                    playedColor: Color(_playedColor),
                                    pendingColor: Color(_pendingColor),
                                    strokeColor: Color(_strokeColor),
                                    strokeWidth: _strokeWidth,
                                  ),
                                ),
                              ),
                            ),

                            // 2. 顶部悬浮控制栏（SPlayer 胶囊工具条，支持锁定悬停时单点挖洞解锁）
                            Positioned(
                              top: 12,
                              left: 14,
                              right: 14,
                              child: IgnorePointer(
                                ignoring: !showTopBar,
                                child: AnimatedOpacity(
                                  duration: const Duration(milliseconds: 160),
                                  opacity: showTopBar ? 1.0 : 0.0,
                                  child: KeyedSubtree(
                                    key: _topBarKey,
                                    child: _DesktopLyricTopBar(
                                      title: _title,
                                      artist: _artist,
                                      album: _album,
                                      cover: _cover,
                                      playing: _playing,
                                      locked: _locked,
                                      showTranslation: _showTranslation,
                                      hasTranslation: _lines.any(
                                        (line) => line.hasTranslation,
                                      ),
                                      canDrag: !_locked && _canDriveWindow,
                                      onCommand: _send,
                                      onDragEnd: _reportGeometry,
                                    ),
                                  ),
                                ),
                              ),
                            ),

                            // 3. 右下角窗口缩放握把
                            if (showPanel && !_locked && _canDriveWindow)
                              Positioned(
                                right: 2,
                                bottom: 2,
                                child: MouseRegion(
                                  cursor: SystemMouseCursors.resizeDownRight,
                                  child: GestureDetector(
                                    onPanStart: (_) => windowManager
                                        .startResizing(ResizeEdge.bottomRight),
                                    onPanEnd: (_) => _reportGeometry(),
                                    child: const Padding(
                                      padding: EdgeInsets.all(4),
                                      child: Icon(
                                        Icons.south_east_rounded,
                                        size: 13,
                                        color: Colors.white54,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 只为「玻璃感」单独开的一个附件：sigma <= 0.05 时**完全不建层**。
/// 之前无条件套 BackdropFilter（即使 sigma 0）会在透明置顶窗口里
/// 每帧对桌面做一次全窗模糊。
class _BackdropBlurLayer extends StatelessWidget {
  const _BackdropBlurLayer({required this.sigma, required this.child});

  final double sigma;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final s = sigma.clamp(0.0, 24.0).toDouble();
    if (s <= 0.05) return child;
    return BackdropFilter(
      filter: ImageFilter.blur(sigmaX: s, sigmaY: s),
      child: child,
    );
  }
}

class _DesktopLyricTopBar extends StatelessWidget {
  const _DesktopLyricTopBar({
    required this.title,
    required this.artist,
    required this.album,
    required this.cover,
    required this.playing,
    required this.locked,
    required this.showTranslation,
    required this.hasTranslation,
    required this.canDrag,
    required this.onCommand,
    required this.onDragEnd,
  });

  final String title;
  final String artist;
  final String album;
  final String? cover;
  final bool playing;
  final bool locked;
  final bool showTranslation;
  final bool hasTranslation;
  final bool canDrag;
  final void Function(String method, [dynamic args]) onCommand;
  final VoidCallback onDragEnd;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final sideWidth = (w - 140).clamp(100.0, w * 0.42);
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onPanStart: canDrag ? (_) => windowManager.startDragging() : null,
          onPanEnd: canDrag ? (_) => onDragEnd() : null,
          child: SizedBox(
            height: 40,
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: sideWidth,
                  child: _Meta(
                    title: title,
                    artist: artist,
                    album: album,
                    cover: cover,
                    onTap: () => onCommand('main'),
                  ),
                ),
                Positioned.fill(
                  child: Align(
                    alignment: Alignment.center,
                    child: _PlaybackControls(
                      playing: playing,
                      onCommand: onCommand,
                    ),
                  ),
                ),
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  child: _WindowControls(
                    locked: locked,
                    showTranslation: showTranslation,
                    hasTranslation: hasTranslation,
                    onCommand: onCommand,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Meta extends StatelessWidget {
  const _Meta({
    required this.title,
    required this.artist,
    required this.album,
    required this.cover,
    required this.onTap,
  });

  final String title;
  final String artist;
  final String album;
  final String? cover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                color: Colors.white.withOpacity(0.10),
              ),
              clipBehavior: Clip.antiAlias,
              child: cover != null && cover!.isNotEmpty
                  ? Image.file(
                      File(cover!),
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => _coverPlaceholder(),
                    )
                  : _coverPlaceholder(),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title.isEmpty ? '静听' : title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                      height: 1.15,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [artist, album].where((s) => s.isNotEmpty).join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.white.withOpacity(0.66),
                      height: 1.15,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _coverPlaceholder() => Icon(
    Icons.music_note_rounded,
    size: 22,
    color: Colors.white.withOpacity(0.66),
  );
}

class _PlaybackControls extends StatelessWidget {
  const _PlaybackControls({required this.playing, required this.onCommand});
  final bool playing;
  final void Function(String method, [dynamic args]) onCommand;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _TopBarButton(
        icon: Icons.skip_previous_rounded,
        tooltip: '上一曲',
        size: 30,
        iconSize: 16,
        onTap: () => onCommand('previous'),
      ),
      const SizedBox(width: 8),
      _TopBarButton(
        icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
        tooltip: playing ? '暂停' : '播放',
        size: 36,
        iconSize: 18,
        background: Colors.white.withOpacity(0.16),
        onTap: () => onCommand('play-pause'),
      ),
      const SizedBox(width: 8),
      _TopBarButton(
        icon: Icons.skip_next_rounded,
        tooltip: '下一曲',
        size: 30,
        iconSize: 16,
        onTap: () => onCommand('next'),
      ),
    ],
  );
}

class _WindowControls extends StatelessWidget {
  const _WindowControls({
    required this.locked,
    required this.showTranslation,
    required this.hasTranslation,
    required this.onCommand,
  });
  final bool showTranslation;
  final bool hasTranslation;
  final bool locked;
  final void Function(String method, [dynamic args]) onCommand;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _TopBarButton(
        icon: locked ? Icons.lock_rounded : Icons.lock_open_rounded,
        tooltip: locked ? '解锁桌面歌词（取消鼠标穿透）' : '锁定桌面歌词（鼠标穿透）',
        size: 28,
        iconSize: 16,
        active: locked,
        onTap: () => onCommand('lock-toggle'),
      ),
      const SizedBox(width: 6),
      _TopBarButton(
        icon: Icons.translate_rounded,
        tooltip: !hasTranslation
            ? '当前歌曲无翻译'
            : showTranslation
            ? '隐藏翻译'
            : '显示翻译',
        size: 28,
        iconSize: 16,
        active: hasTranslation && showTranslation,
        onTap: hasTranslation ? () => onCommand('translation-toggle') : null,
      ),
      const SizedBox(width: 6),
      _TopBarButton(
        icon: Icons.settings_outlined,
        tooltip: '桌面歌词设置',
        size: 28,
        iconSize: 16,
        onTap: () => onCommand('desktop-settings'),
      ),
      const SizedBox(width: 6),
      _TopBarButton(
        icon: Icons.close_rounded,
        tooltip: '关闭桌面歌词',
        size: 28,
        iconSize: 16,
        onTap: () => onCommand('close'),
      ),
    ],
  );
}

class _TopBarButton extends StatefulWidget {
  const _TopBarButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    required this.size,
    required this.iconSize,
    this.background,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final double size;
  final double iconSize;
  final Color? background;
  final bool active;

  @override
  State<_TopBarButton> createState() => _TopBarButtonState();
}

class _TopBarButtonState extends State<_TopBarButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return TooltipSemanticsBoundary(
      child: Tooltip(
        message: widget.tooltip,
        waitDuration: const Duration(milliseconds: 350),
        child: MouseRegion(
          cursor: widget.onTap == null
              ? SystemMouseCursors.basic
              : SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            onTap: widget.onTap,
            child: Container(
              width: widget.size,
              height: widget.size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color:
                    widget.background ??
                    (_hover
                        ? Colors.white.withOpacity(0.16)
                        : Colors.white.withOpacity(0.08)),
                border: Border.all(
                  color: _hover
                      ? Colors.white.withOpacity(0.42)
                      : Colors.white.withOpacity(0.16),
                ),
              ),
              child: Icon(
                widget.icon,
                size: widget.iconSize,
                color: widget.onTap == null
                    ? Colors.white38
                    : widget.active
                    ? const Color(0xFF7DD3FC)
                    : Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// SPlayer 同款桌面歌词核心舞台（独立窗口 / 多窗口 / 设置页实时预览共用）
// ============================================================================

/// 对齐 SPlayer `web/lyric/App.vue`：
/// * 双行模式（`doubleLine == true`）：
///   - 若当前行含译文且开启 `showTranslation`：显示 `${idx}-orig` + `${idx}-tran`；
///   - 否则显示 `${idx}-orig` + `${idx + 1}-orig`（下一句预显）。
/// * 两端交替对齐（`DesktopLyricAlign.both`）：
///   按行号奇偶 `lineIndex.isEven ? left : right` 决定左右停靠；
///   换行到 `idx + 1` 时，`${idx + 1}-orig` 保持同一个 `ValueKey`，
///   直接在本侧从第 1 槽垂直上移并放大到第 0 槽（`secondLineScale -> 1.0`），绝不发生横向跳变！
/// * 换行使用 `600ms Cubic(0.55, 0, 0.1, 1)` + `300ms` 前瞻触发，逐字扫动严格按精确时间羽化推进。
class DesktopLyricsStage extends StatelessWidget {
  const DesktopLyricsStage({
    super.key,
    required this.title,
    required this.artist,
    required this.pureMusic,
    required this.synced,
    required this.lines,
    required this.clock,
    required this.doubleLine,
    required this.showTranslation,
    required this.wordByWord,
    required this.switchAnimation,
    required this.align,
    required this.fontSize,
    required this.secondLineScale,
    required this.fontWeight,
    required this.playedColor,
    required this.pendingColor,
    required this.strokeColor,
    required this.strokeWidth,
  });

  final String title;
  final String artist;
  final bool pureMusic;
  final bool synced;
  final List<LyricLine> lines;
  final ValueListenable<Duration> clock;
  final bool doubleLine;
  final bool showTranslation;
  final bool wordByWord;
  final bool switchAnimation;
  final DesktopLyricAlign align;
  final double fontSize;
  final double secondLineScale;
  final int fontWeight;
  final Color playedColor;
  final Color pendingColor;
  final Color strokeColor;
  final double strokeWidth;

  Alignment _alignmentForLine(int lineIndex) {
    return switch (align) {
      DesktopLyricAlign.left => Alignment.centerLeft,
      DesktopLyricAlign.center => Alignment.center,
      DesktopLyricAlign.right => Alignment.centerRight,
      DesktopLyricAlign.both =>
        lineIndex.isEven ? Alignment.centerLeft : Alignment.centerRight,
    };
  }

  TextAlign _textAlignFor(Alignment a) {
    if (a == Alignment.centerLeft) return TextAlign.left;
    if (a == Alignment.centerRight) return TextAlign.right;
    return TextAlign.center;
  }

  String get _songBanner {
    if (title.isEmpty) return 'Still 桌面歌词';
    return artist.isEmpty ? title : '$title - $artist';
  }

  int _activeIndexAt(int realMs) {
    if (!synced || lines.isEmpty) return lines.isEmpty ? -1 : 0;
    final lookahead = Duration(milliseconds: realMs + kSPlayerLookaheadMs);
    var lo = 0;
    var hi = lines.length - 1;
    var ans = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (lines[mid].time <= lookahead) {
        ans = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return ans;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxH = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : 130.0;
        final subScale = secondLineScale.clamp(0.4, 1.0);
        final desiredH = doubleLine
            ? fontSize * 1.9 + fontSize * subScale * 1.35 + 8.0
            : fontSize * 1.45;
        final fit = desiredH > maxH && maxH > 32
            ? (maxH / desiredH).clamp(0.50, 1.0)
            : 1.0;
        final effFontSize = fontSize * fit;
        final weight = fontWeightOf(fontWeight);

        // 只在“换行”时重建舞台；逐字进度由激活行内部的
        // ValueListenableBuilder 驱动，避免每帧重建两行。
        return _StageClock(
          clock: clock,
          activeIndexAt: _activeIndexAt,
          builder: (idx) {
            final slots = _buildSlots(
              idx: idx,
              effFontSize: effFontSize,
              subScale: subScale,
              weight: weight,
            );
            return _SPlayerTransitionStage(
              slots: slots,
              rowHeight: effFontSize * 1.35,
              secondLineTop: effFontSize * 1.9,
              subScale: subScale,
              switchAnimation: switchAnimation,
            );
          },
        );
      },
    );
  }

  List<_StageSlot> _buildSlots({
    required int idx,
    required double effFontSize,
    required double subScale,
    required FontWeight weight,
  }) {
    // 1. 空闲占位：『Still 桌面歌词』
    if (lines.isEmpty && title.isEmpty) {
      final a = _alignmentForLine(0);
      return [
        _StageSlot(
          id: 'idle-placeholder',
          slot: 0,
          align: a,
          scale: 1.0,
          opacity: 1.0,
          child: _StaticStrokedLine(
            text: 'Still 桌面歌词',
            fontSize: effFontSize,
            weight: weight,
            color: playedColor,
            strokeColor: strokeColor,
            strokeWidth: strokeWidth,
            align: a,
          ),
        ),
      ];
    }

    // 2. 纯音乐 / 暂无歌词：SPlayer 只显示一行提示，不再叠歌名。
    if (pureMusic || lines.isEmpty) {
      final a = _alignmentForLine(0);
      return [
        _StageSlot(
          id: 'pure-hint',
          slot: 0,
          align: a,
          scale: 1.0,
          opacity: 1.0,
          child: _StaticStrokedLine(
            text: pureMusic ? '纯音乐，请欣赏' : '暂无歌词',
            fontSize: effFontSize,
            weight: weight,
            color: playedColor,
            strokeColor: strokeColor,
            strokeWidth: strokeWidth,
            align: a,
          ),
        ),
      ];
    }

    // 3. 前奏阶段：SPlayer 只显示『歌名 - 歌手』，不预显第一句。
    if (idx < 0) {
      final bannerAlign = _alignmentForLine(0);
      return [
        _StageSlot(
          id: 'intro-banner',
          slot: 0,
          align: bannerAlign,
          scale: 1.0,
          opacity: 1.0,
          child: _StaticStrokedLine(
            text: _songBanner,
            fontSize: effFontSize,
            weight: weight,
            color: playedColor,
            strokeColor: strokeColor,
            strokeWidth: strokeWidth,
            align: bannerAlign,
          ),
        ),
      ];
    }

    final cur = lines[idx];
    final curAlign = _alignmentForLine(idx);

    if (!doubleLine) {
      return [
        _StageSlot(
          id: '$idx-orig',
          slot: 0,
          align: curAlign,
          scale: 1.0,
          opacity: 1.0,
          child: _KaraokeOrPreviewLine(
            line: cur,
            active: synced,
            clock: clock,
            fontSize: effFontSize,
            weight: weight,
            playedColor: playedColor,
            pendingColor: pendingColor,
            strokeColor: strokeColor,
            strokeWidth: strokeWidth,
            wordByWord: wordByWord,
            align: curAlign,
            textAlign: _textAlignFor(curAlign),
          ),
        ),
      ];
    }

    final wantsTran = showTranslation && cur.hasTranslation;

    // 4A. 原文 + 译文双行模式
    if (wantsTran) {
      return [
        _StageSlot(
          id: '$idx-orig',
          slot: 0,
          align: curAlign,
          scale: 1.0,
          opacity: 1.0,
          child: _KaraokeOrPreviewLine(
            line: cur,
            active: synced,
            clock: clock,
            fontSize: effFontSize,
            weight: weight,
            playedColor: playedColor,
            pendingColor: pendingColor,
            strokeColor: strokeColor,
            strokeWidth: strokeWidth,
            wordByWord: wordByWord,
            align: curAlign,
            textAlign: _textAlignFor(curAlign),
          ),
        ),
        _StageSlot(
          id: '$idx-tran',
          slot: 1,
          align: curAlign,
          scale: subScale,
          opacity: 1.0,
          child: _StaticStrokedLine(
            text: cur.translation!,
            fontSize: effFontSize,
            weight: FontWeight.w600,
            color: pendingColor,
            strokeColor: strokeColor,
            strokeWidth: strokeWidth,
            align: curAlign,
          ),
        ),
      ];
    }

    // 4B. 原文 + 下一句预显双行模式（`${idx+1}-orig` 换行时原位垂直晋升）
    final next = idx + 1 < lines.length ? lines[idx + 1] : null;
    final nextAlign = _alignmentForLine(idx + 1);
    return [
      _StageSlot(
        id: '$idx-orig',
        slot: 0,
        align: curAlign,
        scale: 1.0,
        opacity: 1.0,
        child: _KaraokeOrPreviewLine(
          line: cur,
          active: synced,
          clock: clock,
          fontSize: effFontSize,
          weight: weight,
          playedColor: playedColor,
          pendingColor: pendingColor,
          strokeColor: strokeColor,
          strokeWidth: strokeWidth,
          wordByWord: wordByWord,
          align: curAlign,
          textAlign: _textAlignFor(curAlign),
        ),
      ),
      if (next != null)
        _StageSlot(
          id: '${idx + 1}-orig',
          slot: 1,
          align: nextAlign,
          scale: subScale,
          opacity: 1.0,
          child: _KaraokeOrPreviewLine(
            line: next,
            active: false,
            clock: clock,
            fontSize: effFontSize,
            weight: weight,
            playedColor: playedColor,
            pendingColor: pendingColor,
            strokeColor: strokeColor,
            strokeWidth: strokeWidth,
            wordByWord: wordByWord,
            align: nextAlign,
            textAlign: _textAlignFor(nextAlign),
          ),
        ),
    ];
  }
}

class _StageClock extends StatefulWidget {
  const _StageClock({
    required this.clock,
    required this.activeIndexAt,
    required this.builder,
  });

  final ValueListenable<Duration> clock;
  final int Function(int realMs) activeIndexAt;
  final Widget Function(int index) builder;

  @override
  State<_StageClock> createState() => _StageClockState();
}

class _StageClockState extends State<_StageClock> {
  int _index = -2;

  @override
  void initState() {
    super.initState();
    _index = widget.activeIndexAt(widget.clock.value.inMilliseconds);
    widget.clock.addListener(_onTick);
  }

  @override
  void didUpdateWidget(covariant _StageClock old) {
    super.didUpdateWidget(old);
    if (old.clock != widget.clock) {
      old.clock.removeListener(_onTick);
      widget.clock.addListener(_onTick);
      _index = widget.activeIndexAt(widget.clock.value.inMilliseconds);
    }
  }

  @override
  void dispose() {
    widget.clock.removeListener(_onTick);
    super.dispose();
  }

  void _onTick() {
    final next = widget.activeIndexAt(widget.clock.value.inMilliseconds);
    if (next != _index && mounted) {
      setState(() => _index = next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final idx = widget.activeIndexAt(widget.clock.value.inMilliseconds);
    if (idx != _index) _index = idx;
    return widget.builder(_index);
  }
}

class _StageSlot {
  const _StageSlot({
    required this.id,
    required this.slot,
    required this.align,
    required this.scale,
    required this.opacity,
    required this.child,
  });

  final String id;
  final int slot;
  final Alignment align;
  final double scale;
  final double opacity;
  final Widget child;
}

class _TrackedEntry {
  _TrackedEntry({
    required this.id,
    required this.slot,
    required this.align,
    required this.y,
    required this.scale,
    required this.opacity,
    required this.child,
  });

  final String id;
  int slot;
  Alignment align;
  double y;
  double scale;
  double opacity;
  Widget child;
  bool leaving = false;
  Timer? cleanupTimer;
}

class _SPlayerTransitionStage extends StatefulWidget {
  const _SPlayerTransitionStage({
    required this.slots,
    required this.rowHeight,
    required this.secondLineTop,
    required this.subScale,
    required this.switchAnimation,
  });

  final List<_StageSlot> slots;
  final double rowHeight;
  final double secondLineTop;
  final double subScale;
  final bool switchAnimation;

  @override
  State<_SPlayerTransitionStage> createState() =>
      _SPlayerTransitionStageState();
}

class _SPlayerTransitionStageState extends State<_SPlayerTransitionStage> {
  final Map<String, _TrackedEntry> _entries = {};
  double _lastMaxH = 130;

  @override
  void dispose() {
    for (final e in _entries.values) {
      e.cleanupTimer?.cancel();
    }
    super.dispose();
  }

  double _slotY(int slot, int slotCount, double maxH) {
    // SPlayer：槽 0 固定在 top 0，槽 1 固定在 fontSize*1.9。
    if (slot <= 0) return 0;
    return widget.secondLineTop;
  }

  void _reconcile(double maxH) {
    _lastMaxH = maxH;
    final targets = widget.slots;
    final slotCount = targets.length;
    final step = widget.rowHeight;

    if (!widget.switchAnimation) {
      for (final e in _entries.values) {
        e.cleanupTimer?.cancel();
      }
      _entries
        ..clear()
        ..addEntries(
          targets.map(
            (t) => MapEntry(
              t.id,
              _TrackedEntry(
                id: t.id,
                slot: t.slot,
                align: t.align,
                y: _slotY(t.slot, slotCount, maxH),
                scale: t.scale,
                opacity: t.opacity,
                child: t.child,
              ),
            ),
          ),
        );
      return;
    }

    final initialMount = _entries.isEmpty;
    final activeIds = {for (final t in targets) t.id};

    for (final e in _entries.values) {
      if (!activeIds.contains(e.id) && !e.leaving) {
        e.leaving = true;
        e.y = e.y - step;
        e.scale = e.scale * 0.94;
        e.opacity = 0.0;
        e.cleanupTimer?.cancel();
        e.cleanupTimer = Timer(const Duration(milliseconds: 620), () {
          if (!mounted) return;
          setState(() => _entries.remove(e.id));
        });
      }
    }

    final newlyInserted = <_StageSlot>[];
    for (final t in targets) {
      final targetY = _slotY(t.slot, slotCount, maxH);
      final existing = _entries[t.id];
      if (existing != null) {
        existing.cleanupTimer?.cancel();
        existing.leaving = false;
        existing.slot = t.slot;
        existing.align = t.align;
        existing.y = targetY;
        existing.scale = t.scale;
        existing.opacity = t.opacity;
        existing.child = t.child;
      } else if (initialMount) {
        _entries[t.id] = _TrackedEntry(
          id: t.id,
          slot: t.slot,
          align: t.align,
          y: targetY,
          scale: t.scale,
          opacity: t.opacity,
          child: t.child,
        );
      } else {
        _entries[t.id] = _TrackedEntry(
          id: t.id,
          slot: t.slot,
          align: t.align,
          y: targetY + step * 0.85,
          scale: t.scale * 0.94,
          opacity: 0.0,
          child: t.child,
        );
        newlyInserted.add(t);
      }
    }

    if (newlyInserted.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          final cnt = widget.slots.length;
          for (final t in newlyInserted) {
            final e = _entries[t.id];
            if (e != null && !e.leaving) {
              e.y = _slotY(t.slot, cnt, _lastMaxH);
              e.scale = t.scale;
              e.opacity = t.opacity;
            }
          }
        });
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxH = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : 130.0;
        _reconcile(maxH);

        final dur = widget.switchAnimation
            ? kSPlayerSwitchDuration
            : Duration.zero;

        return ClipRect(
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (final e in _entries.values)
                AnimatedPositioned(
                  key: ValueKey(e.id),
                  duration: dur,
                  curve: kSPlayerLyricCurve,
                  left: 0,
                  right: 0,
                  top: e.y,
                  height: widget.rowHeight,
                  child: IgnorePointer(
                    ignoring: e.leaving,
                    child: AnimatedOpacity(
                      duration: dur,
                      curve: kSPlayerLyricCurve,
                      opacity: e.opacity.clamp(0.0, 1.0),
                      child: AnimatedScale(
                        duration: dur,
                        curve: kSPlayerLyricCurve,
                        scale: e.scale,
                        alignment: e.align,
                        child: e.child,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _KaraokeOrPreviewLine extends StatefulWidget {
  const _KaraokeOrPreviewLine({
    required this.line,
    required this.active,
    required this.clock,
    required this.fontSize,
    required this.weight,
    required this.playedColor,
    required this.pendingColor,
    required this.strokeColor,
    required this.strokeWidth,
    required this.wordByWord,
    required this.align,
    required this.textAlign,
  });

  final LyricLine line;
  final bool active;
  final ValueListenable<Duration> clock;
  final double fontSize;
  final FontWeight weight;
  final Color playedColor;
  final Color pendingColor;
  final Color strokeColor;
  final double strokeWidth;
  final bool wordByWord;
  final Alignment align;
  final TextAlign textAlign;

  @override
  State<_KaraokeOrPreviewLine> createState() => _KaraokeOrPreviewLineState();
}

class _KaraokeOrPreviewLineState extends State<_KaraokeOrPreviewLine> {
  final ScrollController _hScroll = ScrollController();

  @override
  void dispose() {
    _hScroll.dispose();
    super.dispose();
  }

  void _syncOverflowScroll(Duration position) {
    if (!_hScroll.hasClients) return;
    final maxExt = _hScroll.position.maxScrollExtent;
    if (maxExt <= 1.0) return;

    if (!widget.active) {
      if (_hScroll.offset != 0.0) _hScroll.jumpTo(0.0);
      return;
    }

    // SPlayer：可用终点 = 行尾 - 2s；进度过 30% 后线性滚动到行尾。
    final startMs = widget.line.time.inMilliseconds.toDouble();
    final endMs =
        (widget.line.endTime?.inMilliseconds ??
                (widget.line.time.inMilliseconds + 4500))
            .toDouble();
    final end = math.max(startMs + 0.001, endMs - 2000.0);
    final progress = ((position.inMilliseconds - startMs) / (end - startMs))
        .clamp(0.0, 1.0);
    if (progress <= 0.30) {
      if (_hScroll.offset != 0.0) _hScroll.jumpTo(0.0);
      return;
    }
    final ratio = (progress - 0.30) / 0.70;
    final target = (maxExt * ratio).roundToDouble();
    if ((target - _hScroll.offset).abs() > 0.4) {
      _hScroll.jumpTo(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    final wordGap = MediaQuery.sizeOf(context).height * 0.05;

    Widget lineAt(Duration position) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncOverflowScroll(position);
      });
      final lineProgress = widget.active
          ? (widget.wordByWord ? widget.line.progressAt(position) : 1.0)
          : 0.0;
      return KaraokeText(
        line: widget.line,
        position: position,
        lineProgress: lineProgress,
        syntheticFallback: widget.active && widget.wordByWord,
        spec: KaraokeSpec(
          fontSize: widget.fontSize,
          weight: widget.weight,
          played: widget.playedColor,
          pending: widget.pendingColor,
          stroke: widget.strokeColor,
          strokeWidth: widget.strokeWidth,
          align: widget.textAlign,
          lift: 0,
          scale: 1.0,
          sweep: true,
          preRoll: false,
          singleLine: true,
          enabled: widget.active ? widget.wordByWord : true,
          wordGap: wordGap,
        ),
      );
    }

    return Align(
      alignment: widget.align,
      child: SingleChildScrollView(
        controller: _hScroll,
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        child: widget.active
            ? ValueListenableBuilder<Duration>(
                valueListenable: widget.clock,
                builder: (_, pos, __) => lineAt(pos),
              )
            : lineAt(const Duration(milliseconds: -1)),
      ),
    );
  }
}

class _StaticStrokedLine extends StatelessWidget {
  const _StaticStrokedLine({
    required this.text,
    required this.fontSize,
    required this.weight,
    required this.color,
    required this.strokeColor,
    required this.strokeWidth,
    required this.align,
  });

  final String text;
  final double fontSize;
  final FontWeight weight;
  final Color color;
  final Color strokeColor;
  final double strokeWidth;
  final Alignment align;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: fontSize,
      fontWeight: weight,
      height: 1.24,
      letterSpacing: 0.2,
    );
    final child = strokeWidth <= 0
        ? Text(
            text,
            maxLines: 1,
            softWrap: false,
            style: style.copyWith(
              color: color,
              shadows: [Shadow(color: strokeColor, blurRadius: 1)],
            ),
          )
        : Stack(
            alignment: Alignment.centerLeft,
            children: [
              Text(
                text,
                maxLines: 1,
                softWrap: false,
                style: style.copyWith(
                  foreground: Paint()
                    ..style = PaintingStyle.stroke
                    ..strokeWidth = strokeWidth
                    ..strokeJoin = StrokeJoin.round
                    ..color = strokeColor,
                ),
              ),
              Text(
                text,
                maxLines: 1,
                softWrap: false,
                style: style.copyWith(color: color),
              ),
            ],
          );

    return Align(
      alignment: align,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        child: child,
      ),
    );
  }
}
