import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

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

class _DesktopPreview extends StatelessWidget {
  const _DesktopPreview({required this.settings});
  final SettingsService settings;

  @override
  Widget build(BuildContext context) {
    final played = Color(settings.desktopLyricPlayedColor);
    final pending = Color(settings.desktopLyricPendingColor);
    final stroke = Color(settings.desktopLyricStrokeColor);
    final strokeWidth = settings.desktopLyricStrokeWidth.clamp(0.0, 4.0).toDouble();
    final strokeShadows = strokeWidth <= 0
        ? const <Shadow>[]
        : [
            Shadow(color: stroke, offset: Offset(strokeWidth, 0)),
            Shadow(color: stroke, offset: Offset(-strokeWidth, 0)),
            Shadow(color: stroke, offset: Offset(0, strokeWidth)),
            Shadow(color: stroke, offset: Offset(0, -strokeWidth)),
          ];
    final textStyle = TextStyle(
      fontSize: settings.desktopLyricFontSize,
      fontWeight: FontWeight.values[(settings.desktopLyricFontWeight ~/ 100 - 1).clamp(0, 8).toInt()],
      height: 1.4,
      shadows: strokeShadows,
    );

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
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0x99080A12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withOpacity(.15)),
            ),
            child: Column(
              children: [
                Text('Romeo, take me somewhere we can be alone',
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: textStyle.copyWith(color: played)),
                if (settings.desktopLyricDoubleLine) ...[
                  const SizedBox(height: 4),
                  Text(
                    settings.desktopLyricShowTranslation
                        ? '罗密欧，带我去一个我们可以独处的地方'
                        : "I'll be waiting, all there's left to do is run",
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: textStyle.copyWith(
                      fontSize: settings.desktopLyricFontSize * settings.desktopLyricSecondLineScale,
                      color: pending,
                    ),
                  ),
                ],
              ],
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
