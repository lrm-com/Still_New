import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/library_service.dart';
import '../../services/settings_service.dart';
import '../nav.dart';
import '../shell.dart';
import '../widgets/track_list_page.dart';

/// 不可读音轨页（对齐原项目 view === "unreadable"）：
/// 列表上方三行大按钮（无视并退出 / 无视且不再提示 / 移除全部），
/// 右上角额外操作「返回音乐库」。
class UnreadablePage extends StatelessWidget {
  const UnreadablePage({super.key});

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryService>();
    final settings = context.read<SettingsService>();
    final items = library.unreadableSongs
      ..sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return TrackListPage(
      title: '无法读取的音轨',
      songs: items,
      showBack: false,
      showPlayButtons: false,
      searchHint: '搜索路径 / 文件名',
      emptyIcon: Icons.verified_rounded,
      emptyText: '没有无法读取的音轨',
      subtitle: Text(
        '扫描失败、解码失败或文件已丢失的条目会出现在这里；移除不会删除磁盘文件',
        style: theme.textTheme.bodySmall
            ?.copyWith(color: scheme.onSurfaceVariant),
      ),
      // 原项目这块是常驻的（即使列表为空也在）
      beforeList: Container(
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh.withOpacity(.55),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: scheme.outlineVariant),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  // 原项目三行用的是同一枚「眼睛划掉」图标 + 一枚「铅笔」图标
                  _BigAction(
                    icon: Icons.visibility_off_outlined,
                    label: '无视并退出此页面',
                    onTap: () => AppNav.openSection(MainSection.songs),
                  ),
                  _BigAction(
                    icon: Icons.visibility_off_outlined,
                    label: '无视并不要于标题栏提示此警告',
                    onTap: () {
                      settings.warnUnreadable = false;
                      AppNav.openSection(MainSection.songs);
                    },
                  ),
                  _BigAction(
                    icon: Icons.edit_outlined,
                    label: '移除全部无法读取的音轨（可能存在上述数据丢失情况）',
                    enabled: items.isNotEmpty,
                    onTap: () async {
                      final ok = await _confirmRemoveAll(context, items.length);
                      if (ok) library.forget(items.map((e) => e.path));
                    },
                  ),
                ],
              ),
            ),
      actions: [
        OutlinedButton(
          onPressed: () => AppNav.openSection(MainSection.library),
          style: OutlinedButton.styleFrom(
            foregroundColor: scheme.primary,
            side: BorderSide(color: scheme.outlineVariant),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          child: const Text('返回音乐库'),
        ),
        const SizedBox(width: 6),
        IconButton(
          tooltip: '重新检查',
          icon: const Icon(Icons.refresh_rounded),
          onPressed: library.recheckUnreadable,
        ),
      ],
    );
  }
}

/// 原项目的整行大按钮：7×7 线性图标 + 18px 粗体强调色文字
/// 移除全部是破坏性操作，原项目直接执行，这里加一道确认（不删磁盘文件）
Future<bool> _confirmRemoveAll(BuildContext context, int count) async {
  final scheme = Theme.of(context).colorScheme;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('移除全部无法读取的音轨？'),
      content: Text('将从音乐库中移除 $count 首无法读取的音轨。\n'
          '只是从索引里去掉，磁盘上的文件不会被删除。'),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: scheme.error),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('移除'),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// 原项目的整行大按钮：`px-6 py-4 text-lg font-bold text-accent-strong`
/// （7×7 线性图标 + 18px 粗体强调色文字 + hover 变底色）
class _BigAction extends StatelessWidget {
  const _BigAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.enabled = true,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = enabled ? scheme.primary : scheme.onSurfaceVariant.withOpacity(.45);
    return InkWell(
      onTap: enabled ? onTap : null,
      hoverColor: scheme.surfaceContainerHighest.withOpacity(.6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        child: Row(
          children: [
            Icon(icon, size: 28, color: color),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
