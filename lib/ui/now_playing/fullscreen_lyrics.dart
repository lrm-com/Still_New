import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../models/models.dart';
import '../../services/settings_service.dart';
import '../nav.dart';
import '../widgets/spectrum.dart';
import '../widgets/popover.dart';
import '../widgets/still_slider.dart';
import 'lyric_dialogs.dart';
import 'lyric_card_dialog.dart';
import 'lyrics_view.dart';
import 'now_playing_controller.dart';

const double kFooterHeight = 94;
const double kStageTop = 64;

/// 全屏歌词覆盖层（不是新路由）。底栏在它下面常驻，HUD 隐藏时底栏一起淡出。
class FullscreenLyrics extends StatelessWidget {
  const FullscreenLyrics({super.key});

  @override
  Widget build(BuildContext context) {
    final np = context.watch<NowPlayingController>();
    final settings = context.watch<SettingsService>();
    final player = context.watch<PlayerService>();
    final size = MediaQuery.sizeOf(context);
    final song = player.current;

    // 舞台区域（上方 HUD 与下方底栏之间）
    final stage = Rect.fromLTWH(
        0, kStageTop, size.width, (size.height - kStageTop - kFooterHeight).clamp(120.0, 4000.0));
    WidgetsBinding.instance.addPostFrameCallback((_) => np.updateStage(stage));

    final hud = np.hudVisible;
    final compactHud = size.width < 760;
    final quickActions = <Widget>[
      _LyricSourceButton(player: player),
      _HudButton(
        label: '译',
        tooltip: player.hasTranslation
            ? (player.translationEnabled ? '关闭翻译' : '显示翻译')
            : '当前歌词源没有翻译',
        active: player.translationEnabled,
        disabled: !player.hasTranslation,
        onTap: player.toggleTranslation,
      ),
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _HudButton(
            icon: Icons.copy_rounded,
            tooltip: '一键复制整首歌词',
            disabled: !player.hasLyrics,
            onTap: () => copyFullLyricsQuick(context),
          ),
          const SizedBox(width: 4),
          _HudButton(
            icon: Icons.more_horiz_rounded,
            tooltip: '选择歌词行和复制内容',
            disabled: !player.hasLyrics,
            onTap: () => showLyricCopyDialog(context),
          ),
        ],
      ),
      _HudButton(
        icon: Icons.image_outlined,
        tooltip: '导出当前歌词卡片',
        disabled: !player.hasLyrics,
        onTap: () => showLyricCardDialog(context),
      ),
      _LyricOffsetButton(context: context),
      _HudButton(
        icon: Icons.settings_rounded,
        tooltip: '歌词设置',
        onTap: () => _showLyricSettings(context),
      ),
    ];

    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          np.close();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: MouseRegion(
        onHover: (_) => np.revealHud(),
        child: Stack(
          children: [
            // ---------------- 背景：封面大图 + 模糊 ----------------
            Positioned.fill(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 500),
                child: _Background(
                  key: ValueKey(song?.path ?? song?.coverPath ?? 'none'),
                  cover: song?.coverPath,
                  blur: settings.lyricBackgroundBlur,
                  blurStrength: settings.lyricBackgroundBlurStrength,
                  style: settings.lyricsBackgroundStyle,
                ),
              ),
            ),

            // ---------------- 歌词 ----------------
            AnimatedPositioned(
              duration: const Duration(milliseconds: 420),
              curve: Curves.easeOutCubic,
              left: np.lyricsRect.left,
              top: np.lyricsRect.top,
              width: np.lyricsRect.width,
              height: np.lyricsRect.height,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 260),
                opacity: settings.lyricsLayout == LyricsLayout.cover ? 0 : 1,
                child: IgnorePointer(
                  ignoring: settings.lyricsLayout == LyricsLayout.cover,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    child: LyricsView(
                      key: ValueKey(song?.path ?? 'no-song'),
                      focus: settings.lyricsLayout == LyricsLayout.focus,
                      maxWidth: settings.lyricsLayout == LyricsLayout.focus ? 1080 : 860,
                      fontSize: settings.lyricsLayout == LyricsLayout.focus
                          ? settings.lyricFontSize * 1.08
                          : null,
                    ),
                  ),
                ),
              ),
            ),

            // ---------------- 歌名 / 艺术家 / 专辑 ----------------
            AnimatedPositioned(
              duration: const Duration(milliseconds: 420),
              curve: Curves.easeOutCubic,
              left: np.titleRect.left,
              top: np.titleRect.top,
              width: np.titleRect.width,
              child: _TitleBlock(layout: settings.lyricsLayout),
            ),

            // ---------------- 顶部 HUD：收起 + 四种模式 ----------------
            AnimatedPositioned(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
              left: 0,
              right: 0,
              top: hud ? 0 : -8,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 220),
                opacity: hud ? 1 : 0,
                child: IgnorePointer(
                  ignoring: !hud,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
                    child: Row(
                      children: [
                        _HudButton(
                          icon: Icons.keyboard_arrow_down_rounded,
                          tooltip: '收起全屏歌词',
                          onTap: np.close,
                        ),
                        const Spacer(),
                        for (final l in LyricsLayout.values) ...[
                          _HudButton(
                            icon: l.icon,
                            tooltip: l.label,
                            active: settings.lyricsLayout == l,
                            onTap: () => np.setLayout(l),
                          ),
                          const SizedBox(width: 6),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // ---------------- 底部实时频谱（设置-音频「显示频谱」开关控制）-------
            if (settings.showSpectrum)
              Positioned(
                left: 48,
                right: 48,
                bottom: kFooterHeight + 8,
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 220),
                    opacity: hud ? 0.9 : 0.35,
                    child: SpectrumView(
                      engine: player.engine,
                      playing: player.playing,
                      bars: settings.spectrumBars,
                      height: 54,
                      style: settings.spectrumStyle,
                      smoothing: settings.spectrumSmoothing,
                      peakHold: settings.spectrumPeakHold,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),

            // Quick actions move below the stage on narrow windows to avoid
            // covering the lyric column. In wide layouts they stay in a rail.
            Positioned(
              left: compactHud ? 8 : null,
              right: compactHud ? 8 : 16,
              top: compactHud ? null : 0,
              bottom: compactHud ? kFooterHeight + 118 : kFooterHeight,
              child: Align(
                alignment: compactHud ? Alignment.bottomCenter : Alignment.centerRight,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 220),
                  opacity: hud ? 1 : 0,
                  child: IgnorePointer(
                    ignoring: !hud,
                    child: compactHud
                        ? SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.surface.withOpacity(0.78),
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(
                                  color: Theme.of(context).colorScheme.outlineVariant.withOpacity(0.55),
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    for (final action in quickActions)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 4),
                                        child: action,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final action in quickActions) ...[
                                action,
                                const SizedBox(height: 12),
                              ],
                            ],
                          ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showLyricSettings(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) {
        final s = ctx.watch<SettingsService>();
        return AlertDialog(
          title: const Text('歌词设置'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    title: const Text('歌词背景'),
                    trailing: DropdownButton<LyricsBackgroundStyle>(
                      value: s.lyricsBackgroundStyle,
                      items: [
                        for (final style in LyricsBackgroundStyle.values)
                          DropdownMenuItem(value: style, child: Text(style.label)),
                      ],
                      onChanged: (v) {
                        if (v != null) s.lyricsBackgroundStyle = v;
                      },
                    ),
                  ),
                  if (s.lyricsBackgroundStyle == LyricsBackgroundStyle.cover) ...[
                    SwitchListTile(
                      title: const Text('封面背景模糊'),
                      value: s.lyricBackgroundBlur,
                      onChanged: (v) => s.lyricBackgroundBlur = v,
                    ),
                    _SliderRow(
                      label: '背景模糊',
                      value: s.lyricBackgroundBlurStrength,
                      min: 0,
                      max: 1,
                      divisions: 10,
                      format: (v) => '${(v * 100).round()}%',
                      onChanged: (v) => s.lyricBackgroundBlurStrength = v,
                    ),
                  ],
                  _SliderRow(
                    label: '歌词字号',
                    value: s.lyricFontSize,
                    min: 18,
                    max: 72,
                    onChanged: (v) => s.lyricFontSize = v,
                  ),
                  _SliderRow(
                    label: '翻译字号',
                    value: s.lyricTranslationFontSize,
                    min: 12,
                    max: 48,
                    onChanged: (v) => s.lyricTranslationFontSize = v,
                  ),
                  _SliderRow(
                    label: '字重',
                    value: s.lyricFontWeight.toDouble(),
                    min: 400,
                    max: 900,
                    divisions: 5,
                    onChanged: (v) => s.lyricFontWeight = (v / 100).round() * 100,
                  ),
                  _SliderRow(
                    label: '当前行位置',
                    value: s.lyricScrollPosition,
                    min: 0.08,
                    max: 0.78,
                    format: (v) => '${(v * 100).round()}%',
                    onChanged: (v) => s.lyricScrollPosition = v,
                  ),
                  _SliderRow(
                    label: '左右边距 %',
                    value: s.lyricSideOffset,
                    min: 0,
                    max: 36,
                    format: (v) => '${v.round()}%',
                    onChanged: (v) => s.lyricSideOffset = v,
                  ),
                  ListTile(
                    title: const Text('对齐方式'),
                    trailing: SegmentedButton<LyricPosition>(
                      showSelectedIcon: false,
                      segments: [
                        for (final p in LyricPosition.values)
                          ButtonSegment(value: p, label: Text(p.label)),
                      ],
                      selected: {s.lyricPosition},
                      onSelectionChanged: (v) => s.lyricPosition = v.first,
                    ),
                  ),
                  SwitchListTile(
                    title: const Text('非当前行模糊'),
                    value: s.lyricAutoBlur,
                    onChanged: (v) => s.lyricAutoBlur = v,
                  ),
                  SwitchListTile(
                    title: const Text('淡出效果'),
                    value: s.lyricFadeEffect,
                    onChanged: (v) => s.lyricFadeEffect = v,
                  ),
                  SwitchListTile(
                    title: const Text('远景（非当前行缩小后移）'),
                    value: s.lyricDistantView,
                    onChanged: (v) => s.lyricDistantView = v,
                  ),
                  _SliderRow(
                    label: '动效强度',
                    value: s.lyricMotionIntensity,
                    min: 0,
                    max: 1,
                    divisions: 10,
                    format: (v) => '${(v * 100).round()}%',
                    onChanged: (v) => s.lyricMotionIntensity = v,
                  ),
                  _SliderRow(
                    label: 'HUD 隐藏',
                    value: s.lyricHudHideDelayMs.toDouble(),
                    min: 0,
                    max: 10000,
                    divisions: 20,
                    format: (v) => v == 0 ? '不隐藏' : '${(v / 1000).toStringAsFixed(1)}s',
                    onChanged: (v) => s.lyricHudHideDelayMs = (v / 500).round() * 500,
                  ),
                  SwitchListTile(
                    title: const Text('逐字高亮（有逐字数据时）'),
                    value: s.lyricWordAnimation == LyricWordAnimation.auto,
                    onChanged: (v) => s.lyricWordAnimation =
                        v ? LyricWordAnimation.auto : LyricWordAnimation.off,
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                s.resetFullscreenLyrics();
                context.read<NowPlayingController>().setLayout(LyricsLayout.mixHorizontal);
              },
              child: const Text('恢复默认'),
            ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('完成')),
          ],
        );
      },
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.divisions,
    this.format,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String Function(double)? format;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final display = format?.call(value) ?? value.toStringAsFixed(value < 3 ? 2 : 0);
    return Row(
      children: [
        SizedBox(width: 110, child: Text(label)),
        Expanded(
          child: StillSlider(
            min: min,
            max: max,
            divisions: divisions,
            value: value.clamp(min, max).toDouble(),
            label: display,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 52,
          child: Text(display, textAlign: TextAlign.right),
        ),
      ],
    );
  }
}

class _Background extends StatelessWidget {
  const _Background({
    super.key,
    required this.cover,
    required this.blur,
    required this.blurStrength,
    required this.style,
  });
  final String? cover;
  final bool blur;
  final double blurStrength;
  final LyricsBackgroundStyle style;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final hasCover = cover != null && File(cover!).existsSync();
    return Stack(
      fit: StackFit.expand,
      children: [
        Container(color: scheme.surface),
        if (style == LyricsBackgroundStyle.gradient)
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  scheme.primary.withOpacity(dark ? 0.20 : 0.12),
                  scheme.surface,
                  scheme.tertiary.withOpacity(dark ? 0.12 : 0.08),
                ],
              ),
            ),
          ),
        if (style == LyricsBackgroundStyle.cover && hasCover)
          ImageFiltered(
            imageFilter: ImageFilter.blur(
              sigmaX: blur ? 56 * blurStrength : 0,
              sigmaY: blur ? 56 * blurStrength : 0,
              tileMode: TileMode.decal,
            ),
            child: Image.file(File(cover!), fit: BoxFit.cover),
          ),
        if (style == LyricsBackgroundStyle.cover)
          DecoratedBox(
            decoration: BoxDecoration(
              color: dark
                  ? const Color(0xFF080A12).withOpacity(0.74)
                  : const Color(0xFFE8EDF6).withOpacity(0.84),
            ),
          ),
      ],
    );
  }
}

