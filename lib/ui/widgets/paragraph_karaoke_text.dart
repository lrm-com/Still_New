import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable;

import '../../models/models.dart';
import 'karaoke_text.dart' show computeWordSweepProgress;

/// Whole-paragraph layout for both the pending and highlighted text. Word
/// timing only clips the second copy; it never changes shaping or wrapping.
class ParagraphKaraokeText extends StatefulWidget {
  const ParagraphKaraokeText({
    super.key,
    required this.text,
    required this.words,
    this.position = Duration.zero,
    this.clock,
    required this.lineStart,
    required this.style,
    required this.textAlign,
    required this.pendingColor,
    required this.playedColor,
  });

  final String text;
  final List<LyricWord> words;
  final Duration position;
  final ValueListenable<Duration>? clock;
  final Duration lineStart;
  final TextStyle style;
  final TextAlign textAlign;
  final Color pendingColor;
  final Color playedColor;

  @override
  State<ParagraphKaraokeText> createState() => _ParagraphKaraokeTextState();
}

class _ParagraphKaraokeTextState extends State<ParagraphKaraokeText> {
  _SweepGeometry? _geometry;

  @override
  void dispose() {
    _geometry?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final style = DefaultTextStyle.of(context).style.merge(widget.style);
    final previous = _geometry;
    if (previous == null ||
        previous.text != widget.text ||
        previous.words != widget.words ||
        previous.style != style ||
        previous.align != widget.textAlign ||
        previous.direction != direction ||
        previous.scaler != scaler) {
      previous?.dispose();
      _geometry = _SweepGeometry(
        widget.text,
        widget.words,
        style,
        widget.textAlign,
        direction,
        scaler,
      );
    }
    Widget text(Color color) => Text(
      widget.text,
      textAlign: widget.textAlign,
      style: widget.style.copyWith(color: color),
    );
    return Stack(
      alignment: Alignment.topLeft,
      children: [
        text(widget.pendingColor),
        Positioned.fill(
          child: ClipPath(
            clipBehavior: Clip.hardEdge,
            clipper: _SweepClipper(
              _geometry!,
              widget.position,
              widget.lineStart,
              widget.clock,
            ),
            child: ExcludeSemantics(child: text(widget.playedColor)),
          ),
        ),
      ],
    );
  }
}

class _TimedBoxes {
  const _TimedBoxes(this.word, this.boxes);
  final LyricWord word;
  final List<ui.TextBox> boxes;
}

class _SweepGeometry {
  _SweepGeometry(
    this.text,
    this.words,
    this.style,
    this.align,
    this.direction,
    this.scaler,
  );
  final String text;
  final List<LyricWord> words;
  final TextStyle style;
  final TextAlign align;
  final TextDirection direction;
  final TextScaler scaler;
  TextPainter? _painter;
  double? _width;
  List<_TimedBoxes> _boxes = const [];

  List<_TimedBoxes> boxes(double width) {
    if (_painter != null && _width == width) return _boxes;
    _painter?.dispose();
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textAlign: align,
      textDirection: direction,
      textScaler: scaler,
    )..layout(maxWidth: width);
    _painter = painter;
    _width = width;
    // Parsers may trim the complete line but retain spaces in individual words.
    // Match in order, without replacing the displayed line with token text.
    var cursor = 0;
    final result = <_TimedBoxes>[];
    for (final word in words) {
      var token = word.text;
      var start = text.indexOf(token, cursor);
      if (start < 0) {
        token = token.trim();
        if (token.isEmpty) continue;
        start = text.indexOf(token, cursor);
      }
      if (start < 0) continue;
      final end = start + token.length;
      result.add(
        _TimedBoxes(
          word,
          painter.getBoxesForSelection(
            TextSelection(baseOffset: start, extentOffset: end),
          ),
        ),
      );
      cursor = end;
    }
    _boxes = result;
    return result;
  }

  void dispose() => _painter?.dispose();
}

class _SweepClipper extends CustomClipper<Path> {
  _SweepClipper(this.geometry, this.position, this.lineStart, this.clock)
    : super(reclip: clock);
  final _SweepGeometry geometry;
  final Duration position;
  final Duration lineStart;
  final ValueListenable<Duration>? clock;

  @override
  Path getClip(Size size) {
    final path = Path();
    for (final item in geometry.boxes(size.width)) {
      final word = item.word;
      final progress = computeWordSweepProgress(
        wordStartMs: word.time.inMilliseconds,
        wordEndMs: (word.endTime ?? word.time).inMilliseconds,
        lineStartMs: lineStart.inMilliseconds,
        currentMs: (clock?.value ?? position).inMilliseconds,
      );
      if (progress <= 0) continue;
      final total = item.boxes.fold<double>(
        0,
        (sum, b) => sum + (b.right - b.left),
      );
      var remaining = total * progress;
      for (final box in item.boxes) {
        final width = (box.right - box.left).clamp(0.0, remaining).toDouble();
        if (width > 0) {
          final left = box.direction == TextDirection.rtl
              ? box.right - width
              : box.left;
          path.addRect(Rect.fromLTRB(left, box.top, left + width, box.bottom));
          remaining -= width;
        }
      }
    }
    return path;
  }

  @override
  bool shouldReclip(_SweepClipper oldClipper) =>
      oldClipper.geometry != geometry ||
      oldClipper.position != position ||
      oldClipper.lineStart != lineStart ||
      oldClipper.clock != clock;
}
