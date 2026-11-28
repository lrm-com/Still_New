import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../models/models.dart';
import '../../services/playlist_service.dart';
import 'cover_art.dart';
import 'popover.dart';
import 'tooltip_semantics_boundary.dart';
import 'selection_bar.dart';
import 'song_tile.dart' show formatDuration;

/// 播放列表浮层（对齐原项目：固定在右下角、标题 + N 首 + 清空 + 关闭，
/// 行结构为 序号 / 封面 / 标题·艺术家 / 时长 / 移除，拖拽排序带插入指示线）。
///
/// 相比原项目多了一项：**多选**，复用歌曲列表那条 [SelectionActionBar]。
Future<void> showQueuePanel(BuildContext context) => showGeneralDialog(
  context: context,
  barrierDismissible: true,
  barrierLabel: '播放列表',
  barrierColor: Colors.transparent,
  transitionDuration: const Duration(milliseconds: 200),
  pageBuilder: (_, __, ___) => const _QueuePanel(),
  transitionBuilder: (_, anim, __, child) {
    final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, 0.04),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  },
);

class _QueuePanel extends StatefulWidget {
  const _QueuePanel();

  @override
  State<_QueuePanel> createState() => _QueuePanelState();
}

class _QueuePanelState extends State<_QueuePanel> {
  bool _selectionMode = false;
  final Set<String> _selected = {};
  final ScrollController _scrollController = ScrollController();
  int? _dropIndex;
  int? _lastCurrentIndex;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToCurrent({bool animate = true}) {
    if (!mounted || !_scrollController.hasClients) return;
    final player = context.read<PlayerService>();
    final index = player.queueIndex;
    if (index < 0 || index >= player.queue.length) return;
    final position = _scrollController.position;
    final target = (index * 60.0 - position.viewportDimension * 0.38)
        .clamp(0.0, position.maxScrollExtent)
        .toDouble();
    if (animate) {
      _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
      );
    } else {
      _scrollController.jumpTo(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerService>();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final queue = player.queue;
    if (_lastCurrentIndex != player.queueIndex) {
      _lastCurrentIndex = player.queueIndex;
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent());
    }
    final selectedSongs = queue
        .where((s) => _selected.contains(s.path))
        .toList();

    return Align(
      alignment: Alignment.bottomRight,
      child: Padding(
        // 让出底栏高度，浮层贴在右下角
        padding: const EdgeInsets.only(right: 20, bottom: 104),
        child: Material(
          color: scheme.surfaceContainerHigh.withOpacity(0.97),
          elevation: 10,
          shadowColor: Colors.black.withOpacity(0.35),
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            // 原项目：w-[min(420px,calc(100vw-40px))]，列表区 max-h 480
            constraints: const BoxConstraints(maxWidth: 420, maxHeight: 560),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // ---------------- 标题行 ----------------
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
                  child: Row(
                    children: [
                      Text(
                        '播放列表',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${queue.length} 首',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: 8),
                      CircleIconButton(
                        tooltip: _selectionMode ? '退出多选' : '多选',
                        icon: _selectionMode
                            ? Icons.check_circle_rounded
                            : Icons.checklist_rounded,
                        onPressed: () => setState(() {
                          _selectionMode = !_selectionMode;
                          if (!_selectionMode) _selected.clear();
                        }),
                      ),
                      const SizedBox(width: 6),
                      CircleIconButton(
                        tooltip: '清空播放列表',
                        icon: Icons.delete_outline_rounded,
                        danger: true,
                        onPressed: queue.isEmpty
                            ? null
                            : () {
                                player.clearQueue();
                                setState(_selected.clear);
                              },
                      ),
                      const SizedBox(width: 6),
                      CircleIconButton(
                        tooltip: '关闭播放列表',
                        icon: Icons.close_rounded,
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),

                // ---------------- 队列 ----------------
                Flexible(
                  child: queue.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 56),
                          child: Text(
                            '播放列表是空的',
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                        )
                      : ReorderableListView.builder(
                          shrinkWrap: true,
                          buildDefaultDragHandles: false,
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          scrollController: _scrollController,
                          itemExtent: 60,
                          itemCount: queue.length,
                          // 原项目拖拽时目标位置显示 accent 插入线，这里用
                          // proxyDecorator 给拖起的行加上 accent 描边 + 顶部指示线
                          proxyDecorator: (child, index, animation) {
                            return Material(
                              color: Colors.transparent,
                              child: Container(
                                decoration: BoxDecoration(
                                  color: scheme.surfaceContainerHighest
                                      .withOpacity(.96),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: scheme.primary.withOpacity(.75),
                                    width: 1.2,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withOpacity(.22),
                                      blurRadius: 16,
                                      offset: const Offset(0, 6),
                                    ),
                                  ],
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      height: 2,
                                      margin: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                      ),
                                      color: scheme.primary,
                                    ),
                                    Flexible(child: child),
                                  ],
                                ),
                              ),
                            );
                          },
                          onReorderStart: (i) => setState(() => _dropIndex = i),
                          onReorderEnd: (_) =>
                              setState(() => _dropIndex = null),
                          onReorder: (from, to) {
                            player.reorderQueue(from, to);
                            setState(() => _dropIndex = null);
                          },
                          itemBuilder: (_, i) => _QueueRow(
                            key: ValueKey('${queue[i].path}#$i'),
                            index: i,
                            song: queue[i],
                            current: player.queueIndex == i,
                            selectionMode: _selectionMode,
                            selected: _selected.contains(queue[i].path),
                            dragging: _dropIndex == i,
                            onTap: () {
                              if (_selectionMode) {
                                setState(() {
                                  if (!_selected.remove(queue[i].path)) {
                                    _selected.add(queue[i].path);
                                  }
                                });
                              } else {
                                player.playQueue(queue, startIndex: i);
                              }
                            },
                            onLongPress: () => setState(() {
                              _selectionMode = true;
                              _selected.add(queue[i].path);
                            }),
                            onRemove: () {
                              _selected.remove(queue[i].path);
                              player.removeFromQueue(i);
                            },
                          ),
                        ),
                ),

                // ---------------- 多选批量条（与歌曲列表同一个组件） ----------------
                AnimatedSize(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  child: !_selectionMode
                      ? const SizedBox(width: double.infinity)
                      : SelectionActionBar(
                          count: selectedSongs.length,
                          total: queue.length,
                          removeTooltip: '从队列移除',
                          removeIcon: Icons.playlist_remove_rounded,
                          onSelectAll: () => setState(() {
                            if (_selected.length == queue.length) {
                              _selected.clear();
                            } else {
                              _selected
                                ..clear()
                                ..addAll(queue.map((e) => e.path));
                            }
                          }),
                          onPlay: () {
                            player.playQueue(selectedSongs);
                            Navigator.of(context).pop();
                          },
                          onPlayNext: () {
                            for (final s in selectedSongs.reversed) {
                              player.addToQueueNext(s);
                            }
                          },
                          onAddToPlaylist: () =>
                              _addToPlaylist(context, selectedSongs),
                          onForget: () {
                            for (final s in selectedSongs) {
                              final idx = player.queue.indexWhere(
                                (e) => e.path == s.path,
                              );
                              if (idx >= 0) player.removeFromQueue(idx);
                            }
                            setState(_selected.clear);
                          },
                          onClose: () => setState(() {
                            _selectionMode = false;
                            _selected.clear();
                          }),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _addToPlaylist(BuildContext context, List<Song> songs) async {
    final service = context.read<PlaylistService>();
    final chosen = await showDialog<Playlist>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('加入歌单'),
        children: [
          for (final p in service.playlists)
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx).pop(p),
              child: Text('${p.name}（${p.songPaths.length}）'),
            ),
          if (service.playlists.isEmpty)
            const Padding(padding: EdgeInsets.all(18), child: Text('还没有歌单')),
        ],
      ),
    );
    if (chosen != null) service.addSongs(chosen, songs);
  }
}

