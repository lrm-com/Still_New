import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../desktop_lyrics/desktop_lyrics_controller.dart';
import '../../models/models.dart';
import '../../services/settings_service.dart';
import '../nav.dart';
import '../now_playing/cover_layer.dart';
import '../now_playing/now_playing_controller.dart';
import '../../audio/audio_engine.dart' show kEqPresets;
import 'popover.dart';
import 'queue_panel.dart';
import 'slider_marks.dart';
import 'still_slider.dart';
import 'spectrum.dart';
import 'song_tile.dart' show formatDuration;

/// Track that bleeds to the viewport edges — original uses `left:0 right:0`.
class _EdgeTrackShape extends RoundedRectSliderTrackShape {
  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final trackHeight = sliderTheme.trackHeight ?? 3;
    final trackLeft = offset.dx;
    final trackTop = offset.dy + (parentBox.size.height - trackHeight) / 2;
    final trackWidth = parentBox.size.width;
    return Rect.fromLTWH(trackLeft, trackTop, trackWidth, trackHeight);
  }
}

const double kBottomBarHeight = 94;

/// 底栏播放控制条。
///
/// **全局唯一实例**：全屏歌词是覆盖层，底栏始终是同一个 widget，不会重建；
/// 全屏时仅随 HUD 淡入淡出。封面不画在这里，而是由根 Stack 上的 [CoverLayer]
/// 绘制，这里只留一个固定 56px 的占位。
class BottomBar extends StatelessWidget {
  const BottomBar({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // 分层 HUD：进度/中部控制/右侧工具随 HUD 淡出，信息区常驻可点（无歌也能开全屏）
    final hudVisible = context.select<NowPlayingController, bool>((c) => c.hudVisible);
    final isOpen = context.select<NowPlayingController, bool>((c) => c.isOpen);
    final hudActive = !isOpen || hudVisible;
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      // 900 以下隐藏右侧工具，给居中的播放控制留出对称空间；
      // 760 以下进一步收窄信息区，避免与居中控制重叠。
      final compact = width < 900;
      final tiny = width < 520;
      final infoWidth = width < 760 ? 140.0 : (compact ? 220.0 : 310.0);
      return Container(
        height: kBottomBarHeight,
        decoration: BoxDecoration(
          color: scheme.surfaceContainer,
          border: Border(
            top: BorderSide(color: scheme.outlineVariant.withOpacity(0.6)),
          ),
        ),
        child: Column(
          children: [
            AnimatedOpacity(
              duration: const Duration(milliseconds: 220),
              opacity: hudActive ? 1 : 0,
              child: IgnorePointer(
                ignoring: !hudActive,
                child: const _FooterProgress(),
              ),
            ),
            Expanded(
              child: Padding(
                padding: EdgeInsets.fromLTRB(compact ? 8 : 14, 0, compact ? 8 : 14, 6),
                child: tiny
                    ? Row(
                        children: [
                          Expanded(child: _FooterInfoArea(width: width - 72)),
                          const _CompactPlayButton(),
                        ],
                      )
                    : Stack(
                        children: [
                          // 播放控制始终相对整个窗口居中；左侧信息区/右侧工具区
                          // 各自贴边，不参与中线计算（原项目 footer 是 grid 居中）。
                          Positioned.fill(
                            child: Align(
                              alignment: Alignment.center,
                              child: AnimatedOpacity(
                                duration: const Duration(milliseconds: 220),
                                opacity: hudActive ? 1 : 0,
                                child: IgnorePointer(
                                  ignoring: !hudActive,
                                  child: _TransportCluster(compact: compact),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            left: 0,
                            top: 0,
                            bottom: 0,
                            child: _FooterInfoArea(width: infoWidth),
                          ),
                          if (!compact)
                            Positioned(
                              right: 0,
                              top: 0,
                              bottom: 0,
                              child: AnimatedOpacity(
                                duration: const Duration(milliseconds: 220),
                                opacity: hudActive ? 1 : 0,
                                child: IgnorePointer(
                                  ignoring: !hudActive,
                                  child: const _FooterTools(),
                                ),
                              ),
                            ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      );
    });
  }
}

/// Bottom progress — mirrors original Still's `player-progress`:
/// 3px tall, edge-to-edge (left:0 right:0 top:0), no thumb, full-bleed.
/// Original CSS: `height:3px; ::-webkit-slider-thumb {width:0;height:0}`
class _FooterProgress extends StatelessWidget {
  const _FooterProgress();

  @override
  Widget build(BuildContext context) {
    final player = context.read<PlayerService>();
    final scheme = Theme.of(context).colorScheme;
    final hasSong = context.select<PlayerService, bool>((p) => p.current != null);
    final duration = context.select<PlayerService, Duration>((p) => p.duration);
    return SizedBox(
      height: 4,
      width: double.infinity,
      child: ValueListenableBuilder<double>(
        valueListenable: player.progressNotifier,
        builder: (_, progress, __) => SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 0),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 0),
            activeTrackColor: scheme.primary,
            inactiveTrackColor: scheme.outlineVariant.withOpacity(0.38),
            thumbColor: Colors.transparent,
            overlayColor: Colors.transparent,
            trackShape: _EdgeTrackShape(),
            showValueIndicator: ShowValueIndicator.never,
          ),
          child: Slider(
            value: progress.clamp(0.0, 1.0).toDouble(),
            min: 0,
            max: 1,
            onChanged: hasSong ? (v) => player.seek(duration * v) : null,
          ),
        ),
      ),
    );
  }
}

class _FooterInfoArea extends StatelessWidget {
  const _FooterInfoArea({required this.width});

  final double width;

  @override
  Widget build(BuildContext context) {
    final song = context.select<PlayerService, Song?>((player) => player.current);
    final covered = context.select<NowPlayingController, bool>(
      (controller) => controller.footerSlotTakenOver,
    );
    final isOpen = context.select<NowPlayingController, bool>(
      (controller) => controller.isOpen,
    );
    final np = context.read<NowPlayingController>();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // 封面槽始终占位（CoverLayer 画真封面）；信息区无论有无歌曲都可点“开”全屏，
    // 关仅由标题/艺术家承担，封面点击从不关闭（CoverLayer 已改 open-only）。
    return SizedBox(
      width: width,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          const Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(width: 56, height: 56),
          ),
          AnimatedPositioned(
            duration: kCoverMoveDuration,
            curve: kCoverMoveCurve,
            left: covered ? 0 : 68,
            right: 0,
            top: 0,
            bottom: 0,
            child: song == null
                ? _IdleInfoButton(
                    theme: theme,
                    scheme: scheme,
                    onToggle: np.toggle,
                  )
                : _FooterInfoButton(
                    song: song,
                    onTap: () {
                      if (np.isOpen) {
                        np.close();
                      } else {
                        np.open();
                      }
                    },
                    open: isOpen,
                  ),
          ),
        ],
      ),
    );
  }
}

/// 极窄窗口只保留一个播放/暂停键，避免 310px 信息区 + 传输键的硬溢出。
class _CompactPlayButton extends StatelessWidget {
  const _CompactPlayButton();

  @override
  Widget build(BuildContext context) {
    final player = context.read<PlayerService>();
    final playing = context.select<PlayerService, bool>((p) => p.playing);
    return IconButton.filled(
      tooltip: playing ? '暂停' : '播放',
      iconSize: 22,
      style: IconButton.styleFrom(
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.all(8),
      ),
      icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
      onPressed: player.toggle,
    );
  }
}

/// 无歌曲时的占位：同样可点开全屏（空状态歌词页）
class _IdleInfoButton extends StatelessWidget {
  const _IdleInfoButton({
    required this.theme,
    required this.scheme,
    required this.onToggle,
  });
  final ThemeData theme;
  final ColorScheme scheme;
  final VoidCallback onToggle;
  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onToggle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('静听',
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w600)),
              Text('此刻有声',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
      );
}

class _TransportCluster extends StatelessWidget {
  const _TransportCluster({this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (!compact) ...[
            const _PositionLabel(),
            const SizedBox(width: 14),
          ],
          _TransportButtons(compact: compact),
          if (!compact) ...[
            const SizedBox(width: 14),
            const _DurationLabel(),
          ],
        ],
      );
}

class _PositionLabel extends StatelessWidget {
  const _PositionLabel();

