import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

Future<Color?> showColorPickerDialog(
  BuildContext context, {
  required Color initialColor,
  bool allowAlpha = false,
}) =>
    showDialog<Color>(
      context: context,
      builder: (_) => _ColorPickerDialog(initialColor: initialColor, allowAlpha: allowAlpha),
    );

class _ColorPickerDialog extends StatefulWidget {
  const _ColorPickerDialog({required this.initialColor, required this.allowAlpha});
  final Color initialColor;
  final bool allowAlpha;
  @override
  State<_ColorPickerDialog> createState() => _ColorPickerDialogState();
}

class _ColorPickerDialogState extends State<_ColorPickerDialog> {
  late HSVColor _hsv;
  late int _alpha;
  late final TextEditingController _hex, _red, _green, _blue, _alphaField;
  bool _invalid = false;

  Color get _color => _hsv.toColor().withAlpha(widget.allowAlpha ? _alpha : 255);

  @override
  void initState() {
    super.initState();
    final color = widget.initialColor;
    _hsv = HSVColor.fromColor(color);
    _alpha = color.alpha;
    _hex = TextEditingController();
    _red = TextEditingController();
    _green = TextEditingController();
    _blue = TextEditingController();
    _alphaField = TextEditingController();
    _syncFields();
  }

  @override
  void dispose() {
    _hex.dispose(); _red.dispose(); _green.dispose(); _blue.dispose(); _alphaField.dispose();
    super.dispose();
  }

  void _syncFields() {
    final c = _color;
    final value = c.value.toRadixString(16).padLeft(8, '0').toUpperCase();
    _hex.text = widget.allowAlpha ? '#$value' : '#${value.substring(2)}';
    _red.text = '${c.red}'; _green.text = '${c.green}'; _blue.text = '${c.blue}';
    _alphaField.text = '$_alpha';
  }

  void _update(HSVColor hsv, {int? alpha}) {
    setState(() {
      _hsv = hsv;
      _alpha = (alpha ?? _alpha).clamp(0, 255).toInt();
      _invalid = false;
      _syncFields();
    });
  }

  void _setHue(double hue) => _update(_hsv.withHue(hue.clamp(0, 360).toDouble()));
  void _setSquare(Offset p, Size size) => _update(_hsv
      .withSaturation((p.dx / size.width).clamp(0.0, 1.0).toDouble())
      .withValue((1 - p.dy / size.height).clamp(0.0, 1.0).toDouble()));

  void _applyHex(String input) {
    var value = input.trim().replaceFirst('#', '');
    if (value.toLowerCase().startsWith('0x')) value = value.substring(2);
    if (!RegExp(r'^[0-9a-fA-F]{6}([0-9a-fA-F]{2})?$').hasMatch(value) ||
        (value.length == 8 && !widget.allowAlpha)) {
      setState(() => _invalid = true);
      return;
    }
    final parsed = value.length == 8
        ? Color(int.parse(value, radix: 16))
        : Color(0xFF000000 | int.parse(value, radix: 16));
    _update(HSVColor.fromColor(parsed), alpha: parsed.alpha);
  }

  int _read(TextEditingController c, int fallback) =>
      (int.tryParse(c.text) ?? fallback).clamp(0, 255).toInt();

  void _applyRgb() {
    final color = Color.fromARGB(
      widget.allowAlpha ? _read(_alphaField, _alpha) : 255,
      _read(_red, _color.red), _read(_green, _color.green), _read(_blue, _color.blue));
    _update(HSVColor.fromColor(color), alpha: color.alpha);
  }

  void _finish() {
    if (_hex.text.trim().toLowerCase() != _formatHex().toLowerCase()) {
      final value = _hex.text.trim().replaceFirst('#', '');
      if (!RegExp(r'^[0-9a-fA-F]{6}([0-9a-fA-F]{2})?$').hasMatch(value) ||
          (value.length == 8 && !widget.allowAlpha)) {
        setState(() => _invalid = true);
        return;
      }
      _applyHex(value);
    } else {
      _applyRgb();
    }
    Navigator.pop(context, _color);
  }

