import 'dart:async';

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
/// * 支持逐字高亮、淡出 / 远景（缩小）— 仅 transform/opacity，不用 blur/ShaderMask
class LyricsView extends StatefulWidget {
  const LyricsView({
    super.key,
    this.fontSize,
    this.maxWidth = 860,
    this.compact = false,
  });

  final double? fontSize;
  final double maxWidth;
  final bool compact;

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
        duration: const Duration(milliseconds: 360),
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
    final alignment = widget.compact ? 0.35 : settings.lyricScrollPosition;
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
    final activeFontSize = (widget.fontSize ?? settings.lyricFontSize) * scale;
    final inactiveFontSize = activeFontSize * 0.8;
    // 布局字号固定 inactive（或 active 当关闭远景），当前行用 transform 放大
    // 这样换行断点与非当前行一致，减少跳动（对齐原项目 baseLyricSize 逻辑）
    final baseFontSize =
        settings.lyricDistantView ? inactiveFontSize : activeFontSize;
    final activeScale = inactiveFontSize == 0 ? 1.0 : activeFontSize / inactiveFontSize;
    final translationActive = settings.lyricTranslationFontSize * scale;
    final translationBase = translationActive * 0.86;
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
    final wrapAlignment = switch (settings.lyricPosition) {
      LyricPosition.right => WrapAlignment.end,
      LyricPosition.center => WrapAlignment.center,
      _ => WrapAlignment.start,
    };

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
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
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
                final distance = (lineIndex - index).abs();
                return _LyricLineWidget(
                  line: line,
                  active: active,
                  past: lineIndex < index,
                  distance: distance,
                  baseFontSize: baseFontSize,
                  activeScale: activeScale,
                  inactiveFontSize: inactiveFontSize,
                  activeFontSize: activeFontSize,
                  translationActive: translationActive,
                  translationBase: translationBase,
                  weight: settings.lyricFontWeight,
                  align: align,
                  textAlign: textAlign,
                  wrapAlignment: wrapAlignment,
                  showTranslation: showTranslation,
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
    required this.distance,
    required this.baseFontSize,
    required this.activeScale,
    required this.inactiveFontSize,
    required this.activeFontSize,
    required this.translationActive,
    required this.translationBase,
    required this.weight,
    required this.align,
    required this.textAlign,
    required this.wrapAlignment,
    required this.showTranslation,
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
  final int distance;
  final double baseFontSize;
  final double activeScale;
  final double inactiveFontSize;
  final double activeFontSize;
  final double translationActive;
  final double translationBase;
  final int weight;
  final CrossAxisAlignment align;
  final TextAlign textAlign;
  final WrapAlignment wrapAlignment;
  final bool showTranslation;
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
    // 淡出：按距离线性淡出，对齐原项目 max(0.26, 1 - distance*0.12)
    final baseOpacity = active
        ? 1.0
        : widget.fade
            ? (active ? 1.0 : (1 - widget.distance * 0.12).clamp(0.26, 1.0).toDouble())
            : 0.72;
    // 过去/未来微调（保留原 0.58 基调但经距离修正）
    final opacity = active
        ? 1.0
        : widget.fade
            ? baseOpacity * (widget.past ? 0.92 : 1.0)
            : 0.62;
    final color = scheme.onSurface.withOpacity(opacity);
    final show = widget.showTranslation && widget.line.hasTranslation;
    final weight = FontWeight.values[
        ((widget.weight ~/ 100) - 1).clamp(0, FontWeight.values.length - 1)];

    // 布局字号固定 baseFontSize（inactive），当前行通过 scale 放大 ——
    // 同一句在 48 与 60 下换行一致（对齐原项目）
    final layoutFontSize = widget.baseFontSize;
    final scale = active
        ? widget.activeScale
        : widget.distant
            ? (1 - widget.distance * 0.018).clamp(0.88, 1.0).toDouble()
            : 1.0;

    final origin = switch (widget.align) {
      CrossAxisAlignment.center => Alignment.center,
      CrossAxisAlignment.end => Alignment.centerRight,
      _ => Alignment.centerLeft,
    };

    // 主文本：统一只用一次 transform+opacity，不做 AnimatedScale/Slide/TextStyle 叠加
    // 逐字时用 KaraokeText 否则普通 Text；字号走 layoutFontSize，scale 另算
    Widget main;
    if (active && widget.wordAnimation) {
      main = KaraokeText(
        line: widget.line,
        position: widget.wordPosition,
        lineProgress: widget.progress,
        spec: KaraokeSpec(
          fontSize: layoutFontSize,
          weight: weight,
          played: color,
          pending: scheme.onSurface.withOpacity(0.38),
          align: widget.textAlign,
          glow: true,
        ),
      );
    } else {
      main = Text(
        widget.line.text.isEmpty ? '♪' : widget.line.text,
        textAlign: widget.textAlign,
        style: TextStyle(
          fontSize: layoutFontSize,
          fontWeight: weight,
          height: 1.18,
          color: color,
          letterSpacing: 0.2,
        ),
      );
    }

    // 估算最小行高固定，避免翻译展开时跳动
    final estLines = (widget.line.text.length / 22).ceil().clamp(1, 6);
    final rowMinH = layoutFontSize * 1.15 * estLines + 18;

    return RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Align(
              alignment: switch (widget.align) {
                CrossAxisAlignment.center => Alignment.center,
                CrossAxisAlignment.end => Alignment.centerRight,
                _ => Alignment.centerLeft,
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 860),
                child: LayoutBuilder(builder: (ctx, c) {
                  // 气泡自适应文本长度：maxWidth 78%（原项目 78%/80%），短句不拉满
                  final bubbleMaxW = c.maxWidth * 0.78;
                  return Transform.scale(
                    scale: scale,
                    alignment: origin,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 360),
                      curve: Curves.easeOutCubic,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        color: _hover
                            ? scheme.onSurface.withOpacity(0.06)
                            : Colors.transparent,
                      ),
                      constraints: BoxConstraints(
                        maxWidth: bubbleMaxW,
                        minHeight: rowMinH,
                      ),
                      child: Column(
                        crossAxisAlignment: widget.align,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // 主句
                          main,
                          // 翻译：不改变主句布局，高度+透明度合并动画，统一 360ms
                          ClipRect(
                            child: AnimatedAlign(
                              duration: const Duration(milliseconds: 360),
                              curve: Curves.easeOutCubic,
                              alignment: switch (widget.align) {
                                CrossAxisAlignment.center => Alignment.topCenter,
                                CrossAxisAlignment.end => Alignment.topRight,
                                _ => Alignment.topLeft,
                              },
                              heightFactor: show ? 1 : 0,
                              child: AnimatedOpacity(
                                duration: const Duration(milliseconds: 240),
                                opacity: show ? 1 : 0,
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text(
                                    widget.line.translation ?? '',
                                    textAlign: widget.textAlign,
                                    style: TextStyle(
                                      fontSize: widget.translationBase,
                                      fontWeight: FontWeight.w600,
                                      height: 1.26,
                                      color: color.withOpacity(active ? 0.78 : 0.45),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