  @override
  Widget build(BuildContext context) {
    final player = context.read<PlayerService>();
    return ValueListenableBuilder<Duration>(
      valueListenable: player.positionNotifier,
      builder: (_, position, __) => Text(
        formatDuration(position),
        style: Theme.of(context)
            .textTheme
            .labelSmall
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }
}

class _DurationLabel extends StatelessWidget {
  const _DurationLabel();

  @override
  Widget build(BuildContext context) {
    final duration = context.select<PlayerService, Duration>((p) => p.duration);
    return Text(
      formatDuration(duration),
      style: Theme.of(context)
          .textTheme
          .labelSmall
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    );
  }
}

class _TransportButtons extends StatelessWidget {
  const _TransportButtons({this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final state = context.select<PlayerService, (PlayMode, bool)>(
      (p) => (p.mode, p.playing),
    );
    final canStop = context.select<PlayerService, bool>(
      (p) => p.current != null && (p.playing || p.progress > 0),
    );
    final player = context.read<PlayerService>();
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!compact)
          IconButton(
            tooltip: state.$1.label,
            icon: Icon(state.$1.icon),
            color: state.$1 == PlayMode.sequential ? null : scheme.primary,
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
          icon: Icon(state.$2 ? Icons.pause_rounded : Icons.play_arrow_rounded),
          onPressed: player.toggle,
        ),
        IconButton(
          tooltip: '下一首',
          icon: const Icon(Icons.skip_next_rounded),
          onPressed: () => player.next(),
        ),
        if (!compact)
          IconButton(
            tooltip: '停止',
            icon: const Icon(Icons.stop_rounded),
            onPressed: canStop ? player.stop : null,
          ),
      ],
    );
  }
}

class _FooterTools extends StatelessWidget {
  const _FooterTools();

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: const [
          _DesktopLyricsButton(),
          _EqButton(),
          _SpeedButton(),
          _VolumeButton(),
          _QueueButton(),
        ],
      );
}

