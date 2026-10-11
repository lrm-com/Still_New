import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/library_service.dart';
import '../../services/playlist_service.dart';
import '../nav.dart';
import '../shell.dart';
import '../../services/settings_service.dart';
import '../widgets/cover_art.dart';
import '../widgets/song_tile.dart' show formatDuration;
import 'page_header.dart';

/// 音乐库概览：统计信息 + 最近添加 + 歌单管理
class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key});

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryService>();
    final playlists = context.watch<PlaylistService>();
    final theme = Theme.of(context);

    final recent = [...library.songs]
      ..sort((a, b) => b.dateAdded.compareTo(a.dateAdded));

    return Column(
      children: [
        PageHeader(
          title: '音乐库',
          actions: [
            IconButton(
              tooltip: '添加文件夹',
              icon: const Icon(Icons.create_new_folder_outlined),
              onPressed: () async {
                final dir = await FilePicker.platform.getDirectoryPath();
                if (dir != null) await library.addFolder(dir);
              },
            ),
            IconButton(
                tooltip: '重新扫描',
                icon: const Icon(Icons.refresh_rounded),
                onPressed: library.rescan),
          ],
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(32, 8, 32, 28),
            children: [
              // 拖放导入提示（原项目音乐库页同款虚线框）
              Container(
                margin: const EdgeInsets.only(bottom: 18),
                padding: const EdgeInsets.symmetric(vertical: 34),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: theme.colorScheme.outlineVariant,
                    style: BorderStyle.solid,
                  ),
                ),
                child: Text('拖放文件或文件夹到此处可自动识别',
                    style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
              ),
              // 原项目：一排 5 个统计（歌曲 / 艺术家 / 专辑 / 文件夹 / 总时长）
              Row(
                children: [
                  for (final card in [
                    ('歌曲', '${library.songCount}', Icons.music_note_rounded),
                    ('艺术家', '${library.artists.length}', Icons.mic_rounded),
                    ('专辑', '${library.albums.length}', Icons.album_rounded),
                    ('文件夹', '${library.folders.length}', Icons.folder_rounded),
                    (
                      '总时长',
                      formatDuration(library.songs
                          .fold(Duration.zero, (acc, s) => acc + s.duration)),
                      Icons.schedule_rounded
                    ),
                  ])
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(right: 14),
                        child: _StatCard(
                            label: card.$1, value: card.$2, icon: card.$3),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: Text(library.scanning ? '正在刷新…' : '刷新音乐库'),
                    onPressed: library.scanning ? null : library.rescan,
                  ),
                  const SizedBox(width: 8),
                  if (library.unreadableSongs.isNotEmpty)
                    TextButton.icon(
                      icon: const Icon(Icons.report_gmailerrorred_rounded,
                          size: 18),
                      label: Text(
                          '查看无法读取的音轨（${library.unreadableSongs.length}）'),
                      onPressed: AppNav.openUnreadable,
                    ),
                  const SizedBox(width: 8),
                  // 曲风 / 全部歌单：侧栏对齐原项目后挪到这里
                  TextButton.icon(
                    icon: const Icon(Icons.graphic_eq_rounded, size: 18),
                    label: const Text('按曲风浏览'),
                    onPressed: () => AppNav.openSection(MainSection.genres),
                  ),
                  const SizedBox(width: 8),
                  TextButton.icon(
                    icon: const Icon(Icons.queue_music_rounded, size: 18),
                    label: const Text('全部歌单'),
                    onPressed: () => AppNav.openSection(MainSection.playlists),
                  ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('在标题栏显示无法读取音轨警告'),
                value: context.watch<SettingsService>().warnUnreadable,
                onChanged: (v) =>
                    context.read<SettingsService>().warnUnreadable = v,
              ),
              const SizedBox(height: 28),
              Text('歌单管理',
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              Wrap(
                spacing: 16,
                runSpacing: 16,
                children: [
                  for (final pl in playlists.playlists)
                    SizedBox(
                      width: 170,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => AppNav.openPlaylist(pl),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            CoverArt(
                                path: playlists.coverOf(pl), size: 170, radius: 12),
                            const SizedBox(height: 8),
                            Text(pl.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w600)),
                            Text('${pl.songPaths.length} 首',
                                style: TextStyle(
                                    fontSize: 12,
                                    color: theme.colorScheme.onSurfaceVariant)),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 28),
              Text('最近添加',
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              SizedBox(
                height: 190,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: recent.take(20).length,
                  separatorBuilder: (_, __) => const SizedBox(width: 16),
                  itemBuilder: (_, i) {
                    final s = recent[i];
                    return SizedBox(
                      width: 140,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CoverArt(path: s.coverPath, size: 140, radius: 10),
                          const SizedBox(height: 8),
                          Text(s.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text(s.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 12,
                                  color: theme.colorScheme.onSurfaceVariant)),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({required this.label, required this.value, required this.icon});
  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: scheme.primary),
          const SizedBox(height: 10),
          Text(value,
              style: Theme.of(context)
                  .textTheme
                  .headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w800)),
          Text(label, style: TextStyle(color: scheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}
