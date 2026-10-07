import 'package:flutter/material.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../core/sorting.dart';
import '../../models/models.dart';
import '../../services/library_service.dart';
import '../../services/playlist_service.dart';
import '../nav.dart';
import 'alpha_index.dart';
import '../pages/page_header.dart' show GroupHeader;
import 'song_tile.dart';

/// 带「分组标题 + 右侧 A–Z 索引条」的歌曲列表。
/// 对齐原项目：按排序字段生成分组标签，索引条只显示列表中真实存在的字母，
/// 点击 / 拖动索引条可跳转，拖动时显示大号字母气泡。
class GroupedSongList extends StatefulWidget {
  const GroupedSongList({
    super.key,
    required this.songs,
    required this.sortField,
    this.enableGrouping = true,
    this.sectionLabelBuilder,
    this.showAlphaRail = true,
    this.showTrackNumber = false,
    this.padding = const EdgeInsets.fromLTRB(20, 0, 8, 24),
  });

  final List<Song> songs;
  final SortField sortField;

  /// 歌单 / 文件夹这类保持手动顺序的列表可关闭分组与字母索引
  final bool enableGrouping;

  /// 自定义分组标签（专辑页按光盘、艺术家页按专辑）；返回 null 表示该行不开新分组
  final String? Function(Song song)? sectionLabelBuilder;

  /// 分组标签不是字母时（专辑名 / 光盘）可以关掉右侧 A–Z 索引条
  final bool showAlphaRail;
  final bool showTrackNumber;
  final EdgeInsets padding;

  @override
  State<GroupedSongList> createState() => GroupedSongListState();
}

class GroupedSongListState extends State<GroupedSongList> {
  final ItemScrollController _scroll = ItemScrollController();
  final ItemPositionsListener _positions = ItemPositionsListener.create();
  String? _activeLetter;

  // ---- 多选 ----
  bool _selectionMode = false;
  final Set<String> _selected = {};

  bool get selectionMode => _selectionMode;
  Set<String> get selectedPaths => _selected;

  void toggleSelectionMode() {
    setState(() {
      _selectionMode = !_selectionMode;
      if (!_selectionMode) _selected.clear();
    });
  }

  void _toggle(Song s) {
    setState(() {
      if (!_selected.remove(s.path)) _selected.add(s.path);
    });
  }

  List<Song> get _selectedSongs =>
      widget.songs.where((s) => _selected.contains(s.path)).toList();

  List<Object> _items = const [];
  final Map<String, int> _letterIndex = {};
  List<String> _letters = const [];

  @override
  void initState() {
    super.initState();
    _build();
    _positions.itemPositions.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(covariant GroupedSongList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.songs != widget.songs ||
        oldWidget.sortField != widget.sortField ||
        oldWidget.enableGrouping != widget.enableGrouping) {
      _build();
    }
  }

  @override
  void dispose() {
    _positions.itemPositions.removeListener(_onScroll);
    super.dispose();
  }

  void _build() {
    final items = <Object>[];
    _letterIndex.clear();
    String? last;
    for (final s in widget.songs) {
      final label = !widget.enableGrouping
          ? null
          : (widget.sectionLabelBuilder != null
              ? widget.sectionLabelBuilder!(s)
              : sectionLabelOf(s, widget.sortField));
      if (label != null && label != last) {
        _letterIndex[label] = items.length;
        items.add(label);
        last = label;
      }
      items.add(s);
    }
    _items = items;
    _letters = _letterIndex.keys.toList();
    _activeLetter = _letters.isEmpty ? null : _letters.first;
  }

  void _onScroll() {
    final positions = _positions.itemPositions.value;
    if (positions.isEmpty || _letters.isEmpty) return;
    final first = positions
        .where((p) => p.itemTrailingEdge > 0)
        .fold<int?>(null, (acc, p) => acc == null || p.index < acc ? p.index : acc);
    if (first == null) return;
    String? label;
    for (final entry in _letterIndex.entries) {
      if (entry.value <= first) label = entry.key;
    }
    if (label != null && label != _activeLetter) {
      setState(() => _activeLetter = label);
    }
  }

  /// 供页头「字母索引」按钮调用
  List<String> get letters => _letters;

