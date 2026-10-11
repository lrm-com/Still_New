import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../core/sorting.dart';
import '../../models/models.dart';
import '../../services/library_service.dart';
import '../widgets/cover_art.dart';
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
  late final TabController _tab = TabController(length: 2, vsync: this);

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
          const SizedBox(height: 14),
          // 原项目：左侧「歌曲 / 专辑」胶囊分段 + 右侧「顺序播放 / 随机播放」描边钮
          Padding(
            padding: const EdgeInsets.fromLTRB(42, 0, 32, 2),
            child: Row(
              children: [
                _SegmentedTabs(
                  controller: _tab,
                  labels: ['歌曲 ${artist.songs.length}',
                      '专辑 ${artist.albums.length}'],
                ),
                const Spacer(),
                _ModeChip(
                  label: '顺序播放',
                  active: context.watch<PlayerService>().mode ==
                      PlayMode.sequential,
                  onTap: () {
                    player.setMode(PlayMode.sequential);
                    player.playQueue(songs);
                  },
                ),
                const SizedBox(width: 8),
                _ModeChip(
                  label: '随机播放',
                  active:
                      context.watch<PlayerService>().mode == PlayMode.shuffle,
                  onTap: () {
                    player.setMode(PlayMode.shuffle);
                    player.playQueue(songs, shuffle: true);
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _tab,
              children: [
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
      showHeader: false,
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


/// 原项目的胶囊分段切换：外层圆角描边容器 + 选中项用 surface 底 + accent 字色
class _SegmentedTabs extends StatefulWidget {
  const _SegmentedTabs({required this.controller, required this.labels});

  final TabController controller;
  final List<String> labels;

  @override
  State<_SegmentedTabs> createState() => _SegmentedTabsState();
}

class _SegmentedTabsState extends State<_SegmentedTabs> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onTab);
  }

  void _onTab() => setState(() {});

  @override
  void dispose() {
    widget.controller.removeListener(_onTab);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final index = widget.controller.index;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < widget.labels.length; i++)
            Material(
              color: i == index ? scheme.surfaceContainerHighest : Colors.transparent,
              borderRadius: BorderRadius.circular(9),
              child: InkWell(
                borderRadius: BorderRadius.circular(9),
                onTap: () => widget.controller.animateTo(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                  child: Text(
                    widget.labels[i],
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: i == index
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 「顺序播放 / 随机播放」描边小钮（当前模式用强调色描边）
class _ModeChip extends StatelessWidget {
  const _ModeChip(
      {required this.label, required this.active, required this.onTap});

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        foregroundColor: active ? scheme.primary : scheme.onSurface,
        side: BorderSide(color: active ? scheme.primary : scheme.outlineVariant),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: const TextStyle(fontSize: 13.5),
      ),
      child: Text(label),
    );
  }
}
