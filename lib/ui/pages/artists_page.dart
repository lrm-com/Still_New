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
              ? const EmptyHint(icon: Icons.people_alt_outlined, text: '没有艺术家')
              : LayoutBuilder(
                  builder: (context, constraints) {
                    if (constraints.maxWidth < 1) {
                      return const SizedBox.shrink();
                    }
                    final pad = constraints.maxWidth < 600 ? 12.0 : 28.0;
                    return GridView.builder(
                      padding: EdgeInsets.fromLTRB(pad, 8, pad, 28),
                      // 原项目：横向卡片（左 64 方形封面 + 右名称与统计），不是圆形头像
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 420,
                            mainAxisExtent: 96,
                            crossAxisSpacing: 16,
                            mainAxisSpacing: 16,
                          ),
                      itemCount: artists.length,
                      itemBuilder: (ctx, i) {
                        final a = artists[i];
                        final scheme = Theme.of(context).colorScheme;
                        return Material(
                          color: scheme.surfaceContainerHigh.withOpacity(0.7),
                          borderRadius: BorderRadius.circular(14),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => AppNav.openArtist(a.name),
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Row(
                                children: [
                                  CoverArt(
                                    path: a.coverPath,
                                    size: 64,
                                    radius: 12,
                                    heroTag: artistCoverHeroTag(a.name),
                                  ),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          a.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 19,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          '${a.songs.length} 首歌曲 · ${a.albums.length} 张专辑',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: scheme.onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }
}