class _TitleBlock extends StatelessWidget {
  const _TitleBlock({required this.layout});
  final LyricsLayout layout;

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerService>();
    final np = context.read<NowPlayingController>();
    final song = player.current;
    final theme = Theme.of(context);
    if (song == null) return const SizedBox.shrink();

    final center = layout == LyricsLayout.cover ||
        layout == LyricsLayout.mixVertical ||
        layout == LyricsLayout.focus;
    final big = layout != LyricsLayout.lyrics;

    return Column(
      crossAxisAlignment:
          center ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          song.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: center ? TextAlign.center : TextAlign.start,
          style: (big ? theme.textTheme.headlineMedium : theme.textTheme.titleMedium)
              ?.copyWith(fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 6),
        Wrap(
          alignment: center ? WrapAlignment.center : WrapAlignment.start,
          spacing: 6,
          children: [
            for (final a in song.artists)
              _Link(
                text: a,
                onTap: () {
                  np.close();
                  AppNav.openArtist(a);
                },
              ),
            const Text('·'),
            _Link(
              text: song.album,
              onTap: () {
                np.close();
                AppNav.openAlbum(song.albumKey);
              },
            ),
          ],
        ),
      ],
    );
  }
}

class _Link extends StatelessWidget {
  const _Link({required this.text, required this.onTap});
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: Text(text,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  )),
        ),
      );
}

