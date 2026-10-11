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
      beforeList: items.isEmpty
          ? null
          : Container(
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh.withOpacity(.55),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: scheme.outlineVariant),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  _BigAction(
                    icon: Icons.visibility_off_outlined,
                    label: '无视并退出此页面',
                    onTap: () => AppNav.openSection(MainSection.songs),
                  ),
                  _BigAction(
                    icon: Icons.notifications_off_outlined,
                    label: '无视并不要于标题栏提示此警告',
                    onTap: () {
                      settings.warnUnreadable = false;
                      AppNav.openSection(MainSection.songs);
                    },
                  ),
                  _BigAction(
                    icon: Icons.delete_sweep_outlined,
                    label: '移除全部无法读取的音轨（可能存在上述数据丢失情况）',
                    onTap: () => library.forget(items.map((e) => e.path)),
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
class _BigAction extends StatelessWidget {
  const _BigAction(
      {required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        child: Row(
          children: [
            Icon(icon, size: 26, color: scheme.primary),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: scheme.primary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
