import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import '../models/models.dart';
import '../services/app_log.dart';
import '../ui/widgets/karaoke_text.dart';
import 'lyrics_channel.dart';
import 'lyrics_ipc.dart';
import 'lyrics_native.dart';

/// 独立进程模式的入口：`still --desktop-lyrics --ipc=… --token=…`。
///
/// 启动顺序（每一步都写日志，Windows 上再出问题能一眼看出卡在哪）：
/// 1. 解析参数 → 2. **先连上主进程**（握手早于建窗，主进程能更快知道进程活着）
/// → 3. 建窗（无边框 / 置顶 / 跳过任务栏）→ 4. `runApp` → 5. 首帧回调里报 `ready`。
///
/// 通道断了或收到 `bye` 才退出 —— 不再有「某个标准流 EOF 就 `exit(0)`」这种
/// 在 Windows GUI 子系统下必然误触发的规则。
Future<void> runDesktopLyricsProcess(List<String> args) async {
  AppLog.write('[lyrics] stage=args');
  final ipcArgs = LyricsIpcArgs.parse(args);
  if (ipcArgs == null) {
    AppLog.write('[lyrics] 缺少 --ipc/--token，退出');
    exit(LyricsExitCode.badArgs);
  }

  WidgetsFlutterBinding.ensureInitialized();

  AppLog.write('[lyrics] stage=connect → ${ipcArgs.host}:${ipcArgs.port}');
  final LyricsIpcClient client;
  try {
    client = await LyricsIpcClient.connect(
      host: ipcArgs.host,
      port: ipcArgs.port,
      token: ipcArgs.token,
      onStage: (s) => AppLog.write('[lyrics] ipc: $s'),
    );
  } on LyricsIpcException catch (e) {
    AppLog.write('[lyrics] 控制通道建立失败：${e.message}');
    exit(e.exitCode);
  }

  // 通道结束 = 主进程让我们关，或主进程没了。这是本进程**唯一**的退出出口。
  unawaited(client.closed.then((code) async {
    AppLog.write('[lyrics] 通道结束 code=$code '
        '(${LyricsExitCode.describe(code)})，退出');
    await AppLog.dispose();
    exit(code);
  }));

  try {
    AppLog.write('[lyrics] stage=window');
    await windowManager.ensureInitialized();
    final rect = await _safeFrame(_parseFrame(args));
    _revealSeconds = _parseReveal(args);
    AppLog.write('[lyrics] frame=$rect reveal=$_revealSeconds');
    await windowManager.waitUntilReadyToShow(
      WindowOptions(
        size: rect.size,
        title: 'Still 桌面歌词',
        titleBarStyle: TitleBarStyle.hidden,
        backgroundColor: Colors.transparent,
        skipTaskbar: true,
        alwaysOnTop: true,
      ),
      () async {
        await windowManager.setAsFrameless();
        await windowManager.setBounds(rect);
        await LyricsNative.setKeepAbove(true);
        await windowManager.setSkipTaskbar(true);
        await windowManager.show();
      },
    );
    AppLog.write('[lyrics] stage=runApp');
  } catch (e, st) {
    AppLog.write('[lyrics] 建窗失败：$e\n$st');
    await AppLog.dispose();
    exit(LyricsExitCode.startupError);
  }

  runApp(DesktopLyricsWindow(channel: SocketLyricsChannel(client)));
}

/// 打开后先「显形」几秒再隐形。
/// 没有这一步，全透明面板在 Windows 上看起来就像按钮没反应。
double _revealSeconds = 3;

double _parseReveal(List<String> args) {
  for (final a in args) {
    if (a.startsWith('--reveal=')) {
      return double.tryParse(a.substring(9))?.clamp(0.0, 30.0).toDouble() ?? 3;
    }
  }
  return 3;
}

