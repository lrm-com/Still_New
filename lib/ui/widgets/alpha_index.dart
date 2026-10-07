import 'package:flutter/material.dart';

/// 原项目的字母表：`["#","A".."Z"]`
const List<String> kAlphaLetters = [
  '#', 'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M',
  'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z',
];

/// 右侧 A–Z 索引条：
/// * 点击 / 竖向拖动 → 跳到该字母分组
/// * 拖动时左侧浮出大号「气泡」显示当前字母（对齐原项目 trackAlphaBubble）
class AlphaIndexRail extends StatefulWidget {
  const AlphaIndexRail({
    super.key,
    required this.letters,
    required this.onSelect,
    this.activeLetter,
  });

  /// 当前列表里真实存在的分组标签（按顺序）
  final List<String> letters;
  final ValueChanged<String> onSelect;
  final String? activeLetter;

  @override
  State<AlphaIndexRail> createState() => _AlphaIndexRailState();
}

class _AlphaIndexRailState extends State<AlphaIndexRail> {
  String? _dragging;
  final GlobalKey _key = GlobalKey();

  void _pick(Offset globalPosition) {
    final box = _key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || widget.letters.isEmpty) return;
    final local = box.globalToLocal(globalPosition);
    final itemHeight = box.size.height / widget.letters.length;
    final index =
        (local.dy / itemHeight).floor().clamp(0, widget.letters.length - 1);
    final letter = widget.letters[index];
    if (letter == _dragging) return;
    setState(() => _dragging = letter);
    widget.onSelect(letter);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.letters.length < 2) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.centerRight,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => _pick(d.globalPosition),
            onVerticalDragStart: (d) => _pick(d.globalPosition),
            onVerticalDragUpdate: (d) => _pick(d.globalPosition),
            onVerticalDragEnd: (_) => setState(() => _dragging = null),
            onTapUp: (_) => setState(() => _dragging = null),
            onTapCancel: () => setState(() => _dragging = null),
            child: Container(
              key: _key,
              width: 26,
              alignment: Alignment.center,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final l in widget.letters)
                    Expanded(
                      child: Center(
                        child: Text(
                          l,
                          style: TextStyle(
                            fontSize: 10.5,
                            height: 1,
                            fontWeight: (l == (_dragging ?? widget.activeLetter))
                                ? FontWeight.w900
                                : FontWeight.w600,
                            color: (l == (_dragging ?? widget.activeLetter))
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),

          // 拖动气泡
          if (_dragging != null)
            Positioned(
              right: 34,
              child: Material(
                color: scheme.primary,
                shape: const CircleBorder(),
                elevation: 6,
                child: SizedBox(
                  width: 64,
                  height: 64,
                  child: Center(
                    child: Text(
                      _dragging!,
                      style: TextStyle(
                        fontSize: _dragging!.length > 2 ? 18 : 28,
                        fontWeight: FontWeight.w900,
                        color: scheme.onPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 字母选择器弹窗（原项目点索引按钮弹出的 4/7 列网格）
Future<void> showAlphaPicker(
  BuildContext context, {
  required List<String> letters,
  required ValueChanged<String> onSelect,
}) async {
  if (letters.isEmpty) return;
  await showDialog<void>(
    context: context,
    barrierColor: Colors.black38,
    builder: (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      return AlertDialog(
        contentPadding: const EdgeInsets.all(24),
        content: SizedBox(
          width: 640,
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            children: [
              for (final l in letters)
                SizedBox(
                  width: 76,
                  height: 56,
                  child: Material(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () {
                        Navigator.pop(ctx);
                        onSelect(l);
                      },
                      child: Center(
                        child: Text(l,
                            style: const TextStyle(
                                fontSize: 20, fontWeight: FontWeight.w900)),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}
