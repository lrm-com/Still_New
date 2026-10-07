import 'package:flutter/material.dart';

import '../../core/sorting.dart';

/// 排序按钮（标题栏右上角）。
/// 说明：「艺术家」排序会以 专辑年份(旧→新) → 专辑名 → 光盘/音轨 作为二级排序。
class SortButton extends StatelessWidget {
  const SortButton({
    super.key,
    required this.spec,
    required this.fields,
    required this.onChanged,
  });

  final SortSpec spec;
  final List<SortField> fields;
  final ValueChanged<SortSpec> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PopupMenuButton<Object>(
      tooltip: '排序方式',
      position: PopupMenuPosition.under,
      icon: const Icon(Icons.sort_rounded),
      onSelected: (value) {
        if (value is SortField) {
          onChanged(spec.copyWith(field: value));
        } else if (value is SortOrder) {
          onChanged(spec.copyWith(order: value));
        }
      },
      itemBuilder: (ctx) => [
        const PopupMenuItem(
          enabled: false,
          height: 34,
          child: Text('排序字段', style: TextStyle(fontSize: 12)),
        ),
        for (final f in fields)
          CheckedPopupMenuItem(
            value: f,
            checked: spec.field == f,
            child: Row(
              children: [
                Text(f.label),
                if (f == SortField.artist) ...[
                  const SizedBox(width: 8),
                  Tooltip(
                    message: '二级排序：专辑年份（旧 → 新）→ 专辑 → 音轨号',
                    child: Icon(Icons.info_outline,
                        size: 14, color: scheme.onSurfaceVariant),
                  ),
                ],
              ],
            ),
          ),
        const PopupMenuDivider(),
        CheckedPopupMenuItem(
          value: SortOrder.asc,
          checked: spec.order == SortOrder.asc,
          child: const Text('升序'),
        ),
        CheckedPopupMenuItem(
          value: SortOrder.desc,
          checked: spec.order == SortOrder.desc,
          child: const Text('降序'),
        ),
      ],
    );
  }
}
