import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../core/sorting.dart';
import '../../models/models.dart';
import '../../services/library_service.dart';
import '../widgets/cover_art.dart';
import '../widgets/song_tile.dart';
import '../widgets/track_list_page.dart';
import 'albums_page.dart';
import 'page_header.dart';

/// 艺术家页面（参照图②③）：头像 + 名称 + 主页 / 歌曲 / 专辑 三个标签页
class ArtistPage extends StatefulWidget {
  const ArtistPage({super.key, required this.artistName});
  final String artistName;

  @override
  State<ArtistPage> createState() => _ArtistPageState();
}

class _ArtistPageState extends State<ArtistPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tab = TabController(length: 3, vsync: this);

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryService>();
    final artist = library.artistByName(widget.artistName);
    final theme = Theme.of(context);
    final player = context.read<PlayerService>();

    if (artist == null) {
      return const Scaffold(
          body: EmptyHint(icon: Icons.person_off_outlined, text: '艺术家不存在'));
    }

    // 艺术家歌曲：按专辑年份（旧→新）→ 专辑 → 音轨号 排序
    final songs = sortSongs(
      artist.songs,
      const SortSpec(SortField.artist),
      albumYears: library.albumYears,
    );

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
                const Spacer(),
                IconButton(
                    tooltip: '全部播放',
                    icon: const Icon(Icons.play_circle_outline_rounded),
                    onPressed: () => player.playQueue(songs)),
                IconButton(
                    tooltip: '随机播放',
                    icon: const Icon(Icons.shuffle_rounded),
                    onPressed: () => player.playQueue(songs, shuffle: true)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(42, 6, 42, 0),
            child: Row(
              children: [
                // 原项目用的是圆角方形大封面（最新单曲封面），不是圆形头像
                CoverArt(path: artist.coverPath, size: 180, radius: 18),
                const SizedBox(width: 34),
                Expanded(
                  child: Text(artist.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.displaySmall
                          ?.copyWith(fontWeight: FontWeight.w800)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 30),
              child: TabBar(
                controller: _tab,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                dividerColor: Colors.transparent,
                tabs: [
                  const Tab(text: '主页'),
                  Tab(text: '歌曲 ${artist.songs.length}'),
                  Tab(text: '专辑 ${artist.albums.length}'),
                ],
              ),
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _tab,
              children: [
                _Home(artist: artist, songs: songs),
                _Songs(songs: songs),
                AlbumGrid(albums: artist.albums),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Home extends StatelessWidget {
  const _Home({required this.artist, required this.songs});
  final Artist artist;
  final List<Song> songs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final top = songs.take(5).toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(32, 16, 32, 28),
      children: [
        Text('热门歌曲',
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        for (final s in top) SongTile(song: s, context_: songs),
        const SizedBox(height: 24),
        Text('专辑',
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        SizedBox(
          height: 230,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: artist.albums.length,
            separatorBuilder: (_, __) => const SizedBox(width: 18),
            itemBuilder: (_, i) =>
                SizedBox(width: 170, child: AlbumCard(album: artist.albums[i])),
          ),
        ),
      ],
    );
  }
}

class _Songs extends StatelessWidget {
  const _Songs({required this.songs});
  final List<Song> songs;

  @override
  Widget build(BuildContext context) {
    // 复用歌曲页同一套列表组件：搜索 / 多选 / 批量操作 / 拖动滚动条全部一致；
    // 分组标签改成「专辑 · 年份」（歌曲已按专辑年份 旧→新 排好）
    return TrackListPage(
      title: '歌曲',
      songs: songs,
      showTrackNumber: true,
      showAlphaRail: false,
      showSortButton: false,
      showPlayButtons: false,
      searchHint: '在该艺术家的歌曲中搜索',
      emptyIcon: Icons.person_off_outlined,
      emptyText: '这位艺术家还没有歌曲',
      sectionLabelBuilder: (s) =>
          s.year != null ? '${s.album}  ·  ${s.year}' : s.album,
    );
  }
}