class _DesktopLyricsButton extends StatelessWidget {
  const _DesktopLyricsButton();

  @override
  Widget build(BuildContext context) {
    final open = context.select<SettingsService, bool>((s) => s.desktopLyricOpen);
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: '桌面歌词',
      icon: const Icon(Icons.subtitles_outlined),
      color: open ? scheme.primary : null,
      onPressed: () => DesktopLyricsController.instance.toggle(context),
    );
  }
}

/// 播放列表按钮：打开时描强调色圆环（原项目 queueOpen 的样式）
class _QueueButton extends StatefulWidget {
  const _QueueButton();

  @override
  State<_QueueButton> createState() => _QueueButtonState();
}

class _QueueButtonState extends State<_QueueButton> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: '播放列表',
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () async {
          setState(() => _open = true);
          await showQueuePanel(context);
          if (mounted) setState(() => _open = false);
        },
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border:
                Border.all(color: _open ? scheme.primary : Colors.transparent),
          ),
          child: Icon(Icons.queue_music_rounded,
              size: 20,
              color: _open ? scheme.primary : scheme.onSurfaceVariant),
        ),
      ),
    );
  }
}

/// 倍速：圆角文字按钮 + 上方浮层（0.1 ~ 3.0），对齐原项目 speedPanel
class _SpeedButton extends StatefulWidget {
  const _SpeedButton();

  @override
  State<_SpeedButton> createState() => _SpeedButtonState();
}

