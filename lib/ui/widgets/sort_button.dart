import 'package:flutter/material.dart';

import '../../core/sorting.dart';
import 'tooltip_semantics_boundary.dart';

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
    return TooltipSemanticsBoundary(
      child: PopupMenuButton<Object>(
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
                  const Spacer(),
                  Text(
                    sortHotkeyOf(fields, f),
                    style: TextStyle(
                      fontSize: 11,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (f == SortField.artist) ...[
                    TooltipSemanticsBoundary(
                      child: Tooltip(
                        message: '二级排序：专辑年份（旧 → 新）→ 专辑 → 音轨号',
                        child: Icon(
                          Icons.info_outline,
                          size: 14,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          const PopupMenuDivider(),
          CheckedPopupMenuItem(
            value: SortOrder.asc,
            checked: spec.order == SortOrder.asc,
            child: Row(
              children: [
                const Text('升序'),
                const Spacer(),
                Text(
                  'Ctrl+↑',
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          CheckedPopupMenuItem(
            value: SortOrder.desc,
            checked: spec.order == SortOrder.desc,
            child: Row(
              children: [
                const Text('降序'),
                const Spacer(),
                Text(
                  'Ctrl+↓',
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 排序字段的快捷键提示（Alt+1 … Alt+8，对齐原项目）
String sortHotkeyOf(List<SortField> fields, SortField field) {
  final index = fields.indexOf(field);
  return index >= 0 && index < 9 ? 'Alt+${index + 1}' : '';
}
