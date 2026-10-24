import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:provider/provider.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../../audio/player_service.dart';
import '../../models/models.dart';
import '../../services/settings_service.dart';
import '../widgets/karaoke_text.dart';

/// 歌词列表：
/// * 自动滚动到当前行（用户手动滚动后 4 秒内不打断），当前行停在
///   `settings.lyricScrollPosition` 指定的高度
/// * 点击任意一行 → seek 到该行时间
/// * 翻译开关带「收缩回主歌词」的高度 + 透明度动画
/// * 支持逐字高亮、非当前行模糊 / 淡出 / 远景（缩小后移）
class LyricsView extends StatefulWidget {
  const LyricsView({
    super.key,
    this.fontSize,
    this.maxWidth = 860,
    this.compact = false,
    this.focus = false,
  });

  final double? fontSize;
  final double maxWidth;
  final bool compact;
  final bool focus;

  @override
  State<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<LyricsView> {
  final ItemScrollController _scrollController = ItemScrollController();
  final ItemPositionsListener _positions = ItemPositionsListener.create();
  int _lastIndex = -1;
  DateTime _lastUserScroll = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _resumeTimer;

  bool get _userScrolling =>
      DateTime.now().difference(_lastUserScroll) < const Duration(seconds: 4);

  @override
  void dispose() {
    _resumeTimer?.cancel();
    super.dispose();
  }

  void _scrollTo(int index, double alignment, {bool animate = true}) {
    if (!_scrollController.isAttached || index < 0) return;
    if (animate) {
      _scrollController.scrollTo(
        index: index + 1,
        alignment: alignment,
        duration: const Duration(milliseconds: 520),
        curve: Curves.easeOutCubic,
      );
    } else {
      _scrollController.jumpTo(index: index + 1, alignment: alignment);
    }
  }

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerService>();
    final settings = context.watch<SettingsService>();
    final theme = Theme.of(context);
    final lyrics = player.lyrics;

    if (lyrics.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lyrics_outlined,
                size: 42, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text('暂无歌词',
                style: theme.textTheme.titleMedium
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: 6),
            Text('把同名 .lrc / .tlrc / .txt 放在歌曲旁边，或使用内嵌歌词',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ],
        ),
      );
    }

    final index = player.lyricIndex;
    final alignment = widget.focus
        ? 0.5
        : widget.compact
            ? 0.35
            : settings.lyricScrollPosition;
    if (index != _lastIndex) {
      _lastIndex = index;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_userScrolling) _scrollTo(index, alignment);
      });
    }

    // 自动缩放：按窗口高度推导（对齐原项目 clamp(vh/1080, .72, 1.18)）
    final vh = MediaQuery.sizeOf(context).height;
    final scale =
        settings.lyricAutoScale ? (vh / 1080).clamp(0.72, 1.18) : 1.0;
    final fontSize = (widget.fontSize ?? settings.lyricFontSize) * scale;
    final translationSize = settings.lyricTranslationFontSize * scale;
    final showTranslation = player.translationEnabled;
    final align = switch (settings.lyricPosition) {
      LyricPosition.left => CrossAxisAlignment.start,
      LyricPosition.center => CrossAxisAlignment.center,
      LyricPosition.right => CrossAxisAlignment.end,
    };
    final textAlign = switch (settings.lyricPosition) {
      LyricPosition.left => TextAlign.start,
      LyricPosition.center => TextAlign.center,
      LyricPosition.right => TextAlign.end,
    };
    final sidePad = widget.maxWidth * (settings.lyricSideOffset / 100);

    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n is UserScrollNotification && n.direction != ScrollDirection.idle) {
          _lastUserScroll = DateTime.now();
          _resumeTimer?.cancel();
          _resumeTimer = Timer(const Duration(seconds: 4), () {
            if (mounted) _scrollTo(player.lyricIndex, alignment);
          });
        }
        return false;
      },
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: widget.maxWidth),
          child: ShaderMask(
            shaderCallback: (rect) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.transparent,
                Colors.white,
                Colors.white,
                Colors.transparent
              ],
              stops: [0.0, 0.12, 0.86, 1.0],
            ).createShader(rect),
            blendMode: BlendMode.dstIn,
            child: ScrollablePositionedList.builder(
              itemScrollController: _scrollController,
              itemPositionsListener: _positions,
              itemCount: lyrics.lines.length + 2,
              padding: EdgeInsets.fromLTRB(
                sidePad,
                widget.compact ? 40 : 90,
                sidePad,
                widget.compact ? 40 : 90,
              ),
              itemBuilder: (ctx, i) {
                if (i == 0 || i == lyrics.lines.length + 1) {
                  return SizedBox(height: widget.compact ? 80 : 220);
                }
                final lineIndex = i - 1;
                final line = lyrics.lines[lineIndex];
                final active = lineIndex == index;
                return _LyricLineWidget(
                  line: line,
                  active: active,
                  past: lineIndex < index,
                  fontSize: fontSize,
                  translationSize: translationSize,
                  weight: settings.lyricFontWeight,
                  align: align,
                  textAlign: textAlign,
                  showTranslation: showTranslation,
                  blur: settings.lyricAutoBlur,
                  fade: settings.lyricFadeEffect,
                  distant: settings.lyricDistantView,
                  motionIntensity: settings.lyricMotionIntensity,
                  wordAnimation:
                      settings.lyricWordAnimation == LyricWordAnimation.auto &&
                          line.hasWords,
                  progress: active ? line.progressAt(player.lyricPosition) : 0,
                  wordPosition: player.lyricPosition,
                  onTap: () => player.seekToLine(lineIndex),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _LyricLineWidget extends StatefulWidget {
  const _LyricLineWidget({
    required this.line,
    required this.active,
    required this.past,
    required this.fontSize,
    required this.translationSize,
    required this.weight,
    required this.align,
    required this.textAlign,
    required this.showTranslation,
    required this.blur,
    required this.fade,
    required this.distant,
    required this.motionIntensity,
    required this.wordAnimation,
    required this.progress,
    required this.wordPosition,
    required this.onTap,
  });

  final LyricLine line;
  final bool active;
  final bool past;
  final double fontSize;
  final double translationSize;
  final int weight;
  final CrossAxisAlignment align;
  final TextAlign textAlign;
  final bool showTranslation;
  final bool blur;
  final bool fade;
  final bool distant;
  final double motionIntensity;
  final bool wordAnimation;
  final double progress;
  final Duration wordPosition;
  final VoidCallback onTap;

  @override
  State<_LyricLineWidget> createState() => _LyricLineWidgetState();
}

class _LyricLineWidgetState extends State<_LyricLineWidget> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final active = widget.active;
    final intensity = widget.motionIntensity.clamp(0.0, 1.0).toDouble();
    final baseOpacity = active
        ? 1.0
        : widget.fade
            ? (widget.past
                ? 0.58 - 0.28 * intensity
                : 0.58 - 0.16 * intensity)
            : 0.58;
    final color = scheme.onSurface.withOpacity(baseOpacity);
    final show = widget.showTranslation && widget.line.hasTranslation;
    final weight = FontWeight.values[
        ((widget.weight ~/ 100) - 1).clamp(0, FontWeight.values.length - 1)];

    final style = TextStyle(
      fontSize: active ? widget.fontSize : widget.fontSize * 0.8,
      fontWeight: weight,
      height: 1.28,
      color: color,
      letterSpacing: 0.2,
    );

    // 与桌面歌词共用同一套逐字渲染（lib/ui/widgets/karaoke_text.dart）
    Widget main = active && widget.wordAnimation
        ? KaraokeText(
            line: widget.line,
            position: widget.wordPosition,
            lineProgress: widget.progress,
            spec: KaraokeSpec(
              fontSize: style.fontSize ?? widget.fontSize,
              weight: weight,
              played: color,
              pending: scheme.onSurface.withOpacity(0.38),
              align: widget.textAlign,
              glow: true,
            ),
          )
        : AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            style: style,
            child: Text(
              widget.line.text.isEmpty ? '♪' : widget.line.text,
              textAlign: widget.textAlign,
            ),
          );

    if (!active && widget.blur && intensity > 0) {
      main = ImageFiltered(
        imageFilter: ui.ImageFilter.blur(
          sigmaX: 0.8 * intensity,
          sigmaY: 0.8 * intensity,
        ),
        child: main,
      );
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedScale(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          alignment: switch (widget.align) {
            CrossAxisAlignment.center => Alignment.center,
            CrossAxisAlignment.end => Alignment.centerRight,
            _ => Alignment.centerLeft,
          },
          scale: active || !widget.distant ? 1.0 : 1.0 - 0.018 * intensity,
          child: AnimatedSlide(
            duration: const Duration(milliseconds: 300),
            offset: active || !widget.distant ? Offset.zero : Offset(0, 0.03 * intensity),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              margin: const EdgeInsets.symmetric(vertical: 3),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                color:
                    _hover ? scheme.onSurface.withOpacity(0.06) : Colors.transparent,
              ),
              child: Column(
                crossAxisAlignment: widget.align,
                mainAxisSize: MainAxisSize.min,
                children: [
                  main,
                  // 翻译：开关时「收缩回主歌词」
                  ClipRect(
                    child: AnimatedAlign(
                      duration: const Duration(milliseconds: 320),
                      curve: Curves.easeOutCubic,
                      // 译文必须跟随「歌词位置」设置；以前写死 topCenter，
                      // Align 会撑满父宽并把单行译文强行居中，父 Column 的
                      // crossAxisAlignment 完全失效（居左设置看不出效果）。
                      alignment: switch (widget.align) {
                        CrossAxisAlignment.center => Alignment.topCenter,
                        CrossAxisAlignment.end => Alignment.topRight,
                        _ => Alignment.topLeft,
                      },
                      heightFactor: show ? 1 : 0,
                      child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 260),
                        opacity: show ? 1 : 0,
                        child: AnimatedSlide(
                          duration: const Duration(milliseconds: 320),
                          curve: Curves.easeOutCubic,
                          offset: show ? Offset.zero : const Offset(0, -0.4),
                          child: Padding(
                            padding: const EdgeInsets.only(top: 5),
                            child: Text(
                              widget.line.translation ?? '',
                              textAlign: widget.textAlign,
                              style: TextStyle(
                                fontSize: active
                                    ? widget.translationSize
                                    : widget.translationSize * 0.86,
                                fontWeight: FontWeight.w600,
                                height: 1.25,
                                color: color.withOpacity(active ? 0.78 : 0.42),
                              ),
                            ),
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
    );
  }
}