class _SpeedButtonState extends State<_SpeedButton> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rate = context.select<SettingsService, double>((s) => s.playbackRate);
    final accent = _open || (rate - 1).abs() > 0.001;
    return Tooltip(
      message: '倍速',
      child: Builder(builder: (btnCtx) {
        return InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () async {
            setState(() => _open = true);
            await showPopover(
              context: btnCtx,
              width: 560,
              builder: (ctx) => const _SpeedPanel(),
            );
            if (mounted) setState(() => _open = false);
          },
          child: Container(
            height: 36,
            constraints: const BoxConstraints(minWidth: 48),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: accent ? scheme.primary : Colors.transparent,
              ),
            ),
            child: Text(
              formatRate(rate),
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 13,
                color: accent ? scheme.primary : scheme.onSurfaceVariant,
              ),
            ),
          ),
        );
      }),
    );
  }
}

/// `1x` / `1.25x`（原项目 toRateText：整数不带小数点）
String formatRate(double rate) {
  final text = rate.toStringAsFixed(2);
  final trimmed =
      text.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  return '${trimmed}x';
}

class _SpeedPanel extends StatelessWidget {
  const _SpeedPanel();

  @override
  Widget build(BuildContext context) {
    final rate = context.select<SettingsService, double>((s) => s.playbackRate)
        .clamp(0.1, 3.0)
        .toDouble();
    final player = context.read<PlayerService>();
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('播放速度',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          Text(formatRate(rate),
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          StillSlider(
            min: 0.1,
            max: 3.0,
            divisions: 29,
            value: rate,
            label: formatRate(rate),
            onChanged: (v) => player.setRate(double.parse(v.toStringAsFixed(2))),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: SliderPresetMarks(
              min: 0.1,
              max: 3,
              values: const [0.1, 0.5, 1, 1.25, 1.5, 2, 3],
              active: rate,
              format: formatRate,
              onSelect: player.setRate,
            ),
          ),
        ],
      ),
    );
  }
}

/// 音量：图标按钮 + 上方浮层（静音圆钮 + 滑杆 + 大号百分比）
class _VolumeButton extends StatefulWidget {
  const _VolumeButton();

  @override
  State<_VolumeButton> createState() => _VolumeButtonState();
}

class _VolumeButtonState extends State<_VolumeButton> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final volumeState = context.select<SettingsService, (double, bool)>(
        (s) => (s.volume, s.muted));
    final volume = volumeState.$1;
    final muted = volumeState.$2 || volume == 0;
    return Tooltip(
      message: '音量',
      child: Builder(builder: (btnCtx) {
        return InkWell(
          customBorder: const CircleBorder(),
          onTap: () async {
            setState(() => _open = true);
            await showPopover(
              context: btnCtx,
              width: 320,
              builder: (ctx) => const _VolumePanel(),
            );
            if (mounted) setState(() => _open = false);
          },
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                  color: _open ? scheme.primary : Colors.transparent),
            ),
            child: Icon(
              muted
                  ? Icons.volume_off_rounded
                  : volume < 45
                      ? Icons.volume_down_rounded
                      : Icons.volume_up_rounded,
              size: 20,
              color: _open ? scheme.primary : scheme.onSurfaceVariant,
            ),
          ),
        );
      }),
    );
  }
}

