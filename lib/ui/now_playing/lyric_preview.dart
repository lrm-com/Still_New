import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../desktop_lyrics/desktop_lyrics_window.dart';
import '../../models/models.dart';
import '../../services/settings_service.dart';

/// Static settings previews aligned with Still's original fixed sample lyrics.
/// These previews intentionally never depend on the currently playing track.
class LyricStylePreview extends StatelessWidget {
  const LyricStylePreview({super.key, this.desktop = false});

  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    return desktop
        ? _DesktopPreview(settings: settings)
        : _FullscreenPreview(settings: settings);
  }
}

class _FullscreenPreview extends StatelessWidget {
  const _FullscreenPreview({required this.settings});
  final SettingsService settings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final align = switch (settings.lyricPosition) {
      LyricPosition.left => TextAlign.left,
      LyricPosition.center => TextAlign.center,
      LyricPosition.right => TextAlign.right,
    };
    final maxSize = math.max(settings.lyricFontSize, settings.lyricTranslationFontSize).toDouble();
    final scale = math.min(1.0, 64 / maxSize).toDouble();
    final base = settings.lyricFontSize * scale;
    final translation = settings.lyricTranslationFontSize * scale;
    final sidePadding = settings.lyricSideOffset / 100;
    final style = BoxDecoration(
      color: (dark ? const Color(0xFF263238) : const Color(0xFFE8EDF5))
          .withOpacity(dark ? .70 : .82),
      borderRadius: BorderRadius.circular(12),
    );

    Widget lyric(String text, {required double size, required Color color, double opacity = 1, double scale = 1, double dy = 0, bool translated = false}) =>
        Transform.translate(
          offset: Offset(0, dy),
          child: Transform.scale(
            scale: scale,
            alignment: switch (settings.lyricPosition) {
              LyricPosition.left => Alignment.centerLeft,
              LyricPosition.right => Alignment.centerRight,
              LyricPosition.center => Alignment.center,
            },
            child: Opacity(
              opacity: opacity,
              child: Text(
                text,
                textAlign: align,
                style: TextStyle(
                  fontSize: size,
                  height: translated ? 1.28 : 1.15,
                  fontWeight: FontWeight.values[
                      (settings.lyricFontWeight ~/ 100 - 1).clamp(0, 8).toInt()],
                  color: color,
                  shadows: [Shadow(color: dark ? Colors.black : Colors.white, blurRadius: 1)],
                ),
              ),
            ),
          ),
        );

    final activeColor = dark ? Colors.white.withOpacity(.96) : const Color(0xFF0F172A);
    final translationColor = dark ? Colors.white.withOpacity(.66) : const Color(0xFF475569).withOpacity(.76);
    final inactiveColor = dark ? Colors.white.withOpacity(.68) : const Color(0xFF1E293B).withOpacity(.85);
    final dimColor = dark ? Colors.white.withOpacity(.35) : const Color(0xFF334155).withOpacity(.70);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 38),
      decoration: style,
      child: Column(
        crossAxisAlignment: switch (settings.lyricPosition) {
          LyricPosition.left => CrossAxisAlignment.start,
          LyricPosition.right => CrossAxisAlignment.end,
          LyricPosition.center => CrossAxisAlignment.center,
        },
        children: [
          Padding(
            padding: EdgeInsets.only(
              left: settings.lyricPosition == LyricPosition.left ? sidePadding * 180 : 0,
              right: settings.lyricPosition == LyricPosition.right ? sidePadding * 180 : 0,
            ),
            child: Column(
              crossAxisAlignment: switch (settings.lyricPosition) {
                LyricPosition.left => CrossAxisAlignment.start,
                LyricPosition.right => CrossAxisAlignment.end,
                LyricPosition.center => CrossAxisAlignment.center,
              },
              children: [
                lyric("You'll be the prince\nand I'll be the princess", size: base, color: activeColor),
                const SizedBox(height: 8),
                lyric('你会成为王子，而我也将会是公主', size: translation, color: translationColor, translated: true),
                const SizedBox(height: 8),
                lyric("It's a love story", size: base * .82, color: inactiveColor, opacity: settings.lyricFadeEffect ? .88 : 1, scale: settings.lyricDistantView ? .982 : 1, dy: settings.lyricDistantView ? 2 : 0),
                const SizedBox(height: 6),
                lyric('这是一个爱情故事', size: translation * .8, color: dimColor, opacity: settings.lyricFadeEffect ? .76 : 1, scale: settings.lyricDistantView ? .964 : 1, dy: settings.lyricDistantView ? 4 : 0, translated: true),
                const SizedBox(height: 8),
                lyric('Baby just say yes', size: base * .82, color: inactiveColor, opacity: settings.lyricFadeEffect ? .88 : 1, scale: settings.lyricDistantView ? .982 : 1, dy: settings.lyricDistantView ? 2 : 0),
              ],
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: Text('——Taylor Swift《Love Story》',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500,
                    color: theme.colorScheme.onSurfaceVariant)),
          ),
        ],
      ),
    );
  }
}

