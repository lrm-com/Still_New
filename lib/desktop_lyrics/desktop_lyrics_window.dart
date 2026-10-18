import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import 'lyrics_native.dart';

import '../models/models.dart';
import '../ui/widgets/karaoke_text.dart';
import 'lyrics_channel.dart';

/// 独立进程模式的入口：`still --desktop-lyrics`。
///
/// 这个进程里只有一个 Flutter 引擎、一个窗口，所以 window_manager 的
/// 无边框 / 置顶 / 透明 / 跳过任务栏 / 鼠标穿透都是常规用法，不会像
/// 同进程多窗口那样误操作主窗口，也不会出现两个引擎抢 GL 上下文。
Future<void> runDesktopLyricsProcess(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();

  final rect = await _safeFrame(_parseFrame(args));
  _revealSeconds = _parseReveal(args);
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

  runApp(DesktopLyricsWindow(channel: StdioLyricsChannel()));
}

/// 打开后先「显形」几秒再淡成透明。
/// 没有这一步，全透明面板在 Windows 上看起来就像按钮没反应。
double _revealSeconds = 3;

double _parseReveal(List<String> args) {
  for (final a in args) {
    if (a.startsWith('--reveal=')) {
      return double.tryParse(a.substring(9))?.clamp(0, 30) ?? 3;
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
    final w = rect.width.clamp(240.0, area.width);
    final h = rect.height.clamp(80.0, area.height);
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

/// 桌面歌词子窗口（真·独立置顶窗口，对齐原项目 `public/desktop_lyrics.html`）：
///
/// * 双行：第二行 = 翻译（开启且有翻译时）否则下一句歌词，字号按比例缩放
/// * 逐字高亮：每个字按自己的时间区间做「已唱 / 未唱」渐变染色（无逐字数据时退化为整行进度染色）
/// * 描边：1px 描边 + 八方向阴影，保证在任何壁纸上都看得清
/// * 切换动画：旧行上移淡出、新行下移淡入（520ms）
/// * 锁定：面板透明、控件隐藏、鼠标穿透
class DesktopLyricsWindow extends StatefulWidget {
  const DesktopLyricsWindow({super.key, required this.channel});

  final LyricsChannel channel;

  @override
  State<DesktopLyricsWindow> createState() => _DesktopLyricsWindowState();
}

class _DesktopLyricsWindowState extends State<DesktopLyricsWindow> {
  Map<String, dynamic> _state = {};
  bool _hover = false;
  Timer? _cursorTimer;

  /// 刚打开时的「显形」窗口期：面板与工具条强制可见，
  /// 让用户确认歌词窗口真的起来了（Windows 全透明看不见 ⇒ 以为没反应）。
  bool _revealing = true;
  Timer? _revealTimer;

  /// 解锁按钮的位置（锁定时在穿透区里给它挖一个洞）
  final GlobalKey _unlockKey = GlobalKey();
  String _lastRegion = '';

  /// 只有「本进程独占窗口」时才允许动窗口属性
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

    // 告诉主进程「窗口已经起来了」。主进程 4 秒内收不到就会判定启动失败并提示用户。
    WidgetsBinding.instance.addPostFrameCallback((_) => _send('ready'));

    _revealTimer = Timer(
      Duration(milliseconds: (_revealSeconds * 1000).round()),
      () {
        if (!mounted) return;
        setState(() => _revealing = false);
        _applyLock();
      },
    );
    if (_revealSeconds <= 0) _revealing = false;
  }

  @override
  void dispose() {
    _cursorTimer?.cancel();
    _revealTimer?.cancel();
    super.dispose();
  }

  /// 面板 / 工具条是否可见：悬停，或处于打开后的显形窗口期。
  /// **锁定时不算「显形」**——锁定的语义就是让位给下面的窗口。
  bool get _chromeVisible => _hover || (_revealing && !_locked);

  /// 没有合成器的桌面（多见于未开 picom 的 X11）里透明窗口会被画成黑块，
  /// 这里自动回退到不透明面板，而不是把一团黑糊在用户屏幕上。
  Future<void> _checkCompositor() async {
    if (!_canDriveWindow) return;
    final ok = await LyricsNative.isComposited();
    if (!ok && !_opaque) _send('opaque');
  }

  /// 锁定（穿透）期间窗口收不到鼠标事件 —— Linux 上 `forward` 是空实现，
  /// 所以改为轮询全局光标位置来判断「悬停」，让用户还能摸到解锁按钮。
  void _syncCursorWatcher() {
    _cursorTimer?.cancel();
    if (!_locked || !_canDriveWindow) {
      // 解锁瞬间不要无脑把 _hover 清掉：鼠标很可能就停在窗口上
      // （刚点完解锁按钮），清掉会让工具条消失、必须晃一下鼠标才回来。
      _refreshHoverOnce();
      return;
    }
    _cursorTimer =
        Timer.periodic(const Duration(milliseconds: 160), (_) => _pollCursor());
  }

  /// 不依赖锁定状态地校正一次 hover（解锁瞬间用）
  Future<void> _refreshHoverOnce() async {
    if (!_canDriveWindow) return;
    try {
      final cursor = await screenRetriever.getCursorScreenPoint();
      final bounds = await windowManager.getBounds();
      final inside = bounds.contains(cursor);
      if (mounted && inside != _hover) setState(() => _hover = inside);
    } catch (_) {}
  }

  Future<void> _pollCursor() async {
    if (!mounted || !_locked) return;
    try {
      final cursor = await screenRetriever.getCursorScreenPoint();
      final bounds = await windowManager.getBounds();
      final inside = bounds.contains(cursor);
      if (inside != _hover) {
        setState(() => _hover = inside);
        // 注意：这里**不再**整窗关闭穿透（第九轮就是这样把穿透抵消掉的），
        // 只是重新计算「解锁按钮那个洞」。
        await _applyLock();
      }
    } catch (_) {}
  }

  /// 锁定时让窗口鼠标穿透。
  ///
  /// 口径（用户 2026-10-17 确认）：锁定后鼠标在歌词上方也**必须**穿透，
  /// 只有「解锁」按钮那一小块保持可点。所以这里不再整窗开关穿透，
  /// 而是把解锁按钮的矩形作为「洞」发给原生层。
  Future<void> _applyLock() async {
    if (!_canDriveWindow) return;

    if (!_locked) {
      if (_lastRegion == 'normal') return;
      _lastRegion = 'normal';
      await LyricsNative.setInputRegion(null);
      return;
    }

    final holes = <Rect>[];
    if (_hover) {
      final rect = _unlockRect();
      if (rect == null) {
        // 解锁按钮这一帧还没布局出来，下一帧再算一次
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _locked && _hover) _applyLock();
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

  /// 解锁按钮在窗口内的**物理像素**矩形（原生 input shape 用的是物理像素）
  Rect? _unlockRect() {
    final ctx = _unlockKey.currentContext;
    if (ctx == null) return null;
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final origin = box.localToGlobal(Offset.zero);
    final dpr = MediaQuery.maybeOf(ctx)?.devicePixelRatio ??
        View.of(ctx).devicePixelRatio;
    // 四周各放宽 6 逻辑像素，手抖也点得到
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

  /// 把当前窗口位置 / 尺寸回传主窗口保存（下次打开复原）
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
      ((_state['panelOpacity'] as num?)?.toDouble() ?? 0.42).clamp(0.0, 1.0);
  bool get _doubleLine => _state['doubleLine'] != false;
  bool get _wordByWord => _state['wordByWord'] != false;
  bool get _switchAnimation => _state['switchAnimation'] != false;
  bool get _showTranslation => _state['showTranslation'] != false;
  double get _fontSize => (_state['fontSize'] as num?)?.toDouble() ?? 28;
  double get _secondScale =>
      (_state['secondLineScale'] as num?)?.toDouble() ?? 0.68;
  FontWeight get _weight =>
      fontWeightOf((_state['fontWeight'] as num?)?.toInt() ?? 900);
  Color get _played => Color((_state['playedColor'] as num?)?.toInt() ?? 0xFF00B7C3);
  Color get _pending => Color((_state['pendingColor'] as num?)?.toInt() ?? 0xFFCCCCCC);
  Color get _stroke => Color((_state['strokeColor'] as num?)?.toInt() ?? 0xB0000000);

  List<LyricWord> get _words => [
        for (final w in (_state['words'] as List? ?? const []))
          LyricWord(
            text: w['text'] as String? ?? '',
            time: Duration(milliseconds: (w['startMs'] as num?)?.toInt() ?? 0),
            endTime:
                Duration(milliseconds: (w['endMs'] as num?)?.toInt() ?? 0),
          ),
      ];

  @override
  Widget build(BuildContext context) {
    final line = _state['lyric'] as String? ?? 'Still';
    final translation = _state['translation'] as String? ?? '';
    final nextLyric = _state['nextLyric'] as String? ?? '';
    final progress = (_state['progress'] as num?)?.toDouble() ?? 0;
    final playing = _state['playing'] == true;
    final cover = _state['cover'] as String?;
    final position =
        Duration(milliseconds: (_state['positionMs'] as num?)?.toInt() ?? 0);

    final wantsTranslation = _showTranslation && translation.trim().isNotEmpty;
    final second = _doubleLine ? (wantsTranslation ? translation : nextLyric) : '';
    // 交互口径：鼠标悬停才显示底色与工具条，离开立刻隐形；
    // 锁定状态下悬停只给一个「解锁」按钮（且**不上底色**）。
    // 另外打开后的头几秒强制显形，否则全透明面板会被当成「没反应」。
    final toolsVisible = _chromeVisible;

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
      home: Scaffold(
        backgroundColor: _opaque ? const Color(0xFF101010) : Colors.transparent,
        body: MouseRegion(
          onEnter: (_) {
            setState(() => _hover = true);
            _applyLock();
          },
          onExit: (_) {
            setState(() => _hover = false);
            _applyLock();
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: _locked || !_canDriveWindow
                ? null
                : (_) => windowManager.startDragging(),
            onPanEnd: _locked ? null : (_) => _reportGeometry(),
            onDoubleTap: () => _send('toggle'),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                color: _opaque
                    ? const Color(0xFF101010)
                    : (_chromeVisible && !_locked)
                        ? Colors.black.withOpacity(_panelOpacity)
                        : Colors.transparent,
              ),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // ---------------- 顶部工具条（悬停出现） ----------------
                  AnimatedOpacity(
                    duration: const Duration(milliseconds: 180),
                    opacity: toolsVisible ? 1 : 0,
                    child: IgnorePointer(
                      ignoring: !toolsVisible,
                      child: _locked
                          ? Row(
                              children: [
                                const Spacer(),
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: Colors.black.withOpacity(0.55),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Padding(
                                    key: _unlockKey,
                                    padding: const EdgeInsets.all(2),
                                    child: _ToolIcon(
                                      icon: Icons.lock_rounded,
                                      tooltip: '解锁（恢复可点击 / 可拖动）',
                                      active: true,
                                      onTap: () => _send('lock', false),
                                    ),
                                  ),
                                ),
                              ],
                            )
                          : Row(
                        children: [
                          if (cover != null && File(cover).existsSync())
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Image.file(File(cover),
                                  width: 36, height: 36, fit: BoxFit.cover),
                            )
                          else
                            const Icon(Icons.music_note_rounded, size: 28),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(_state['title'] as String? ?? '',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 13, fontWeight: FontWeight.w700)),
                                Text(_state['artist'] as String? ?? '',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 11,
                                        color: Colors.white.withOpacity(0.7))),
                              ],
                            ),
                          ),
                          const Spacer(),
                          _ToolIcon(
                            icon: Icons.format_size_rounded,
                            tooltip: '字号 ${_fontSize.toStringAsFixed(0)}',
                            onTap: () => _send('fontSize'),
                          ),
                          _ToolIcon(
                            icon: Icons.translate_rounded,
                            tooltip: _showTranslation ? '关闭翻译' : '显示翻译',
                            active: _showTranslation,
                            disabled: _state['hasTranslation'] != true,
                            onTap: () => _send('translation'),
                          ),
                          _ToolIcon(
                            icon: Icons.skip_previous_rounded,
                            tooltip: '上一首',
                            onTap: () => _send('previous'),
                          ),
                          _ToolIcon(
                            icon: playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            tooltip: '播放 / 暂停',
                            onTap: () => _send('toggle'),
                          ),
                          _ToolIcon(
                            icon: Icons.skip_next_rounded,
                            tooltip: '下一首',
                            onTap: () => _send('next'),
                          ),
                          _ToolIcon(
                            icon: _opaque
                                ? Icons.opacity_rounded
                                : Icons.blur_on_rounded,
                            tooltip: _opaque ? '恢复透明背景' : '改为不透明背景（无合成器时用）',
                            active: _opaque,
                            onTap: () => _send('opaque'),
                          ),
                          _ToolIcon(
                            icon: _locked
                                ? Icons.lock_rounded
                                : Icons.lock_open_rounded,
                            tooltip: _locked ? '解锁' : '锁定（鼠标穿透）',
                            active: _locked,
                            onTap: () => _send('lock', !_locked),
                          ),
                          _ToolIcon(
                            icon: Icons.close_rounded,
                            tooltip: '关闭',
                            onTap: () => _send('close'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),

                  // ---------------- 主歌词行 ----------------
                  _SwitchLine(
                    animated: _switchAnimation,
                    keyText: '$line@${_state['lineStartMs']}',
                    child: KaraokeText(
                      line: LyricLine(
                        time: Duration(
                            milliseconds:
                                (_state['lineStartMs'] as num?)?.toInt() ?? 0),
                        text: line,
                        words: _wordByWord ? _words : const [],
                      ),
                      position: position,
                      lineProgress: progress,
                      // 与全屏歌词共用的渲染参数，这里只是换了一组配色/描边
                      spec: KaraokeSpec(
                        fontSize: _fontSize,
                        weight: _weight,
                        played: _played,
                        pending: _pending,
                        stroke: _stroke,
                        lift: 2,
                        scale: 1.03,
                      ),
                    ),
                  ),

                  // ---------------- 第二行：翻译 / 下一句 ----------------
                  AnimatedSize(
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic,
                    child: second.trim().isEmpty
                        ? const SizedBox(width: double.infinity)
                        : Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: _SwitchLine(
                              animated: _switchAnimation,
                              keyText: second,
                              child: _StrokeText(
                                text: second,
                                style: TextStyle(
                                  fontSize: _fontSize * _secondScale,
                                  fontWeight: _weight,
                                  height: 1.2,
                                  color: wantsTranslation
                                      ? _played.withOpacity(0.92)
                                      : _pending,
                                ),
                                stroke: _stroke,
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
    );
  }
}

class _SwitchLine extends StatelessWidget {
  const _SwitchLine({
    required this.child,
    required this.keyText,
    required this.animated,
  });

  final Widget child;
  final String keyText;
  final bool animated;

  @override
  Widget build(BuildContext context) {
    if (!animated) return child;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 520),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (c, anim) => FadeTransition(
        opacity: anim,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, 0.45), end: Offset.zero)
              .animate(anim),
          child: c,
        ),
      ),
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.center,
        children: [...previous, if (current != null) current],
      ),
      child: KeyedSubtree(key: ValueKey(keyText), child: child),
    );
  }
}

/// 卡拉OK 行：有逐字数据时按字染色，否则按整行进度染色
class _StrokeText extends StatelessWidget {
  const _StrokeText({
    required this.text,
    required this.style,
    required this.stroke,
  });

  final String text;
  final TextStyle style;
  final Color stroke;

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Text(
          text,
          textAlign: TextAlign.center,
          style: style.copyWith(
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.4
              ..strokeJoin = StrokeJoin.round
              ..color = stroke,
          ),
        ),
        Text(text, textAlign: TextAlign.center, style: style),
      ],
    );
  }
}

class _ToolIcon extends StatelessWidget {
  const _ToolIcon({
    required this.icon,
    required this.onTap,
    this.tooltip,
    this.active = false,
    this.disabled = false,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;
  final bool active;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip ?? '',
      child: Opacity(
        opacity: disabled ? 0.35 : 1,
        child: IconButton(
          iconSize: 18,
          visualDensity: VisualDensity.compact,
          color: active ? const Color(0xFF7FD8FF) : null,
          onPressed: disabled ? null : onTap,
          icon: Icon(icon),
        ),
      ),
    );
  }
}