class _VolumePanel extends StatelessWidget {
  const _VolumePanel();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final volumeState = context.select<SettingsService, (double, bool)>(
        (s) => (s.volume, s.muted));
    final player = context.read<PlayerService>();
    final volume = volumeState.$1;
    final muted = volumeState.$2 || volume == 0;
    final value = muted ? 0.0 : volume.clamp(0.0, 100.0).toDouble();
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
      child: Row(
        children: [
          Material(
            color: scheme.surfaceContainerHighest,
            shape: CircleBorder(side: BorderSide(color: scheme.outlineVariant)),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: player.toggleMute,
              child: SizedBox(
                width: 40,
                height: 40,
                child: Icon(
                    muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                    size: 20),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: StillSlider(
              value: value,
              max: 100,
              divisions: 100,
              label: '${value.round()}%',
              onChanged: player.setVolume,
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 66,
            child: Text('${value.round()}%',
                textAlign: TextAlign.right,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.visible,
                style: const TextStyle(
                    fontSize: 20, fontWeight: FontWeight.w900)),
          ),
        ],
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


/// 均衡器 / 频谱按钮：贴着按钮弹出的小面板（与倍速、音量同一套交互）。
/// 面板里直接给出实时频谱、EQ 总开关、预设与样式切换，
/// 需要细调时再从「打开完整均衡器」进整页。
class _EqButton extends StatefulWidget {
  const _EqButton();

  @override
  State<_EqButton> createState() => _EqButtonState();
}

class _EqButtonState extends State<_EqButton> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final eqEnabled = context.select<SettingsService, bool>((s) => s.eqEnabled);
    final active = _open || eqEnabled;
    return Tooltip(
      message: '均衡器 / 频谱',
      child: Builder(builder: (btnCtx) {
        return InkWell(
          customBorder: const CircleBorder(),
          onTap: () async {
            setState(() => _open = true);
            await showPopover(
              context: btnCtx,
              width: 380,
              builder: (ctx) => const _EqPanel(),
            );
            if (mounted) setState(() => _open = false);
          },
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border:
                  Border.all(color: _open ? scheme.primary : Colors.transparent),
            ),
            child: Icon(
              Icons.graphic_eq_rounded,
              size: 20,
              color: active ? scheme.primary : scheme.onSurfaceVariant,
            ),
          ),
        );
      }),
    );
  }
}

class _EqPanel extends StatelessWidget {
  const _EqPanel();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final settings = context.watch<SettingsService>();
    final player = context.watch<PlayerService>();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('均衡器',
                  style: theme.textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700)),
              const Spacer(),
              Switch(
                value: settings.eqEnabled,
                onChanged: (v) {
                  settings.eqEnabled = v;
                  player.applyEq();
                },
              ),
            ],
          ),
          // 实时频谱
          Container(
            margin: const EdgeInsets.only(top: 4, bottom: 10),
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SpectrumView(
                  engine: player.engine,
                  playing: player.playing,
                  bars: settings.spectrumBars,
                  height: 64,
                  style: settings.spectrumStyle,
                  smoothing: settings.spectrumSmoothing,
                  peakHold: settings.spectrumPeakHold,
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('试验性合成频谱（mpv_audio_kit 待接入）',
                      style: theme.textTheme.labelSmall
                          ?.copyWith(color: scheme.onSurfaceVariant)),
                ),
              ],
            ),
          ),
          // 频谱样式
          Row(
            children: [
              Text('频谱样式',
                  style: TextStyle(
                      fontSize: 12, color: scheme.onSurfaceVariant)),
              const Spacer(),
              SegmentedButton<SpectrumStyle>(
                showSelectedIcon: false,
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                segments: [
                  for (final st in SpectrumStyle.values)
                    ButtonSegment(
                        value: st,
                        icon: Icon(st.icon, size: 16),
                        tooltip: st.label),
                ],
                selected: {settings.spectrumStyle},
                onSelectionChanged: (v) => settings.spectrumStyle = v.first,
              ),
            ],
          ),
          const SizedBox(height: 10),
          // 预设
          SizedBox(
            height: 34,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final e in kEqPresets.entries)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(e.key, style: const TextStyle(fontSize: 12)),
                      selected: settings.eqPreset == e.key,
                      onSelected: (_) {
                        settings.eqPreset = e.key;
                        settings.eqGains = [...e.value];
                        player.applyEq();
                      },
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              icon: const Icon(Icons.tune_rounded, size: 18),
              label: const Text('打开完整均衡器'),
              onPressed: () {
                Navigator.of(context).pop();
                AppNav.nav.pushNamed('/eq');
              },
            ),
          ),
        ],
      ),
    );
  }
}
