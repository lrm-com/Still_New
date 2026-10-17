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
import 'spectrum.dart';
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
                  // 固定宽度：封面飞行动画的落点坐标依赖这个槽位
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
                          // 原项目空闲态显示「静听 / 此刻有声」(IDLE_TRACK_INFO)
                          child: song == null
                              ? Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('静听',
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                                fontWeight: FontWeight.w600)),
                                    Text('此刻有声',
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                                color:
                                                    scheme.onSurfaceVariant)),
                                  ],
                                )
                              : _FooterInfoButton(
                                  song: song,
                                  onTap: np.toggle,
                                  open: np.isOpen,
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
                  // 不写死宽度：按钮数量随功能增减，写死会在窄窗口下溢出
                  // （曾因 width:310 而实际需要 336 导致 26px overflow）
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                        TranslationButton(player: player),
                        IconButton(
                          tooltip: '桌面歌词',
                          icon: const Icon(Icons.subtitles_outlined),
                          color: settings.desktopLyricOpen ? scheme.primary : null,
                          onPressed: () =>
                              DesktopLyricsController.instance.toggle(context),
                        ),
                        const _EqButton(),
                        const _SpeedButton(),
                        const _VolumeButton(),
                      const _QueueButton(),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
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
    final rate = context.watch<SettingsService>().playbackRate;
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
    final s = context.watch<SettingsService>();
    final player = context.read<PlayerService>();
    final rate = s.playbackRate.clamp(0.1, 3.0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('播放速度',
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700)),
          Text(formatRate(rate),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 10),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            ),
            child: Slider(
              min: 0.1,
              max: 3.0,
              divisions: 29,
              value: rate,
              label: formatRate(rate),
              onChanged: (v) => player.setRate(double.parse(v.toStringAsFixed(2))),
            ),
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
    final settings = context.watch<SettingsService>();
    final muted = settings.muted || settings.volume == 0;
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
                  : settings.volume < 45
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
    final settings = context.watch<SettingsService>();
    final player = context.read<PlayerService>();
    final muted = settings.muted || settings.volume == 0;
    final value = muted ? 0.0 : settings.volume.clamp(0, 100).toDouble();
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
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4,
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
              ),
              child: Slider(
                value: value,
                max: 100,
                label: '${value.round()}%',
                onChanged: player.setVolume,
              ),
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
    final settings = context.watch<SettingsService>();
    final active = _open || settings.eqEnabled;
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
                if (!player.engine.supportsSpectrum)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text('当前音频引擎不提供 FFT 数据，显示为包络动画',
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
