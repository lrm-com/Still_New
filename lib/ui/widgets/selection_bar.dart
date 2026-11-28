import 'package:flutter/material.dart';

import 'tooltip_semantics_boundary.dart';

/// 多选批量操作条（歌曲列表 / 队列面板共用）。
/// 从 grouped_song_list.dart 抽出来，保证两处的批量操作长得一样、行为一致。
class SelectionActionBar extends StatelessWidget {
  const SelectionActionBar({
    super.key,
    required this.count,
    required this.total,
    required this.onSelectAll,
    required this.onPlay,
    required this.onPlayNext,
    required this.onAddToPlaylist,
    required this.onForget,
    required this.onClose,
    this.onInfo,
    this.removeTooltip = '从音乐库移除',
    this.removeIcon = Icons.playlist_remove_rounded,
  });

  final int count;
  final int total;
  final VoidCallback onSelectAll;
  final VoidCallback onPlay;
  final VoidCallback onPlayNext;
  final VoidCallback onAddToPlaylist;
  final VoidCallback onForget;
  final VoidCallback onClose;
  final VoidCallback? onInfo;

  /// 「从音乐库移除」按钮的文案/图标（队列面板里语义是「从队列移除」）
  final String removeTooltip;
  final IconData removeIcon;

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
          TooltipSemanticsBoundary(
            child: IconButton(
              tooltip: '退出多选',
              icon: const Icon(Icons.close_rounded),
              onPressed: onClose,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            '已选 $count / $total',
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: scheme.onSecondaryContainer,
              fontWeight: FontWeight.w700,
            ),
          ),
          const Spacer(),
          TextButton.icon(
            onPressed: onSelectAll,
            icon: const Icon(Icons.select_all_rounded, size: 18),
            label: Text(count == total ? '取消全选' : '全选'),
          ),
          TooltipSemanticsBoundary(
            child: IconButton(
              tooltip: '播放所选',
              icon: const Icon(Icons.play_arrow_rounded),
              onPressed: count == 0 ? null : onPlay,
            ),
          ),
          TooltipSemanticsBoundary(
            child: IconButton(
              tooltip: '下一首播放',
              icon: const Icon(Icons.playlist_play_rounded),
              onPressed: count == 0 ? null : onPlayNext,
            ),
          ),
          TooltipSemanticsBoundary(
            child: IconButton(
              tooltip: '加入歌单',
              icon: const Icon(Icons.playlist_add_rounded),
              onPressed: count == 0 ? null : onAddToPlaylist,
            ),
          ),
          TooltipSemanticsBoundary(
            child: IconButton(
              tooltip: '歌曲信息（仅单选）',
              icon: const Icon(Icons.info_outline_rounded),
              onPressed: onInfo,
            ),
          ),
          TooltipSemanticsBoundary(
            child: IconButton(
              tooltip: removeTooltip,
              icon: Icon(removeIcon),
              onPressed: count == 0 ? null : onForget,
            ),
          ),
        ],
      ),
    );
  }
}
