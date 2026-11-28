import 'package:flutter/material.dart';

import 'native_slider_indicator.dart';

/// Shared slider styling — aligned to original Still's `MaterialSlider` / `md-slider`.
///
/// Original uses `--md-slider-active-track-color: var(--accent)` and
/// `--md-slider-inactive-track-color: var(--control-track)` (≈ outlineVariant
/// with low opacity). Handle is `var(--accent)` with a ~20px hit area.
/// The footer seek bar in the original is a plain `<input type=range>` with
/// 3px track and 0-sized thumb that spans edge-to-edge.
///
/// 浮标锚定手柄，手柄悬停、拖动或键盘聚焦时显示；禁用和 EQ 不显示。
class StillSlider extends StatefulWidget {
  const StillSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.divisions,
    this.label,
    this.compact = false,
    this.showThumb = true,
    this.onChangeStart,
    this.onChangeEnd,
    this.showValueIndicator = true,
  });

  final double value;
  final ValueChanged<double>? onChanged;
  final double min;
  final double max;
  final int? divisions;
  final String? label;
  final bool compact;
  final bool showThumb;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;
  final bool showValueIndicator;

  @override
  State<StillSlider> createState() => _StillSliderState();
}

class _StillSliderState extends State<StillSlider>
    with SingleTickerProviderStateMixin {
  late final AnimationController _bubbleController;
  late final CurvedAnimation _bubbleAnimation;
  bool _dragging = false;
  bool _hovered = false;
  final _portal = OverlayPortalController();
  final _link = LayerLink();
  final _targetKey = GlobalKey();

  void _updateBubble() {
    final show =
        widget.showValueIndicator &&
        widget.onChanged != null &&
        widget.label != null &&
        (_hovered || _dragging || _focused);
    if (show) {
      if (!_portal.isShowing) _portal.show();
      _bubbleController.forward();
    } else {
      _bubbleController.reverse();
    }
  }

  @override
  void didUpdateWidget(covariant StillSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _updateBubble();
    });
  }

  double _handleX(double width) {
    final inset = widget.compact ? 0.0 : 24.0;
    final fraction = widget.max == widget.min
        ? 0.0
        : ((widget.value - widget.min) / (widget.max - widget.min)).clamp(
            0.0,
            1.0,
          );
    final x =
        inset + (width - inset * 2).clamp(0.0, double.infinity) * fraction;
    return (Directionality.of(context) == TextDirection.rtl ? width - x : x)
        .toDouble();
  }

  void _hover(PointerEvent event) {
    final box = _targetKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final local = box.globalToLocal(event.position);
    final hovered =
        (local.dx - _handleX(box.size.width)).abs() <= 22 &&
        (local.dy - box.size.height / 2).abs() <= 24;
    if (_hovered != hovered) {
      _hovered = hovered;
      _updateBubble();
    }
  }

  bool _focused = false;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _bubbleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
      reverseDuration: const Duration(milliseconds: 140),
    );
    _bubbleAnimation = CurvedAnimation(
      parent: _bubbleController,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _bubbleController.addStatusListener((status) {
      if (status == AnimationStatus.dismissed && mounted && _portal.isShowing) {
        _portal.hide();
      }
    });
    _focusNode = FocusNode(debugLabel: 'StillSlider');
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _bubbleAnimation.dispose();
    _bubbleController.dispose();
    _focusNode
      ..removeListener(_onFocusChanged)
      ..dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!mounted) return;
    final focused = _focusNode.hasFocus;
    if (focused != _focused) {
      setState(() => _focused = focused);
      _updateBubble();
    }
  }

  void _onStart(double value) {
    setState(() => _dragging = true);
    _updateBubble();
    widget.onChangeStart?.call(value);
  }

  void _onEnd(double value) {
    setState(() => _dragging = false);
    _updateBubble();
    widget.onChangeEnd?.call(value);
  }

  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: _portal,
    overlayChildBuilder: (context) {
      final box = _targetKey.currentContext!.findRenderObject() as RenderBox;
      final scheme = Theme.of(context).colorScheme;
      final theme = SliderTheme.of(context).copyWith(
        valueIndicatorColor: scheme.primary,
        disabledThumbColor: scheme.primary,
        valueIndicatorTextStyle: TextStyle(
          color: scheme.onPrimary,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      );
      return Positioned(
        left: 0,
        top: 0,
        child: IgnorePointer(
          child: CompositedTransformFollower(
            link: _link,
            showWhenUnlinked: false,
            child: SizedBox(
              width: box.size.width,
              height: box.size.height,
              child: AnimatedBuilder(
                animation: _bubbleAnimation,
                builder: (_, __) => NativeSliderIndicator(
                  label: widget.label ?? '',
                  center: Offset(_handleX(box.size.width), box.size.height / 2),
                  progress: _bubbleAnimation.value,
                  theme: theme,
                  direction: Directionality.of(context),
                  textScale: MediaQuery.textScalerOf(context).scale(1),
                  screenSize: MediaQuery.sizeOf(context),
                ),
              ),
            ),
          ),
        ),
      );
    },
    child: CompositedTransformTarget(
      link: _link,
      child: MouseRegion(
        key: _targetKey,
        onEnter: _hover,
        onHover: _hover,
        onExit: (_) {
          _hovered = false;
          _updateBubble();
        },
        child: _buildSlider(context),
      ),
    ),
  );

  Widget _buildSlider(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    // Compact footer: thin edge-to-edge track; the common portal provides its bubble.
    if (widget.compact) {
      return SliderTheme(
        data: SliderThemeData(
          trackHeight: 3,
          thumbShape: RoundSliderThumbShape(
            enabledThumbRadius: widget.showThumb ? 4 : 0,
            pressedElevation: 0,
            elevation: 0,
          ),
          overlayShape: RoundSliderOverlayShape(
            overlayRadius: widget.showThumb ? 12 : 0,
          ),
          activeTrackColor: scheme.primary,
          inactiveTrackColor: scheme.outlineVariant.withOpacity(0.5),
          thumbColor: scheme.primary,
          overlayColor: scheme.primary.withOpacity(0.12),
          showValueIndicator: ShowValueIndicator.never,
          trackShape: const _CompactTrackShape(),
        ),
        child: Overlay.wrap(
          alwaysSizeToContent: true,
          clipBehavior: Clip.none,
          child: Slider(
            padding: EdgeInsets.zero,
            value: widget.value.clamp(widget.min, widget.max).toDouble(),
            min: widget.min,
            max: widget.max,
            divisions: widget.divisions,
            label: widget.label,
            focusNode: _focusNode,
            onChanged: widget.onChanged,
            onChangeStart: _onStart,
            onChangeEnd: _onEnd,
          ),
        ),
      );
    }

    // 静止时不画气泡；按下/拖动或键盘聚焦时才显示，连续/离散统一。
    const indicator = ShowValueIndicator.never;

    return SliderTheme(
      data: SliderThemeData(
        trackHeight: 3,
        thumbShape: const RoundSliderThumbShape(
          enabledThumbRadius: 10,
          pressedElevation: 1,
          elevation: 0,
          disabledThumbRadius: 9,
        ),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 20),
        activeTrackColor: scheme.primary,
        inactiveTrackColor: scheme.outlineVariant.withOpacity(0.5),
        secondaryActiveTrackColor: scheme.primary,
        thumbColor: scheme.primary,
        overlayColor: scheme.primary.withOpacity(0.12),
        showValueIndicator: indicator,
        // M3 rectangular bubble — gap-free, attached to thumb.
        valueIndicatorShape: const PaddleSliderValueIndicatorShape(),
        valueIndicatorColor: scheme.primary,
        valueIndicatorTextStyle: TextStyle(
          color: scheme.onPrimary,
          fontSize: 12,
          fontWeight: FontWeight.w700,
          height: 1,
        ),
        trackShape: const _HandleTrackShape(),
        tickMarkShape: const RoundSliderTickMarkShape(tickMarkRadius: 0),
      ),
      child: Overlay.wrap(
        alwaysSizeToContent: true,
        clipBehavior: Clip.none,
        child: Slider(
          padding: EdgeInsets.zero,
          value: widget.value.clamp(widget.min, widget.max).toDouble(),
          min: widget.min,
          max: widget.max,
          divisions: widget.divisions,
          label: widget.label,
          focusNode: _focusNode,
          onChanged: widget.onChanged,
          onChangeStart: _onStart,
          onChangeEnd: _onEnd,
        ),
      ),
    );
  }
}

class _CompactTrackShape extends RoundedRectSliderTrackShape {
  const _CompactTrackShape();
  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final height = sliderTheme.trackHeight ?? 3;
    return Rect.fromLTWH(
      offset.dx,
      offset.dy + (parentBox.size.height - height) / 2,
      parentBox.size.width,
      height,
    );
  }
}

class _HandleTrackShape extends RoundedRectSliderTrackShape {
  const _HandleTrackShape();
  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final height = sliderTheme.trackHeight ?? 3;
    return Rect.fromLTWH(
      offset.dx + 24,
      offset.dy + (parentBox.size.height - height) / 2,
      (parentBox.size.width - 48).clamp(0.0, double.infinity).toDouble(),
      height,
    );
  }
}
