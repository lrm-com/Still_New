import 'package:flutter/material.dart';

/// Paint the SDK's native value indicator, including native text measurement,
/// viewport adjustment and activation geometry. No hand-built bubble path.
class NativeSliderIndicator extends LeafRenderObjectWidget {
  const NativeSliderIndicator({super.key, required this.label,
    required this.center, required this.progress, required this.theme,
    required this.direction, required this.textScale, required this.screenSize});
  final String label;
  final Offset center;
  final double progress;
  final SliderThemeData theme;
  final TextDirection direction;
  final double textScale;
  final Size screenSize;

  @override
  RenderBox createRenderObject(BuildContext context) => NativeSliderIndicatorRender(this);
  @override
  void updateRenderObject(BuildContext context, covariant NativeSliderIndicatorRender renderObject) {
    renderObject.config = this;
    renderObject.markNeedsPaint();
  }
}

/// [NativeSliderIndicator] 的 render object。
///
/// 公开（不带下划线）是刻意的：`updateRenderObject` 属于 public API，
/// 参数类型若是私有类会触发 `library_private_types_in_public_api`；
/// Flutter 自身的 `RenderXxx` 也一律是公开的。
class NativeSliderIndicatorRender extends RenderBox {
  NativeSliderIndicatorRender(this.config);
  NativeSliderIndicator config;
  final _text = TextPainter();
  @override
  void performLayout() { size = constraints.smallest; }
  @override
  void paint(PaintingContext context, Offset offset) {
    _text
      ..text = TextSpan(text: config.label, style: config.theme.valueIndicatorTextStyle)
      ..textDirection = config.direction
      ..textScaler = TextScaler.linear(config.textScale)
      ..layout();
    const PaddleSliderValueIndicatorShape().paint(context, offset + config.center,
      activationAnimation: AlwaysStoppedAnimation(config.progress),
      enableAnimation: const AlwaysStoppedAnimation(1.0), isDiscrete: false,
      labelPainter: _text, parentBox: this, sliderTheme: config.theme,
      textDirection: config.direction, value: 0.5, textScaleFactor: config.textScale,
      sizeWithOverflow: config.screenSize);
  }
  @override
  void dispose() { _text.dispose(); super.dispose(); }
}
