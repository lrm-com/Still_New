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

  final rect = _parseFrame(args);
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
  bool _ignoringMouse = false;
  Timer? _cursorTimer;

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
  }

  @override
  void dispose() {
    _cursorTimer?.cancel();
    super.dispose();
  }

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
      if (_hover) setState(() => _hover = false);
      return;
    }
    _cursorTimer =
        Timer.periodic(const Duration(milliseconds: 160), (_) => _pollCursor());
  }

  Future<void> _pollCursor() async {
    if (!mounted || !_locked) return;
    try {
      final cursor = await screenRetriever.getCursorScreenPoint();
      final bounds = await windowManager.getBounds();
      final inside = bounds.contains(cursor);
      if (inside != _hover) {
        setState(() => _hover = inside);
        await _applyLock();
      }
    } catch (_) {}
  }

  /// 锁定时让窗口鼠标穿透（移动到歌词上也不会挡住下面的应用）
  Future<void> _applyLock() async {
    if (!_canDriveWindow) return;
    final want = _locked && !_hover;
    if (want == _ignoringMouse) return;
    _ignoringMouse = want;
    await LyricsNative.setClickThrough(want);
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
    // 锁定状态下悬停只给一个「解锁」按钮。
    final toolsVisible = _hover;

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
                    : _hover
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
                                _ToolIcon(
                                  icon: Icons.lock_rounded,
                                  tooltip: '解锁（恢复可点击 / 可拖动）',
                                  active: true,
                                  onTap: () => _send('lock', false),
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
