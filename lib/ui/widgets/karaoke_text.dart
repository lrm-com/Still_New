import 'dart:math' as math;

// 注意：不需要 import 'package:characters/characters.dart' ——
// flutter/material.dart 已经导出了 String.characters（逐字形簇切分要用它）。
import 'package:flutter/material.dart';

import '../../models/models.dart';
import '../../services/settings_service.dart';

/// 逐字（卡拉OK）渲染参数 —— 全屏歌词与桌面歌词共用同一套引擎。
///
/// 对齐 SPlayer 逐字渲染算法：
/// * 默认严格使用歌词时间戳，不隐式提前逐字进度；
/// * 已唱/未唱按词做硬边扫动（不做逐词 `ShaderMask`/羽化）；
/// * 桌面歌词单行不折行，词之间保留 5vh 间距；
/// * 用 [CustomPainter] 一次布局、逐帧只重绘，不再每帧重建 N 个 `Text`。
@immutable
class KaraokeSpec {
  const KaraokeSpec({
    required this.fontSize,
    required this.weight,
    required this.played,
    required this.pending,
    this.height = 1.26,
    this.letterSpacing = 0.2,
    this.align = TextAlign.center,
    this.stroke,
    this.strokeWidth = 3,
    this.glow = false,
    this.lift = 0,
    this.scale = 1,
    this.sweep = true,
    this.preRoll = false,
    this.singleLine = false,
    this.enabled = true,
    this.wordGap = 0,
  });

  final double fontSize;
  final FontWeight weight;
  final Color played;
  final Color pending;
  final double height;
  final double letterSpacing;
  final TextAlign align;

  /// 描边与投影颜色（桌面歌词用；全屏传 null）
  final Color? stroke;
  final double strokeWidth;

  /// 正在唱的字轻微发光（全屏用）
  final bool glow;

  /// 正在唱的字上抬像素数
  final double lift;

  /// 正在唱的字缩放系数
  final double scale;

  /// true = 字内渐变扫动；false = 整词二值切换
  final bool sweep;

  /// 显式兼容提前量；正常播放默认关闭，不能替代用户歌词偏移。
  final bool preRoll;

  /// true = 单行水平排布不换行（桌面歌词 `nowrap` 模式）
  final bool singleLine;

  /// 关掉后整行按 [KaraokeText.lineProgress] 统一染色
  final bool enabled;

  /// 词块之间的额外间距（桌面歌词对以空格结尾的块给 5vh）
  final double wordGap;

  KaraokeSpec copyWith({
    double? fontSize,
    FontWeight? weight,
    Color? played,
    Color? pending,
    TextAlign? align,
    Color? stroke,
    double? strokeWidth,
    bool? glow,
    double? lift,
    double? scale,
    bool? sweep,
    bool? preRoll,
    bool? singleLine,
    bool? enabled,
    double? wordGap,
  }) => KaraokeSpec(
    fontSize: fontSize ?? this.fontSize,
    weight: weight ?? this.weight,
    played: played ?? this.played,
    pending: pending ?? this.pending,
    height: height,
    letterSpacing: letterSpacing,
    align: align ?? this.align,
    stroke: stroke ?? this.stroke,
    strokeWidth: strokeWidth ?? this.strokeWidth,
    glow: glow ?? this.glow,
    lift: lift ?? this.lift,
    scale: scale ?? this.scale,
    sweep: sweep ?? this.sweep,
    preRoll: preRoll ?? this.preRoll,
    singleLine: singleLine ?? this.singleLine,
    enabled: enabled ?? this.enabled,
    wordGap: wordGap ?? this.wordGap,
  );

  /// 全屏歌词预设
  factory KaraokeSpec.fullscreen(
    SettingsService s, {
    required Color played,
    required Color pending,
    required TextAlign align,
    double fontScale = 1,
  }) => KaraokeSpec(
    fontSize: s.lyricFontSize * fontScale,
    weight: fontWeightOf(s.lyricFontWeight),
    played: played,
    pending: pending,
    align: align,
    glow: true,
    sweep: true,
    preRoll: false,
    enabled: s.lyricWordAnimation == LyricWordAnimation.auto,
  );

