import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../models/models.dart';

/// 通用页头：大标题 + 数量 + 右侧操作 + 「列表循环 / 随机播放」按钮
class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.count,
    this.actions = const [],
    this.playTargets,
    this.showBack = false,
    this.subtitle,
  });

  final String title;
  final int? count;
  final List<Widget> actions;
  final List<Song>? playTargets;
  final bool showBack;
  final Widget? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final player = context.read<PlayerService>();
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 18, 24, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (showBack)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: IconButton(
                    icon: const Icon(Icons.arrow_back_rounded),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ),
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.displaySmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              if (count != null) ...[
                const SizedBox(width: 14),
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text('$count',
                      style: theme.textTheme.titleLarge?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant)),
                ),
              ],
              const Spacer(),
              ...actions,
            ],
          ),
          if (subtitle != null) ...[const SizedBox(height: 6), subtitle!],
          if (playTargets != null && playTargets!.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.repeat_rounded, size: 18),
                  label: const Text('列表循环'),
                  onPressed: () {
                    player.setMode(PlayMode.listLoop);
                    player.playQueue(playTargets!);
                  },
                ),
                const SizedBox(width: 12),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.shuffle_rounded, size: 18),
                  label: const Text('随机播放'),
                  onPressed: () {
                    player.setMode(PlayMode.shuffle);
                    player.playQueue(playTargets!, shuffle: true);
                  },
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// 字母分组标题
class GroupHeader extends StatelessWidget {
  const GroupHeader({super.key, required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 16, 0, 6),
      child: Text(
        label,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: Theme.of(context).colorScheme.primary,
            ),
      ),
    );
  }
}

class EmptyHint extends StatelessWidget {
  const EmptyHint({super.key, required this.icon, required this.text, this.action});
  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 56, color: scheme.onSurfaceVariant.withOpacity(0.6)),
          const SizedBox(height: 14),
          Text(text, style: TextStyle(color: scheme.onSurfaceVariant)),
          if (action != null) ...[const SizedBox(height: 18), action!],
        ],
      ),
    );
  }
}
