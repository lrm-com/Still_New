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
class StillSlider extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Compact = footer progress: 3px track, no thumb, no overlay.
    if (compact) {
      return SliderTheme(
        data: SliderThemeData(
          trackHeight: 3,
          thumbShape: RoundSliderThumbShape(
            enabledThumbRadius: showThumb ? 4 : 0,
            pressedElevation: 0,
            elevation: 0,
          ),
          overlayShape: RoundSliderOverlayShape(overlayRadius: showThumb ? 12 : 0),
          activeTrackColor: scheme.primary,
          inactiveTrackColor: scheme.outlineVariant.withOpacity(0.5),
          thumbColor: scheme.primary,
          overlayColor: scheme.primary.withOpacity(0.12),
          showValueIndicator: ShowValueIndicator.never,
          trackShape: const RoundedRectSliderTrackShape(),
        ),
        child: Slider(
          value: value.clamp(min, max).toDouble(),
          min: min,
          max: max,
          divisions: divisions,
          label: label,
          onChanged: onChanged,
          onChangeStart: onChangeStart,
          onChangeEnd: onChangeEnd,
        ),
      );
    }

    // Normal — M3 Rectangular bubble, aligned to original Still's md-slider.
    // Original: 3px track, 20px handle (radius 10), overlay 20. Track colors
    // are accent / control-track. Bubble appears while dragging.
    // Previous Paddle pear had tip+gap; previous 4/12/24 was too thick/big.
    final effectiveIndicator = !showValueIndicator || label == null
        ? ShowValueIndicator.never
        : (divisions == null
            ? ShowValueIndicator.onlyForContinuous
            : ShowValueIndicator.onlyForDiscrete);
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
        showValueIndicator: effectiveIndicator,
        // M3 rectangular bubble — gap-free, attached to thumb (M2 pear had tip gap).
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
        value: value.clamp(min, max).toDouble(),
        min: min,
        max: max,
        divisions: divisions,
        label: label,
        onChanged: onChanged,
        onChangeStart: onChangeStart,
        onChangeEnd: onChangeEnd,
      ),
    );
  }
}
