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
                // 原项目：两个描边小按钮，当前播放模式用强调色描边
                _ModeButton(
                  label: '顺序播放',
                  icon: Icons.playlist_play_rounded,
                  active: context.watch<PlayerService>().mode ==
                      PlayMode.sequential,
                  onPressed: () {
                    player.setMode(PlayMode.sequential);
                    player.playQueue(playTargets!);
                  },
                ),
                const SizedBox(width: 10),
                _ModeButton(
                  label: '随机播放',
                  icon: Icons.shuffle_rounded,
                  active:
                      context.watch<PlayerService>().mode == PlayMode.shuffle,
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

/// 字母分组标题：整条圆角背景带 + 大号黑体，点击可打开字母选择器
class GroupHeader extends StatelessWidget {
  const GroupHeader({super.key, required this.label, this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
      child: Material(
        color: scheme.surfaceContainerHigh.withOpacity(0.92),
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Text(
              label,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900),
            ),
          ),
        ),
      ),
    );
  }
}

/// 页头上的「顺序播放 / 随机播放」描边按钮
class _ModeButton extends StatelessWidget {
  const _ModeButton({
    required this.label,
    required this.icon,
    required this.active,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return OutlinedButton.icon(
      icon: Icon(icon, size: 18),
      label: Text(label),
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: active ? scheme.primary : scheme.onSurface,
        side: BorderSide(color: active ? scheme.primary : scheme.outlineVariant),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }
}
