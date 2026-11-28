import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../models/models.dart';
import '../../core/lyric_clock.dart';
import '../../services/performance_diagnostics.dart';
import '../../services/settings_service.dart';
import '../widgets/karaoke_text.dart';
import '../widgets/paragraph_karaoke_text.dart';
import '../widgets/lyric_edge_fade.dart';

/// 全屏歌词列表：
/// * 平滑时钟仅在逐字扫动时以约 60 Hz 更新；暂停、隐藏或逐行歌词不请求动画帧。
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
    this.enabled = true,
  });

  final double? fontSize;
  final double maxWidth;
  final bool compact;
  final bool enabled;

  @override
  State<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<LyricsView> with WidgetsBindingObserver {
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _viewportKey = GlobalKey();
  List<GlobalKey> _lineKeys = const [];
  LyricSource? _keySource;

  Timer? _frameTimer;
  bool _tickerEnabled = true;
  bool _appVisible = true;
  final LyricClock _timeline = LyricClock();
  final ValueNotifier<Duration> _clock = ValueNotifier<Duration>(Duration.zero);

  PlayerService? _player;
  LyricSource _lyrics = LyricSource.none;
  int _activeIndex = -1;
  int _offsetMs = 0;
  double _rate = 1.0;
  bool _playing = false;
  bool _wordAnimEnabled = true;
  bool _wordAnimSynthetic = false;
  bool _didInitialJump = false;

  /// 前奏 / 间奏的空档（BetterLyrics 的 gap indicator）：空档期间在焦点行位置
  /// 显示呼吸圆点，而不是让画面停在一句早已唱完的歌词上。
  List<_LyricGap> _gaps = const [];
  int _activeGapStart = -1;

  DateTime _lastUserScroll = DateTime.fromMillisecondsSinceEpoch(0);
  bool _browsing = false;
  Timer? _resumeTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _appVisible =
        state != AppLifecycleState.hidden &&
        state != AppLifecycleState.paused &&
        state != AppLifecycleState.detached;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.of(context);
    final p = context.read<PlayerService>();
    if (_player != p) {
      _player?.positionNotifier.removeListener(_onPlayerPosition);
      _player = p;
      _player!.positionNotifier.addListener(_onPlayerPosition);
      _reanchor(p.position, forceSnap: true, duringBuild: true);
    } else if (_tickerEnabled && widget.enabled && _appVisible) {
      _reanchor(p.position, forceSnap: true, duringBuild: true);
    }
    _syncTickerState();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasVisible = _appVisible;
    _appVisible =
        state != AppLifecycleState.hidden &&
        state != AppLifecycleState.paused &&
        state != AppLifecycleState.detached;
    if (!wasVisible && _appVisible && widget.enabled && _player != null) {
      _reanchor(_player!.position, forceSnap: true);
    }
    _syncTickerState();
  }

  @override
  void didUpdateWidget(covariant LyricsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.enabled && widget.enabled && _player != null) {
      _reanchor(_player!.position, forceSnap: true, duringBuild: true);
    }
  }

  @override
  void dispose() {
    _resumeTimer?.cancel();
    _player?.positionNotifier.removeListener(_onPlayerPosition);
    _frameTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _clock.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onPlayerPosition() {
    if (!widget.enabled || !_tickerEnabled || !_appVisible) return;
    final p = _player;
    if (p == null) return;
    _reanchor(p.position);
  }

  void _reanchor(
    Duration rawPos, {
    bool forceSnap = false,
    bool duringBuild = false,
  }) {
    _timeline.sync(
      positionMs: rawPos.inMilliseconds + _offsetMs,
      playing: _playing,
      rate: _rate,
      force: forceSnap,
    );
    final position = Duration(milliseconds: _timeline.positionMs);
    if (!duringBuild) {
      _clock.value = position;
    } else {
      // Publish only after this layout/build pass; coalesced to the latest clock.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final pos = Duration(milliseconds: _timeline.positionMs);
        _clock.value = pos;
        _syncGap(pos);
      });
    }

    if (_lyrics.synced && _lyrics.lines.isNotEmpty) {
      final idx = _lyrics.indexAt(position);
      if (idx != _activeIndex && mounted) {
        if (duringBuild) {
          _activeIndex = idx;
        } else {
          setState(() => _activeIndex = idx);
        }
      }
      if (!duringBuild) _syncGap(position);
    }
  }

  /// 空档状态只在「进/出空档」时 setState 一次，不参与逐字高频通知。
  void _syncGap(Duration position) {
    if (!mounted) return;
    final ms = position.inMilliseconds;
    var active = -1;
    for (final gap in _gaps) {
      if (ms >= gap.startMs && ms < gap.endMs) {
        active = gap.startMs;
        break;
      }
    }
    if (active != _activeGapStart) {
      setState(() => _activeGapStart = active);
    }
  }

  /// 从整首歌词里找出时长 >= 4s 的无词空档（前奏 / 间奏 / 尾奏前的停顿）。
  static List<_LyricGap> _findGaps(List<LyricLine> lines) {
    if (lines.length < 2) return const [];
    final gaps = <_LyricGap>[];
    final leadEnd = lines.first.time.inMilliseconds;
    if (leadEnd >= 4000) {
      gaps.add(_LyricGap(0, leadEnd));
    }
    for (var i = 0; i + 1 < lines.length; i++) {
      // 有行尾时间就以行尾算；普通 LRC 没有行尾时间时，保守地从这一行
      // 唱完 2.5s 之后才算空档，避免长句还没唱完就冒出圆点。
      final start =
          lines[i].endTime?.inMilliseconds ??
          (lines[i].time.inMilliseconds + 2500);
      final end = lines[i + 1].time.inMilliseconds;
      if (end - start >= 4000) gaps.add(_LyricGap(start, end));
    }
    return gaps;
  }

  void _syncTickerState() {
    // Line-only lyrics are advanced by the player's position stream. A
    // vsync ticker is needed only while a visible line has a word sweep.
    final index = _activeIndex;
    final shouldTick =
        widget.enabled &&
        _tickerEnabled &&
        _appVisible &&
        _playing &&
        _lyrics.synced &&
        _wordAnimEnabled &&
        index >= 0 &&
        index < _lyrics.lines.length &&
        (_lyrics.lines[index].hasWords || _wordAnimSynthetic);
    if (shouldTick) {
      // Unlike a muted/skipped Ticker callback, this does not request a frame
      // on every 144/240 Hz vsync. Only active word sweeps need 60 Hz updates.
      _frameTimer ??= Timer.periodic(
        const Duration(milliseconds: 16),
        (_) => _onTick(),
      );
    } else {
      _frameTimer?.cancel();
      _frameTimer = null;
    }
  }

  void _onTick() {
    if (!_playing || !_lyrics.synced || _lyrics.lines.isEmpty) return;
    final ms = _timeline.positionMs;
    if (ms == _clock.value.inMilliseconds) return;
    final curDur = Duration(milliseconds: ms);

    _syncGap(curDur);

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
        (_lyrics.lines[idx].hasWords || _wordAnimSynthetic)) {
      _clock.value = curDur;
    }
  }

  void _ensureKeys(LyricSource lyrics) {
    if (identical(_keySource, lyrics)) {
      return;
    }
    _keySource = lyrics;
    _lineKeys = List<GlobalKey>.generate(
      lyrics.lines.length,
      (_) => GlobalKey(),
      growable: false,
    );
    _gaps = _findGaps(lyrics.lines);
    _activeGapStart = -1;
    _didInitialJump = false;
    _lastScrolledIndex = -2;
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

    final rowTopInViewport = rowBox
        .localToGlobal(Offset.zero, ancestor: viewBox)
        .dy;
    final anchorY = viewBox.size.height * alignment - rowBox.size.height * 0.5;
    final rawTarget = _scrollController.offset + (rowTopInViewport - anchorY);
    final pos = _scrollController.position;
    final target = rawTarget.clamp(pos.minScrollExtent, pos.maxScrollExtent);

    if ((target - _scrollController.offset).abs() < 1.0) return;

    if (animate) {
      final distance = (target - _scrollController.offset).abs();
      final viewportHeight = viewBox.size.height;
      final durationMs = (150 + 230 * (distance / viewportHeight))
          .round()
          .clamp(150, 420)
          .toInt();
      _scrollController.animateTo(
        target,
        duration: Duration(milliseconds: durationMs),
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
    final sourceChanged = _lyrics != lyrics;

    _lyrics = lyrics;
    _offsetMs = settings.lyricOffsetMs;
    _rate = settings.playbackRate;
    _playing = player.playing;
    _wordAnimEnabled = settings.lyricWordAnimation.enabled;
    _wordAnimSynthetic = settings.lyricWordAnimation.forceSynthetic;

    if (offsetChanged || rateChanged || playingChanged || sourceChanged) {
      _reanchor(
        player.position,
        forceSnap: offsetChanged || sourceChanged,
        duringBuild: true,
      );
    }
    _syncTickerState();

    if (lyrics.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.lyrics_outlined,
              size: 42,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              '暂无歌词',
              style: theme.textTheme.titleMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '把同名 .lrc / .yrc / .qrc / .tlrc / .txt 放在歌曲旁边，或使用内嵌歌词',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }

    _ensureKeys(lyrics);

    final effectiveIndex = lyrics.synced
        ? (_activeIndex >= 0 ? _activeIndex : player.lyricIndex)
        : -1;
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
    final scale = settings.lyricAutoScale ? (vh / 800).clamp(0.72, 1.18) : 1.0;
    final activeFontSize = (widget.fontSize ?? settings.lyricFontSize) * scale;
    final inactiveFontSize = activeFontSize * 0.8;
    final baseFontSize = settings.lyricDistantView
        ? inactiveFontSize
        : activeFontSize;
    final activeScale = settings.lyricDistantView && inactiveFontSize > 0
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
    final sidePad =
        math.min(
          widget.maxWidth,
          viewport.hasBoundedWidth ? viewport.maxWidth : size.width,
        ) *
        (settings.lyricSideOffset / 100);

    // 边界吸附（默认开）：不再用 padding 造空白，首句贴顶、末句贴底，
    // 由 _scrollTo 里的 clamp 自动完成。关掉则退回「焦点行永远停在锚点」。
    final anchorClamp = settings.lyricAnchorClamp && !widget.compact;
    final topSpacer = widget.compact
        ? 80.0
        : (anchorClamp ? 0.0 : (vh * alignment).clamp(0.0, vh).toDouble());
    final bottomSpacer = widget.compact
        ? 100.0
        : (anchorClamp
              ? 0.0
              : (vh * (1.0 - alignment) * 0.78).clamp(160.0, 520.0).toDouble());
    final lineSpacing = widget.compact ? 6.0 : settings.lyricLineSpacing;
    final maxBlur = settings.lyricMaxBlur;
    final feather = widget.compact ? 0.0 : settings.lyricEdgeFeather;
    final wordMode = settings.lyricWordAnimation;
    final playedColor = settings.lyricPlayedColor == 0
        ? theme.colorScheme.onSurface
        : Color(settings.lyricPlayedColor);
    final pendingColor = settings.lyricPendingColor == 0
        ? playedColor.withOpacity(0.42)
        : Color(settings.lyricPendingColor);

    // 行距 + 字号 → 相邻行的像素间距；用它把「第几行」换算成 0..1 的距离比例，
    // 模糊 / 淡出 / 远景全部共用同一个度量（BetterLyrics 的 distanceFactor）。
    final rowPitch = activeFontSize * 1.26 + lineSpacing;
    double distanceFactorFor(int index) {
      if (effectiveIndex < 0 || index == effectiveIndex) return 0.0;
      final d = (index - effectiveIndex).abs();
      final space = index < effectiveIndex
          ? vh * alignment
          : vh * (1.0 - alignment);
      return (d * rowPitch / math.max(space, 120.0)).clamp(0.0, 1.0).toDouble();
    }

    final gapActive =
        _activeGapStart >= 0 &&
        settings.lyricGapIndicator &&
        !widget.compact &&
        lyrics.synced &&
        effectiveIndex >= 0;

    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n is UserScrollNotification &&
            n.direction != ScrollDirection.idle) {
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
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: _EdgeFeather(
              amount: feather,
              solidBackground:
                  settings.lyricsBackgroundStyle == LyricsBackgroundStyle.solid
                  ? theme.colorScheme.surface
                  : null,
              child: Center(
                child: ConstrainedBox(
                  key: _viewportKey,
                  constraints: BoxConstraints(maxWidth: widget.maxWidth),
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(
                      context,
                    ).copyWith(scrollbars: false),
                    child: SingleChildScrollView(
                      controller: _scrollController,
                      padding: EdgeInsets.fromLTRB(
                        sidePad,
                        topSpacer,
                        sidePad,
                        bottomSpacer,
                      ),
                      child: ConstrainedBox(
                        // 歌词比视口短时垂直居中；比视口长时按内容展开，照常滚动。
                        constraints: BoxConstraints(
                          minHeight: anchorClamp ? vh : 0.0,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: align,
                          children: [
                            for (
                              var lineIndex = 0;
                              lineIndex < lyrics.lines.length;
                              lineIndex++
                            )
                              LyricEdgeFade(
                                key: _lineKeys[lineIndex],
                                viewport: _viewportKey,
                                scroll: _scrollController,
                                amount:
                                    settings.lyricsBackgroundStyle ==
                                            LyricsBackgroundStyle.solid ||
                                        PerformanceDiagnostics
                                            .disableLyricsEdgeMask
                                    ? 0
                                    : feather,
                                child: _LyricLineWidget(
                                  line: lyrics.lines[lineIndex],
                                  active: lineIndex == effectiveIndex,
                                  past: lineIndex < effectiveIndex,
                                  distance: effectiveIndex < 0
                                      ? 0
                                      : (lineIndex - effectiveIndex).abs(),
                                  distanceFactor: distanceFactorFor(lineIndex),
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
                                  motionIntensity:
                                      settings.lyricMotionIntensity,
                                  maxBlur: maxBlur,
                                  spacing: lineSpacing,
                                  playedColor: playedColor,
                                  pendingColor: pendingColor,
                                  wordMode: _wordAnimEnabled
                                      ? wordMode
                                      : LyricWordAnimation.off,
                                  clock: _clock,
                                  onTap: () {
                                    if (_browsing) {
                                      setState(() => _browsing = false);
                                    }
                                    player.seekToLine(lineIndex);
                                  },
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
          if (gapActive)
            Positioned(
              left: 0,
              right: 0,
              top: (vh * alignment - 26)
                  .clamp(8.0, math.max(8.0, vh - 52))
                  .toDouble(),
              child: IgnorePointer(
                child: Center(
                  child: TickerMode(
                    enabled: _playing,
                    child: _GapIndicator(key: ValueKey(_activeGapStart)),
                  ),
                ),
              ),
            ),
        ],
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
    required this.distanceFactor,
    required this.maxBlur,
    required this.spacing,
    required this.playedColor,
    required this.pendingColor,
    required this.wordMode,
    required this.clock,
    required this.onTap,
  });

  final LyricLine line;
  final bool active;
  final bool past;
  final int distance;

  /// 0..1 的「离焦点行的距离比例」，模糊 / 淡出 / 远景共用。
  final double distanceFactor;
  final double maxBlur;
  final double spacing;
  final Color playedColor;
  final Color pendingColor;
  final LyricWordAnimation wordMode;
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
  final ValueListenable<Duration> clock;
  final VoidCallback onTap;

  @override
  State<_LyricLineWidget> createState() => _LyricLineWidgetState();
}

class _LyricLineWidgetState extends State<_LyricLineWidget> {
  bool _hover = false;
  LyricLine? _syntheticLine;
  List<LyricWord> _syntheticWords = const [];
  Object? _measureKey;
  double _measuredWidth = 0;

  @override
  Widget build(BuildContext context) {
    if (widget.active &&
        widget.wordMode.forceSynthetic &&
        !widget.line.hasWords &&
        _syntheticLine != widget.line) {
      _syntheticLine = widget.line;
      _syntheticWords = KaraokeText.synthesizeWords(widget.line);
    }
    final scheme = Theme.of(context).colorScheme;
    final active = widget.active;
    final intensity = widget.motionIntensity.clamp(0.0, 1.0).toDouble();

    final double targetOpacity;
    if (active) {
      targetOpacity = 1.0;
    } else if (widget.browsing) {
      targetOpacity = 0.76;
    } else if (widget.fade) {
      // 按「像素距离比例」而不是整数行号淡出，和模糊/远景保持同一度量。
      final drop = widget.distanceFactor * (0.45 + 0.45 * intensity);
      final raw = (1.0 - drop).clamp(0.26, 0.92).toDouble();
      targetOpacity = widget.past ? raw * 0.94 : raw;
    } else {
      targetOpacity = 0.68;
    }

    final showTran = widget.showTranslation && widget.line.hasTranslation;
    final weight =
        FontWeight.values[((widget.weight ~/ 100) - 1).clamp(
          0,
          FontWeight.values.length - 1,
        )];

    final layoutFontSize = widget.baseFontSize;
    // 对齐 BetterLyrics：模糊 = maxBlur × distanceFactor，随距离线性增长；
    // 只为最近的 3 行建立模糊层（ImageFiltered 每行都要 saveLayer），
    // 且模糊行不参与缩放动画，避免每帧重采样。
    final blurSigma =
        (!active &&
            !widget.browsing &&
            widget.autoBlur &&
            intensity > 0.05 &&
            widget.distance <= 3)
        ? widget.maxBlur * widget.distanceFactor * intensity
        : 0.0;
    final blurring = blurSigma > 0.12;
    final double targetScale;
    if (active) {
      targetScale = widget.activeScale;
    } else if (blurring) {
      targetScale = 1.0;
    } else if (!widget.browsing && widget.distant) {
      targetScale = (1.0 - widget.distanceFactor * 0.12 * intensity)
          .clamp(0.86, 1.0)
          .toDouble();
    } else {
      targetScale = 1.0;
    }

    final origin = switch (widget.align) {
      CrossAxisAlignment.center => Alignment.center,
      CrossAxisAlignment.end => Alignment.centerRight,
      _ => Alignment.centerLeft,
    };

    final wantsWordSweep =
        widget.wordMode.enabled &&
        (widget.line.hasWords || widget.wordMode.forceSynthetic);

    Widget mainText;
    if (active && wantsWordSweep) {
      mainText = RepaintBoundary(
        child: ParagraphKaraokeText(
          text: widget.line.text.isEmpty ? '♪' : widget.line.text,
          words: widget.line.hasWords ? widget.line.words : _syntheticWords,
          clock: widget.clock,
          lineStart: widget.line.time,
          textAlign: widget.textAlign,
          playedColor: widget.playedColor,
          pendingColor: widget.pendingColor,
          style: TextStyle(
            fontSize: layoutFontSize,
            fontWeight: weight,
            height: 1.26,
            letterSpacing: 0.2,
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
          color: widget.playedColor,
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
        final textMax = math.max(
          1.0,
          c.maxWidth / math.max(1.0, widget.activeScale) - 24,
        );
        final measureKey = (
          widget.line,
          layoutFontSize,
          weight,
          showTran,
          widget.translationBase,
          textMax,
          DefaultTextStyle.of(context).style,
          Directionality.of(context),
          MediaQuery.textScalerOf(context),
        );
        double measure(String text, double size, FontWeight fontWeight) {
          final painter = TextPainter(
            text: TextSpan(
              text: text,
              style: DefaultTextStyle.of(context).style.merge(
                TextStyle(
                  fontSize: size,
                  fontWeight: fontWeight,
                  height: 1.26,
                  letterSpacing: 0.2,
                ),
              ),
            ),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout(maxWidth: textMax);
          final width = painter.width;
          painter.dispose();
          return width;
        }

        if (_measureKey != measureKey) {
          _measureKey = measureKey;
          final originalWidth = measure(
            widget.line.text.isEmpty ? '♪' : widget.line.text,
            layoutFontSize,
            weight,
          );
          final translatedWidth = showTran
              ? measure(
                  widget.line.translation!,
                  widget.translationBase,
                  FontWeight.w600,
                )
              : 0.0;
          _measuredWidth = math.max(originalWidth, translatedWidth) + 24;
        }
        final bubbleMaxW = _measuredWidth.clamp(0.0, c.maxWidth).toDouble();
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
                padding: EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: layoutFontSize * 0.25,
                ),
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
                                color: widget.playedColor.withOpacity(0.60),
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
        return Align(
          alignment: origin,
          widthFactor: 1,
          child: SizedBox(width: bubbleMaxW, child: content),
        );
      },
    );

    if (widget.autoBlur) {
      // sigma 跟着换行一起过渡（320ms）；只在数值 > 0.12 时才真正建模糊层，
      // 相邻行最多 3 行，不会像早期那样「整屏每行一次高斯」。
      rowContent = TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0, end: blurSigma),
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
        builder: (_, sigma, child) {
          if (sigma <= 0.12) return child!;
          return ImageFiltered(
            imageFilter: ImageFilter.blur(
              sigmaX: sigma,
              sigmaY: sigma,
              tileMode: TileMode.decal,
            ),
            child: child,
          );
        },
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
            padding: EdgeInsets.symmetric(vertical: widget.spacing / 2),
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

/// 一段「没有歌词」的时间轴空档（前奏 / 间奏）。
class _LyricGap {
  const _LyricGap(this.startMs, this.endMs);
  final int startMs;
  final int endMs;
}

/// 歌词区上下边缘羽化：靠近边缘的行淡进背景，而不是被硬切一刀。
class _EdgeFeather extends StatelessWidget {
  const _EdgeFeather({
    required this.amount,
    required this.child,
    this.solidBackground,
  });

  final double amount;
  final Widget child;
  final Color? solidBackground;

  @override
  Widget build(BuildContext context) {
    if (amount <= 0.005) return child;
    final feather = amount.clamp(0.0, 0.45).toDouble();
    final background = solidBackground;
    if (background != null && background.alpha == 255) {
      // Against an opaque solid background, two narrow gradients produce the
      // same fade without a viewport-sized ShaderMask/saveLayer each frame.
      return LayoutBuilder(
        builder: (context, constraints) {
          final edgeHeight = constraints.maxHeight * feather;
          Widget edge(bool top) => IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: top
                      ? [background, background.withOpacity(0)]
                      : [background.withOpacity(0), background],
                ),
              ),
            ),
          );
          return Stack(
            fit: StackFit.expand,
            children: [
              child,
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: edgeHeight,
                child: edge(true),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: edgeHeight,
                child: edge(false),
              ),
            ],
          );
        },
      );
    }

    // Diagnostic A/B: bypass only the viewport-wide non-solid mask.
    if (PerformanceDiagnostics.disableLyricsEdgeMask) return child;

    // Non-solid backgrounds use row-local edge layers (LyricEdgeFade).
    return child;
  }
}

/// 空档指示器：三个呼吸圆点（BetterLyrics 的 gap indicator）。
class _GapIndicator extends StatefulWidget {
  const _GapIndicator({super.key});

  @override
  State<_GapIndicator> createState() => _GapIndicatorState();
}

class _GapIndicatorState extends State<_GapIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (_, __) {
          final t = _controller.value;
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 3; i++) ...[
                if (i > 0) const SizedBox(width: 9),
                Opacity(
                  opacity: (0.28 + 0.72 * _pulse(t, i / 3))
                      .clamp(0.0, 1.0)
                      .toDouble(),
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  static double _pulse(double t, double phase) {
    final x = (t + phase) % 1.0;
    return x < 0.5 ? (x * 2) : (2 - x * 2);
  }
}