  void jumpToLetter(String letter) {
    final index = _letterIndex[letter];
    if (index == null || !_scroll.isAttached) return;
    _scroll.scrollTo(
      index: index,
      alignment: 0,
      duration: const Duration(milliseconds: 380),
      curve: Curves.easeOutCubic,
    );
    setState(() => _activeLetter = letter);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(child: _buildList(context)),
        // ---- 多选批量操作条（M3 bottom app bar 风格）----
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: _selectionMode
              ? _SelectionBar(
                  count: _selected.length,
                  total: widget.songs.length,
                  onSelectAll: () => setState(() {
                    if (_selected.length == widget.songs.length) {
                      _selected.clear();
                    } else {
                      _selected
                        ..clear()
                        ..addAll(widget.songs.map((e) => e.path));
                    }
                  }),
                  onPlay: () {
                    final list = _selectedSongs;
                    if (list.isNotEmpty) {
                      context.read<PlayerService>().playQueue(list);
                    }
                  },
                  onPlayNext: () {
                    final player = context.read<PlayerService>();
                    for (final s in _selectedSongs.reversed) {
                      player.addToQueueNext(s);
                    }
                  },
                  onAddToPlaylist: () => _addToPlaylist(context),
                  onFavorite: () {
                    final service = context.read<PlaylistService>();
                    for (final s in _selectedSongs) {
                      if (!service.isFavorite(s)) service.toggleFavorite(s);
                    }
                  },
                  onForget: () async {
                    await context
                        .read<LibraryService>()
                        .forget(_selected.toList());
                    if (mounted) toggleSelectionMode();
                  },
                  onInfo: _selected.length == 1
                      ? () => AppNav.openTrackInfo(_selectedSongs.first)
                      : null,
                  onClose: toggleSelectionMode,
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }

  Future<void> _addToPlaylist(BuildContext context) async {
    final service = context.read<PlaylistService>();
    final songs = _selectedSongs;
    if (songs.isEmpty) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text('把 ${songs.length} 首歌加入歌单'),
        children: [
          for (final pl in service.playlists)
            SimpleDialogOption(
              onPressed: () {
                service.addSongs(pl, songs);
                Navigator.pop(ctx);
              },
              child: Text(pl.name),
            ),
          SimpleDialogOption(
            onPressed: () {
              final pl = service.create('新建歌单 ${service.playlists.length + 1}');
              service.addSongs(pl, songs);
              Navigator.pop(ctx);
            },
            child: const Text('＋ 新建歌单'),
          ),
        ],
      ),
    );
  }

  Widget _buildList(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: ScrollablePositionedList.builder(
            itemScrollController: _scroll,
            itemPositionsListener: _positions,
            itemCount: _items.length,
            padding: widget.padding,
            itemBuilder: (ctx, i) {
              final item = _items[i];
              if (item is String) return GroupHeader(label: item);
              final song = item as Song;
              return SongTile(
                song: song,
                context_: widget.songs,
                trackNumber: widget.showTrackNumber ? song.trackNumber : null,
                selectable: _selectionMode,
                selected: _selected.contains(song.path),
                onSelectToggle: () {
                  if (!_selectionMode) setState(() => _selectionMode = true);
                  _toggle(song);
                },
              );
            },
          ),
        ),
        _PositionedScrollbar(
          itemCount: _items.length,
          positions: _positions,
          bubbleLabel: _activeLetter,
          onDragTo: (fraction) {
            final index =
                (fraction * (_items.length - 1)).round().clamp(0, _items.length - 1);
            if (_scroll.isAttached) _scroll.jumpTo(index: index, alignment: 0);
          },
        ),
        if (widget.showAlphaRail)
          AlphaIndexRail(
            letters: _letters,
            activeLetter: _activeLetter,
            onSelect: jumpToLetter,
          ),
      ],
    );
  }
}

/// 多选批量操作条
class _SelectionBar extends StatelessWidget {
  const _SelectionBar({
    required this.count,
    required this.total,
    required this.onSelectAll,
    required this.onPlay,
    required this.onPlayNext,
    required this.onAddToPlaylist,
    required this.onFavorite,
    required this.onForget,
    required this.onClose,
    this.onInfo,
  });

