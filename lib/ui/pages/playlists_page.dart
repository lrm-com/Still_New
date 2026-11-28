import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../widgets/tooltip_semantics_boundary.dart';

import '../../models/models.dart';
import '../../services/playlist_service.dart';
import '../nav.dart';
import '../widgets/cover_art.dart';
import 'page_header.dart';

/// 歌单网格页（对齐原项目 view === "playlists"）：
/// 卡片 = 最后一首歌封面 112 + 名称 + `N 首歌曲`，右上「新建歌单」圆钮，卡片右键菜单。
class PlaylistsPage extends StatelessWidget {
  const PlaylistsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final service = context.watch<PlaylistService>();
    final items = service.playlists;
    final scheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        PageHeader(
          title: '歌单',
          count: items.length,
          actions: [
            TooltipSemanticsBoundary(
              child: IconButton.outlined(
                tooltip: '新建歌单',
                color: scheme.primary,
                icon: const Icon(Icons.add_rounded),
                onPressed: () => _create(context, service),
              ),
            ),
          ],
        ),
        Expanded(
          child: items.isEmpty
              ? const EmptyHint(icon: Icons.queue_music_rounded, text: '还没有歌单')
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(28, 8, 28, 28),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 220,
                    mainAxisSpacing: 16,
                    crossAxisSpacing: 16,
                    childAspectRatio: 0.82,
                  ),
                  itemCount: items.length,
                  itemBuilder: (ctx, i) {
                    final pl = items[i];
                    return _PlaylistCard(
                      playlist: pl,
                      cover: service.coverOf(pl),
                      onTap: () => AppNav.openPlaylist(pl),
                      onContext: (pos) => _menu(ctx, pos, pl, service),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Future<void> _create(BuildContext context, PlaylistService service) async {
    final name = await _askName(context, '新建歌单', '新建歌单');
    if (name != null) service.create(name);
  }

  Future<void> _menu(
    BuildContext context,
    Offset pos,
    Playlist pl,
    PlaylistService service,
  ) async {
    final scheme = Theme.of(context).colorScheme;
    final box = Overlay.of(context).context.findRenderObject() as RenderBox;
    final value = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        pos.dx,
        pos.dy,
        box.size.width - pos.dx,
        0,
      ),
      constraints: const BoxConstraints(minWidth: 200),
      items: [
        PopupMenuItem(
          enabled: false,
          height: 32,
          child: Text(
            pl.name,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'rename', child: Text('重命名歌单')),
        PopupMenuItem(
          value: 'delete',
          child: Text('删除歌单', style: TextStyle(color: scheme.error)),
        ),
      ],
    );
    if (value == 'delete') {
      service.remove(pl);
    } else if (value == 'rename' && context.mounted) {
      final name = await _askName(context, '重命名歌单', pl.name);
      if (name != null) service.rename(pl, name);
    }
  }

  Future<String?> _askName(
    BuildContext context,
    String title,
    String initial,
  ) async {
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '歌单名称'),
          onSubmitted: (v) => Navigator.of(ctx).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    final name = result?.trim();
    return (name == null || name.isEmpty) ? null : name;
  }
}

class _PlaylistCard extends StatelessWidget {
  const _PlaylistCard({
    required this.playlist,
    required this.cover,
    required this.onTap,
    required this.onContext,
  });

  final Playlist playlist;
  final String? cover;
  final VoidCallback onTap;
  final void Function(Offset position) onContext;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onSecondaryTapDown: (d) => onContext(d.globalPosition),
      child: Material(
        color: scheme.surfaceContainerHigh.withOpacity(.7),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(child: CoverArt(path: cover, size: 112, radius: 12)),
                const Spacer(),
                Text(
                  playlist.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${playlist.songPaths.length} 首歌曲',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
