import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../desktop_lyrics/desktop_lyrics_controller.dart';
import '../../models/models.dart';
import '../../services/playlist_service.dart';
import '../../services/settings_service.dart';
import '../nav.dart';
import '../now_playing/cover_layer.dart';
import '../now_playing/now_playing_controller.dart';
import 'cover_art.dart';
import 'song_tile.dart' show formatDuration;

const double kBottomBarHeight = 94;

/// 底栏播放控制条。
///
/// **全局唯一实例**：全屏歌词是覆盖层，底栏始终是同一个 widget，不会重建；
/// 全屏时仅随 HUD 淡入淡出。封面不画在这里，而是由根 Stack 上的 [CoverLayer]
/// 绘制，这里只留一个会上报矩形的 [FooterCoverSlot] 槽位。
class BottomBar extends StatelessWidget {
  const BottomBar({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final player = context.watch<PlayerService>();
    final settings = context.watch<SettingsService>();
    final np = context.watch<NowPlayingController>();
    final song = player.current;

    return Container(
      height: kBottomBarHeight,
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        border: Border(top: BorderSide(color: scheme.outlineVariant.withOpacity(0.6))),
      ),
      child: Column(
        children: [
          // ---------------- 进度条（贴着底栏顶边） ----------------
          SizedBox(
            height: 10,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
              ),
              child: Slider(
                value: player.progress.clamp(0.0, 1.0),
                onChanged:
                    song == null ? null : (v) => player.seek(player.duration * v),
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
              child: Row(
                children: [
                  // ============ 左：封面槽 + 歌曲信息 ============
                  SizedBox(
                    width: 310,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        // 封面槽：全屏 cover/mix 模式下封面飞走，这里留空
                        const Align(
                          alignment: Alignment.centerLeft,
                          child: FooterCoverSlot(size: 56),
                        ),
                        // 文字信息：封面飞走时整体左移 68px（对齐原项目）
                        // 点击标题 / 艺术家同样开关全屏歌词（封面可能已飞走）
                        AnimatedPositioned(
                          duration: kCoverMoveDuration,
                          curve: kCoverMoveCurve,
                          left: np.footerSlotTakenOver ? 0 : 68,
                          right: 0,
                          top: 0,
                          bottom: 0,
                          child: song == null
                              ? Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text('未在播放',
                                      style: theme.textTheme.bodyMedium?.copyWith(
                                          color: scheme.onSurfaceVariant)),
                                )
                              : Row(
                                  children: [
                                    Expanded(
                                      child: _FooterInfoButton(
                                        song: song,
                                        onTap: np.toggle,
                                        open: np.isOpen,
                                      ),
                                    ),
                                    IconButton(
                                      iconSize: 18,
                                      tooltip: '喜欢',
                                      icon: Icon(context
                                              .watch<PlaylistService>()
                                              .isFavorite(song)
                                          ? Icons.favorite_rounded
                                          : Icons.favorite_border_rounded),
                                      color: context
                                              .watch<PlaylistService>()
                                              .isFavorite(song)
                                          ? scheme.primary
                                          : null,
                                      onPressed: () => context
                                          .read<PlaylistService>()
                                          .toggleFavorite(song),
                                    ),
                                  ],
                                ),
                        ),
                      ],
                    ),
                  ),

                  // ============ 中：时间 + 传输控制 ============
                  Expanded(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(formatDuration(player.position),
                            style: theme.textTheme.labelSmall
                                ?.copyWith(color: scheme.onSurfaceVariant)),
                        const SizedBox(width: 14),
                        IconButton(
                          tooltip: player.mode.label,
                          icon: Icon(player.mode.icon),
                          color: player.mode == PlayMode.sequential
                              ? null
                              : scheme.primary,
                          onPressed: player.cycleMode,
                        ),
                        IconButton(
                          tooltip: '上一首',
                          icon: const Icon(Icons.skip_previous_rounded),
                          onPressed: player.previous,
                        ),
                        IconButton.filled(
                          iconSize: 26,
                          style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
                          icon: Icon(player.playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded),
                          onPressed: player.toggle,
                        ),
                        IconButton(
                          tooltip: '下一首',
                          icon: const Icon(Icons.skip_next_rounded),
                          onPressed: () => player.next(),
                        ),
                        IconButton(
                          tooltip: '停止',
                          icon: const Icon(Icons.stop_rounded),
                          onPressed: song == null ? null : player.stop,
                        ),
                        const SizedBox(width: 14),
                        Text(formatDuration(player.duration),
                            style: theme.textTheme.labelSmall
                                ?.copyWith(color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),

                  // ============ 右：工具 ============
                  SizedBox(
                    width: 310,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TranslationButton(player: player),
                        IconButton(
                          tooltip: '桌面歌词',
                          icon: const Icon(Icons.subtitles_outlined),
                          color: settings.desktopLyricOpen ? scheme.primary : null,
                          onPressed: () =>
                              DesktopLyricsController.instance.toggle(context),
                        ),
                        IconButton(
                          tooltip: '均衡器 / 频谱',
                          icon: const Icon(Icons.graphic_eq_rounded),
                          color: settings.eqEnabled ? scheme.primary : null,
                          onPressed: () => AppNav.nav.pushNamed('/eq'),
                        ),
                        const _SpeedButton(),
                        const _VolumeButton(),
                        IconButton(
                          tooltip: '播放队列',
                          icon: const Icon(Icons.queue_music_rounded),
                          onPressed: () => _showQueue(context),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showQueue(BuildContext context) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      constraints: const BoxConstraints(maxHeight: 560, maxWidth: 720),
      builder: (ctx) {
        final player = ctx.watch<PlayerService>();
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(
                children: [
                  Text('播放队列 · ${player.queue.length} 首',
                      style: Theme.of(ctx).textTheme.titleMedium),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: player.clearQueue,
                    icon: const Icon(Icons.clear_all_rounded, size: 18),
                    label: const Text('清空'),
                  ),
                ],
              ),
            ),
            const Divider(height: 12),
            Expanded(
              child: ReorderableListView.builder(
                buildDefaultDragHandles: false,
                itemCount: player.queue.length,
                onReorder: player.reorderQueue,
                itemBuilder: (_, i) {
                  final s = player.queue[i];
                  final cur = player.queueIndex == i;
                  return ListTile(
                    key: ValueKey('${s.path}#$i'),
                    leading: CoverArt(path: s.coverPath, size: 40, radius: 6),
                    title: Text(s.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: cur ? Theme.of(ctx).colorScheme.primary : null,
                            fontWeight: cur ? FontWeight.w700 : null)),
                    subtitle:
                        Text(s.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(formatDuration(s.duration)),
                        IconButton(
                          iconSize: 18,
                          tooltip: '从队列移除',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => player.removeFromQueue(i),
                        ),
                        ReorderableDragStartListener(
                          index: i,
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 4),
                            child: Icon(Icons.drag_handle_rounded, size: 20),
                          ),
                        ),
                      ],
                    ),
                    onTap: () => player.playQueue(player.queue, startIndex: i),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 倍速：文字按钮 + 弹出面板（0.1 ~ 3.0）
class _SpeedButton extends StatelessWidget {
  const _SpeedButton();

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final rate = settings.playbackRate;
    return Tooltip(
      message: '播放速度',
      child: TextButton(
        style: TextButton.styleFrom(
          minimumSize: const Size(50, 36),
          padding: const EdgeInsets.symmetric(horizontal: 6),
        ),
        onPressed: () => showDialog(
          context: context,
          builder: (ctx) {
            final s = ctx.watch<SettingsService>();
            return AlertDialog(
              title: const Text('播放速度'),
              content: SizedBox(
                width: 480,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('${s.playbackRate.toStringAsFixed(1)}×',
                        style: Theme.of(ctx).textTheme.headlineSmall),
                    Slider(
                      min: 0.1,
                      max: 3.0,
                      divisions: 29,
                      value: s.playbackRate.clamp(0.1, 3.0),
                      onChanged: (v) =>
                          ctx.read<PlayerService>().setRate(double.parse(v.toStringAsFixed(1))),
                    ),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final r in const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
                          OutlinedButton(
                            onPressed: () => ctx.read<PlayerService>().setRate(r),
                            child: Text('${r}×'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('完成')),
              ],
            );
          },
        ),
        child: Text('${rate.toStringAsFixed(1)}×',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: rate == 1.0
                  ? Theme.of(context).colorScheme.onSurfaceVariant
                  : Theme.of(context).colorScheme.primary,
            )),
      ),
    );
  }
}

class _VolumeButton extends StatelessWidget {
  const _VolumeButton();

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerService>();
    final settings = context.watch<SettingsService>();
    final muted = settings.muted || settings.volume == 0;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: muted ? '取消静音' : '静音',
          icon: Icon(muted
              ? Icons.volume_off_rounded
              : settings.volume < 45
                  ? Icons.volume_down_rounded
                  : Icons.volume_up_rounded),
          onPressed: player.toggleMute,
        ),
        SizedBox(
          width: 86,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
            ),
            child: Slider(
              value: muted ? 0 : settings.volume.clamp(0, 100),
              max: 100,
              onChanged: player.setVolume,
            ),
          ),
        ),
      ],
    );
  }
}

/// 歌词翻译按钮。没有翻译的歌曲按钮变灰且不可点击。
class TranslationButton extends StatelessWidget {
  const TranslationButton({super.key, required this.player});

