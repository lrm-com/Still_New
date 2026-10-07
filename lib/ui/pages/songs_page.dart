import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/sorting.dart';
import '../../services/library_service.dart';
import '../../services/settings_service.dart';
import '../widgets/track_list_page.dart';

/// 歌曲页 —— 只负责取数据与排序，列表行为全部来自共享的 [TrackListPage]
class SongsPage extends StatelessWidget {
  const SongsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryService>();
    final settings = context.watch<SettingsService>();
    final spec = settings.songSort;

    return TrackListPage(
      title: '歌曲',
      songs: library.sortedSongs(spec),
      sortSpec: spec,
      onSortChanged: (s) => settings.songSort = s,
      emptyText: library.folders.isEmpty ? '还没有添加音乐文件夹' : '没有找到歌曲',
      emptyAction: FilledButton.icon(
        icon: const Icon(Icons.create_new_folder_outlined),
        label: const Text('添加文件夹'),
        onPressed: () async {
          final dir = await FilePicker.platform.getDirectoryPath();
          if (dir != null) await library.addFolder(dir);
        },
      ),
      actions: [
        IconButton(
          tooltip: '重新扫描',
          icon: const Icon(Icons.refresh_rounded),
          onPressed: library.rescan,
        ),
      ],
    );
  }
}
