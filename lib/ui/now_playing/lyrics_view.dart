import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/scheduler.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../models/models.dart';
import '../../core/lyric_clock.dart';
import '../../services/settings_service.dart';
import '../widgets/karaoke_text.dart';

/// 全屏歌词列表：
/// * 内置 [Ticker] + [Stopwatch] 毫秒级平滑时间轴，脱离后端低频 position 回调限制，
///   逐字扫动与换行切换均按屏幕原生刷新率（60/120/144Hz）丝滑推进；暂停时自动停表零开销。
/// * 采用单列表 [SingleChildScrollView] + 行级 [GlobalKey] 精确定位滚动，
///   消除 `ScrollablePositionedList` 双列表切换导致的整表重挂载与动画打断。
/// * 缩放与淡出全部走合成层 [AnimatedScale] / [AnimatedOpacity]，非当前行模糊采用固定 sigma
///   配合行级 [RepaintBoundary] 复用位图缓存。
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

class _LyricsViewState extends State<LyricsView>
    with SingleTickerProviderStateMixin {
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _viewportKey = GlobalKey();
  List<GlobalKey> _lineKeys = const [];
  String _lyricsId = '';

  late final Ticker _ticker;
  final LyricClock _timeline = LyricClock();
  final ValueNotifier<Duration> _clock = ValueNotifier<Duration>(Duration.zero);

  PlayerService? _player;
  LyricSource _lyrics = LyricSource.none;
  int _activeIndex = -1;
  int _offsetMs = 0;
  double _rate = 1.0;
  bool _playing = false;
  bool _wordAnimEnabled = true;
  bool _didInitialJump = false;

  DateTime _lastUserScroll = DateTime.fromMillisecondsSinceEpoch(0);
  bool _browsing = false;
  Timer? _resumeTimer;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final p = context.read<PlayerService>();
    if (_player != p) {
      _player?.positionNotifier.removeListener(_onPlayerPosition);
      _player = p;
      _player!.positionNotifier.addListener(_onPlayerPosition);
      _reanchor(p.position, forceSnap: true, duringBuild: true);
    }
  }

  @override
  void dispose() {
    _resumeTimer?.cancel();
    _player?.positionNotifier.removeListener(_onPlayerPosition);
    _ticker.dispose();
    _clock.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onPlayerPosition() {
    final p = _player;
    if (p == null) return;
    _reanchor(p.position);
  }

  void _reanchor(Duration rawPos, {bool forceSnap = false, bool duringBuild = false}) {
    _timeline.sync(positionMs: rawPos.inMilliseconds + _offsetMs,
        playing: _playing, rate: _rate, force: forceSnap);
    final position = Duration(milliseconds: _timeline.positionMs);
    if (!duringBuild) _clock.value = position;
    else {
      // Publish only after this layout/build pass; coalesced to the latest clock.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _clock.value = Duration(milliseconds: _timeline.positionMs);
      });
    }

    if (_lyrics.synced && _lyrics.lines.isNotEmpty) {
      final idx = _lyrics.indexAt(position);
      if (idx != _activeIndex && mounted) {
        if (duringBuild) _activeIndex = idx;
        else setState(() => _activeIndex = idx);
      }
    }
  }

  void _syncTickerState() {
    final shouldTick = _playing && _lyrics.synced && _lyrics.lines.isNotEmpty;
    if (shouldTick) {
      if (!_ticker.isActive) _ticker.start();
    } else {
      if (_ticker.isActive) _ticker.stop();
    }
  }

  void _onTick(Duration _) {
    if (!_playing || !_lyrics.synced || _lyrics.lines.isEmpty) return;
    final ms = _timeline.positionMs;
    if (ms == _clock.value.inMilliseconds) return;
    final curDur = Duration(milliseconds: ms);

    final idx = _lyrics.indexAt(curDur);
    if (idx != _activeIndex) {
      setState(() => _activeIndex = idx);
      _clock.value = curDur;
      return;
    }

    // 仅当当前激活行启用逐字扫动时才每帧通知局部 ValueListenableBuilder，非逐字行零重绘
    if (_wordAnimEnabled &&
        idx >= 0 &&
        idx < _lyrics.lines.length &&
        _lyrics.lines[idx].hasWords) {
      _clock.value = curDur;
    }
  }

  void _ensureKeys(LyricSource lyrics) {
    if (_lyricsId == lyrics.id && _lineKeys.length == lyrics.lines.length) {
      return;
    }
    _lyricsId = lyrics.id;
    _lineKeys = List<GlobalKey>.generate(
      lyrics.lines.length,
      (_) => GlobalKey(),
      growable: false,
    );
    _didInitialJump = false;
  }

  void _scrollTo(int index, double alignment, {bool animate = true}) {
    if (!mounted ||
        !_scrollController.hasClients ||
        index < 0 ||
        index >= _lineKeys.length) {
      return;
    }
    final rowCtx = _lineKeys[index].currentContext;
    final viewCtx = _viewportKey.currentContext;
    if (rowCtx == null || viewCtx == null) return;
    final rowBox = rowCtx.findRenderObject() as RenderBox?;
    final viewBox = viewCtx.findRenderObject() as RenderBox?;
    if (rowBox == null ||
        viewBox == null ||
        !rowBox.attached ||
        !viewBox.attached ||
        !rowBox.hasSize ||
        !viewBox.hasSize) {
      return;
    }

    final rowTopInViewport =
        rowBox.localToGlobal(Offset.zero, ancestor: viewBox).dy;
    final anchorY = viewBox.size.height * alignment - rowBox.size.height * 0.5;
    final rawTarget = _scrollController.offset + (rowTopInViewport - anchorY);
    final pos = _scrollController.position;
    final target = rawTarget.clamp(pos.minScrollExtent, pos.maxScrollExtent);

    if ((target - _scrollController.offset).abs() < 1.0) return;

    if (animate) {
      _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
      );
    } else {
      _scrollController.jumpTo(target);
    }
  }

  int _lastScrolledIndex = -2;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, viewport) => _buildLyrics(context, viewport),
  );

  Widget _buildLyrics(BuildContext context, BoxConstraints viewport) {
    final player = context.watch<PlayerService>();
    final settings = context.watch<SettingsService>();
    final theme = Theme.of(context);
    final lyrics = player.lyrics;

    final offsetChanged = _offsetMs != settings.lyricOffsetMs;
    final rateChanged = (_rate - settings.playbackRate).abs() > 0.0001;
    final playingChanged = _playing != player.playing;
    final sourceChanged = _lyrics.id != lyrics.id;

    _lyrics = lyrics;
    _offsetMs = settings.lyricOffsetMs;
    _rate = settings.playbackRate;
    _playing = player.playing;
    _wordAnimEnabled = settings.lyricWordAnimation == LyricWordAnimation.auto;

    if (offsetChanged || rateChanged || playingChanged || sourceChanged) {
      _reanchor(player.position, forceSnap: offsetChanged || sourceChanged, duringBuild: true);
    }
    _syncTickerState();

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
            Text('把同名 .lrc / .yrc / .qrc / .tlrc / .txt 放在歌曲旁边，或使用内嵌歌词',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ],
        ),
      );
    }

    _ensureKeys(lyrics);

    final effectiveIndex =
        lyrics.synced ? (_activeIndex >= 0 ? _activeIndex : player.lyricIndex) : -1;
    final alignment = widget.compact ? 0.35 : settings.lyricScrollPosition;

    if (!_didInitialJump && effectiveIndex >= 0) {
      _didInitialJump = true;
      _lastScrolledIndex = effectiveIndex;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollTo(effectiveIndex, alignment, animate: false);
      });
    } else if (effectiveIndex != _lastScrolledIndex) {
      _lastScrolledIndex = effectiveIndex;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_browsing && effectiveIndex >= 0) {
          _scrollTo(effectiveIndex, alignment, animate: true);
        }
      });
    }

    final size = MediaQuery.sizeOf(context);
    final vh = viewport.hasBoundedHeight ? viewport.maxHeight : size.height;
    final scale =
        settings.lyricAutoScale ? (vh / 800).clamp(0.72, 1.18) : 1.0;
    final activeFontSize = (widget.fontSize ?? settings.lyricFontSize) * scale;
    final inactiveFontSize = activeFontSize * 0.8;
    final baseFontSize =
        settings.lyricDistantView ? inactiveFontSize : activeFontSize;
    final activeScale =
        settings.lyricDistantView && inactiveFontSize > 0
            ? activeFontSize / inactiveFontSize
            : 1.0;
    final translationActive = settings.lyricTranslationFontSize * scale;
    final translationBase = translationActive;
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
    final sidePad = math.min(widget.maxWidth, viewport.hasBoundedWidth ? viewport.maxWidth : size.width) * (settings.lyricSideOffset / 100);

    final topSpacer = widget.compact
        ? 80.0
        : (vh * alignment).clamp(0.0, vh);
    final bottomSpacer = widget.compact
        ? 100.0
        : (vh * (1.0 - alignment) * 0.78).clamp(160.0, 520.0);

    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n is UserScrollNotification && n.direction != ScrollDirection.idle) {
          _lastUserScroll = DateTime.now();
          if (!_browsing) setState(() => _browsing = true);
          _resumeTimer?.cancel();
          _resumeTimer = Timer(const Duration(seconds: 4), () {
            if (!mounted) return;
            if (DateTime.now().difference(_lastUserScroll) >=
                const Duration(seconds: 4)) {
              setState(() => _browsing = false);
              _scrollTo(_lastScrolledIndex, alignment, animate: true);
            }
          });
        }
        return false;
      },
      child: Center(
        child: ConstrainedBox(
          key: _viewportKey,
          constraints: BoxConstraints(maxWidth: widget.maxWidth),
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
            child: SingleChildScrollView(
              controller: _scrollController,
              padding: EdgeInsets.fromLTRB(
                sidePad,
                topSpacer,
                sidePad,
                bottomSpacer,
              ),
              child: Column(
                crossAxisAlignment: align,
                children: [
                  for (var lineIndex = 0;
                      lineIndex < lyrics.lines.length;
                      lineIndex++)
                    _LyricLineWidget(
                      key: _lineKeys[lineIndex],
                      line: lyrics.lines[lineIndex],
                      active: lineIndex == effectiveIndex,
                      past: lineIndex < effectiveIndex,
                      distance: effectiveIndex < 0
                          ? 0
                          : (lineIndex - effectiveIndex).abs(),
                      browsing: _browsing,
                      baseFontSize: baseFontSize,
                      activeScale: activeScale,
                      translationBase: translationBase,
                      weight: settings.lyricFontWeight,
                      align: align,
                      textAlign: textAlign,
                      showTranslation: showTranslation,
                      autoBlur: settings.lyricAutoBlur,
                      fade: settings.lyricFadeEffect,
                      distant: settings.lyricDistantView,
                      motionIntensity: settings.lyricMotionIntensity,
                      wordAnimation:
                          _wordAnimEnabled && lyrics.lines[lineIndex].hasWords,
                      clock: _clock,
                      onTap: () {
                        if (_browsing) setState(() => _browsing = false);
                        player.seekToLine(lineIndex);
                      },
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

class _LyricLineWidget extends StatefulWidget {
  const _LyricLineWidget({
    super.key,
    required this.line,
    required this.active,
    required this.past,
    required this.distance,
    required this.browsing,
    required this.baseFontSize,
    required this.activeScale,
    required this.translationBase,
    required this.weight,
    required this.align,
    required this.textAlign,
    required this.showTranslation,
    required this.autoBlur,
    required this.fade,
    required this.distant,
    required this.motionIntensity,
    required this.wordAnimation,
    required this.clock,
    required this.onTap,
  });

  final LyricLine line;
  final bool active;
  final bool past;
  final int distance;
  final bool browsing;
  final double baseFontSize;
  final double activeScale;
  final double translationBase;
  final int weight;
  final CrossAxisAlignment align;
  final TextAlign textAlign;
  final bool showTranslation;
  final bool autoBlur;
  final bool fade;
  final bool distant;
  final double motionIntensity;
  final bool wordAnimation;
  final ValueListenable<Duration> clock;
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

    final double targetOpacity;
    if (active) {
      targetOpacity = 1.0;
    } else if (widget.browsing) {
      targetOpacity = 0.76;
    } else if (widget.fade) {
      final drop = widget.distance * (0.06 + 0.08 * intensity);
      final raw = (1.0 - drop).clamp(0.24, 0.86).toDouble();
      targetOpacity = widget.past ? raw * 0.92 : raw;
    } else {
      targetOpacity = 0.68;
    }

    final showTran = widget.showTranslation && widget.line.hasTranslation;
    final weight = FontWeight.values[
        ((widget.weight ~/ 100) - 1).clamp(0, FontWeight.values.length - 1)];

    final layoutFontSize = widget.baseFontSize;
    // 模糊只给当前行相邻两行，且这些行不参与缩放动画；
    // 这样 ImageFiltered 的位图层在换行时不会被每帧重采样。
    final blurSigma =
        (!active && !widget.browsing && widget.autoBlur && intensity > 0.05 &&
                widget.distance <= 1)
            ? 0.85 * intensity
            : 0.0;
    final blurring = blurSigma > 0.05;
    final double targetScale;
    if (active) {
      targetScale = widget.activeScale;
    } else if (blurring) {
      targetScale = 1.0;
    } else if (!widget.browsing && widget.distant) {
      targetScale =
          (1.0 - widget.distance * 0.02 * intensity).clamp(0.88, 1.0).toDouble();
    } else {
      targetScale = 1.0;
    }

    final origin = switch (widget.align) {
      CrossAxisAlignment.center => Alignment.center,
      CrossAxisAlignment.end => Alignment.centerRight,
      _ => Alignment.centerLeft,
    };

    Widget mainText;
    if (active && widget.wordAnimation) {
      mainText = RepaintBoundary(
        child: ValueListenableBuilder<Duration>(
          valueListenable: widget.clock,
          builder: (_, pos, __) => KaraokeText(
            line: widget.line,
            position: pos,
            lineProgress: widget.line.progressAt(pos),
            spec: KaraokeSpec(
              fontSize: layoutFontSize,
              weight: weight,
              played: scheme.onSurface,
              pending: scheme.onSurface.withOpacity(0.30),
              align: widget.textAlign,
              glow: true,
              preRoll: false,
            ),
          ),
        ),
      );
    } else {
      mainText = Text(
        widget.line.text.isEmpty ? '♪' : widget.line.text,
        textAlign: widget.textAlign,
        style: TextStyle(
          fontSize: layoutFontSize,
          fontWeight: weight,
          height: 1.26,
          color: scheme.onSurface,
          letterSpacing: 0.2,
        ),
      );
    }

    final rowMinH = layoutFontSize * 1.26;

    // 固定模糊半径（对齐原项目 `blur-[0.8px]`）：非当前行在换行时模糊半径不变，
    // 从而保留 RepaintBoundary 位图缓存，避免整屏每行重新高斯模糊。

    Widget rowContent = LayoutBuilder(
      builder: (ctx, c) {
        // Measure content without intrinsic layout: KaraokeText contains a
        // LayoutBuilder, which cannot answer intrinsic-width queries.
        final textMax = math.max(1.0, c.maxWidth / math.max(1.0, widget.activeScale) - 24);
        double measure(String text, double size, FontWeight fontWeight) {
          final painter = TextPainter(text: TextSpan(text: text,
              style: TextStyle(fontSize: size, fontWeight: fontWeight,
                height: 1.26, letterSpacing: 0.2)),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context))..layout(maxWidth: textMax);
          final width = painter.width;
          painter.dispose();
          return width;
        }
        final originalWidth = measure(widget.line.text.isEmpty ? '♪' : widget.line.text,
            layoutFontSize, weight);
        final translatedWidth = showTran
            ? measure(widget.line.translation!, widget.translationBase, FontWeight.w600) : 0.0;
        final bubbleMaxW = (math.max(originalWidth, translatedWidth) + 24)
            .clamp(0.0, c.maxWidth).toDouble();
        Widget content = AnimatedOpacity(
          opacity: targetOpacity,
          duration: const Duration(milliseconds: 420),
          curve: Curves.easeOutCubic,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: bubbleMaxW,
              minHeight: rowMinH,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                color: _hover
                    ? scheme.onSurface.withOpacity(0.07)
                    : Colors.transparent,
              ),
              child: Padding(
                padding:
                    EdgeInsets.symmetric(horizontal: 12, vertical: layoutFontSize * 0.25),
                child: Column(
                  crossAxisAlignment: widget.align,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    mainText,
                    ClipRect(
                      child: AnimatedAlign(
                        duration: const Duration(milliseconds: 360),
                        curve: Curves.easeOutCubic,
                        alignment: switch (widget.align) {
                          CrossAxisAlignment.center => Alignment.topCenter,
                          CrossAxisAlignment.end => Alignment.topRight,
                          _ => Alignment.topLeft,
                        },
                        heightFactor: showTran ? 1 : 0,
                        child: AnimatedOpacity(
                          duration: const Duration(milliseconds: 240),
                          opacity: showTran ? 1 : 0,
                          child: Padding(
                            padding: EdgeInsets.only(top: layoutFontSize * 0.1),
                            child: Text(
                              widget.line.translation ?? '',
                              textAlign: widget.textAlign,
                              style: TextStyle(
                                fontSize: widget.translationBase,
                                fontWeight: FontWeight.w600,
                                height: 1.26,
                                color: scheme.onSurface
                                    .withOpacity(0.60),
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
        );
        // 模糊行不做缩放动画：缩放会让 ImageFiltered 每帧重采样整行。
        if (!blurring) {
          content = AnimatedScale(
            scale: targetScale,
            alignment: origin,
            duration: const Duration(milliseconds: 420),
            curve: Curves.easeOutCubic,
            child: content,
          );
        }
        return Align(alignment: origin, widthFactor: 1,
          child: SizedBox(width: bubbleMaxW, child: content));
      },
    );

    if (blurSigma > 0.05) {
      rowContent = ImageFiltered(
        imageFilter: ImageFilter.blur(
          sigmaX: blurSigma,
          sigmaY: blurSigma,
          tileMode: TileMode.decal,
        ),
        child: rowContent,
      );
    }

    return RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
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
                child: rowContent,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
