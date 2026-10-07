import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/search.dart';
import '../../core/sorting.dart';
import '../../services/library_service.dart';
import '../../services/settings_service.dart';
import '../nav.dart';
import '../widgets/cover_art.dart';
import '../widgets/search_field.dart';
import '../widgets/sort_button.dart';
import 'page_header.dart';

class ArtistsPage extends StatefulWidget {
  const ArtistsPage({super.key});

  @override
  State<ArtistsPage> createState() => _ArtistsPageState();
}

class _ArtistsPageState extends State<ArtistsPage> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryService>();
    final settings = context.watch<SettingsService>();
    var artists = sortArtists(library.artists, settings.artistSort);
    if (_query.trim().isNotEmpty) {
      artists = artists
          .where((a) => matchesPinyinSearch([a.name], _query))
          .toList();
    }

    return Column(
      children: [
        PageHeader(
          title: '艺术家',
          count: artists.length,
          actions: [
            SearchField(
              width: 260,
              hintText: '搜索艺术家（支持拼音、首字母）',
              onChanged: (v) => setState(() => _query = v),
            ),
            const SizedBox(width: 4),
            SortButton(
              spec: settings.artistSort,
              fields: const [SortField.title, SortField.duration],
              onChanged: (s) => settings.artistSort = s,
            ),
          ],
        ),
        Expanded(
          child: artists.isEmpty
              ? const EmptyHint(icon: Icons.mic_none_rounded, text: '没有艺术家')
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(28, 8, 28, 28),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 190,
                    childAspectRatio: 0.82,
                    crossAxisSpacing: 16,
                    mainAxisSpacing: 18,
                  ),
                  itemCount: artists.length,
                  itemBuilder: (ctx, i) {
                    final a = artists[i];
                    return InkWell(
                      borderRadius: BorderRadius.circular(100),
                      onTap: () => AppNav.openArtist(a.name),
                      child: Column(
                        children: [
                          Expanded(
                            child: LayoutBuilder(
                              builder: (_, c) => ClipOval(
                                child: CoverArt(
                                  path: a.coverPath,
                                  size: c.maxWidth,
                                  radius: c.maxWidth,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(a.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700)),
                          Text('${a.songs.length} 首 · ${a.albums.length} 张专辑',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant)),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