  final int count;
  final int total;
  final VoidCallback onSelectAll;
  final VoidCallback onPlay;
  final VoidCallback onPlayNext;
  final VoidCallback onAddToPlaylist;
  final VoidCallback onFavorite;
  final VoidCallback onForget;
  final VoidCallback onClose;
  final VoidCallback? onInfo;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(28),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: '退出多选',
            icon: const Icon(Icons.close_rounded),
            onPressed: onClose,
          ),
          const SizedBox(width: 4),
          Text('已选 $count / $total',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: scheme.onSecondaryContainer,
                  fontWeight: FontWeight.w700)),
          const Spacer(),
          TextButton.icon(
            onPressed: onSelectAll,
            icon: const Icon(Icons.select_all_rounded, size: 18),
            label: Text(count == total ? '取消全选' : '全选'),
          ),
          IconButton(
            tooltip: '播放所选',
            icon: const Icon(Icons.play_arrow_rounded),
            onPressed: count == 0 ? null : onPlay,
          ),
          IconButton(
            tooltip: '下一首播放',
            icon: const Icon(Icons.playlist_play_rounded),
            onPressed: count == 0 ? null : onPlayNext,
          ),
          IconButton(
            tooltip: '加入歌单',
            icon: const Icon(Icons.playlist_add_rounded),
            onPressed: count == 0 ? null : onAddToPlaylist,
          ),
          IconButton(
            tooltip: '加入我喜欢的',
            icon: const Icon(Icons.favorite_border_rounded),
            onPressed: count == 0 ? null : onFavorite,
          ),
          IconButton(
            tooltip: '歌曲信息（仅单选）',
            icon: const Icon(Icons.info_outline_rounded),
            onPressed: onInfo,
          ),
          IconButton(
            tooltip: '从音乐库移除',
            icon: const Icon(Icons.playlist_remove_rounded),
            onPressed: count == 0 ? null : onForget,
          ),
        ],
      ),
    );
  }
}

/// 自定义滚动条（对齐原项目右侧那根可拖动的细滚动条）：
/// 可直接拖动滑块快速定位，拖动时显示当前分组字母气泡。
class _PositionedScrollbar extends StatefulWidget {
  const _PositionedScrollbar({
    required this.itemCount,
    required this.positions,
    required this.onDragTo,
    this.bubbleLabel,
  });

  final int itemCount;
  final ItemPositionsListener positions;
  final ValueChanged<double> onDragTo;
  final String? bubbleLabel;

  @override
  State<_PositionedScrollbar> createState() => _PositionedScrollbarState();
}

class _PositionedScrollbarState extends State<_PositionedScrollbar> {
  bool _dragging = false;
  bool _hover = false;
  final GlobalKey _trackKey = GlobalKey();

  void _drag(Offset globalPosition) {
    final box = _trackKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final local = box.globalToLocal(globalPosition);
    widget.onDragTo((local.dy / box.size.height).clamp(0.0, 1.0));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (widget.itemCount < 12) return const SizedBox.shrink();

    return ValueListenableBuilder<Iterable<ItemPosition>>(
      valueListenable: widget.positions.itemPositions,
      builder: (context, positions, _) {
        var start = 0.0, extent = 0.2;
        if (positions.isNotEmpty) {
          final first = positions.reduce((a, b) => a.index < b.index ? a : b);
          final last = positions.reduce((a, b) => a.index > b.index ? a : b);
          final visible = (last.index - first.index + 1) / widget.itemCount;
          start = first.index / widget.itemCount;
          extent = visible.clamp(0.05, 1.0);
        }
        return MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: (d) {
              setState(() => _dragging = true);
              _drag(d.globalPosition);
            },
            onVerticalDragUpdate: (d) => _drag(d.globalPosition),
            onVerticalDragEnd: (_) => setState(() => _dragging = false),
            onTapDown: (d) => _drag(d.globalPosition),
            child: SizedBox(
              width: 14,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Padding(
                    key: _trackKey,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: LayoutBuilder(
                      builder: (context, c) => Stack(
                        children: [
                          Positioned(
                            top: start * c.maxHeight,
                            right: 2,
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 120),
                              width: (_dragging || _hover) ? 10 : 6,
                              height: (extent * c.maxHeight).clamp(28.0, c.maxHeight),
                              decoration: BoxDecoration(
                                color: _dragging
                                    ? scheme.primary
                                    : _hover
                                        ? scheme.primary.withOpacity(0.7)
                                        : scheme.outlineVariant,
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_dragging && widget.bubbleLabel != null)
                    Positioned(
                      right: 22,
                      top: start * 200 + 60,
                      child: Material(
                        color: scheme.primary,
                        shape: const CircleBorder(),
                        elevation: 6,
                        child: SizedBox(
                          width: 56,
                          height: 56,
                          child: Center(
                            child: Text(widget.bubbleLabel!,
                                style: TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.w900,
                                    color: scheme.onPrimary)),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