  /// 桌面歌词预设（SPlayer 同款单行硬边扫动）
  factory KaraokeSpec.desktop(
    SettingsService s, {
    double fontScale = 1,
    double wordGap = 0,
  }) => KaraokeSpec(
    fontSize: s.desktopLyricFontSize * fontScale,
    weight: fontWeightOf(s.desktopLyricFontWeight),
    played: Color(s.desktopLyricPlayedColor),
    pending: Color(s.desktopLyricPendingColor),
    stroke: Color(s.desktopLyricStrokeColor),
    strokeWidth: s.desktopLyricStrokeWidth,
    lift: 0,
    scale: 1,
    sweep: true,
    preRoll: false,
    singleLine: true,
    enabled: s.desktopLyricWordByWord,
    wordGap: wordGap,
  );
}

/// 100 / 200 … 900 → [FontWeight]
FontWeight fontWeightOf(int w) =>
    FontWeight.values[((w ~/ 100) - 1).clamp(0, FontWeight.values.length - 1)];

/// SPlayer 的视觉提前量（毫秒）
const int kKaraokeLeadMs = 300;

/// 计算单个词的扫动进度 `0..1`（对齐 SPlayer `getYrcStyle`）
double computeWordSweepProgress({
  required int wordStartMs,
  required int wordEndMs,
  required int lineStartMs,
  required int currentMs,
  bool sweep = true,
  bool preRoll = false,
}) {
  if (!sweep) return currentMs >= wordStartMs ? 1.0 : 0.0;
  final rawDur = wordEndMs - wordStartMs;
  if (rawDur <= 0) return currentMs >= wordStartMs ? 1.0 : 0.0;
  final lead = preRoll ? kKaraokeLeadMs : 0;
  final adjStart = math.max(
    lineStartMs.toDouble(),
    wordStartMs - lead.toDouble(),
  );
  final adjDur = math.max(1.0, wordEndMs - adjStart);
  return ((currentMs - adjStart) / adjDur).clamp(0.0, 1.0);
}

/// 逐字歌词文本：有逐字时间轴就按字硬边扫动，否则整行按 [lineProgress] 染色。
class KaraokeText extends StatefulWidget {
  const KaraokeText({
    super.key,
    required this.line,
    required this.position,
    required this.spec,
    this.lineProgress = 0,
    this.placeholder = '♪',
    this.syntheticFallback = false,
  });

  final LyricLine line;

  /// 已做过偏移校正的毫秒级插值播放位置
  final Duration position;
  final KaraokeSpec spec;

  /// 没有逐字时间轴时的整行进度 0..1
  final double lineProgress;
  final String placeholder;

  /// 歌词源没有逐字时间轴时，按「行时长 ÷ 字符数」均分合成逐字时间
  /// （BetterLyrics 的 `WordByWordEffectMode.Always`）。
  final bool syntheticFallback;

  /// 把一个普通歌词行拆成等时的字符序列。CJK 按字，拉丁按字形簇。
  static List<LyricWord> synthesizeWords(LyricLine line) {
    final text = line.text;
    if (text.isEmpty) return const [];
    final startMs = line.time.inMilliseconds;
    final endMs =
        (line.endTime ?? line.time + const Duration(seconds: 4)).inMilliseconds;
    final total = math.max(1, endMs - startMs);
    final chars = text.characters.toList(growable: false);
    if (chars.isEmpty) return const [];
    return [
      for (var i = 0; i < chars.length; i++)
        LyricWord(
          time: Duration(milliseconds: startMs + (total * i) ~/ chars.length),
          endTime: Duration(
            milliseconds: startMs + (total * (i + 1)) ~/ chars.length,
          ),
          text: chars[i],
        ),
    ];
  }

