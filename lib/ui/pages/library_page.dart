import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/library_service.dart';
import '../../services/settings_service.dart';
import '../nav.dart';
import '../widgets/song_tile.dart' show formatDuration;
import 'page_header.dart';

/// 音乐库页 —— 严格对齐原项目 `view === "library"`：
/// 页头（标题 + 歌曲数）/ 虚线拖放框 / 一张卡片里的 5 列统计 + 刷新文字按钮 /
/// 「查看无法读取的音轨」行（仅在有时出现）/「在标题栏显示无法读取音轨警告」行。
/// 原项目没有「添加文件夹」按钮、没有歌单管理区、没有最近添加区。
class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key});

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryService>();
    final settings = context.watch<SettingsService>();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final total =
        library.songs.fold(Duration.zero, (acc, s) => acc + s.duration);

    return Column(
      children: [
        PageHeader(title: '音乐库', count: library.songCount),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(32, 8, 32, 28),
            children: [
              // 拖放导入框（原项目同文案）。原项目只能拖放，这里额外允许点击选择文件夹，
              // 否则在禁用拖放的环境下无法导入音乐。
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () async {
                  final dir = await FilePicker.platform.getDirectoryPath();
                  if (dir != null) await library.addFolder(dir);
                },
                child: Container(
                  margin: const EdgeInsets.only(bottom: 16),
                  padding: const EdgeInsets.symmetric(vertical: 34),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: Text('拖放文件或文件夹到此处可自动识别',
                      style: TextStyle(color: scheme.onSurfaceVariant)),
                ),
              ),

              // 统计卡片：5 列（歌曲 / 艺术家 / 专辑 / 文件夹 / 总时长）+ 刷新
              Container(
                margin: const EdgeInsets.only(bottom: 16),
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final stat in [
                          ('歌曲', '${library.songCount}'),
                          ('艺术家', '${library.artists.length}'),
                          ('专辑', '${library.albums.length}'),
                          ('文件夹', '${library.folders.length}'),
                          ('总时长', formatDuration(total)),
                        ])
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(stat.$1,
                                    style: TextStyle(
                                        fontSize: 13,
                                        color: scheme.onSurfaceVariant)),
                                const SizedBox(height: 2),
                                Text(stat.$2,
                                    style: theme.textTheme.headlineSmall
                                        ?.copyWith(fontWeight: FontWeight.w800)),
                              ],
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    InkWell(
                      onTap: library.scanning ? null : library.rescan,
                      child: Text(
                        library.scanning ? '正在刷新...' : '刷新音乐库',
                        style: TextStyle(
                          fontSize: 13,
                          color: library.scanning
                              ? scheme.primary.withValues(alpha: 0.55)
                              : scheme.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // 无法读取的音轨入口（仅在存在时出现）
              if (library.unreadableSongs.isNotEmpty)
                _LibraryRow(
                  label: '查看无法读取的音轨',
                  onTap: AppNav.openUnreadable,
                  trailing: Text('${library.unreadableSongs.length}',
                      style: TextStyle(color: scheme.onSurfaceVariant)),
                ),

              // 标题栏警告开关（原项目是整行 + 复选框）
              _LibraryRow(
                label: '在标题栏显示无法读取音轨警告',
                onTap: () => settings.warnUnreadable = !settings.warnUnreadable,
                trailing: Checkbox(
                  value: settings.warnUnreadable,
                  onChanged: (v) => settings.warnUnreadable = v ?? false,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LibraryRow extends StatelessWidget {
  const _LibraryRow({required this.label, required this.trailing, this.onTap});
  final String label;
  final Widget trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
            child: Row(
              children: [
                Expanded(child: Text(label)),
                trailing,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
