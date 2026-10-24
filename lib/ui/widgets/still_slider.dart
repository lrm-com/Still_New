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

    // Normal — Material 3 (year2023:false) — rounded rect drop indicator.
    // Previously used PaddleSliderValueIndicatorShape (M2 pear) which has a
    // fixed gap + triangular tip and is rendered via Overlay; it produced
    // the detached bubble in screenshot #2 and double interpolation jank.
    // Replace with M3 Drop shape: rounded rect tightly attached to thumb.
    return SliderTheme(
      data: SliderThemeData(
        trackHeight: 4,
        thumbShape: const RoundSliderThumbShape(
          enabledThumbRadius: 12,
          pressedElevation: 2,
          elevation: 1,
          disabledThumbRadius: 10,
        ),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 24),
        activeTrackColor: scheme.primary,
        inactiveTrackColor: scheme.outlineVariant.withOpacity(0.38),
        secondaryActiveTrackColor: scheme.primary,
        thumbColor: scheme.primary,
        overlayColor: scheme.primary.withOpacity(0.16),
        // M3: show only while dragging, avoids always-visible bubble + rebuild loop.
        showValueIndicator: ShowValueIndicator.onlyForContinuous,
        // Drop shape is the M3 default (rounded rect). Falls back to
        // Rectangular shape on older SDKs where Drop is unavailable.
        valueIndicatorShape: _m3ValueIndicatorShape,
        valueIndicatorColor: scheme.primary,
        valueIndicatorTextStyle: TextStyle(
          color: scheme.onPrimary,
          fontSize: 13,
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
