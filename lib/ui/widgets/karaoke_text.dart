import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models/models.dart';
import '../../services/settings_service.dart';

/// 逐字（卡拉OK）渲染参数 —— 全屏歌词与桌面歌词共用同一套引擎。
///
/// 对齐 SPlayer 逐字渲染算法：
/// * 已唱完 (`t >= 0.999`) / 未开始 (`t <= 0.001`) 的词直接走纯色 [Text]，
///   只有**正在扫动的那一个词**使用 [ShaderMask]，消除每帧十几个 `saveLayer` 离屏纹理开销；
/// * 扫动边缘带约 6px 柔和羽化过渡（`calc(p - 3px) .. calc(p + 3px)`），消除生硬锯齿切边；
/// * 开启 [preRoll] 时每个词提前 `min(80ms, wordDur * 0.3)` 启动扫动，词间衔接丝滑不断档；
/// * 桌面歌词开启 [singleLine] 使用单行不折行排布，无上跳缩放抖动。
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
    this.preRoll = true,
    this.singleLine = false,
    this.enabled = true,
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

  /// true = 字内羽化渐变扫动；false = 整字二值切换
  final bool sweep;

  /// SPlayer 同款词间预热衔接：`min(80ms, wordDur * 0.3)`
  final bool preRoll;

  /// true = 单行水平排布不换行（桌面歌词 `nowrap` 模式）
  final bool singleLine;

  /// 关掉后整行按 [KaraokeText.lineProgress] 统一染色
  final bool enabled;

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
  }) =>
      KaraokeSpec(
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
      );

  /// 全屏歌词预设
  factory KaraokeSpec.fullscreen(
    SettingsService s, {
    required Color played,
    required Color pending,
    required TextAlign align,
    double fontScale = 1,
  }) =>
      KaraokeSpec(
        fontSize: s.lyricFontSize * fontScale,
        weight: fontWeightOf(s.lyricFontWeight),
        played: played,
        pending: pending,
        align: align,
        glow: true,
        sweep: true,
        preRoll: true,
        enabled: s.lyricWordAnimation == LyricWordAnimation.auto,
      );

  /// 桌面歌词预设（SPlayer 同款单行羽化扫动）
  factory KaraokeSpec.desktop(
    SettingsService s, {
    double fontScale = 1,
  }) =>
      KaraokeSpec(
        fontSize: s.desktopLyricFontSize * fontScale,
        weight: fontWeightOf(s.desktopLyricFontWeight),
        played: Color(s.desktopLyricPlayedColor),
        pending: Color(s.desktopLyricPendingColor),
        stroke: Color(s.desktopLyricStrokeColor),
        strokeWidth: s.desktopLyricStrokeWidth,
        lift: 0,
        scale: 1,
        sweep: true,
        preRoll: true,
        singleLine: true,
        enabled: s.desktopLyricWordByWord,
      );
}

/// 100 / 200 … 900 → [FontWeight]
FontWeight fontWeightOf(int w) =>
    FontWeight.values[((w ~/ 100) - 1).clamp(0, FontWeight.values.length - 1)];

/// 计算单个词的扫动进度 `0..1`（对齐 SPlayer `getWordSweepProgress`）
double computeWordSweepProgress({
  required int wordStartMs,
  required int wordEndMs,
  required int lineStartMs,
  required int currentMs,
  bool sweep = true,
  bool preRoll = true,
}) {
  if (!sweep) return currentMs >= wordStartMs ? 1.0 : 0.0;
  final rawDur = wordEndMs - wordStartMs;
  if (rawDur <= 0) return currentMs >= wordStartMs ? 1.0 : 0.0;
  final lead = preRoll ? math.min(80.0, rawDur * 0.3) : 0.0;
  final adjStart = math.max(lineStartMs.toDouble(), wordStartMs - lead);
  final adjDur = math.max(1.0, wordEndMs - adjStart);
  return ((currentMs - adjStart) / adjDur).clamp(0.0, 1.0);
}

/// 逐字歌词文本：有逐字时间轴就按字羽化扫动，否则整行按 [lineProgress] 染色。
class KaraokeText extends StatelessWidget {
  const KaraokeText({
    super.key,
    required this.line,
    required this.position,
    required this.spec,
    this.lineProgress = 0,
    this.placeholder = '♪',
  });

  final LyricLine line;

  /// 已做过偏移校正的毫秒级插值播放位置
  final Duration position;
  final KaraokeSpec spec;

  /// 没有逐字时间轴时的整行进度 0..1
  final double lineProgress;
  final String placeholder;

  TextStyle get _style => TextStyle(
        fontSize: spec.fontSize,
        fontWeight: spec.weight,
        height: spec.height,
        letterSpacing: spec.letterSpacing,
      );

