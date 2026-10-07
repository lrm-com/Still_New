import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/library_service.dart';
import '../widgets/track_list_page.dart';

/// 不可读文件：扫描或播放时失败的条目，可重新检查 / 从音乐库移除
class UnreadablePage extends StatelessWidget {
  const UnreadablePage({super.key});

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryService>();
    final items = library.unreadableSongs
      ..sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));
    final theme = Theme.of(context);

    return TrackListPage(
      title: '不可读文件',
      songs: items,
      showBack: false,
      showPlayButtons: false,
      searchHint: '搜索路径 / 文件名',
      emptyIcon: Icons.verified_rounded,
      emptyText: '没有不可读的文件',
      subtitle: Text(
        '扫描失败、解码失败或文件已丢失的条目会出现在这里；移除不会删除磁盘文件',
        style: theme.textTheme.bodySmall
            ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
      ),
      actions: [
        IconButton(
          tooltip: '重新检查',
          icon: const Icon(Icons.refresh_rounded),
          onPressed: library.recheckUnreadable,
        ),
        IconButton(
          tooltip: '全部移除',
          icon: const Icon(Icons.delete_sweep_rounded),
          onPressed: items.isEmpty
              ? null
              : () => library.forget(items.map((e) => e.path)),
        ),
      ],
    );
  }
}
