import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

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
  RenderBox createRenderObject(BuildContext context) => _NativeIndicatorRender(this);
  @override
  void updateRenderObject(BuildContext context, covariant _NativeIndicatorRender renderObject) {
    renderObject.config = this;
    renderObject.markNeedsPaint();
  }
}

class _NativeIndicatorRender extends RenderBox {
  _NativeIndicatorRender(this.config);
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