/// 记忆的位置可能来自另一台显示器 / 另一套缩放，落到屏幕外就成了
/// 「打开了但看不见」。这里把窗口夹回某块显示器的可见区域。
Future<Rect> _safeFrame(Rect rect) async {
  try {
    final displays = await screenRetriever.getAllDisplays();
    if (displays.isEmpty) return rect;
    bool visible(Rect r) {
      for (final d in displays) {
        final area = (d.visiblePosition ?? Offset.zero) & d.size;
        if (area.overlaps(r.deflate(1))) return true;
      }
      return false;
    }

    if (visible(rect)) return rect;
    final primary = await screenRetriever.getPrimaryDisplay();
    final area = (primary.visiblePosition ?? Offset.zero) & primary.size;
    final w = rect.width.clamp(240.0, area.width).toDouble();
    final h = rect.height.clamp(80.0, area.height).toDouble();
    return Rect.fromLTWH(
      area.left + (area.width - w) / 2,
      area.top + area.height * 0.08,
      w,
      h,
    );
  } catch (_) {
    return rect;
  }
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
  return const Rect.fromLTWH(120, 120, 900, 180);
}

// ---------------------------------------------------------------------------
// 以下界面逐项对齐原项目 `public/desktop_lyrics.html`：
//
// * 面板：`min(760px,100%)`、min-height 88、padding 12/14、圆角 18、
//   1px rgba(255,255,255,.16) 边框、rgba(8,10,18,.58) 底 + 18px 背景模糊；
//   **idle（鼠标不动/移开）或锁定时整块透明**（无边框无底无模糊）。
// * 顶栏三栏：左=封面40+标题13/w700+「艺术家 · 专辑」11px(白66%)，
//   中=上一首/播放(36)/下一首，右=锁定/桌面歌词设置/关闭；按钮 28 圆形，
//   1px 白16% 边 + 白8% 底，hover 时边框白42%。
//   —— 原项目右侧只有这三个键，所以旧版多出来的字号/透明/翻译键按
//   「原项目没有的 UI 元素默认删除」一并移除（翻译开关在设置页与主窗口底栏）。
// * 歌词区：绝对定位两行，第二行 top = round(字号*1.48+5)，
//   高度 = 字号*1.5 / 次行字号*1.5；切换时旧行上移 24px 淡出、新行自下 24px 淡入
//   （440ms cubic-bezier(.22,1,.36,1)，离场 520ms 后移除）。
// * 长行横向滚动：超出时在行进度 30%→100% 区间匀速推走（终点提前 0.8s）。
// * 第二行 = 开翻译且有译文时为译文，否则为下一句（`doubleLine` 关则没有）。
// ---------------------------------------------------------------------------

const double _kPanelMaxWidth = 760;
const double _kPanelRadius = 18;
const Color _kPanelBase = Color(0xFF080A12);

class DesktopLyricsWindow extends StatefulWidget {
  const DesktopLyricsWindow({super.key, required this.channel});

  final LyricsChannel channel;

  @override
  State<DesktopLyricsWindow> createState() => _DesktopLyricsWindowState();
}

class _DesktopLyricsWindowState extends State<DesktopLyricsWindow> {
  Map<String, dynamic> _state = {};

  /// 鼠标在窗口里且最近有动静 —— 原项目的 `panel.idle` 取反
  bool _chrome = false;

  /// 锁定时靠轮询全局光标判断悬停（窗口穿透后收不到鼠标事件）
  Timer? _cursorTimer;
  bool _cursorInside = false;

  /// 刚打开时的「显形」窗口期
  bool _revealing = true;
  Timer? _revealTimer;

  /// 顶栏矩形（锁定时在穿透区里给它挖洞）
  final GlobalKey _topBarKey = GlobalKey();
  String _lastRegion = '';

  bool get _canDriveWindow => widget.channel.ownsWindow;

  @override
  void initState() {
    super.initState();
    widget.channel.updates.listen((data) {
      if (!mounted) return;
      final wasLocked = _locked;
      setState(() => _state = data);
      if (_locked != wasLocked) _syncCursorWatcher();
      _applyLock();
    });
    _send('sync');
    _checkCompositor();

    // 告诉主进程「窗口已经画出来了」
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _send('ready');
      AppLog.write('[lyrics] stage=ready（首帧已出）');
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
  }

