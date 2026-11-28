import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../audio/player_service.dart';
import '../../services/playlist_service.dart';
import '../../core/sorting.dart';
import '../widgets/cover_art.dart';
import '../widgets/track_list_page.dart';
import '../widgets/tooltip_semantics_boundary.dart';

class PlaylistPage extends StatelessWidget {
  const PlaylistPage({super.key, required this.playlist});
  final Playlist playlist;

  @override
  Widget build(BuildContext context) {
    final service = context.watch<PlaylistService>();
    final songs = service.songsOf(playlist);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: TrackListPage(
        title: playlist.name,
        songs: songs,

        // 歌单保持手动顺序 → 不分组；排序菜单改为"一次性重排"
        sortOverride: null,
        showTrackNumber: false,
        emptyIcon: Icons.queue_music_rounded,
        emptyText: '歌单还是空的',
        onRemoveFromPlaylist: (song) =>
            context.read<PlaylistService>().removeSong(playlist, song),
        subtitle: Row(
          children: [
            CoverArt(path: service.coverOf(playlist), size: 56, radius: 10),
            const SizedBox(width: 14),
            Text(
              '创建于 ${playlist.createdAt.year}-${playlist.createdAt.month.toString().padLeft(2, '0')}-${playlist.createdAt.day.toString().padLeft(2, '0')}'
              '  ·  可在列表中拖动排序',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: [
          // 原项目 playlist-detail 的 extraActions
          Builder(
            builder: (ctx) {
              final current = ctx.watch<PlayerService>().current;
              return TextButton(
                onPressed: current == null
                    ? null
                    : () {
                        service.addSongs(playlist, [current]);
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          SnackBar(content: Text('已添加《${current.title}》')),
                        );
                      },
                child: const Text('添加当前歌曲'),
              );
            },
          ),
          TooltipSemanticsBoundary(
            child: PopupMenuButton<SortField>(
              tooltip: '按字段重排歌单',
              icon: const Icon(Icons.sort_rounded),
              onSelected: (f) {
                final sorted = sortSongs(songs, SortSpec(f));
                service.reorderAll(
                  playlist,
                  sorted.map((e) => e.path).toList(),
                );
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: SortField.title, child: Text('按标题重排')),
                PopupMenuItem(value: SortField.artist, child: Text('按艺术家重排')),
                PopupMenuItem(value: SortField.album, child: Text('按专辑重排')),
                PopupMenuItem(
                  value: SortField.dateAdded,
                  child: Text('按添加时间重排'),
                ),
              ],
            ),
          ),
          TooltipSemanticsBoundary(
            child: IconButton(
              tooltip: '重命名',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => _rename(context, service),
            ),
          ),
          TooltipSemanticsBoundary(
            child: IconButton(
              tooltip: '删除歌单',
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: () {
                service.remove(playlist);
                Navigator.of(context).maybePop();
              },
            ),
          ),
        ],
      ),
    );
  }

  void _rename(BuildContext context, PlaylistService service) {
    final c = TextEditingController(text: playlist.name);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重命名歌单'),
        content: TextField(controller: c, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              service.rename(playlist, c.text.trim());
              Navigator.pop(ctx);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }
}