  @override
  State<KaraokeText> createState() => _KaraokeTextState();
}

class _KaraokeTextState extends State<KaraokeText> {
  _KaraokeLayout? _layout;
  String? _layoutKey;

  @override
  Widget build(BuildContext context) {
    final text = widget.line.text.isEmpty
        ? widget.placeholder
        : widget.line.text;

    if (!widget.spec.enabled) {
      return _SimpleFilled(text: text, progress: 1.0, spec: widget.spec);
    }

    final words = widget.line.hasWords
        ? widget.line.words
        : (widget.syntheticFallback
              ? KaraokeText.synthesizeWords(widget.line)
              : const <LyricWord>[]);
    if (words.isEmpty) {
      return _SimpleFilled(
        text: text,
        progress: widget.lineProgress,
        spec: widget.spec,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = widget.spec.singleLine
            ? double.infinity
            : (constraints.maxWidth.isFinite ? constraints.maxWidth : 860.0);
        final scaler = MediaQuery.textScalerOf(context);
        final key = [
          identityHashCode(widget.line),
          words.length,
          widget.syntheticFallback && !widget.line.hasWords,
          widget.spec.fontSize,
          widget.spec.weight.index,
          widget.spec.height,
          widget.spec.letterSpacing,
          widget.spec.singleLine,
          widget.spec.align.name,
          widget.spec.strokeWidth,
          widget.spec.wordGap,
          maxWidth,
          scaler.scale(1.0),
        ].join('|');
        if (_layout == null || _layoutKey != key) {
          _layoutKey = key;
          _layout = _KaraokeLayout.build(
            words: words,
            spec: widget.spec,
            maxWidth: maxWidth,
            textScaler: scaler,
          );
        }
        final layout = _layout!;
        return SizedBox(
          width: layout.width,
          height: layout.height,
          child: CustomPaint(
            painter: _KaraokePainter(
              layout: layout,
              position: widget.position,
              spec: widget.spec,
              lineProgress: widget.lineProgress,
              lineStartMs: widget.line.time.inMilliseconds,
            ),
          ),
        );
      },
    );
  }
}

class _KaraokeLayout {
  _KaraokeLayout({
    required this.words,
    required this.width,
    required this.height,
  });

  final List<_WordLayout> words;
  final double width;
  final double height;