  @override
  void dispose() {
    _cursorTimer?.cancel();
    _revealTimer?.cancel();
    super.dispose();
  }

  /// 顶栏 / 面板底色是否可见
  bool get _chromeVisible => _chrome || (_revealing && !_locked);

  /// 没有合成器的桌面（多见于未开 picom 的 X11）里透明窗口会被画成黑块，
  /// 这里自动回退到不透明面板。
  Future<void> _checkCompositor() async {
    if (!_canDriveWindow) return;
    final ok = await LyricsNative.isComposited();
    if (!ok && !_opaque) _send('opaque');
  }

  // ------------------------------------------------------------ 悬停 / idle
  //
  // 原项目是「指针停 1 秒就自动隐藏」；这里按用户 2026-10-17 的明确口径改为
  // **只要指针在窗口内就一直显示，移开立刻隐藏**（少一个会自己消失的工具条）。
  void _poke({bool onControls = false}) {
    if (!mounted || _chrome) return;
    setState(() => _chrome = true);
    _applyLock();
  }

  void _hideChrome() {
    if (!mounted) return;
    if (_chrome) setState(() => _chrome = false);
    _applyLock();
  }

  void _syncCursorWatcher() {
    _cursorTimer?.cancel();
    if (!_locked || !_canDriveWindow) {
      _refreshHoverOnce();
      return;
    }
    _cursorTimer =
        Timer.periodic(const Duration(milliseconds: 160), (_) => _pollCursor());
  }

  /// 解锁瞬间校正一次（鼠标多半就停在窗口上，不该让工具条消失）
  Future<void> _refreshHoverOnce() async {
    if (!_canDriveWindow) return;
    try {
      final cursor = await screenRetriever.getCursorScreenPoint();
      final bounds = await windowManager.getBounds();
      if (bounds.contains(cursor)) _poke();
    } catch (_) {}
  }

  Future<void> _pollCursor() async {
    if (!mounted || !_locked) return;
    try {
      final cursor = await screenRetriever.getCursorScreenPoint();
      final bounds = await windowManager.getBounds();
      final inside = bounds.contains(cursor);
      if (inside == _cursorInside) return;
      _cursorInside = inside;
      if (inside) {
        _poke();
      } else {
        _hideChrome();
      }
    } catch (_) {}
  }

