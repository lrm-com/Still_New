import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';

import '../../core/search.dart';
import '../../core/sorting.dart';
import '../../models/models.dart';
import '../pages/page_header.dart';
import 'alpha_index.dart';
import 'grouped_song_list.dart';
import 'search_field.dart';
import 'sort_button.dart';
import 'tooltip_semantics_boundary.dart';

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
    // 顺序 / 快捷键与原项目一致：标题 Alt+1 … 文件大小 Alt+8
    this.sortFields = const [
      SortField.title,
      SortField.artist,
      SortField.album,
      SortField.year,
      SortField.duration,
      SortField.fileName,
      SortField.modifiedAt,
      SortField.fileSize,
    ],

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
    this.beforeList,
    this.showHeader = true,
    this.onRemoveFromPlaylist,
    this.heroAlbumFromSong = true,
    this.heroArtistFromSong = true,
  });

  final String title;

  /// 已经排好序的歌曲（排序交给调用方，便于歌单/文件夹保持自身顺序）
  final List<Song> songs;
  final SortSpec? sortSpec;
  final ValueChanged<SortSpec>? onSortChanged;
  final List<SortField> sortFields;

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

  /// 列表上方的额外区块（原项目 unreadable 页的三行大按钮用这个槽位）
  final Widget? beforeList;

  /// 是否显示大标题页头（艺术家详情内嵌列表时关掉，避免和艺术家名重复）
  final bool showHeader;

  /// 歌单详情页传入后，歌曲行右键会出现「从当前歌单移除」
  final void Function(Song song)? onRemoveFromPlaylist;
  final bool heroAlbumFromSong;
  final bool heroArtistFromSong;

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
          .where(
            (s) => matchesPinyinSearch([
              s.title,
              s.artistsRaw,
              s.album,
              s.dirPath,
              s.path,
            ], _query),
          )
          .toList();
    }

    final selecting = _listKey.currentState?.selectionMode == true;
    final currentPath = context.watch<PlayerService>().current?.path;
    final field = widget.sortOverride ?? widget.sortSpec?.field;

    final grouping = widget.sectionLabelBuilder != null || field != null;

    // 键盘快捷键：Alt+1..8 切排序字段，Ctrl+↑/↓ 切升降序（对齐原项目菜单里的提示）
    final spec = widget.sortSpec;
    final onSort = widget.onSortChanged;
    final bindings = <ShortcutActivator, VoidCallback>{};
    if (spec != null && onSort != null) {
      for (var i = 0; i < widget.sortFields.length && i < 9; i++) {
        final key = _digitKeys[i];
        final f = widget.sortFields[i];
        bindings[SingleActivator(key, alt: true)] = () =>
            onSort(spec.copyWith(field: f));
      }
      bindings[const SingleActivator(
        LogicalKeyboardKey.arrowUp,
        control: true,
      )] = () =>
          onSort(spec.copyWith(order: SortOrder.asc));
      bindings[const SingleActivator(
        LogicalKeyboardKey.arrowDown,
        control: true,
      )] = () =>
          onSort(spec.copyWith(order: SortOrder.desc));
    }

    return CallbackShortcuts(
      bindings: bindings,
      child: Focus(
        autofocus: true,
        child: Column(
          children: [
            if (widget.leadingHeader != null) widget.leadingHeader!,
            if (widget.showHeader)
              PageHeader(
                title: widget.title,
                count: songs.length,

                subtitle: widget.subtitle,
                playTargets: widget.showPlayButtons ? songs : null,
                actions: [
                  SearchField(
                    hintText: widget.searchHint,
                    onChanged: (v) => setState(() => _query = v),
                  ),
                  const SizedBox(width: 4),
                  TooltipSemanticsBoundary(
                    child: IconButton(
                      tooltip: '多选',
                      icon: Icon(
                        selecting
                            ? Icons.check_circle_rounded
                            : Icons.check_circle_outline_rounded,
                      ),
                      color: selecting
                          ? Theme.of(context).colorScheme.primary
                          : null,
                      onPressed: () => setState(
                        () => _listKey.currentState?.toggleSelectionMode(),
                      ),
                    ),
                  ),
                  if (widget.showAlphaRail)
                    TooltipSemanticsBoundary(
                      child: IconButton(
                        tooltip: '字母索引',
                        icon: const Icon(Icons.sort_by_alpha_rounded),
                        onPressed: () => showAlphaPicker(
                          context,
                          letters: _listKey.currentState?.letters ?? const [],
                          onSelect: (l) =>
                              _listKey.currentState?.jumpToLetter(l),
                        ),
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
            if (widget.beforeList != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(32, 4, 32, 10),
                child: widget.beforeList!,
              ),
            if (songs.isNotEmpty)
              _ColumnHeader(showYear: !widget.showTrackNumber),
            Expanded(
              child: songs.isEmpty
                  ? EmptyHint(
                      icon: widget.emptyIcon,
                      text: _query.isEmpty ? widget.emptyText : '没有匹配的歌曲',
                      action: _query.isEmpty ? widget.emptyAction : null,
                    )
                  : Stack(
                      children: [
                        GroupedSongList(
                          key: _listKey,
                          songs: songs,
                          sortField: field ?? SortField.title,
                          enableGrouping: grouping,
                          sectionLabelBuilder: widget.sectionLabelBuilder,
                          showAlphaRail:
                              widget.showAlphaRail &&
                              widget.sectionLabelBuilder == null,
                          showTrackNumber: widget.showTrackNumber,
                          onRemoveFromPlaylist: widget.onRemoveFromPlaylist,
                          heroAlbumFromSong: widget.heroAlbumFromSong,
                          heroArtistFromSong: widget.heroArtistFromSong,
                        ),
                        // 「定位当前歌曲」：当前播放的歌在本页列表里时才出现（原项目同款）
                        if (currentPath != null &&
                            songs.any((s) => s.path == currentPath))
                          Positioned(
                            right: 28,
                            bottom: 20,
                            child: TooltipSemanticsBoundary(
                              child: Tooltip(
                                message: '定位当前歌曲',
                                child: Material(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .surfaceContainerHigh
                                      .withOpacity(0.95),
                                  elevation: 6,
                                  shape: CircleBorder(
                                    side: BorderSide(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.outlineVariant,
                                    ),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    onTap: () => _listKey.currentState
                                        ?.scrollToSong(currentPath),
                                    child: const SizedBox(
                                      width: 44,
                                      height: 44,
                                      child: Icon(
                                        Icons.my_location_rounded,
                                        size: 20,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

const List<LogicalKeyboardKey> _digitKeys = [
  LogicalKeyboardKey.digit1,
  LogicalKeyboardKey.digit2,
  LogicalKeyboardKey.digit3,
  LogicalKeyboardKey.digit4,
  LogicalKeyboardKey.digit5,
  LogicalKeyboardKey.digit6,
  LogicalKeyboardKey.digit7,
  LogicalKeyboardKey.digit8,
  LogicalKeyboardKey.digit9,
];

/// 列头：封面 / 歌曲 / 专辑 / 年份 / 时长（列宽与 [SongTile] 一一对应）
class _ColumnHeader extends StatelessWidget {
  const _ColumnHeader({this.showYear = true});

  final bool showYear;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 2, 20, 4),
      child: Row(
        children: [
          SizedBox(width: 70, child: Text('封面', style: style)),
          Expanded(flex: 13, child: Text('歌曲', style: style)),
          Expanded(flex: 10, child: Text('专辑', style: style)),
          if (showYear) SizedBox(width: 74, child: Text('年份', style: style)),
          SizedBox(
            width: 68,
            child: Text('时长', style: style, textAlign: TextAlign.right),
          ),
          // 与行内 hover 操作按钮等宽，保证列对齐
          const SizedBox(width: 88),
        ],
      ),
    );
  }
}