  static _KaraokeLayout build({
    required List<LyricWord> words,
    required KaraokeSpec spec,
    required double maxWidth,
    required TextScaler textScaler,
  }) {
    final base = TextStyle(
      fontSize: spec.fontSize,
      fontWeight: spec.weight,
      height: spec.height,
      letterSpacing: spec.letterSpacing,
    );
    final softShadows = <Shadow>[
      if (spec.stroke != null && spec.strokeWidth <= 0)
        Shadow(color: spec.stroke!, blurRadius: 1),
    ];

    final pendingStyle = base.copyWith(
      color: spec.pending,
      shadows: softShadows.isEmpty ? null : softShadows,
    );
    final playedStyle = base.copyWith(
      color: spec.played,
      shadows: softShadows.isEmpty ? null : softShadows,
    );
    final glowStyle = spec.glow
        ? base.copyWith(
            color: spec.played,
            shadows: [
              ...softShadows,
              Shadow(color: spec.played.withOpacity(0.45), blurRadius: 14),
            ],
          )
        : null;

    final laid = <_WordLayout>[];
    var x = 0.0, y = 0.0, lineH = 0.0;
    for (final word in words) {
      if (word.text.isEmpty) continue;
      final pending = TextPainter(
        text: TextSpan(text: word.text, style: pendingStyle),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        textScaler: textScaler,
      )..layout();
      final played = TextPainter(
        text: TextSpan(text: word.text, style: playedStyle),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        textScaler: textScaler,
      )..layout();
      TextPainter? glow;
      if (glowStyle != null) {
        glow = TextPainter(
          text: TextSpan(text: word.text, style: glowStyle),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          textScaler: textScaler,
        )..layout();
      }
      TextPainter? stroke;
      if (spec.stroke != null && spec.strokeWidth > 0) {
        stroke = TextPainter(
          text: TextSpan(
            text: word.text,
            style: base.copyWith(
              foreground: Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = spec.strokeWidth
                ..strokeJoin = StrokeJoin.round
                ..color = spec.stroke!,
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          textScaler: textScaler,
        )..layout();
      }

      final w = pending.width;
      if (!spec.singleLine && maxWidth.isFinite && x > 0 && x + w > maxWidth) {
        y += lineH > 0 ? lineH : spec.fontSize * 1.2;
        x = 0;
        lineH = 0;
      }
      final h = pending.height;
      laid.add(
        _WordLayout(
          word: word,
          x: x,
          y: y,
          width: w,
          height: h,
          pending: pending,
          played: played,
          glow: glow,
          stroke: stroke,
        ),
      );
      lineH = math.max(lineH, h);
      x += w;
      if (word.text.endsWith(' ') && spec.wordGap > 0) x += spec.wordGap;
    }

    if (laid.isEmpty) {
      return _KaraokeLayout(words: const [], width: 0, height: 0);
    }

    final naturalWidth = laid.fold<double>(
      0,
      (m, w) => math.max(m, w.x + w.width),
    );
    final alignWidth = spec.singleLine
        ? naturalWidth
        : math.min(maxWidth.isFinite ? maxWidth : naturalWidth, naturalWidth);

    // 按 textAlign 调整每行 x；用实际内容宽而不是 maxWidth，短句气泡才会贴合文字。
    if (spec.align != TextAlign.left && alignWidth.isFinite) {
      final byLine = <int, List<_WordLayout>>{};
      for (final w in laid) {
        byLine.putIfAbsent(w.y.round(), () => []).add(w);
      }
      for (final line in byLine.values) {
        final lineWidth = line.fold<double>(
          0,
          (m, w) => math.max(m, w.x - line.first.x + w.width),
        );
        final slack = alignWidth - lineWidth;
        final shift = spec.align == TextAlign.center
            ? slack / 2
            : (spec.align == TextAlign.right || spec.align == TextAlign.end
                  ? slack
                  : 0.0);
        if (shift.abs() > 0.01) {
          for (final w in line) {
            w.x += shift;
          }
        }
      }
    }

    final width = laid.fold<double>(0, (m, w) => math.max(m, w.x + w.width));
    final height = laid.fold<double>(0, (m, w) => math.max(m, w.y + w.height));
    return _KaraokeLayout(
      words: laid,
      width: width,
      height: math.max(height, spec.fontSize * 1.1),
    );
  }
}

class _WordLayout {
  _WordLayout({
    required this.word,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.pending,
    required this.played,
    this.glow,
    this.stroke,
  });

  final LyricWord word;
  double x;
  final double y;
  final double width;
  final double height;
  final TextPainter pending;
  final TextPainter played;
  final TextPainter? glow;
  final TextPainter? stroke;
}

class _KaraokePainter extends CustomPainter {
  _KaraokePainter({
    required this.layout,
    required this.position,
    required this.spec,
    required this.lineProgress,
    required this.lineStartMs,
  });

  final _KaraokeLayout layout;
  final Duration position;
  final KaraokeSpec spec;
  final double lineProgress;
  final int lineStartMs;

  @override
  void paint(Canvas canvas, Size size) {
    final now = position.inMilliseconds;

    // 1) 待唱色 + 描边（整行）
    for (final w in layout.words) {
      w.stroke?.paint(canvas, Offset(w.x, w.y));
      w.pending.paint(canvas, Offset(w.x, w.y));
    }

    // 2) 已唱色：逐词按进度裁剪；唱完的词全量覆盖。
    for (final w in layout.words) {
      final start = w.word.time.inMilliseconds;
      final end = (w.word.endTime ?? w.word.time).inMilliseconds;
      final t = computeWordSweepProgress(
        wordStartMs: start,
        wordEndMs: end,
        lineStartMs: lineStartMs,
        currentMs: now,
        sweep: spec.sweep,
        preRoll: spec.preRoll,
      );
      if (t <= 0.001) continue;
      if (t >= 0.999) {
        w.played.paint(canvas, Offset(w.x, w.y));
        continue;
      }
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(w.x, w.y, w.width * t, w.height));
      final glow = w.glow;
      if (glow != null) {
        // 正在唱的这个词的辉光按 keyframe 淡入淡出（0→25% 进，75%→100% 出），
        // 而不是随裁剪硬跳；saveLayer 只覆盖单个词，代价可忽略。
        final glowAlpha = math.min(
          (t / 0.25).clamp(0.0, 1.0),
          ((1 - t) / 0.25).clamp(0.0, 1.0),
        );
        if (glowAlpha > 0.02) {
          canvas.saveLayer(
            Rect.fromLTWH(w.x - 8, w.y - 8, w.width + 16, w.height + 16),
            Paint()
              ..color = const Color(
                0xFFFFFFFF,
              ).withOpacity(glowAlpha.toDouble()),
          );
          glow.paint(canvas, Offset(w.x, w.y));
          canvas.restore();
        }
      }
      w.played.paint(canvas, Offset(w.x, w.y));
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_KaraokePainter old) =>
      old.layout != layout ||
      old.position != position ||
      old.lineProgress != lineProgress ||
      old.spec != spec;
}

/// 没有逐字数据时的整行染色（一个 ShaderMask；静止时纯色快路径）。
class _SimpleFilled extends StatelessWidget {
  const _SimpleFilled({
    required this.text,
    required this.progress,
    required this.spec,
  });

  final String text;
  final double progress;
  final KaraokeSpec spec;

  @override
  Widget build(BuildContext context) {
    final t = progress.clamp(0.0, 1.0).toDouble();
    final style = TextStyle(
      fontSize: spec.fontSize,
      fontWeight: spec.weight,
      height: spec.height,
      letterSpacing: spec.letterSpacing,
    );
    final shadow = spec.stroke == null || spec.strokeWidth > 0
        ? null
        : <Shadow>[Shadow(color: spec.stroke!, blurRadius: 1)];
    final Widget fill;
    if (t <= 0.001 || t >= 0.999) {
      fill = Text(
        text,
        textAlign: spec.align,
        maxLines: spec.singleLine ? 1 : null,
        softWrap: !spec.singleLine,
        style: style.copyWith(
          color: t >= 0.999 ? spec.played : spec.pending,
          shadows: shadow,
        ),
      );
    } else {
      fill = ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (rect) {
          final feather = rect.width > 0
              ? (3.0 / rect.width).clamp(0.015, 0.22)
              : 0.06;
          final lo = (t - feather).clamp(0.0, 1.0);
          final hi = (t + feather).clamp(0.0, 1.0);
          return LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [spec.played, spec.played, spec.pending, spec.pending],
            stops: [0.0, lo, hi, 1.0],
          ).createShader(rect);
        },
        child: Text(
          text,
          textAlign: spec.align,
          maxLines: spec.singleLine ? 1 : null,
          softWrap: !spec.singleLine,
          style: style.copyWith(color: Colors.white, shadows: shadow),
        ),
      );
    }

    if (spec.stroke == null || spec.strokeWidth <= 0) return fill;
    return Stack(
      alignment: Alignment.topLeft,
      children: [
        Text(
          text,
          textAlign: spec.align,
          maxLines: spec.singleLine ? 1 : null,
          softWrap: !spec.singleLine,
          style: style.copyWith(
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = spec.strokeWidth
              ..strokeJoin = StrokeJoin.round
              ..color = spec.stroke!,
          ),
        ),
        fill,
      ],
    );
  }
}