  final PlayerService player;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = player.hasTranslation;
    final on = player.translationEnabled;
    return Tooltip(
      message: enabled ? (on ? '关闭歌词翻译' : '显示歌词翻译') : '该歌曲没有翻译',
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 180),
        opacity: enabled ? 1 : 0.38,
        child: IconButton(
          icon: const Icon(Icons.translate_rounded),
          color: on ? scheme.primary : scheme.onSurfaceVariant,
          onPressed: enabled ? player.toggleTranslation : null,
        ),
      ),
    );
  }
}

/// 悬停时滚动的跑马灯文本（对齐原项目 MarqueeText）
class MarqueeText extends StatefulWidget {
  const MarqueeText({super.key, required this.text, this.style});
  final String text;
  final TextStyle? style;

  @override
  State<MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<MarqueeText> {
  final ScrollController _controller = ScrollController();
  bool _running = false;

  Future<void> _start() async {
    if (_running) return;
    _running = true;
    while (_running && mounted && _controller.hasClients) {
      final max = _controller.position.maxScrollExtent;
      if (max <= 0) break;
      await _controller.animateTo(max,
          duration: Duration(milliseconds: (max * 28).round() + 600),
          curve: Curves.linear);
      if (!_running || !mounted) break;
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (!_running || !mounted || !_controller.hasClients) break;
      await _controller.animateTo(0,
          duration: const Duration(milliseconds: 420), curve: Curves.easeOut);
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    _running = false;
  }

  void _stop() {
    _running = false;
    if (_controller.hasClients) {
      _controller.animateTo(0,
          duration: const Duration(milliseconds: 240), curve: Curves.easeOut);
    }
  }

  @override
  void dispose() {
    _running = false;
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => _start(),
      onExit: (_) => _stop(),
      child: SingleChildScrollView(
        controller: _controller,
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        child: Text(widget.text, maxLines: 1, style: widget.style),
      ),
    );
  }
}

/// 底栏歌曲信息（标题 + 艺术家）。
/// 点击 = 开/收全屏歌词（与封面按钮一致，对齐原项目：两者都 setLyricsOpen(!prev)）；
/// 右键 = 跳转艺术家 / 专辑 / 歌曲信息。
class _FooterInfoButton extends StatelessWidget {
  const _FooterInfoButton({
    required this.song,
    required this.onTap,
    required this.open,
  });

