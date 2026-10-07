import 'package:flutter/material.dart';

import '../../models/models.dart';
import '../nav.dart';
import '../widgets/track_list_page.dart';

/// 文件夹内容页：子文件夹入口 + 该目录下的歌曲（列表复用 [TrackListPage]）
class FolderPage extends StatelessWidget {
  const FolderPage({super.key, required this.node});
  final FolderNode node;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: TrackListPage(
        title: node.name,
        songs: node.songs,
        showBack: true,
        emptyIcon: Icons.folder_open_rounded,
        emptyText: '这个文件夹里没有直接包含歌曲',
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(node.path,
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
            if (node.children.isNotEmpty) ...[
              const SizedBox(height: 10),
              SizedBox(
                height: 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: node.children.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, i) {
                    final child = node.children[i];
                    return ActionChip(
                      avatar: const Icon(Icons.folder_outlined, size: 18),
                      label: Text('${child.name}  ${child.totalCount}'),
                      onPressed: () => AppNav.openFolder(child),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