  /// 锁定时让窗口鼠标穿透，只在顶栏那一块「挖洞」保持可点
  /// （口径：用户 2026-10-17 + 第十轮拍板；原项目锁定+悬停同样是整条顶栏可点）。
  Future<void> _applyLock() async {
    if (!_canDriveWindow) return;

    if (!_locked) {
      if (_lastRegion == 'normal') return;
      _lastRegion = 'normal';
      await LyricsNative.setInputRegion(null);
      return;
    }

    final holes = <Rect>[];
    if (_chrome) {
      final rect = _topBarRect();
      if (rect == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _locked && _chrome) _applyLock();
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

  /// 顶栏在窗口内的**物理像素**矩形（原生 input shape 用物理像素）
  Rect? _topBarRect() {
    final ctx = _topBarKey.currentContext;
    if (ctx == null) return null;
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final origin = box.localToGlobal(Offset.zero);
    final dpr = MediaQuery.maybeOf(ctx)?.devicePixelRatio ??
        View.of(ctx).devicePixelRatio;
    final r = Rect.fromLTWH(
      origin.dx - 6,
      origin.dy - 6,
      box.size.width + 12,
      box.size.height + 12,
    );
    return Rect.fromLTWH(
        r.left * dpr, r.top * dpr, r.width * dpr, r.height * dpr);
  }

  /// 内容放不下时把窗口**长高**（只长不缩）。
  /// 原项目的歌词窗是按内容撑开的；我们这边窗口尺寸是用户保存的，
  /// 双行 + 大字号时 150px 的旧默认值装不下，会把歌词切掉半行。
  DateTime _lastGrow = DateTime.fromMillisecondsSinceEpoch(0);

  void _ensureHeight(double desired) {
    if (!_canDriveWindow) return;
    if (DateTime.now().difference(_lastGrow) < const Duration(seconds: 1)) {
      return;
    }
    _lastGrow = DateTime.now();
    () async {
      try {
        final size = await windowManager.getSize();
        final want = desired.clamp(88.0, 420.0).toDouble();
        if (want <= size.height + 1) return;
        await windowManager.setSize(Size(size.width, want));
        await _reportGeometry();
      } catch (_) {}
    }();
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

  // ------------------------------------------------------------ 读状态
  bool get _locked => _state['locked'] == true;
  bool get _opaque => _state['opaque'] == true;
  double get _panelOpacity =>
      ((_state['panelOpacity'] as num?)?.toDouble() ?? 0.58)
          .clamp(0.0, 1.0)
          .toDouble();
  bool get _doubleLine => _state['doubleLine'] != false;
  bool get _wordByWord => _state['wordByWord'] != false;
  bool get _switchAnimation => _state['switchAnimation'] != false;
  bool get _showTranslation => _state['showTranslation'] != false;
  double get _fontSize =>
      ((_state['fontSize'] as num?)?.toDouble() ?? 30)
          .clamp(20.0, 72.0)
          .toDouble();
  double get _secondSize =>
      (_fontSize * ((_state['secondLineScale'] as num?)?.toDouble() ?? 0.68))
          .clamp(12.0, 64.0)
          .toDouble();
  FontWeight get _weight =>
      fontWeightOf((_state['fontWeight'] as num?)?.toInt() ?? 700);
  Color get _played =>
      Color((_state['playedColor'] as num?)?.toInt() ?? 0xFF00B7C3);
  Color get _pending =>
      Color((_state['pendingColor'] as num?)?.toInt() ?? 0xFFCCCCCC);
  Color get _stroke =>
      Color((_state['strokeColor'] as num?)?.toInt() ?? 0xB0000000);
  double get _strokeWidth =>
      ((_state['strokeWidth'] as num?)?.toDouble() ?? 3)
          .clamp(0.0, 10.0)
          .toDouble();

  List<LyricWord> get _words => [
        for (final w in (_state['words'] as List? ?? const []))
          LyricWord(
            text: w['text'] as String? ?? '',
            time: Duration(milliseconds: (w['startMs'] as num?)?.toInt() ?? 0),
            endTime: Duration(milliseconds: (w['endMs'] as num?)?.toInt() ?? 0),
          ),
      ];

  @override
  Widget build(BuildContext context) {
    final line = _state['lyric'] as String? ?? 'Still';
    final translation = _state['translation'] as String? ?? '';
    final nextLyric = _state['nextLyric'] as String? ?? '';
    final playing = _state['playing'] == true;
    final position =
        Duration(milliseconds: (_state['positionMs'] as num?)?.toInt() ?? 0);
    final lineStartMs = (_state['lineStartMs'] as num?)?.toInt() ?? 0;
    final lineEndMs = (_state['lineEndMs'] as num?)?.toInt() ?? 0;
    final nextStartMs = (_state['nextLineStartMs'] as num?)?.toInt() ?? 0;
    final nextEndMs = (_state['nextLineEndMs'] as num?)?.toInt() ?? 0;

    final wantsTranslation = _showTranslation && translation.trim().isNotEmpty;
    final secondText =
        _doubleLine ? (wantsTranslation ? translation : nextLyric) : '';

    final specs = <LyricLineSpec>[
      LyricLineSpec(
        key: 'main:$lineStartMs:$line',
        text: line,
        index: 0,
        active: true,
        startMs: lineStartMs,
        endMs: lineEndMs,
        words: _wordByWord ? _words : const [],
      ),
      if (secondText.trim().isNotEmpty)
        LyricLineSpec(
          key: wantsTranslation
              ? 'main:$lineStartMs:$line:translation'
              : 'next:$nextStartMs:$secondText',
          text: secondText,
          index: 1,
          active: false,
          startMs: wantsTranslation ? lineStartMs : nextStartMs,
          endMs: wantsTranslation ? lineEndMs : nextEndMs,
          words: const [],
        ),
    ];

    final showChrome = _chromeVisible && !_locked;
    final showTopBar = _chromeVisible;

    // 面板期望高度 = 外边距 20 + 面板内边距 24 + 顶栏 40 + 间距 10 + 歌词区
    final lyricsHeight = specs.length > 1
        ? (_fontSize * 1.48 + 5).roundToDouble() + _secondSize * 1.5 + 13
        : _fontSize * 1.5 + 13;
    WidgetsBinding.instance.addPostFrameCallback(
        (_) => _ensureHeight(20 + 24 + 40 + 10 + lyricsHeight));

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
      home: Scaffold(
        backgroundColor: _opaque ? const Color(0xFF101010) : Colors.transparent,
        body: MouseRegion(
          onEnter: (_) => _poke(),
          onHover: (_) => _poke(),
          onExit: (_) => _hideChrome(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            // 锁定时不可拖动（原项目同口径）
            onPanStart: _locked || !_canDriveWindow
                ? null
                : (_) => windowManager.startDragging(),
            onPanEnd: _locked ? null : (_) => _reportGeometry(),
            onDoubleTap: _locked ? null : () => _send('play-pause'),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: _kPanelMaxWidth,
                    minHeight: 88,
                  ),
                  child: _Panel(
                    visible: showChrome,
                    opaque: _opaque,
                    opacity: _panelOpacity,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AnimatedOpacity(
                            duration: const Duration(milliseconds: 160),
                            opacity: showTopBar ? 1 : 0,
                            child: IgnorePointer(
                              ignoring: !showTopBar,
                              child: _TopBar(
                                key: _topBarKey,
                                title: _state['title'] as String? ?? 'Still',
                                subtitle: [
                                  _state['artist'] as String? ?? '',
                                  _state['album'] as String? ?? '',
                                ].where((e) => e.trim().isNotEmpty).join(' · '),
                                cover: _state['cover'] as String?,
                                playing: playing,
                                locked: _locked,
                                hasTranslation: _state['hasTranslation'] == true,
                                showTranslation: _showTranslation,
                                onHoverControls: () => _poke(onControls: true),
                                onCommand: _send,
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          // 窗口高度由用户决定（默认 150），内容放不下时让歌词区
                          // 自己收缩，而不是抛 RenderFlex overflow 并画出黄黑条。
                          Flexible(
                            child: _LyricsViewport(
                              specs: specs,
                              fontSize: _fontSize,
                              secondSize: _secondSize,
                              weight: _weight,
                              played: _played,
                              pending: _pending,
                              stroke: _stroke,
                              strokeWidth: _strokeWidth,
                              animated: _switchAnimation,
                              position: position,
                              lineProgress:
                                  (_state['progress'] as num?)?.toDouble() ?? 0,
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
    );
  }
}

/// 面板本体：可见时 = 1px 白边 + 深色半透明底 + 18px 背景模糊；
/// idle / 锁定时整块透明（原项目 `.panel.idle, .panel.locked`）。
class _Panel extends StatelessWidget {
  const _Panel({
    required this.visible,
    required this.opaque,
    required this.opacity,
    required this.child,
  });

  final bool visible;
  final bool opaque;
  final double opacity;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final decorated = AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(_kPanelRadius),
        color: opaque
            ? const Color(0xFF101010)
            : visible
                ? _kPanelBase.withOpacity(opacity)
                : Colors.transparent,
        border: Border.all(
          color: visible && !opaque
              ? Colors.white.withOpacity(0.16)
              : Colors.transparent,
        ),
      ),
      child: child,
    );
    if (!visible || opaque) return decorated;
    return ClipRRect(
      borderRadius: BorderRadius.circular(_kPanelRadius),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 9, sigmaY: 9),
        child: decorated,
      ),
    );
  }
}

/// 顶栏：左 = 封面 + 标题 / 艺术家·专辑，中 = 播放控制，右 = 锁定 / 翻译 / 设置 / 关闭
class _TopBar extends StatelessWidget {
  const _TopBar({
    super.key,
    required this.title,
    required this.subtitle,
    required this.cover,
    required this.playing,
    required this.locked,
    required this.hasTranslation,
    required this.showTranslation,
    required this.onCommand,
    required this.onHoverControls,
  });

  final String title;
  final String subtitle;
  final String? cover;
  final bool playing;
  final bool locked;
  final bool hasTranslation;
  final bool showTranslation;
  final void Function(String method, [dynamic args]) onCommand;
  final VoidCallback onHoverControls;

  @override
  Widget build(BuildContext context) {
    final hasCover = cover != null && cover!.isNotEmpty && File(cover!).existsSync();
    return Row(
      children: [
        // ---- 左：歌曲信息 ----
        Expanded(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 40,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.10),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: hasCover
                    ? Image.file(File(cover!), fit: BoxFit.cover)
                    : Icon(Icons.music_note_rounded,
                        size: 22, color: Colors.white.withOpacity(0.66)),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title.isEmpty ? 'Still' : title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                    if (subtitle.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 11,
                              color: Colors.white.withOpacity(0.66)),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        // ---- 中：播放控制 ----
        MouseRegion(
          onEnter: (_) => onHoverControls(),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _RoundButton(
                icon: Icons.skip_previous_rounded,
                tooltip: '上一首',
                size: 30,
                fill: 0.10,
                onTap: () => onCommand('previous'),
              ),
              const SizedBox(width: 8),
              _RoundButton(
                icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                tooltip: '播放 / 暂停',
                size: 36,
                iconSize: 18,
                fill: 0.16,
                onTap: () => onCommand('play-pause'),
              ),
              const SizedBox(width: 8),
              _RoundButton(
                icon: Icons.skip_next_rounded,
                tooltip: '下一首',
                size: 30,
                fill: 0.10,
                onTap: () => onCommand('next'),
              ),
            ],
          ),
        ),
        // ---- 右：窗口控制 ----
        Expanded(
          child: MouseRegion(
            onEnter: (_) => onHoverControls(),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                _RoundButton(
                  icon: locked ? Icons.lock_rounded : Icons.lock_open_rounded,
                  tooltip: locked ? '解锁（恢复可点击 / 可拖动）' : '锁定（鼠标穿透）',
                  onTap: () => onCommand('lock', !locked),
                ),
                const SizedBox(width: 6),
                _RoundButton(
                  icon: Icons.translate_rounded,
                  tooltip: !hasTranslation
                      ? '该歌曲没有翻译'
                      : (showTranslation ? '关闭桌面歌词翻译' : '显示桌面歌词翻译'),
                  color: !hasTranslation
                      ? Colors.white.withOpacity(0.34)
                      : showTranslation
                          ? const Color(0xFF62E6D5)
                          : Colors.white,
                  onTap: hasTranslation
                      ? () => onCommand('translation-toggle')
                      : () {},
                ),
                const SizedBox(width: 6),
                _RoundButton(
                  icon: Icons.settings_rounded,
                  tooltip: '桌面歌词设置',
                  onTap: () => onCommand('desktop-settings'),
                ),
                const SizedBox(width: 6),
                _RoundButton(
                  icon: Icons.close_rounded,
                  tooltip: '关闭',
                  onTap: () => onCommand('close'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 28×28（播放组 30 / 播放键 36）的圆形按钮，hover 时边框变亮 —— 对齐原项目 `button`
class _RoundButton extends StatefulWidget {
  const _RoundButton({
    required this.icon,
    required this.onTap,
    this.tooltip,
    this.size = 28,
    this.iconSize = 16,
    this.fill = 0.08,
    this.color = Colors.white,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;
  final double size;
  final double iconSize;
  final double fill;
  final Color color;

  @override
  State<_RoundButton> createState() => _RoundButtonState();
}

class _RoundButtonState extends State<_RoundButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final button = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white.withOpacity(widget.fill),
            border: Border.all(
              color: Colors.white.withOpacity(_hover ? 0.42 : 0.16),
            ),
          ),
          child: Icon(widget.icon, size: widget.iconSize, color: widget.color),
        ),
      ),
    );
    final tip = widget.tooltip;
    return tip == null ? button : Tooltip(message: tip, child: button);
  }
}

/// 一行歌词的描述（对齐原项目的 line spec）
@immutable
class LyricLineSpec {
  const LyricLineSpec({
    required this.key,
    required this.text,
    required this.index,
    required this.active,
    required this.startMs,
    required this.endMs,
    required this.words,
  });

  final String key;
  final String text;

  /// 0 = 主歌词行，1 = 第二行
  final int index;
  final bool active;
  final int startMs;
  final int endMs;
  final List<LyricWord> words;
}

/// 歌词区：绝对定位 + 进出场位移淡入淡出 + 长行横向滚动
class _LyricsViewport extends StatefulWidget {
  const _LyricsViewport({
    required this.specs,
    required this.fontSize,
    required this.secondSize,
    required this.weight,
    required this.played,
    required this.pending,
    required this.stroke,
    required this.strokeWidth,
    required this.animated,
    required this.position,
    required this.lineProgress,
  });

  final List<LyricLineSpec> specs;
  final double fontSize;
  final double secondSize;
  final FontWeight weight;
  final Color played;
  final Color pending;
  final Color stroke;
  final double strokeWidth;
  final bool animated;
  final Duration position;
  final double lineProgress;

  @override
  State<_LyricsViewport> createState() => _LyricsViewportState();
}

class _LyricsViewportState extends State<_LyricsViewport> {
  /// 正在离场的行（key → spec），520ms 后移除
  final Map<String, LyricLineSpec> _leaving = {};
  final Map<String, Timer> _leavingTimers = {};

  /// 刚进场、还没来得及落位的行
  final Set<String> _entering = {};

  @override
  void initState() {
    super.initState();
    for (final s in widget.specs) {
      _markEntering(s.key);
    }
  }

  @override
  void didUpdateWidget(covariant _LyricsViewport old) {
    super.didUpdateWidget(old);
    final oldKeys = old.specs.map((e) => e.key).toSet();
    final newKeys = widget.specs.map((e) => e.key).toSet();
    for (final s in old.specs) {
      if (newKeys.contains(s.key) || _leaving.containsKey(s.key)) continue;
      if (!widget.animated) continue;
      _leaving[s.key] = s;
      _leavingTimers[s.key]?.cancel();
      _leavingTimers[s.key] = Timer(const Duration(milliseconds: 520), () {
        if (!mounted) return;
        setState(() {
          _leaving.remove(s.key);
          _leavingTimers.remove(s.key);
        });
      });
    }
    for (final s in widget.specs) {
      if (!oldKeys.contains(s.key)) _markEntering(s.key);
      _leaving.remove(s.key);
    }
  }

  void _markEntering(String key) {
    if (!widget.animated) return;
    _entering.add(key);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _entering.remove(key));
    });
  }

  @override
  void dispose() {
    for (final t in _leavingTimers.values) {
      t.cancel();
    }
    super.dispose();
  }

  double get _primaryHeight => widget.fontSize * 1.5;
  double get _secondHeight => widget.secondSize * 1.5;
  double _top(int index) =>
      index == 0 ? 0 : (widget.fontSize * 1.48 + 5).roundToDouble();

  @override
  Widget build(BuildContext context) {
    final double height = widget.specs.length > 1
        ? _top(1) + _secondHeight
        : _primaryHeight;

    final entries = <LyricLineSpec>[
      ..._leaving.values,
      ...widget.specs,
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final wanted = height + 13; // padding: 5 上 / 8 下
        final available = constraints.maxHeight;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          height: available.isFinite
              ? wanted.clamp(0.0, available).toDouble()
              : wanted,
          padding: const EdgeInsets.only(top: 5, bottom: 8),
          width: double.infinity,
          child: ClipRect(
            child: Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                for (final spec in entries)
                  _buildLine(spec, leaving: _leaving.containsKey(spec.key)),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildLine(LyricLineSpec spec, {required bool leaving}) {
    final entering = _entering.contains(spec.key);
    final lineHeight = spec.index == 0 ? _primaryHeight : _secondHeight;
    final baseTop = _top(spec.index);
    final top = leaving
        ? baseTop - 24
        : entering
            ? baseTop + 24
            : baseTop;

    const curve = Cubic(0.22, 1, 0.36, 1);
    return AnimatedPositioned(
      key: ValueKey(spec.key),
      duration: Duration(milliseconds: widget.animated ? 440 : 0),
      curve: curve,
      left: 0,
      right: 0,
      top: top,
      height: lineHeight,
      child: AnimatedOpacity(
        duration: Duration(milliseconds: widget.animated ? 320 : 0),
        opacity: (leaving || entering) ? 0 : 1,
        child: _ScrollingLine(
          spec: spec,
          fontSize: spec.index == 0 ? widget.fontSize : widget.secondSize,
          weight: widget.weight,
          played: spec.active ? widget.played : widget.pending,
          pending: widget.pending,
          stroke: widget.stroke,
          strokeWidth: widget.strokeWidth,
          position: widget.position,
          lineProgress: widget.lineProgress,
        ),
      ),
    );
  }
}

/// 单行：超长时按行进度横向推走（原项目 `updateLineScrolls`：
/// 进度 30% 之后才开始滚，终点提前 0.8 秒滚完）
class _ScrollingLine extends StatelessWidget {
  const _ScrollingLine({
    required this.spec,
    required this.fontSize,
    required this.weight,
    required this.played,
    required this.pending,
    required this.stroke,
    required this.strokeWidth,
    required this.position,
    required this.lineProgress,
  });

  final LyricLineSpec spec;
  final double fontSize;
  final FontWeight weight;
  final Color played;
  final Color pending;
  final Color stroke;
  final double strokeWidth;
  final Duration position;
  final double lineProgress;

  double _shift(double overflow) {
    if (overflow <= 8) return 0;
    final start = spec.startMs.toDouble();
    final rawEnd = spec.endMs.toDouble();
    if (rawEnd <= start) return 0;
    final end = (start + 100).clamp(start + 100, rawEnd - 800).toDouble();
    final span = (end - start).clamp(100.0, double.infinity).toDouble();
    final p = ((position.inMilliseconds - start) / span)
        .clamp(0.0, 1.0)
        .toDouble();
    if (p <= 0.3) return 0;
    return overflow * ((p - 0.3) / 0.7);
  }

  @override
  Widget build(BuildContext context) {
    final content = KaraokeText(
      line: LyricLine(
        time: Duration(milliseconds: spec.startMs),
        text: spec.text,
        words: spec.words,
      ),
      position: position,
      lineProgress: spec.active ? lineProgress : 0,
      spec: KaraokeSpec(
        fontSize: fontSize,
        weight: weight,
        played: played,
        pending: pending,
        stroke: stroke,
        strokeWidth: strokeWidth,
        height: 1.4,
        letterSpacing: 0,
        lift: spec.active ? 2 : 0,
        scale: spec.active ? 1.06 : 1,
        enabled: spec.active && spec.words.isNotEmpty,
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(
            text: spec.text,
            style: TextStyle(fontSize: fontSize, fontWeight: weight, height: 1.4),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout();
        final overflow = painter.width - constraints.maxWidth;
        if (overflow <= 8) {
          return Center(child: content);
        }
        return ClipRect(
          child: OverflowBox(
            alignment: Alignment.centerLeft,
            maxWidth: painter.width + 24,
            child: Transform.translate(
              offset: Offset(-_shift(overflow + 16), 0),
              child: content,
            ),
          ),
        );
      },
    );
  }
}
