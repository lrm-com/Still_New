import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Small, dependency-free color picker with editable HEX/RGB values and optional alpha.
Future<Color?> showColorPickerDialog(
  BuildContext context, {
  required Color initialColor,
  bool allowAlpha = false,
}) =>
    showDialog<Color>(
      context: context,
      builder: (_) => _ColorPickerDialog(
        initialColor: initialColor,
        allowAlpha: allowAlpha,
      ),
    );

class _ColorPickerDialog extends StatefulWidget {
  const _ColorPickerDialog({
    required this.initialColor,
    required this.allowAlpha,
  });

  final Color initialColor;
  final bool allowAlpha;

  @override
  State<_ColorPickerDialog> createState() => _ColorPickerDialogState();
}

class _ColorPickerDialogState extends State<_ColorPickerDialog> {
  late Color _color;
  late HSVColor _hsv;
  late final TextEditingController _hex;
  late final TextEditingController _red;
  late final TextEditingController _green;
  late final TextEditingController _blue;
  late final TextEditingController _alpha;
  bool _invalidHex = false;

  @override
  void initState() {
    super.initState();
    _color = widget.initialColor;
    _hsv = HSVColor.fromColor(_color);
    _hex = TextEditingController();
    _red = TextEditingController();
    _green = TextEditingController();
    _blue = TextEditingController();
    _alpha = TextEditingController();
    _syncFields();
  }

  @override
  void dispose() {
    _hex.dispose();
    _red.dispose();
    _green.dispose();
    _blue.dispose();
    _alpha.dispose();
    super.dispose();
  }

  String _hexValue(Color color) {
    final rgb = color.value.toRadixString(16).padLeft(8, '0').toUpperCase();
    return widget.allowAlpha ? '#$rgb' : '#${rgb.substring(2)}';
  }

  void _syncFields() {
    _hex.text = _hexValue(_color);
    _red.text = '${_color.red}';
    _green.text = '${_color.green}';
    _blue.text = '${_color.blue}';
    _alpha.text = '${_color.alpha}';
  }

  void _setColor(Color color) {
    final alpha = widget.allowAlpha ? color.alpha : 255;
    final next = color.withAlpha(alpha);
    setState(() {
      _color = next;
      _hsv = HSVColor.fromColor(next);
      _invalidHex = false;
      _syncFields();
    });
  }

  Color? _parseHex(String raw) {
    var value = raw.trim();
    if (value.startsWith('#')) value = value.substring(1);
    if (value.toLowerCase().startsWith('0x')) value = value.substring(2);
    if (!RegExp(r'^[0-9a-fA-F]+$').hasMatch(value)) return null;
    if (value.length == 6) return Color(0xFF000000 | int.parse(value, radix: 16));
    if (widget.allowAlpha && value.length == 8) {
      // Flutter persistence and the displayed alpha form use AARRGGBB.
      return Color(int.parse(value, radix: 16));
    }
    return null;
  }

  void _applyHex(String value) {
    final parsed = _parseHex(value);
    if (parsed == null) {
      setState(() => _invalidHex = true);
      return;
    }
    _setColor(parsed);
  }

  int _component(TextEditingController controller, int fallback) =>
      (int.tryParse(controller.text) ?? fallback).clamp(0, 255).toInt();

  Color _rgbValue() => Color.fromARGB(
        widget.allowAlpha ? _component(_alpha, _color.alpha) : 255,
        _component(_red, _color.red),
        _component(_green, _color.green),
        _component(_blue, _color.blue),
      );

  void _applyRgb() => _setColor(_rgbValue());

  void _confirm() {
    final hexChanged = _hex.text.trim() != _hexValue(_color);
    if (hexChanged) {
      final parsed = _parseHex(_hex.text);
      if (parsed == null) {
        setState(() => _invalidHex = true);
        return;
      }
      Navigator.pop(context, parsed);
      return;
    }
    final rgbChanged = _component(_red, _color.red) != _color.red ||
        _component(_green, _color.green) != _color.green ||
        _component(_blue, _color.blue) != _color.blue ||
        (widget.allowAlpha && _component(_alpha, _color.alpha) != _color.alpha);
    Navigator.pop(context, rgbChanged ? _rgbValue() : _color);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final opaque = _color.withAlpha(255);
    final hueColor = HSVColor.fromAHSV(1, _hsv.hue, 1, 1).toColor();
    return AlertDialog(
      title: const Text('自定义颜色'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                height: 56,
                decoration: BoxDecoration(
                  color: _color,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                alignment: Alignment.center,
                child: Text(
                  _hexValue(_color),
                  style: TextStyle(
                    color: opaque.computeLuminance() > .48
                        ? Colors.black
                        : Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _hex,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[#0-9a-fA-FxX]')),
                ],
                decoration: InputDecoration(
                  labelText: widget.allowAlpha ? 'HEX（#AARRGGBB）' : 'HEX（#RRGGBB）',
                  errorText: _invalidHex ? '请输入 6 位颜色值或 8 位含透明度颜色值' : null,
                  border: const OutlineInputBorder(),
                ),
                onSubmitted: _applyHex,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  _ChannelField(label: 'R', controller: _red, onChanged: _applyRgb),
                  const SizedBox(width: 8),
                  _ChannelField(label: 'G', controller: _green, onChanged: _applyRgb),
                  const SizedBox(width: 8),
                  _ChannelField(label: 'B', controller: _blue, onChanged: _applyRgb),
                  if (widget.allowAlpha) ...[
                    const SizedBox(width: 8),
                    _ChannelField(label: 'A', controller: _alpha, onChanged: _applyRgb),
                  ],
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  const SizedBox(width: 42, child: Text('色相')),
                  Expanded(
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        activeTrackColor: hueColor,
                        thumbColor: hueColor,
                      ),
                      child: Slider(
                        min: 0,
                        max: 360,
                        value: _hsv.hue.clamp(0.0, 360.0).toDouble(),
                        onChanged: (v) => _setColor(
                          _hsv.withHue(v).toColor().withAlpha(_color.alpha),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  const SizedBox(width: 42, child: Text('饱和')),
                  Expanded(
                    child: Slider(
                      value: _hsv.saturation.clamp(0.0, 1.0).toDouble(),
                      onChanged: (v) => _setColor(
                        _hsv.withSaturation(v).toColor().withAlpha(_color.alpha),
                      ),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  const SizedBox(width: 42, child: Text('明度')),
                  Expanded(
                    child: Slider(
                      value: _hsv.value.clamp(0.0, 1.0).toDouble(),
                      onChanged: (v) => _setColor(
                        _hsv.withValue(v).toColor().withAlpha(_color.alpha),
                      ),
                    ),
                  ),
                ],
              ),
              if (widget.allowAlpha)
                Row(
                  children: [
                    const SizedBox(width: 42, child: Text('透明')),
                    Expanded(
                      child: Slider(
                        value: _color.alpha.toDouble(),
                        min: 0,
                        max: 255,
                        divisions: 255,
                        label: '${(_color.alpha / 255 * 100).round()}%',
                        onChanged: (v) => _setColor(
                          _color.withAlpha(v.round()),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 42,
                      child: Text('${(_color.alpha / 255 * 100).round()}%'),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _confirm,
          child: const Text('应用'),
        ),
      ],
    );
  }
}

class _ChannelField extends StatelessWidget {
  const _ChannelField({
    required this.label,
    required this.controller,
    required this.onChanged,
  });

  final String label;
  final TextEditingController controller;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => Expanded(
        child: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          onSubmitted: (_) => onChanged(),
        ),
      );
}