  @override
  Widget build(BuildContext context) {
    final text = line.text.isEmpty ? placeholder : line.text;

    if (spec.enabled && line.hasWords) {
      final lineStartMs = line.time.inMilliseconds;
      final children = <Widget>[
        for (final w in line.words)
          _Word(
            word: w,
            lineStartMs: lineStartMs,
            position: position,
            spec: spec,
            style: _style,
          ),
      ];
      if (spec.singleLine) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: children,
        );
      }
      return Wrap(
        alignment: switch (spec.align) {
          TextAlign.right || TextAlign.end => WrapAlignment.end,
          TextAlign.left || TextAlign.start => WrapAlignment.start,
          _ => WrapAlignment.center,
        },
        crossAxisAlignment: WrapCrossAlignment.end,
        children: children,
      );
    }

    // 没有逐字数据：整行按进度染色（0 或 1 时直接走纯色快路径，免除 ShaderMask）
    final progress = spec.enabled ? lineProgress.clamp(0.0, 1.0) : 1.0;
    return _Filled(
      text: text,
      t: progress,
      spec: spec,
      style: _style,
      align: spec.align,
      singing: progress > 0.001 && progress < 0.999,
      singleLine: spec.singleLine,
    );
  }
}

class _Word extends StatelessWidget {
  const _Word({
    required this.word,
    required this.lineStartMs,
    required this.position,
    required this.spec,
    required this.style,
  });

  final LyricWord word;
  final int lineStartMs;
  final Duration position;
  final KaraokeSpec spec;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final startMs = word.time.inMilliseconds;
    final endMs = (word.endTime ?? word.time).inMilliseconds;
    final t = computeWordSweepProgress(
      wordStartMs: startMs,
      wordEndMs: endMs,
      lineStartMs: lineStartMs,
      currentMs: position.inMilliseconds,
      sweep: spec.sweep,
      preRoll: spec.preRoll,
    );
    final singing = t > 0.001 && t < 0.999;

    Widget child = _Filled(
      text: word.text,
      t: t,
      spec: spec,
      style: style,
      align: TextAlign.center,
      singing: singing,
      singleLine: spec.singleLine,
    );

    if (singing && (spec.lift != 0 || spec.scale != 1)) {
      final wave = math.sin(t * math.pi);
      final dy = -spec.lift * wave;
      final sc = 1.0 + (spec.scale - 1.0) * wave;
      child = Transform(
        alignment: Alignment.bottomCenter,
        transform: Matrix4.identity()
          ..translate(0.0, dy)
          ..scale(sc),
        child: child,
      );
    }
    return child;
  }
}

/// 单段文本的「已唱 / 未唱」填充：
/// * `t <= 0.001` 或 `t >= 0.999` 直接渲染纯色 [Text]（零 saveLayer 纹理分配）；
/// * `0.001 < t < 0.999` 使用约 6px 羽化边缘线性渐变扫动。
class _Filled extends StatelessWidget {
  const _Filled({
    required this.text,
    required this.t,
    required this.spec,
    required this.style,
    required this.align,
    required this.singing,
    required this.singleLine,
  });

  final String text;
  final double t;
  final KaraokeSpec spec;
  final TextStyle style;
  final TextAlign align;
  final bool singing;
  final bool singleLine;

  @override
  Widget build(BuildContext context) {
    final tc = t.clamp(0.0, 1.0);
    final strokeColor = spec.stroke;
    final softShadows = <Shadow>[
      if (strokeColor != null)
        Shadow(color: strokeColor, blurRadius: 4),
      if (spec.glow && singing)
        Shadow(color: spec.played.withOpacity(0.45), blurRadius: 14),
    ];

    Widget fill;
    if (tc <= 0.001 || tc >= 0.999) {
      final solid = tc >= 0.999 ? spec.played : spec.pending;
      fill = Text(
        text,
        maxLines: singleLine ? 1 : null,
        softWrap: !singleLine,
        textAlign: align,
        style: style.copyWith(
          color: solid,
          shadows: softShadows.isEmpty ? null : softShadows,
        ),
      );
    } else {
      fill = ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (rect) {
          final feather =
              rect.width > 0 ? (3.0 / rect.width).clamp(0.015, 0.22) : 0.06;
          final lo = (tc - feather).clamp(0.0, 1.0);
          final hi = (tc + feather).clamp(0.0, 1.0);
          return LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [spec.played, spec.played, spec.pending, spec.pending],
            stops: [0.0, lo, hi, 1.0],
          ).createShader(rect);
        },
        child: Text(
          text,
          maxLines: singleLine ? 1 : null,
          softWrap: !singleLine,
          textAlign: align,
          style: style.copyWith(
            color: Colors.white,
            shadows: softShadows.isEmpty ? null : softShadows,
          ),
        ),
      );
    }

    if (strokeColor == null || spec.strokeWidth <= 0) return fill;

    return Stack(
      alignment: Alignment.centerLeft,
      children: [
        Text(
          text,
          maxLines: singleLine ? 1 : null,
          softWrap: !singleLine,
          textAlign: align,
          style: style.copyWith(
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = spec.strokeWidth
              ..strokeJoin = StrokeJoin.round
              ..color = strokeColor,
          ),
        ),
        fill,
      ],
    );
  }
}
