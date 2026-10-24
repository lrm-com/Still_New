import 'package:flutter/material.dart';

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

    // Normal — matches original md-slider: 4px track, 20px handle (radius 10).
    return SliderTheme(
      data: SliderThemeData(
        trackHeight: 4,
        thumbShape: const RoundSliderThumbShape(
          enabledThumbRadius: 10,
          pressedElevation: 1,
          elevation: 1,
        ),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 20),
        activeTrackColor: scheme.primary,
        inactiveTrackColor: scheme.outlineVariant.withOpacity(0.38),
        secondaryActiveTrackColor: scheme.primary,
        thumbColor: scheme.primary,
        overlayColor: scheme.primary.withOpacity(0.12),
        showValueIndicator: ShowValueIndicator.onlyForContinuous,
        valueIndicatorShape: const PaddleSliderValueIndicatorShape(),
        valueIndicatorTextStyle: TextStyle(
          color: scheme.onPrimary,
          fontSize: 12,
          fontWeight: FontWeight.w600,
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
