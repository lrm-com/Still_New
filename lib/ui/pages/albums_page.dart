import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/search.dart';
import '../../core/sorting.dart';
import '../../models/models.dart';
import '../../services/library_service.dart';
import '../../services/settings_service.dart';
import '../nav.dart';
import '../widgets/cover_art.dart';
import '../widgets/search_field.dart';
import '../widgets/sort_button.dart';
import 'page_header.dart';

class AlbumsPage extends StatefulWidget {
  const AlbumsPage({super.key});

  @override
  State<AlbumsPage> createState() => _AlbumsPageState();
}

class _AlbumsPageState extends State<AlbumsPage> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryService>();
    final settings = context.watch<SettingsService>();
    var albums = sortAlbums(library.albums, settings.albumSort);
    if (_query.trim().isNotEmpty) {
      albums = albums
          .where(
            (a) => matchesPinyinSearch([
              a.name,
              a.allArtists.join(' '),
              a.year,
            ], _query),
          )
          .toList();
    }

    return Column(
      children: [
        PageHeader(
          title: '专辑',
          count: albums.length,
          actions: [
            SearchField(
              width: 260,
              hintText: '搜索专辑 / 艺术家 / 年份',
              onChanged: (v) => setState(() => _query = v),
            ),
            const SizedBox(width: 4),
            SortButton(
              spec: settings.albumSort,
              fields: const [
                SortField.title,
                SortField.artist,
                SortField.year,
                SortField.duration,
              ],
              onChanged: (s) => settings.albumSort = s,
            ),
          ],
        ),
        Expanded(
          child: albums.isEmpty
              ? const EmptyHint(icon: Icons.album_outlined, text: '没有专辑')
              : AlbumGrid(albums: albums),
        ),
      ],
    );
  }
}

class AlbumGrid extends StatelessWidget {
  const AlbumGrid({super.key, required this.albums, this.padding});

  final List<Album> albums;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      padding: padding ?? const EdgeInsets.fromLTRB(28, 8, 28, 28),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 260,
        childAspectRatio: 0.78,
        crossAxisSpacing: 18,
        mainAxisSpacing: 20,
      ),
      itemCount: albums.length,
      itemBuilder: (ctx, i) => AlbumCard(album: albums[i]),
    );
  }
}

class AlbumCard extends StatefulWidget {
  const AlbumCard({super.key, required this.album});
  final Album album;

  @override
  State<AlbumCard> createState() => _AlbumCardState();
}

class _AlbumCardState extends State<AlbumCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final a = widget.album;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: () => AppNav.openAlbum(a.key),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: AnimatedScale(
                duration: const Duration(milliseconds: 180),
                scale: _hover ? 1.03 : 1,
                child: LayoutBuilder(
                  builder: (_, c) => CoverArt(
                    path: a.coverPath,
                    size: c.maxWidth,
                    radius: 12,
                    elevation: _hover ? 4 : 1,
                    heroTag: albumCoverHeroTag(a.key),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              a.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              // 原项目卡片副标题：`年份 · N 首`
              a.year != null
                  ? '${a.year} · ${a.songs.length} 首'
                  : '${a.songs.length} 首',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
