import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../services/settings_service.dart';
import '../widgets/karaoke_text.dart';

/// 歌词样式实时预览（对齐原项目 `renderLyricStylePreview`）。
///
/// 用的是和全屏/桌面歌词同一个 [KaraokeText] 渲染器，所以预览里看到的
/// 字号 / 字重 / 对齐 / 逐字扫描效果，就是真实播放时的效果。
class LyricStylePreview extends StatefulWidget {
  const LyricStylePreview({super.key, this.desktop = false});

  /// true = 预览桌面歌词那组参数
  final bool desktop;

  @override
  State<LyricStylePreview> createState() => _LyricStylePreviewState();
}

class _LyricStylePreviewState extends State<LyricStylePreview>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  )..repeat();

  static final _line = LyricLine(
    time: Duration.zero,
    endTime: const Duration(seconds: 4),
    text: 'Still 让歌词和音乐一起呼吸',
    translation: 'Still — let the lyrics breathe with the music',
    words: [
      for (var i = 0; i < 8; i++)
        LyricWord(
          text: const [
            'Still ',
            '让',
            '歌词',
            '和',
            '音乐',
            '一起',
            '呼',
            '吸'
          ][i],
          time: Duration(milliseconds: i * 500),
          endTime: Duration(milliseconds: (i + 1) * 500),
        ),
    ],
  );

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsService>();
    final scheme = Theme.of(context).colorScheme;
    final align = switch (s.lyricPosition) {
      LyricPosition.left => TextAlign.left,
      LyricPosition.right => TextAlign.right,
      LyricPosition.center => TextAlign.center,
    };

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('效果预览',
                style: TextStyle(
                    fontSize: 12, color: scheme.onSurfaceVariant)),
            const SizedBox(height: 10),
            AnimatedBuilder(
              animation: _c,
              builder: (context, _) {
                final pos = Duration(
                    milliseconds: (_c.value * 4000).round());
                return Align(
                  alignment: switch (align) {
                    TextAlign.left => Alignment.centerLeft,
                    TextAlign.right => Alignment.centerRight,
                    _ => Alignment.center,
                  },
                  child: Column(
                    crossAxisAlignment: switch (align) {
                      TextAlign.left => CrossAxisAlignment.start,
                      TextAlign.right => CrossAxisAlignment.end,
                      _ => CrossAxisAlignment.center,
                    },
                    children: [
                      KaraokeText(
                        line: _line,
                        position: pos,
                        lineProgress: _c.value,
                        spec: widget.desktop
                            ? KaraokeSpec.desktop(s, fontScale: 0.6)
                            : KaraokeSpec.fullscreen(
                                s,
                                played: scheme.onSurface,
                                pending: scheme.onSurface.withOpacity(0.35),
                                align: align,
                                fontScale: 0.6,
                              ),
                      ),
                      if (s.translationPreference)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            _line.translation!,
                            textAlign: align,
                            style: TextStyle(
                              fontSize: s.lyricTranslationFontSize * 0.6,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
