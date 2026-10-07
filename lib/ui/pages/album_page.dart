import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../models/models.dart';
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
  const AlbumPage({super.key, required this.albumKey});
  final String albumKey;

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryService>();
    final album = library.albumByKey(albumKey);
    final theme = Theme.of(context);
    final player = context.read<PlayerService>();

    if (album == null) {
      return const Scaffold(
          body: EmptyHint(icon: Icons.album_outlined, text: '专辑不存在'));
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
        sectionLabelBuilder:
            multiDisc ? (s) => '光盘 ${s.discNumber}' : null,
        leadingHeader: Padding(
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back_rounded),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  const Spacer(),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CoverArt(
                        path: album.coverPath,
                        size: 180,
                        radius: 14,
                        elevation: 4),
                    const SizedBox(width: 30),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 6),
                          Text(album.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.headlineMedium
                                  ?.copyWith(fontWeight: FontWeight.w800)),
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              _Stat(value: '${album.songs.length}', label: '歌曲'),
                              const SizedBox(width: 28),
                              _Stat(
                                  value: formatDuration(album.duration),
                                  label: '时长'),
                              const SizedBox(width: 28),
                              _Stat(
                                  value: album.year?.toString() ?? '—',
                                  label: '年份'),
                            ],
                          ),
                          const SizedBox(height: 14),
                          // 专辑所涉及的艺术家（点击跳转艺术家页）
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final a in album.allArtists)
                                ActionChip(
                                  avatar:
                                      const Icon(Icons.person_outline, size: 16),
                                  label: Text(a),
                                  onPressed: () => AppNav.openArtist(a),
                                ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              FilledButton.tonalIcon(
                                icon: const Icon(Icons.repeat_rounded, size: 18),
                                label: const Text('列表循环'),
                                onPressed: () {
                                  player.setMode(PlayMode.listLoop);
                                  player.playQueue(songs);
                                },
                              ),
                              const SizedBox(width: 12),
                              FilledButton.tonalIcon(
                                icon:
                                    const Icon(Icons.shuffle_rounded, size: 18),
                                label: const Text('随机播放'),
                                onPressed: () =>
                                    player.playQueue(songs, shuffle: true),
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

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value,
            style: theme.textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w700)),
        Text(label,
            style: theme.textTheme.labelSmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ],
    );
  }
}
