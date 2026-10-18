import 'package:flutter/material.dart';

/// 原项目的字母表：`["#","A".."Z"]`
const List<String> kAlphaLetters = [
  '#', 'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M',
  'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z',
];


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
