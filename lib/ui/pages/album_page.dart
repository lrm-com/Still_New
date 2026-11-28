import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../services/library_service.dart';
import '../nav.dart';
import '../widgets/cover_art.dart';
import '../widgets/song_tile.dart' show formatDuration;
import '../widgets/track_list_page.dart';
import 'page_header.dart';

/// 专辑详情（参照图④）：
/// 封面 + 专辑名 + 歌曲数 / 时长 / 年份 + 列表循环·随机播放 +
/// 带音轨号的歌曲列表（多光盘自动按「光盘 N」分组）+ 专辑涉及的艺术家（可跳转）。
///
/// 列表部分复用 [TrackListPage]（搜索 / 多选 / 批量操作 / 拖动滚动条都跟歌曲页一致）。
class AlbumPage extends StatelessWidget {
  const AlbumPage({super.key, required this.albumKey, this.coverHeroTag});
  final String albumKey;
  final Object? coverHeroTag;

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryService>();
    final album = library.albumByKey(albumKey);
    final theme = Theme.of(context);
    final player = context.read<PlayerService>();

    if (album == null) {
      return const Scaffold(
        body: EmptyHint(icon: Icons.album_outlined, text: '专辑不存在'),
      );
    }

    final songs = album.orderedSongs;
    final multiDisc = album.discs.length > 1;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: TrackListPage(
        title: '曲目',
        songs: songs,
        showTrackNumber: true,
        showAlphaRail: false,
        showSortButton: false,
        showPlayButtons: false,
        searchHint: '在本专辑中搜索',
        emptyIcon: Icons.album_outlined,
        emptyText: '这张专辑还没有歌曲',
        sectionLabelBuilder: multiDisc ? (s) => '光盘 ${s.discNumber}' : null,
        heroAlbumFromSong: false,
        leadingHeader: Padding(
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 专辑封面降低占比，避免宽屏下压过标题与曲目信息。
                    LayoutBuilder(
                      builder: (ctx, c) {
                        final size = (c.maxWidth * 0.24)
                            .clamp(148.0, 240.0)
                            .toDouble();
                        return CoverArt(
                          path: album.coverPath,
                          size: size,
                          radius: 16,
                          elevation: 4,
                          heroTag: coverHeroTag ?? albumCoverHeroTag(album.key),
                        );
                      },
                    ),
                    const SizedBox(width: 22),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 6),
                          Text(
                            album.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.headlineMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 8),
                          // 原项目：标题下方一行 `年份 X`，再接艺术家胶囊
                          Text(
                            '年份 ${album.year?.toString() ?? '—'}'
                            '  ·  ${album.songs.length} 首'
                            '  ·  ${formatDuration(album.duration)}',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 14),
                          // 专辑所涉及的艺术家（圆角胶囊，点击跳转艺术家页）
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final a in album.allArtists)
                                _ArtistPill(
                                  name: a,
                                  onTap: () => AppNav.openArtist(a),
                                ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          // 原项目：「顺序播放 / 随机播放」描边小按钮
                          Row(
                            children: [
                              OutlinedButton(
                                onPressed: () {
                                  player.setMode(PlayMode.sequential);
                                  player.playQueue(songs);
                                },
                                child: const Text('顺序播放'),
                              ),
                              const SizedBox(width: 10),
                              OutlinedButton(
                                onPressed: () =>
                                    player.playQueue(songs, shuffle: true),
                                child: const Text('随机播放'),
                              ),
                            ],
                          ),
                        ],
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
  }
}

class _ArtistPill extends StatelessWidget {
  const _ArtistPill({required this.name, required this.onTap});
  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest.withOpacity(.75),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Text(name, style: const TextStyle(fontSize: 13)),
        ),
      ),
    );
  }
}
