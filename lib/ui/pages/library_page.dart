import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/library_service.dart';
import '../../services/playlist_service.dart';
import '../nav.dart';
import '../widgets/cover_art.dart';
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
              Wrap(
                spacing: 16,
                runSpacing: 16,
                children: [
                  _StatCard(label: '歌曲', value: '${library.songCount}', icon: Icons.music_note_rounded),
                  _StatCard(label: '专辑', value: '${library.albums.length}', icon: Icons.album_rounded),
                  _StatCard(label: '艺术家', value: '${library.artists.length}', icon: Icons.mic_rounded),
                  _StatCard(label: '文件夹', value: '${library.folders.length}', icon: Icons.folder_rounded),
                  _StatCard(label: '歌单', value: '${playlists.playlists.length}', icon: Icons.queue_music_rounded),
                ],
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
      width: 170,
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