class _DesktopPreview extends StatefulWidget {
  const _DesktopPreview({required this.settings});
  final SettingsService settings;

  @override
  State<_DesktopPreview> createState() => _DesktopPreviewState();
}

class _DesktopPreviewState extends State<_DesktopPreview> with WidgetsBindingObserver {
  static const int _kLoopDurationMs = 9600;
  static final List<LyricLine> _kSampleLines = [
    LyricLine(
      time: const Duration(milliseconds: 0),
      endTime: const Duration(milliseconds: 3200),
      text: 'Romeo, take me somewhere we can be alone',
      translation: '罗密欧，带我去一个我们可以独处的地方',
      words: const [
        LyricWord(time: Duration(milliseconds: 0), endTime: Duration(milliseconds: 520), text: 'Romeo, '),
        LyricWord(time: Duration(milliseconds: 520), endTime: Duration(milliseconds: 900), text: 'take '),
        LyricWord(time: Duration(milliseconds: 900), endTime: Duration(milliseconds: 1200), text: 'me '),
        LyricWord(time: Duration(milliseconds: 1200), endTime: Duration(milliseconds: 1850), text: 'somewhere '),
        LyricWord(time: Duration(milliseconds: 1850), endTime: Duration(milliseconds: 2150), text: 'we '),
        LyricWord(time: Duration(milliseconds: 2150), endTime: Duration(milliseconds: 2450), text: 'can '),
        LyricWord(time: Duration(milliseconds: 2450), endTime: Duration(milliseconds: 2720), text: 'be '),
        LyricWord(time: Duration(milliseconds: 2720), endTime: Duration(milliseconds: 3150), text: 'alone'),
      ],
    ),
    LyricLine(
      time: const Duration(milliseconds: 3200),
      endTime: const Duration(milliseconds: 6400),
      text: "I'll be waiting, all there's left to do is run",
      translation: '我会一直等待，剩下的唯有奔向远方',
      words: const [
        LyricWord(time: Duration(milliseconds: 3200), endTime: Duration(milliseconds: 3600), text: "I'll "),
        LyricWord(time: Duration(milliseconds: 3600), endTime: Duration(milliseconds: 3880), text: 'be '),
        LyricWord(time: Duration(milliseconds: 3880), endTime: Duration(milliseconds: 4480), text: 'waiting, '),
        LyricWord(time: Duration(milliseconds: 4480), endTime: Duration(milliseconds: 4820), text: 'all '),
        LyricWord(time: Duration(milliseconds: 4820), endTime: Duration(milliseconds: 5220), text: "there's "),
        LyricWord(time: Duration(milliseconds: 5220), endTime: Duration(milliseconds: 5560), text: 'left '),
        LyricWord(time: Duration(milliseconds: 5560), endTime: Duration(milliseconds: 5820), text: 'to '),
        LyricWord(time: Duration(milliseconds: 5820), endTime: Duration(milliseconds: 6080), text: 'do '),
        LyricWord(time: Duration(milliseconds: 6080), endTime: Duration(milliseconds: 6350), text: 'is run'),
      ],
    ),
    LyricLine(
      time: const Duration(milliseconds: 6400),
      endTime: const Duration(milliseconds: 9600),
      text: "You'll be the prince and I'll be the princess",
      translation: '你会成为王子，而我也将会是公主',
      words: const [
        LyricWord(time: Duration(milliseconds: 6400), endTime: Duration(milliseconds: 6880), text: "You'll "),
        LyricWord(time: Duration(milliseconds: 6880), endTime: Duration(milliseconds: 7180), text: 'be '),
        LyricWord(time: Duration(milliseconds: 7180), endTime: Duration(milliseconds: 7480), text: 'the '),
        LyricWord(time: Duration(milliseconds: 7480), endTime: Duration(milliseconds: 8000), text: 'prince '),
        LyricWord(time: Duration(milliseconds: 8000), endTime: Duration(milliseconds: 8320), text: 'and '),
        LyricWord(time: Duration(milliseconds: 8320), endTime: Duration(milliseconds: 8680), text: "I'll "),
        LyricWord(time: Duration(milliseconds: 8680), endTime: Duration(milliseconds: 8960), text: 'be '),
        LyricWord(time: Duration(milliseconds: 8960), endTime: Duration(milliseconds: 9520), text: 'the princess'),
      ],
    ),
  ];

