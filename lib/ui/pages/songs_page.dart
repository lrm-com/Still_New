import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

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
      emptyText: '暂无歌曲',
    );
  }
}
