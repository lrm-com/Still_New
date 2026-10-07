import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/sorting.dart';
import '../../services/library_service.dart';
import '../../services/settings_service.dart';
import '../widgets/cover_art.dart';
import '../widgets/track_list_page.dart';
import 'page_header.dart';

/// 曲风（流派）列表 —— 原项目的第五个浏览维度。
/// 点进去是一个标准歌曲列表页（和歌曲页同一套组件）。
class GenresPage extends StatelessWidget {
  const GenresPage({super.key});

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryService>();
    final theme = Theme.of(context);
    final genres = library.genres;

    if (genres.isEmpty) {
      return const EmptyHint(
          icon: Icons.graphic_eq_rounded, text: '还没有扫描到带流派标签的歌曲');
    }

    return Column(
      children: [
        PageHeader(title: '曲风', count: genres.length),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            itemCount: genres.length,
            separatorBuilder: (_, __) => const SizedBox(height: 6),
            itemBuilder: (_, i) {
              final entry = genres.entries.elementAt(i);
              final cover = entry.value
                  .map((e) => e.coverPath)
                  .firstWhere((e) => e != null, orElse: () => null);
              return Material(
                color: theme.colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => GenrePage(genre: entry.key),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        CoverArt(path: cover, size: 52, radius: 10),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Text(entry.key,
                              style: theme.textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700)),
                        ),
                        Text('${entry.value.length} 首',
                            style: TextStyle(
                                color: theme.colorScheme.onSurfaceVariant)),
                        const SizedBox(width: 8),
                        const Icon(Icons.chevron_right_rounded),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// 单个曲风的歌曲列表（复用 TrackListPage）
class GenrePage extends StatelessWidget {
  const GenrePage({super.key, required this.genre});
  final String genre;

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryService>();
    final settings = context.watch<SettingsService>();
    final songs = sortSongs(library.songsOfGenre(genre), settings.songSort,
        albumYears: library.albumYears);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: TrackListPage(
        title: genre,
        songs: songs,
        showBack: true,
        sortSpec: settings.songSort,
        onSortChanged: (s) => settings.songSort = s,
        emptyIcon: Icons.graphic_eq_rounded,
        emptyText: '这个曲风下还没有歌曲',
      ),
    );
  }
}
