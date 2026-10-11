import 'dart:convert';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../models/models.dart';
import '../ui/widgets/karaoke_text.dart';

/// 桌面歌词子窗口（真·独立置顶窗口，对齐原项目 `public/desktop_lyrics.html`）：
///
/// * 双行：第二行 = 翻译（开启且有翻译时）否则下一句歌词，字号按比例缩放
/// * 逐字高亮：每个字按自己的时间区间做「已唱 / 未唱」渐变染色（无逐字数据时退化为整行进度染色）
/// * 描边：1px 描边 + 八方向阴影，保证在任何壁纸上都看得清
/// * 切换动画：旧行上移淡出、新行下移淡入（520ms）
/// * 锁定：面板透明、控件隐藏、鼠标穿透
class DesktopLyricsWindow extends StatefulWidget {
  const DesktopLyricsWindow({
    super.key,
    required this.windowId,
    required this.params,
  });

  final int windowId;
  final Map<String, dynamic> params;

  @override
  State<DesktopLyricsWindow> createState() => _DesktopLyricsWindowState();
}

class _DesktopLyricsWindowState extends State<DesktopLyricsWindow> {
  Map<String, dynamic> _state = {};
  bool _hover = false;
  bool _ignoringMouse = false;

  @override
  void initState() {
    super.initState();
    _state = {...widget.params};
    DesktopMultiWindow.setMethodHandler((call, _) async {
      if (call.method == 'update') {
        final data =
            (jsonDecode(call.arguments as String) as Map).cast<String, dynamic>();
        if (mounted) {
          setState(() => _state = data);
          _applyLock();
        }
      }
      return null;
    });
    _initWindow();
  }

  Future<void> _initWindow() async {
    await windowManager.setAsFrameless();
    await windowManager.setAlwaysOnTop(true);
    await windowManager.setSkipTaskbar(true);
    if (Platform.environment['STILL_OPAQUE_LYRICS'] != '1') {
      await windowManager.setBackgroundColor(Colors.transparent);
    }
    await _send('sync');
  }

  /// 锁定时让窗口鼠标穿透（移动到歌词上也不会挡住下面的应用）
  Future<void> _applyLock() async {
    final want = _locked && !_hover;
    if (want == _ignoringMouse) return;
    _ignoringMouse = want;
    try {
      await windowManager.setIgnoreMouseEvents(want, forward: true);
    } catch (_) {}
  }

  /// 把当前窗口位置 / 尺寸回传主窗口保存（下次打开复原）
  Future<void> _reportGeometry() async {
    try {
      final pos = await windowManager.getPosition();
      final size = await windowManager.getSize();
      await _send('geometry', [pos.dx, pos.dy, size.width, size.height]);
    } catch (_) {}
  }

  Future<void> _send(String method, [dynamic args]) async {
    try {
      await DesktopMultiWindow.invokeMethod(0, method, args);
    } catch (_) {}
  }

  // ------------------------------------------------------------ 读状态
  bool get _locked => _state['locked'] == true;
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
    final toolsVisible = _hover && !_locked || (_hover && _locked);

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
      home: Scaffold(
        backgroundColor: Platform.environment['STILL_OPAQUE_LYRICS'] == '1'
            ? const Color(0xFF101010)
            : Colors.transparent,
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
            onPanStart: _locked ? null : (_) => windowManager.startDragging(),
            onPanEnd: _locked ? null : (_) => _reportGeometry(),
            onDoubleTap: () => _send('toggle'),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                color: _locked && !_hover
                    ? Colors.transparent
                    : Colors.black.withOpacity(_hover ? 0.5 : 0.32),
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
                      child: Row(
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