class _QueueRow extends StatelessWidget {
  const _QueueRow({
    super.key,
    required this.index,
    required this.song,
    required this.current,
    required this.selectionMode,
    required this.selected,
    required this.dragging,
    required this.onTap,
    required this.onLongPress,
    required this.onRemove,
  });

  final int index;
  final Song song;
  final bool current;
  final bool selectionMode;
  final bool selected;
  final bool dragging;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 整行即拖拽把手（对齐原项目 draggable 行 + cursor-grab）
    return ReorderableDragStartListener(
      index: index,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
        child: Material(
          color: selected
              ? scheme.secondaryContainer
              : current
              ? scheme.surfaceContainerHighest
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            onLongPress: onLongPress,
            child: Opacity(
              opacity: dragging ? 0.55 : 1,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  children: [
                    SizedBox(
                      width: 26,
                      child: selectionMode
                          ? Icon(
                              selected
                                  ? Icons.check_circle_rounded
                                  : Icons.circle_outlined,
                              size: 18,
                              color: selected ? scheme.primary : scheme.outline,
                            )
                          : Text(
                              '${index + 1}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                                fontWeight: FontWeight.w600,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                    ),
                    const SizedBox(width: 6),
                    CoverArt(path: song.coverPath, size: 44, radius: 8),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            song.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13.5,
                              color: current ? scheme.primary : null,
                            ),
                          ),
                          Text(
                            song.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      formatDuration(song.duration),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    _RemoveButton(onTap: onRemove),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 移除按钮：悬停变红（原项目 hover:bg-rose-500/15 hover:text-rose-300）
class _RemoveButton extends StatefulWidget {
  const _RemoveButton({required this.onTap});
  final VoidCallback onTap;

  @override
  State<_RemoveButton> createState() => _RemoveButtonState();
}

class _RemoveButtonState extends State<_RemoveButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return TooltipSemanticsBoundary(
      child: Tooltip(
        message: '从播放列表移除',
        child: MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: Material(
            color: _hover ? scheme.error.withOpacity(0.15) : Colors.transparent,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.onTap,
              child: SizedBox(
                width: 28,
                height: 28,
                child: Icon(
                  Icons.close_rounded,
                  size: 15,
                  color: _hover ? scheme.error : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
