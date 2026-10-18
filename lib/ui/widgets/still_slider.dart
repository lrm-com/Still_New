import 'package:flutter/material.dart';

/// Shared slider styling for the player, volume, speed and lyric-offset controls.
/// Compact mode is reserved for the hairline footer seek bar.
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
    final theme = SliderTheme.of(context);
    return SliderTheme(
      data: theme.copyWith(
        trackHeight: compact ? 3 : 6,
        thumbShape: RoundSliderThumbShape(
          enabledThumbRadius: compact ? (showThumb ? 5 : 0) : 18,
          pressedElevation: compact ? 1 : 2,
        ),
        overlayShape: RoundSliderOverlayShape(
          overlayRadius: compact ? 10 : 24,
        ),
        showValueIndicator: ShowValueIndicator.onlyForDiscrete,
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
