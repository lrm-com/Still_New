import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Applies the viewport gradient only to rows crossing its edges. Fully visible
/// rows keep their cached layers; offscreen rows do not paint at all.
class LyricEdgeFade extends SingleChildRenderObjectWidget {
  const LyricEdgeFade({
    super.key,
    required this.viewport,
    required this.scroll,
    required this.amount,
    required super.child,
  });

  final GlobalKey viewport;
  final ScrollController scroll;
  final double amount;

  @override
  RenderLyricEdgeFade createRenderObject(BuildContext context) =>
      RenderLyricEdgeFade(viewport, scroll, amount);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderLyricEdgeFade renderObject,
  ) {
    renderObject.update(viewport, scroll, amount);
  }
}

class RenderLyricEdgeFade extends RenderProxyBox {
  RenderLyricEdgeFade(this.viewport, this.scroll, this.amount);

  GlobalKey viewport;
  ScrollController scroll;
  double amount;
  final LayerHandle<ShaderMaskLayer> _mask = LayerHandle<ShaderMaskLayer>();

  void update(
    GlobalKey nextViewport,
    ScrollController nextScroll,
    double nextAmount,
  ) {
    if (scroll != nextScroll) {
      if (attached) scroll.removeListener(markNeedsPaint);
      scroll = nextScroll;
      if (attached) scroll.addListener(markNeedsPaint);
    }
    viewport = nextViewport;
    amount = nextAmount;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => child != null;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    scroll.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    scroll.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void dispose() {
    _mask.layer = null;
    super.dispose();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final box = viewport.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize || !hasSize) {
      super.paint(context, offset);
      return;
    }
    final top = MatrixUtils.transformPoint(getTransformTo(box), Offset.zero).dy;
    final height = box.size.height;
    // Include transformed/blurred row overflow when culling.
    const overflow = 64.0;
    if (top + size.height < -overflow || top > height + overflow) return;
    final feather = amount.clamp(0.0, 0.45);
    if (feather <= 0.005 ||
        (top >= height * feather &&
            top + size.height <= height * (1 - feather))) {
      _mask.layer = null;
      super.paint(context, offset);
      return;
    }
    final layer = _mask.layer ??= ShaderMaskLayer();
    // The shader is row-local, but uses the viewport's complete gradient.
    layer
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: const [
          Color(0x00FFFFFF),
          Color(0xFFFFFFFF),
          Color(0xFFFFFFFF),
          Color(0x00FFFFFF),
        ],
        stops: [0, feather, 1 - feather, 1],
      ).createShader(Rect.fromLTWH(0, -top, size.width, height))
      ..maskRect = offset & size
      ..blendMode = BlendMode.dstIn;
    context.pushLayer(layer, super.paint, offset);
  }
}