class _HudButton extends StatelessWidget {
  const _HudButton({
    this.icon,
    this.label,
    required this.onTap,
    this.tooltip,
    this.active = false,
    this.disabled = false,
  }) : assert(icon != null || label != null);

  final IconData? icon;

  /// 文字按钮（原项目的「源」「译」就是字，不是图标）
  final String? label;
  final VoidCallback onTap;
  final String? tooltip;
  final bool active;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip ?? '',
      child: Opacity(
        opacity: disabled ? 0.35 : 1,
        child: Material(
          color: scheme.surface.withOpacity(0.28),
          shape: CircleBorder(
            side: BorderSide(
              color: active ? scheme.primary : scheme.onSurface.withOpacity(0.25),
              width: active ? 2 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: disabled ? null : onTap,
            child: SizedBox(
              width: 38,
              height: 38,
              child: icon != null
                  ? Icon(icon,
                      size: 19,
                      color: active ? scheme.primary : scheme.onSurface)
                  : Center(
                      child: Text(
                        label!,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: active ? scheme.primary : scheme.onSurface,
                        ),
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

String _lyricSyncLabel(LyricSource source) {
  if (source.isEmpty || !source.synced) return '无时间戳';
  if (source.hasWords) return '逐字同步';
  return '逐行同步';
}

/// Compact lyric-offset controls. The existing full slider dialog remains one
/// tap away; the +/- controls adjust the existing global offset in 100ms steps.
class _LyricOffsetButton extends StatefulWidget {
  const _LyricOffsetButton({required this.context});
  final BuildContext context;

  @override
  State<_LyricOffsetButton> createState() => _LyricOffsetButtonState();
}

class _LyricOffsetButtonState extends State<_LyricOffsetButton> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final offsetMs = settings.lyricOffsetMs.clamp(-5000, 5000);
    final value = '${offsetMs >= 0 ? '+' : ''}${(offsetMs / 1000).toDouble().toStringAsFixed(1)}s';
    return Builder(builder: (buttonContext) => _HudButton(
      label: value,
      tooltip: '歌词偏移 $value；点击可提前/延后 0.1 秒微调',
      active: _open || offsetMs != 0,
      onTap: () async {
        setState(() => _open = true);
        await showPopover(
          context: buttonContext,
          width: 264,
          toLeft: true,
          builder: (_) => _LyricOffsetQuickPanel(
            parentContext: widget.context,
          ),
        );
        if (mounted) setState(() => _open = false);
      },
    ));
  }
}

class _LyricOffsetQuickPanel extends StatelessWidget {
  const _LyricOffsetQuickPanel({required this.parentContext});
  final BuildContext parentContext;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final scheme = Theme.of(context).colorScheme;
    final ms = settings.lyricOffsetMs.clamp(-5000, 5000);
    final text = '${ms >= 0 ? '+' : ''}${(ms / 1000).toDouble().toStringAsFixed(1)}s';
    void adjust(int delta) => settings.lyricOffsetMs =
        (ms + delta).clamp(-5000, 5000).toInt();
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('歌词偏移', style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text('$text · 正数表示歌词提前', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: OutlinedButton.icon(
                onPressed: () => adjust(-100),
                icon: const Icon(Icons.remove_rounded, size: 16),
                label: const Text('延后 0.1s'),
              )),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton.icon(
                onPressed: () => adjust(100),
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('提前 0.1s'),
              )),
            ],
          ),
          Row(
            children: [
              TextButton(onPressed: () => settings.lyricOffsetMs = 0, child: const Text('归零')),
              const Spacer(),
              TextButton(
                onPressed: () {
                  Navigator.of(context).pop();
                  showLyricOffsetDialog(parentContext);
                },
                child: const Text('精细调整…'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 歌词源切换（本地 LRC / TLRC / TXT / 内嵌）：文字「源」按钮 + 左侧弹出菜单
class _LyricSourceButton extends StatefulWidget {
  const _LyricSourceButton({required this.player});
  final PlayerService player;

  @override
  State<_LyricSourceButton> createState() => _LyricSourceButtonState();
}

class _LyricSourceButtonState extends State<_LyricSourceButton> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final sources = widget.player.lyricSources;
    return Builder(builder: (btnCtx) {
      return _HudButton(
        label: '源',
        tooltip: sources.isEmpty
            ? '没有歌词源'
            : '当前歌词源：${widget.player.lyrics.label} · ${_lyricSyncLabel(widget.player.lyrics)}',
        active: _open,
        disabled: sources.isEmpty,
        onTap: () async {
          setState(() => _open = true);
          await showPopover(
            context: btnCtx,
            width: 230,
            toLeft: true,
            builder: (ctx) => _LyricSourceMenu(player: widget.player),
          );
          if (mounted) setState(() => _open = false);
        },
      );
    });
  }
}

class _LyricSourceMenu extends StatelessWidget {
  const _LyricSourceMenu({required this.player});
  final PlayerService player;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
            child: Text(
              '当前：${player.lyrics.label} · ${_lyricSyncLabel(player.lyrics)}',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const Divider(height: 1),
          for (final s in player.lyricSources)
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () {
                player.selectLyricSource(s);
                Navigator.of(context).pop();
              },
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                child: Row(
                  children: [
                    SizedBox(
                      width: 20,
                      child: s.id == player.lyrics.id
                          ? Icon(Icons.check_rounded,
                              size: 16, color: scheme.primary)
                          : null,
                    ),
                    Expanded(
                      child: Text(s.label,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                    const SizedBox(width: 8),
                    Text('${s.kind == 'local' ? '本地' : '内嵌'} · ${_lyricSyncLabel(s)}',
                        style: TextStyle(
                            fontSize: 12, color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
