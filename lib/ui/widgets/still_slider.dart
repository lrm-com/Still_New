import 'package:flutter/material.dart';

/// M3 value indicator — rectangular (M3 2020) is the stable, gap-free
/// shape; on Flutter 3.28+ this is equivalent to DropSliderValueIndicatorShape.
/// Using Rectangular avoids SDK version gate while fixing the Paddle pear gap.
const SliderComponentShape _m3ValueIndicatorShape =
    RectangularSliderValueIndicatorShape();

/// Shared slider styling — aligned to original Still's `MaterialSlider` / `md-slider`.
///
/// Original uses `--md-slider-active-track-color: var(--accent)` and
/// `--md-slider-inactive-track-color: var(--control-track)` (≈ outlineVariant
/// with low opacity). Handle is `var(--accent)` with a ~20px hit area.
/// The footer seek bar in the original is a plain `<input type=range>` with
/// 3px track and 0-sized thumb that spans edge-to-edge.
///
/// 浮标只在本滑块被按下/拖动或键盘聚焦时显示；静止时不显示——这是原项目
/// `md-slider` 的行为，也是 Flutter `ShowValueIndicator.onlyForDiscrete`
/// 做不到的地方（后者对离散滑块静止时也会画）。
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

class _StillSliderState extends State<StillSlider> {
  bool _dragging = false;
  bool _focused = false;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode(debugLabel: 'StillSlider');
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_onFocusChanged)
      ..dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!mounted) return;
    final focused = _focusNode.hasFocus;
    if (focused != _focused) setState(() => _focused = focused);
  }

  void _onStart(double value) {
    setState(() => _dragging = true);
    widget.onChangeStart?.call(value);
  }

  void _onEnd(double value) {
    setState(() => _dragging = false);
    widget.onChangeEnd?.call(value);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    // Compact = footer progress: 3px track, no thumb, no overlay, no bubble.
    if (widget.compact) {
      return SliderTheme(
        data: SliderThemeData(
          trackHeight: 3,
          thumbShape: RoundSliderThumbShape(
            enabledThumbRadius: widget.showThumb ? 4 : 0,
            pressedElevation: 0,
            elevation: 0,
          ),
          overlayShape:
              RoundSliderOverlayShape(overlayRadius: widget.showThumb ? 12 : 0),
          activeTrackColor: scheme.primary,
          inactiveTrackColor: scheme.outlineVariant.withOpacity(0.5),
          thumbColor: scheme.primary,
          overlayColor: scheme.primary.withOpacity(0.12),
          showValueIndicator: ShowValueIndicator.never,
          trackShape: const RoundedRectSliderTrackShape(),
        ),
        child: Slider(
          value: widget.value.clamp(widget.min, widget.max).toDouble(),
          min: widget.min,
          max: widget.max,
          divisions: widget.divisions,
          label: widget.label,
          onChanged: widget.onChanged,
          onChangeStart: _onStart,
          onChangeEnd: _onEnd,
        ),
      );
    }

    // 静止时不画气泡；按下/拖动或键盘聚焦时才显示，连续/离散统一。
    final indicator = widget.showValueIndicator &&
            widget.label != null &&
            (_dragging || _focused)
        ? ShowValueIndicator.always
        : ShowValueIndicator.never;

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
        valueIndicatorShape: _m3ValueIndicatorShape,
        valueIndicatorColor: scheme.primary,
        valueIndicatorTextStyle: TextStyle(
          color: scheme.onPrimary,
          fontSize: 12,
          fontWeight: FontWeight.w700,
          height: 1,
        ),
        trackShape: const RoundedRectSliderTrackShape(),
        tickMarkShape: const RoundSliderTickMarkShape(tickMarkRadius: 0),
      ),
      child: Slider(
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
    );
  }
}