  final Song song;
  final VoidCallback onTap;
  final bool open;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: open ? '收起全屏歌词' : '打开全屏歌词（右键可跳转艺术家 / 专辑）',
      waitDuration: const Duration(milliseconds: 600),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        onSecondaryTapDown: (d) => _menu(context, d.globalPosition),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              MarqueeText(
                text: song.title,
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 2),
              MarqueeText(
                text: song.artist,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _menu(BuildContext context, Offset position) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final value = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
          position.dx, position.dy, overlay.size.width - position.dx, 0),
      items: const [
        PopupMenuItem(
            value: 'artist',
            child: ListTile(
                leading: Icon(Icons.person_outline), title: Text('转到艺术家'))),
        PopupMenuItem(
            value: 'album',
            child: ListTile(
                leading: Icon(Icons.album_outlined), title: Text('转到专辑'))),
        PopupMenuDivider(),
        PopupMenuItem(
            value: 'info',
            child: ListTile(
                leading: Icon(Icons.info_outline_rounded), title: Text('歌曲信息'))),
      ],
    );
    switch (value) {
      case 'artist':
        AppNav.openArtist(song.primaryArtist);
      case 'album':
        AppNav.openAlbum(song.albumKey);
      case 'info':
        AppNav.openTrackInfo(song);
    }
  }
}