  String _formatHex() {
    final v = _color.value.toRadixString(16).padLeft(8, '0').toUpperCase();
    return widget.allowAlpha ? '#$v' : '#${v.substring(2)}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hueColor = HSVColor.fromAHSV(1, _hsv.hue, 1, 1).toColor();
    return AlertDialog(
      title: const Text('自定义颜色'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: SizedBox(
                height: 144,
                child: _SaturationValueField(hsv: _hsv, onChanged: _setSquare),
              )),
              const SizedBox(width: 14),
              SizedBox(width: 28, height: 144, child: LayoutBuilder(builder: (context, box) {
                void setFrom(Offset local) => _setHue((1 - local.dy / box.maxHeight).clamp(0.0, 1.0).toDouble() * 360);
                return GestureDetector(
                  onTapDown: (d) => setFrom(d.localPosition),
                  onVerticalDragUpdate: (d) => setFrom(d.localPosition),
                  child: Stack(clipBehavior: Clip.none, children: [
                    Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
                        colors: [Colors.red, Colors.yellow, Colors.lime, Colors.cyan, Colors.blue, const Color(0xFFFF00FF), Colors.red]),
                    ))),
                    Positioned(top: ((1 - _hsv.hue / 360) * box.maxHeight - 4).clamp(0.0, box.maxHeight - 8).toDouble(), left: -3, right: -3,
                      child: IgnorePointer(child: Container(height: 8, decoration: BoxDecoration(color: hueColor, border: Border.all(color: Colors.white, width: 2), borderRadius: BorderRadius.circular(6))))),
                  ]),
                );
              })),
            ]),
            const SizedBox(height: 14),
            Container(height: 38, decoration: BoxDecoration(color: _color, borderRadius: BorderRadius.circular(8), border: Border.all(color: theme.colorScheme.outlineVariant)), alignment: Alignment.center,
              child: Text(_formatHex(), style: TextStyle(color: _color.computeLuminance() > .48 ? Colors.black : Colors.white, fontWeight: FontWeight.w700))),
            const SizedBox(height: 12),
            TextField(controller: _hex, inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[#0-9a-fA-FxX]'))],
              decoration: InputDecoration(labelText: widget.allowAlpha ? 'HEX（#AARRGGBB）' : 'HEX（#RRGGBB）', errorText: _invalid ? '颜色值格式无效' : null, border: const OutlineInputBorder(), isDense: true), onSubmitted: _applyHex),
            const SizedBox(height: 10),
            Row(children: [
              _ChannelField(label: 'R', controller: _red, onSubmitted: _applyRgb), const SizedBox(width: 7),
              _ChannelField(label: 'G', controller: _green, onSubmitted: _applyRgb), const SizedBox(width: 7),
              _ChannelField(label: 'B', controller: _blue, onSubmitted: _applyRgb),
              if (widget.allowAlpha) ...[const SizedBox(width: 7), _ChannelField(label: 'A', controller: _alphaField, onSubmitted: _applyRgb)],
            ]),
            if (widget.allowAlpha) ...[
              const SizedBox(height: 12),
              const Text('透明度'),
              const SizedBox(height: 6),
              SizedBox(height: 24, child: LayoutBuilder(builder: (context, box) {
                void setAlpha(Offset p) => _update(_hsv, alpha: (p.dx / box.maxWidth * 255).round());
                return GestureDetector(onTapDown: (d) => setAlpha(d.localPosition), onHorizontalDragUpdate: (d) => setAlpha(d.localPosition), child: Stack(clipBehavior: Clip.none, children: [
                  Positioned.fill(child: CustomPaint(painter: _AlphaPainter(color: _hsv.toColor()))),
                  Positioned(left: (_alpha / 255 * box.maxWidth - 7).clamp(0.0, box.maxWidth - 14).toDouble(), top: 2, child: IgnorePointer(child: Container(width: 14, height: 20, decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(4), border: Border.all(color: Colors.black54), boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 2)])))),
                ]));
              })),
            ],
          ]),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')), FilledButton(onPressed: _finish, child: const Text('应用'))],
    );
  }
}

class _SaturationValueField extends StatelessWidget {
  const _SaturationValueField({required this.hsv, required this.onChanged});
  final HSVColor hsv;
  final void Function(Offset, Size) onChanged;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final size = Size(box.maxWidth, box.maxHeight);
    void update(Offset p) => onChanged(Offset(p.dx.clamp(0.0, size.width).toDouble(), p.dy.clamp(0.0, size.height).toDouble()), size);
    return GestureDetector(onTapDown: (d) => update(d.localPosition), onPanUpdate: (d) => update(d.localPosition), child: CustomPaint(size: Size.infinite, painter: _SvPainter(hsv)));
  });
}

class _SvPainter extends CustomPainter {
  _SvPainter(this.hsv);
  final HSVColor hsv;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final hueColor = HSVColor.fromAHSV(1, hsv.hue, 1, 1).toColor();
    canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(8)), Paint()..shader = LinearGradient(colors: [Colors.white, hueColor]).createShader(rect));
    canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(8)), Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black]).createShader(rect));
    final point = Offset(hsv.saturation * size.width, (1 - hsv.value) * size.height);
    canvas.drawCircle(point, 8, Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 2);
    canvas.drawCircle(point, 9.5, Paint()..color = Colors.black54..style = PaintingStyle.stroke..strokeWidth = 1);
  }
  @override
  bool shouldRepaint(_SvPainter old) => hsv != old.hsv;
}

class _AlphaPainter extends CustomPainter {
  _AlphaPainter({required this.color});
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    const cell = 6.0;
    for (var y = 0.0; y < size.height; y += cell) {
      for (var x = 0.0; x < size.width; x += cell) {
        final dark = ((x / cell).floor() + (y / cell).floor()).isOdd;
        canvas.drawRect(Rect.fromLTWH(x, y, cell, cell), Paint()..color = dark ? const Color(0xFF999999) : Colors.white);
      }
    }
    final rect = Offset.zero & size;
    canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(6)), Paint()..shader = LinearGradient(colors: [color.withAlpha(0), color]).createShader(rect));
    canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(6)), Paint()..color = Colors.transparent..style = PaintingStyle.stroke..strokeWidth = 1..color = const Color(0x55888888));
  }
  @override
  bool shouldRepaint(_AlphaPainter old) => old.color != color;
}

class _ChannelField extends StatelessWidget {
  const _ChannelField({required this.label, required this.controller, required this.onSubmitted});
  final String label;
  final TextEditingController controller;
  final VoidCallback onSubmitted;
  @override
  Widget build(BuildContext context) => Expanded(child: TextField(
    controller: controller, keyboardType: TextInputType.number,
    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
    decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true),
    onSubmitted: (_) => onSubmitted(),
  ));
}
