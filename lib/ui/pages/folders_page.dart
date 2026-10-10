import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../services/library_service.dart';
import '../nav.dart';
import 'page_header.dart';

/// 文件夹列表（参照图⑤）
class FoldersPage extends StatelessWidget {
  const FoldersPage({super.key});

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryService>();
    final roots = library.folderRoots;
    final scheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        PageHeader(
          title: '文件夹',
          actions: [
            IconButton(
              tooltip: '添加文件夹',
              icon: const Icon(Icons.create_new_folder_outlined),
              onPressed: () async {
                final dir = await FilePicker.platform.getDirectoryPath();
                if (dir != null) await library.addFolder(dir);
              },
            ),
            IconButton(
              tooltip: '重新扫描',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: library.rescan,
            ),
          ],
        ),
        Expanded(
          child: roots.isEmpty
              ? EmptyHint(
                  icon: Icons.folder_open_rounded,
                  text: '还没有添加音乐文件夹',
                  action: FilledButton.icon(
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('添加文件夹'),
                    onPressed: () async {
                      final dir = await FilePicker.platform.getDirectoryPath();
                      if (dir != null) await library.addFolder(dir);
                    },
                  ),
                )
              : Builder(builder: (ctx) {
                  // 原项目是整棵树递归展开（子目录按层级缩进），不是只列根目录
                  final flat = <({FolderNode node, int depth})>[];
                  void walk(FolderNode n, int depth) {
                    flat.add((node: n, depth: depth));
                    for (final c in n.children) {
                      walk(c, depth + 1);
                    }
                  }

                  for (final r in roots) {
                    walk(r, 0);
                  }
                  return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(32, 8, 32, 28),
                  itemCount: flat.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (ctx, i) {
                    final node = flat[i].node;
                    final indent = (flat[i].depth * 36).clamp(0, 180).toDouble();
                    return Padding(
                      padding: EdgeInsets.only(left: indent),
                      child: Material(
                      color: scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => AppNav.openFolder(node),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 16),
                          child: Row(
                            children: [
                              const Icon(Icons.folder_outlined, size: 22),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(node.name,
                                        style: const TextStyle(
                                            fontSize: 15.5,
                                            fontWeight: FontWeight.w600)),
                                    Text(node.path,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                            fontSize: 12,
                                            color: scheme.onSurfaceVariant)),
                                  ],
                                ),
                              ),
                              Text('${flat[i].depth == 0 ? node.totalCount : node.songs.length} 首歌曲',
                                  style:
                                      TextStyle(color: scheme.onSurfaceVariant)),
                              if (flat[i].depth == 0)
                                IconButton(
                                  tooltip: '移除',
                                  icon: const Icon(Icons.close_rounded, size: 18),
                                  onPressed: () =>
                                      library.removeFolder(node.path),
                                ),
                              const Icon(Icons.chevron_right_rounded),
                            ],
                          ),
                        ),
                      ),
                      ),
                    );
                  },
                );
                }),
        ),
      ],
    );
  }
}
