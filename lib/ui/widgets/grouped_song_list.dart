import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show GestureBinding, PointerScrollEvent, PointerSignalEvent;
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
import 'selection_bar.dart';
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
    this.onRemoveFromPlaylist,
    this.heroAlbumFromSong = true,
    this.heroArtistFromSong = true,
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

  /// 歌单详情页：右键「从当前歌单移除」
  final void Function(Song song)? onRemoveFromPlaylist;
  final bool heroAlbumFromSong;
  final bool heroArtistFromSong;
  final EdgeInsets padding;

  @override
  State<GroupedSongList> createState() => GroupedSongListState();
}

class GroupedSongListState extends State<GroupedSongList> {
  final ItemScrollController _scroll = ItemScrollController();
  final ItemPositionsListener _positions = ItemPositionsListener.create();
  String? _activeLetter;

  /// 「定位当前歌曲」后短暂高亮的那一行
  String? _highlightPath;
  Timer? _highlightTimer;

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
      final oldCount = _items.length;
      _build();
      // 搜索/筛选让列表变短时，旧的滚动位置可能已经越界
      // （ScrollablePositionedList 记的是下标），会出现「有结果却一片空白」。
      if (_items.length < oldCount) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_scroll.isAttached) return;
          final positions = _positions.itemPositions.value;
          final firstIndex = positions.isEmpty
              ? 0
              : positions.map((p) => p.index).reduce((a, b) => a < b ? a : b);
          if (firstIndex >= _items.length) _scroll.jumpTo(index: 0);
        });
      }
    }
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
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
        .fold<int?>(
          null,
          (acc, p) => acc == null || p.index < acc ? p.index : acc,
        );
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

  Duration _scrollDurationTo(int index) {
    final positions = _positions.itemPositions.value;
    final firstVisible = positions
        .where((position) => position.itemTrailingEdge > 0)
        .fold<int?>(null, (first, position) {
          if (first == null || position.index < first) return position.index;
          return first;
        });
    final distance = firstVisible == null ? 0 : (index - firstVisible).abs();
    final milliseconds = (150 + distance * 22).clamp(160, 520).toInt();
    return Duration(milliseconds: milliseconds);
  }

  void _onPointerSignal(PointerSignalEvent signal) {
    if (signal is! PointerScrollEvent || !_scroll.isAttached) return;
    final delta = signal.scrollDelta.dy;
    if (delta == 0) return;

    GestureBinding.instance.pointerSignalResolver.register(signal, (event) {
      final viewport = context.findRenderObject();
      final positions =
          _positions.itemPositions.value
              .where(
                (position) =>
                    position.itemTrailingEdge > 0 &&
                    position.itemLeadingEdge < 1,
              )
              .toList()
            ..sort((a, b) => a.index.compareTo(b.index));
      if (viewport is! RenderBox ||
          !viewport.hasSize ||
          viewport.size.height <= 0 ||
          positions.isEmpty) {
        return;
      }

      final fraction = delta / viewport.size.height;
      var target = positions.first;
      var targetAlignment = (target.itemLeadingEdge - fraction)
          .clamp(0.0, 1.0)
          .toDouble();
      var bestError = double.infinity;
      for (final position in positions) {
        final alignment = position.itemLeadingEdge - fraction;
        final error = alignment < 0
            ? -alignment
            : alignment > 1
            ? alignment - 1
            : 0.0;
        if (error < bestError) {
          bestError = error;
          target = position;
          targetAlignment = alignment.clamp(0.0, 1.0).toDouble();
          if (error == 0) break;
        }
      }

      final milliseconds = (120 + delta.abs() * 0.35)
          .round()
          .clamp(140, 240)
          .toInt();
      _scroll.scrollTo(
        index: target.index,
        alignment: targetAlignment,
        duration: Duration(milliseconds: milliseconds),
        curve: Curves.easeOutCubic,
      );
      (event as PointerScrollEvent).respond(allowPlatformDefault: false);
    });
  }

  Widget _smoothWheelTarget(Widget child) =>
      Listener(onPointerSignal: _onPointerSignal, child: child);

  /// 滚动到某首歌并高亮 2 秒（页面右下角「定位当前歌曲」按钮调用）
  void scrollToSong(String path) {
    final index = _items.indexWhere((e) => e is Song && e.path == path);
    if (index < 0 || !_scroll.isAttached) return;
    _scroll.scrollTo(
      index: index,
      alignment: 0.35,
      duration: _scrollDurationTo(index),
      curve: Curves.easeOutCubic,
    );
    _highlightTimer?.cancel();
    setState(() => _highlightPath = path);
    _highlightTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _highlightPath = null);
    });
  }

  void jumpToLetter(String letter) {
    final index = _letterIndex[letter];
    if (index == null || !_scroll.isAttached) return;
    _scroll.scrollTo(
      index: index,
      alignment: 0,
      duration: _scrollDurationTo(index),
      curve: Curves.easeOutCubic,
    );
    setState(() => _activeLetter = letter);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // ---- 多选批量操作条：固定在列表上方（页头下方），不覆盖首行 ----
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: _selectionMode
              ? SelectionActionBar(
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
                  onForget: () async {
                    await context.read<LibraryService>().forget(
                      _selected.toList(),
                    );
                    if (mounted) toggleSelectionMode();
                  },
                  onInfo: _selected.length == 1
                      ? () => AppNav.openTrackInfo(_selectedSongs.first)
                      : null,
                  onClose: toggleSelectionMode,
                )
              : const SizedBox(width: double.infinity),
        ),
        Expanded(child: _buildList(context)),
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
          // 桌面端 ScrollBehavior 会自动再套一条系统 Scrollbar，
          // 和右侧自绘的那条并排显示成「两根滚动条」，这里关掉系统的。
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: ScrollablePositionedList.builder(
              itemScrollController: _scroll,
              itemPositionsListener: _positions,
              physics: const BouncingScrollPhysics(
                parent: RangeMaintainingScrollPhysics(),
              ),
              itemCount: _items.length,
              padding: widget.padding,
              itemBuilder: (ctx, i) {
                final item = _items[i];
                if (item is String) {
                  return _smoothWheelTarget(
                    GroupHeader(
                      label: item,
                      onTap: widget.showAlphaRail
                          ? () => showAlphaPicker(
                              context,
                              letters: _letters,
                              onSelect: jumpToLetter,
                            )
                          : null,
                    ),
                  );
                }
                final song = item as Song;
                return _smoothWheelTarget(
                  SongTile(
                    song: song,
                    context_: widget.songs,
                    trackNumber: widget.showTrackNumber
                        ? song.trackNumber
                        : null,
                    showYear: !widget.showTrackNumber,
                    onRemoveFromPlaylist: widget.onRemoveFromPlaylist == null
                        ? null
                        : () => widget.onRemoveFromPlaylist!(song),
                    heroAlbumFromSong: widget.heroAlbumFromSong,
                    heroArtistFromSong: widget.heroArtistFromSong,
                    selectable: _selectionMode,
                    selected: _selected.contains(song.path),
                    highlight: _highlightPath == song.path,
                    onSelectToggle: () {
                      if (!_selectionMode) {
                        setState(() => _selectionMode = true);
                      }
                      _toggle(song);
                    },
                  ),
                );
              },
            ),
          ),
        ),
        _PositionedScrollbar(
          itemCount: _items.length,
          positions: _positions,
          bubbleLabel: _activeLetter,
          onDragTo: _scrollToFraction,
        ),
      ],
    );
  }

  /// 拖动滚动条：fraction ∈ [0,1] → 列表位置。
  ///
  /// 关键点是**不能**把最后一项对齐到视口顶部（老实现就是这样，拖到底时
  /// 下面会空出一整屏）。这里按「一屏能放几条」算出最大起始下标，
  /// 到底时改用 alignment 让末项贴着底边。
  void _scrollToFraction(double fraction) {
    if (!_scroll.isAttached || _items.isEmpty) return;
    final visible = _visibleCount();
    final maxStart = (_items.length - visible).clamp(0, _items.length - 1);
    if (maxStart == 0) {
      _scroll.jumpTo(index: 0, alignment: 0);
      return;
    }
    final target = (fraction * maxStart).round().clamp(0, maxStart);
    if (target >= maxStart) {
      // 最后一屏：把最后一项贴到底部，列表底下不留空白
      _scroll.jumpTo(
        index: _items.length - 1,
        alignment: 1 - (1 / visible.clamp(1, _items.length)),
      );
    } else {
      _scroll.jumpTo(index: target, alignment: 0);
    }
  }

  /// 由当前可见项估算「一屏条数」（至少 1）
  int _visibleCount() {
    final positions = _positions.itemPositions.value;
    if (positions.isEmpty) return 1;
    final first = positions.reduce((a, b) => a.index < b.index ? a : b);
    final last = positions.reduce((a, b) => a.index > b.index ? a : b);
    return (last.index - first.index + 1).clamp(1, _items.length);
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
        // 滑块几何按「可滚动范围」归一化：滑块到底 == 内容到底
        var fraction = 0.0, extent = 0.2;
        if (positions.isNotEmpty) {
          final first = positions.reduce((a, b) => a.index < b.index ? a : b);
          final last = positions.reduce((a, b) => a.index > b.index ? a : b);
          final visible = (last.index - first.index + 1).clamp(
            1,
            widget.itemCount,
          );
          final maxStart = (widget.itemCount - visible).clamp(
            1,
            widget.itemCount,
          );
          extent = (visible / widget.itemCount).clamp(0.06, 1.0);
          fraction = (first.index / maxStart).clamp(0.0, 1.0);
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
            onVerticalDragCancel: () => setState(() => _dragging = false),
            onTapDown: (d) => _drag(d.globalPosition),
            child: SizedBox(
              width: 14,
              child: Padding(
                key: _trackKey,
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: LayoutBuilder(
                  builder: (context, c) {
                    final trackH = math.max(0.0, c.maxHeight);
                    final minThumb = math.min(28.0, trackH);
                    final thumbH = (extent * trackH).clamp(minThumb, trackH);
                    final thumbTop = fraction * math.max(0.0, trackH - thumbH);
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          top: thumbTop,
                          right: 2,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 120),
                            width: (_dragging || _hover) ? 10 : 6,
                            height: thumbH,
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
                        // 拖动浮标：跟着滑块中心走（以前是 start*200+60 的魔法数，
                        // 会飘到列表右下角）
                        if (_dragging && widget.bubbleLabel != null)
                          Positioned(
                            right: 22,
                            top: (thumbTop + thumbH / 2 - 28).clamp(
                              0.0,
                              (trackH - 56).clamp(0.0, trackH),
                            ),
                            child: Material(
                              color: scheme.primary,
                              shape: const CircleBorder(),
                              elevation: 6,
                              child: SizedBox(
                                width: 56,
                                height: 56,
                                child: Center(
                                  child: Text(
                                    widget.bubbleLabel!,
                                    style: TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w900,
                                      color: scheme.onPrimary,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