  Timer? _timer;
  final Stopwatch _watch = Stopwatch();
  bool _tickerEnabled = true;
  bool _appVisible = true;
  final ValueNotifier<Duration> _clock = ValueNotifier(Duration.zero);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _appVisible = state != AppLifecycleState.hidden &&
        state != AppLifecycleState.paused && state != AppLifecycleState.detached;
    _watch.start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.of(context);
    _syncTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appVisible = state != AppLifecycleState.hidden &&
        state != AppLifecycleState.paused && state != AppLifecycleState.detached;
    _syncTimer();
  }

  void _syncTimer() {
    if (_tickerEnabled && _appVisible) {
      _timer ??= Timer.periodic(const Duration(milliseconds: 33), (_) {
        _clock.value = Duration(milliseconds: _watch.elapsedMilliseconds % _kLoopDurationMs);
      });
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _watch.stop();
    WidgetsBinding.instance.removeObserver(this);
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    final previewFont = math.min(settings.desktopLyricFontSize, 42.0);
    final stageHeight = settings.desktopLyricDoubleLine
        ? previewFont * 1.42 +
            previewFont * settings.desktopLyricSecondLineScale * 1.42 +
            20
        : previewFont * 1.50 + 18;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xCC080A12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withOpacity(.15)),
        boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 8)],
      ),
      child: Column(
        children: [
          Container(
            width: double.infinity,
            height: stageHeight.clamp(92.0, 176.0),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0x99080A12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withOpacity(.15)),
            ),
            child: DesktopLyricsStage(
              title: 'Love Story',
              artist: 'Taylor Swift',
              pureMusic: false,
              synced: true,
              lines: _kSampleLines,
              clock: _clock,
              doubleLine: settings.desktopLyricDoubleLine,
              showTranslation: settings.desktopLyricShowTranslation,
              wordByWord: settings.desktopLyricWordByWord,
              switchAnimation: settings.desktopLyricSwitchAnimation,
              align: settings.desktopLyricAlign,
              fontSize: previewFont,
              secondLineScale: settings.desktopLyricSecondLineScale,
              fontWeight: settings.desktopLyricFontWeight,
              playedColor: Color(settings.desktopLyricPlayedColor),
              pendingColor: Color(settings.desktopLyricPendingColor),
              strokeColor: Color(settings.desktopLyricStrokeColor),
              strokeWidth: settings.desktopLyricStrokeWidth,
            ),
          ),
          const SizedBox(height: 8),
          const Align(
            alignment: Alignment.centerRight,
            child: Text('——Taylor Swift《Love Story》',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: Colors.white70)),
          ),
        ],
      ),
    );
  }
}
