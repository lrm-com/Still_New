import 'package:flutter/material.dart';

import '../../core/search.dart';
import '../../core/sorting.dart';
import '../../models/models.dart';
import '../pages/page_header.dart';
import 'alpha_index.dart';
import 'grouped_song_list.dart';
import 'search_field.dart';
import 'sort_button.dart';

/// 统一的「歌曲列表页」（对齐原项目的 `renderTrackListPage`）。
///
/// 歌曲页 / 歌单详情 / 文件夹详情 / 艺术家歌曲 / 不可读文件 全部复用这一个组件：
/// 页头（标题 · 数量 · 搜索 · 多选 · 字母索引 · 排序 · 自定义操作）+
/// 分组列表（拼音搜索、A–Z 索引条、可拖动滚动条、多选批量操作）。
/// 以后要改列表行为，只改这里一处。
class TrackListPage extends StatefulWidget {
  const TrackListPage({
    super.key,
    required this.title,
    required this.songs,
    this.sortSpec,
    this.onSortChanged,
    this.sortFields = const [
      SortField.title,
      SortField.artist,
      SortField.album,
      SortField.year,
      SortField.duration,
      SortField.dateAdded,
      SortField.fileName,
    ],
    this.showBack = false,
    this.subtitle,
    this.actions = const [],
    this.searchHint = '搜索标题 / 艺术家 / 专辑（支持拼音、首字母）',
    this.showTrackNumber = false,
    this.emptyIcon = Icons.library_music_outlined,
    this.emptyText = '这里还没有歌曲',
    this.emptyAction,
    this.showPlayButtons = true,
    this.sortOverride,
    this.sectionLabelBuilder,
    this.showAlphaRail = true,
    this.showSortButton = true,
    this.leadingHeader,
  });

  final String title;

  /// 已经排好序的歌曲（排序交给调用方，便于歌单/文件夹保持自身顺序）
  final List<Song> songs;
  final SortSpec? sortSpec;
  final ValueChanged<SortSpec>? onSortChanged;
  final List<SortField> sortFields;
  final bool showBack;
  final Widget? subtitle;
  final List<Widget> actions;
  final String searchHint;
  final bool showTrackNumber;
  final IconData emptyIcon;
  final String emptyText;
  final Widget? emptyAction;
  final bool showPlayButtons;

  /// 分组所依据的字段（歌单/文件夹这类保持原顺序的列表可传 null 关闭分组）
  final SortField? sortOverride;

  /// 自定义分组标签（专辑页按光盘、艺术家页按专辑年份）
  final String? Function(Song song)? sectionLabelBuilder;

  /// 分组标签不是字母时关掉 A–Z 索引条
  final bool showAlphaRail;

  /// 歌单 / 专辑这类固定顺序的页面可隐藏排序按钮
  final bool showSortButton;

  /// 页头上方的自定义内容（专辑页 / 艺术家页的大头图与标签页）
  final Widget? leadingHeader;

  @override
  State<TrackListPage> createState() => _TrackListPageState();
}

class _TrackListPageState extends State<TrackListPage> {
  final GlobalKey<GroupedSongListState> _listKey =
      GlobalKey<GroupedSongListState>();
  String _query = '';

  @override
  Widget build(BuildContext context) {
    var songs = widget.songs;
    if (_query.trim().isNotEmpty) {
      songs = songs
          .where((s) => matchesPinyinSearch(
              [s.title, s.artistsRaw, s.album, s.dirPath, s.path], _query))
          .toList();
    }

    final selecting = _listKey.currentState?.selectionMode == true;
    final field = widget.sortOverride ?? widget.sortSpec?.field;

    final grouping =
        widget.sectionLabelBuilder != null || field != null;

    return Column(
      children: [
        if (widget.leadingHeader != null) widget.leadingHeader!,
        PageHeader(
          title: widget.title,
          count: songs.length,
          showBack: widget.showBack,
          subtitle: widget.subtitle,
          playTargets: widget.showPlayButtons ? songs : null,
          actions: [
            SearchField(
              hintText: widget.searchHint,
              onChanged: (v) => setState(() => _query = v),
            ),
            const SizedBox(width: 4),
            IconButton(
              tooltip: '多选',
              icon: Icon(selecting
                  ? Icons.check_circle_rounded
                  : Icons.check_circle_outline_rounded),
              color: selecting ? Theme.of(context).colorScheme.primary : null,
              onPressed: () =>
                  setState(() => _listKey.currentState?.toggleSelectionMode()),
            ),
            if (widget.showAlphaRail)
              IconButton(
              tooltip: '字母索引',
              icon: const Icon(Icons.sort_by_alpha_rounded),
              onPressed: () => showAlphaPicker(
                context,
                letters: _listKey.currentState?.letters ?? const [],
                onSelect: (l) => _listKey.currentState?.jumpToLetter(l),
              ),
            ),
            if (widget.showSortButton &&
                widget.sortSpec != null &&
                widget.onSortChanged != null)
              SortButton(
                spec: widget.sortSpec!,
                fields: widget.sortFields,
                onChanged: widget.onSortChanged!,
              ),
            ...widget.actions,
          ],
        ),
        Expanded(
          child: songs.isEmpty
              ? EmptyHint(
                  icon: widget.emptyIcon,
                  text: _query.isEmpty ? widget.emptyText : '没有匹配的歌曲',
                  action: _query.isEmpty ? widget.emptyAction : null,
                )
              : GroupedSongList(
                  key: _listKey,
                  songs: songs,
                  sortField: field ?? SortField.title,
                  enableGrouping: grouping,
                  sectionLabelBuilder: widget.sectionLabelBuilder,
                  showAlphaRail:
                      widget.showAlphaRail && widget.sectionLabelBuilder == null,
                  showTrackNumber: widget.showTrackNumber,
                ),
        ),
      ],
    );
  }
}
