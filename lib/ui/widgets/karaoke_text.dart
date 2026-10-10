import 'package:flutter/material.dart';

import '../../models/models.dart';
import '../../services/settings_service.dart';

/// 逐字（卡拉OK）渲染参数 —— **全屏歌词与桌面歌词共用同一套**。
///
/// 以前两边各写了一份：全屏是「整词二值切换」，桌面是「渐变扫描」，
/// 调一边另一边不动。现在统一到 [KaraokeText]，两处只是传不同的 spec。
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
    this.enabled = true,
  });

  /// 主歌词字号
  final double fontSize;
  final FontWeight weight;

  /// 已唱 / 未唱颜色
  final Color played;
  final Color pending;

  final double height;
  final double letterSpacing;
  final TextAlign align;

  /// 描边（桌面歌词用；全屏传 null）
  final Color? stroke;
  final double strokeWidth;

  /// 正在唱的字发光（全屏用）
  final bool glow;

  /// 正在唱的字上抬像素数（桌面歌词的 wordLiftEffect）
  final double lift;

  /// 正在唱的字缩放（桌面歌词的 wordScaleEffect）
  final double scale;

  /// true = 字内渐变扫描（对齐原项目 `lyric-word-sweep`）；false = 整字二值切换
  final bool sweep;

  /// 关掉后整行按 [KaraokeText.lineProgress] 统一染色（没有逐字时间轴时）
  final bool enabled;

  KaraokeSpec copyWith({
    double? fontSize,
    FontWeight? weight,
    Color? played,
    Color? pending,
    TextAlign? align,
    Color? stroke,
    bool? glow,
    double? lift,
    double? scale,
    bool? sweep,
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
        strokeWidth: strokeWidth,
        glow: glow ?? this.glow,
        lift: lift ?? this.lift,
        scale: scale ?? this.scale,
        sweep: sweep ?? this.sweep,
        enabled: enabled ?? this.enabled,
      );

  /// 全屏歌词：读用户的字号 / 字重 / 逐字开关设置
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
        enabled: s.lyricWordAnimation == LyricWordAnimation.auto,
      );

  /// 桌面歌词：读桌面歌词那一组设置（字号 / 字重 / 三色 / 逐字开关）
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
        lift: 2,
        scale: 1.03,
        sweep: true,
        enabled: s.desktopLyricWordByWord,
      );
}

/// 100 / 200 … 900 → [FontWeight]
FontWeight fontWeightOf(int w) =>
    FontWeight.values[((w ~/ 100) - 1).clamp(0, FontWeight.values.length - 1)];

/// 逐字歌词文本：有逐字时间轴就按字扫描，否则整行按 [lineProgress] 染色。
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

  /// 已做过偏移校正的播放位置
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
      return Wrap(
        alignment: switch (spec.align) {
          TextAlign.right || TextAlign.end => WrapAlignment.end,
          TextAlign.left || TextAlign.start => WrapAlignment.start,
          _ => WrapAlignment.center,
        },
        crossAxisAlignment: WrapCrossAlignment.end,
        children: [
          for (final w in line.words)
            _Word(word: w, position: position, spec: spec, style: _style),
        ],
      );
    }

    // 没有逐字数据：整行按进度扫描（lineProgress<=0 时等价于纯色）
    final progress = spec.enabled ? lineProgress.clamp(0.0, 1.0) : 1.0;
    return _Filled(
      text: text,
      t: progress,
      spec: spec,
      style: _style,
      align: spec.align,
      singing: false,
    );
  }
}

class _Word extends StatelessWidget {
  const _Word({
    required this.word,
    required this.position,
    required this.spec,
    required this.style,
  });

  final LyricWord word;
  final Duration position;
  final KaraokeSpec spec;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final start = word.time;
    final end = word.endTime ?? word.time;
    final total = (end - start).inMilliseconds;
    final elapsed = (position - start).inMilliseconds;
    final t = !spec.sweep
        ? (position >= start ? 1.0 : 0.0)
        : total <= 0
            ? (position >= start ? 1.0 : 0.0)
            : (elapsed / total).clamp(0.0, 1.0);
    final singing = t > 0 && t < 1;

    Widget child = _Filled(
      text: word.text,
      t: t,
      spec: spec,
      style: style,
      align: TextAlign.center,
      singing: singing,
    );

    if (singing && (spec.lift != 0 || spec.scale != 1)) {
      child = AnimatedContainer(
        duration: const Duration(milliseconds: 90),
        transform: Matrix4.identity()
          ..translate(0.0, -spec.lift)
          ..scale(spec.scale),
        transformAlignment: Alignment.bottomCenter,
        child: child,
      );
    }
    return child;
  }
}

/// 单段文本的「已唱 / 未唱」填充（描边 + 渐变 + 发光都在这里）
class _Filled extends StatelessWidget {
  const _Filled({
    required this.text,
    required this.t,
    required this.spec,
    required this.style,
    required this.align,
    required this.singing,
  });

  final String text;
  final double t;
  final KaraokeSpec spec;
  final TextStyle style;
  final TextAlign align;
  final bool singing;

  @override
  Widget build(BuildContext context) {
    final stops = [0.0, t.clamp(0.0, 1.0), t.clamp(0.0, 1.0), 1.0];
    final fill = ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (rect) => LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [spec.played, spec.played, spec.pending, spec.pending],
        stops: stops,
      ).createShader(rect),
      child: Text(
        text,
        textAlign: align,
        style: style.copyWith(
          color: Colors.white,
          shadows: spec.glow && singing
              ? [BoxShadow(color: spec.played.withOpacity(0.45), blurRadius: 14)
                  .toShadow()]
              : null,
        ),
      ),
    );

    final strokeColor = spec.stroke;
    if (strokeColor == null) return fill;

    return Stack(
      alignment: Alignment.center,
      children: [
        Text(
          text,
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

extension on BoxShadow {
  Shadow toShadow() =>
      Shadow(color: color, blurRadius: blurRadius, offset: offset);
}
