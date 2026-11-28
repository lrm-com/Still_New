import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../models/models.dart';
import '../../services/settings_service.dart';
import '../nav.dart';
import '../widgets/spectrum.dart';
import '../widgets/hud_visibility.dart';
import '../pages/settings_page.dart' show FullscreenLyricsSettingsPanel;
import '../widgets/popover.dart';
import '../widgets/tooltip_semantics_boundary.dart';
import 'lyric_dialogs.dart';
import 'lyrics_view.dart';
import 'now_playing_controller.dart';
import 'cover_blur.dart';
import 'cover_layer.dart' show kCoverMoveDuration, kCoverMoveCurve;

const double kFooterHeight = 94;

/// 全屏歌词覆盖层（不是新路由）。底栏在它下面常驻，HUD 隐藏时底栏一起淡出。
class FullscreenLyrics extends StatelessWidget {
  const FullscreenLyrics({super.key});

  @override
  Widget build(BuildContext context) {
    final np = context.watch<NowPlayingController>();
    final settings = context.watch<SettingsService>();
    final player = context.watch<PlayerService>();
    final size = MediaQuery.sizeOf(context);
    final scheme = Theme.of(context).colorScheme;
    final song = player.current;

    // 舞台几何由 NowPlayingController 直接按窗口尺寸计算，不再 post-frame 测量。
    final hud = np.hudVisible;
    final compactHud = size.width < 760;
    final quickActions = <Widget>[
      _LyricSourceButton(player: player),
      _HudButton(
        icon: Icons.translate,
        tooltip: player.hasTranslation
            ? (player.translationEnabled ? '关闭翻译' : '显示翻译')
            : '当前歌词源没有翻译',
        active: player.translationEnabled,
        disabled: !player.hasTranslation,
        onTap: player.toggleTranslation,
      ),
      _HudButton(
        icon: Icons.copy,
        tooltip: '复制歌词',
        disabled: !player.hasLyrics,
        onTap: () => showLyricCopyDialog(context),
      ),
      _HudButton(
        icon: Icons.timer_outlined,
        tooltip: '歌词偏移',
        active: settings.lyricOffsetMs != 0,
        onTap: () => showLyricOffsetDialog(context),
      ),
      _HudButton(
        icon: Icons.tune,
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
              // 背景自成一层：歌词滚动 / 逐字扫动 / HUD 淡入淡出都不再连带重绘它。
              child: RepaintBoundary(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 280),
                  child: _Background(
                    key: ValueKey(song?.path ?? song?.coverPath ?? 'none'),
                    cover: song?.coverPath,
                    blur: settings.lyricBackgroundBlur,
                    blurStrength: settings.lyricBackgroundBlurStrength,
                    style: settings.lyricsBackgroundStyle,
                  ),
                ),
              ),
            ),

            // ---------------- 歌词 ----------------
            AnimatedPositioned(
              duration: const Duration(milliseconds: 360),
              curve: Curves.easeOutCubic,
              left: np.lyricsRect.left,
              top: np.lyricsRect.top,
              width: np.lyricsRect.width,
              height: np.lyricsRect.height,
              child: RepaintBoundary(
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 260),
                  opacity: settings.lyricsLayout == LyricsLayout.cover ? 0 : 1,
                  child: IgnorePointer(
                    ignoring: settings.lyricsLayout == LyricsLayout.cover,
                    child: TickerMode(
                      enabled: settings.lyricsLayout != LyricsLayout.cover,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 180),
                        child: LyricsView(
                          key: ValueKey(song?.path ?? 'no-song'),
                          maxWidth: 860,
                          enabled: settings.lyricsLayout != LyricsLayout.cover,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // ---------------- 歌名 / 艺术家 / 专辑 ----------------
            AnimatedPositioned(
              duration: kCoverMoveDuration,
              curve: kCoverMoveCurve,
              left: np.titleRect.left,
              top: np.titleRect.top,
              width: np.titleRect.width,
              // 入场时从下方 18px 滑入并淡入，与封面 360ms 同步；
              // 这样开关全屏时标题/艺术家不是“瞬间出现”。
              child: HudVisibility(
                visible: hud,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: kCoverMoveDuration,
                  curve: kCoverMoveCurve,
                  builder: (_, t, child) => Opacity(
                    opacity: t,
                    child: Transform.translate(
                      offset: Offset(0, (1 - t) * 18),
                      child: child,
                    ),
                  ),
                  child: _TitleBlock(layout: settings.lyricsLayout),
                ),
              ),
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
                        const Spacer(),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: scheme.onSurface.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (final l in LyricsLayout.values)
                                  _HudButton(
                                    icon: l.icon,
                                    tooltip: l.label,
                                    active: settings.lyricsLayout == l,
                                    mode: true,
                                    onTap: () => np.setLayout(l),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // ---------------- 底部实时频谱（设置-音频「显示频谱」开关控制）-------
            if (settings.showSpectrum && player.engine.supportsSpectrum)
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
              top: compactHud ? null : 80,
              bottom: compactHud ? kFooterHeight + 118 : kFooterHeight,
              child: Align(
                alignment: compactHud
                    ? Alignment.bottomCenter
                    : Alignment.topRight,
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
                                color: Theme.of(
                                  context,
                                ).colorScheme.surface.withOpacity(0.78),
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .outlineVariant
                                      .withOpacity(0.55),
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 6,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    for (final action in quickActions)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 4,
                                        ),
                                        child: action,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          )
                        : DecoratedBox(
                            decoration: BoxDecoration(
                              color: scheme.onSurface.withOpacity(0.1),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (
                                    var i = 0;
                                    i < quickActions.length;
                                    i++
                                  ) ...[
                                    if (i > 0) const SizedBox(height: 8),
                                    quickActions[i],
                                  ],
                                ],
                              ),
                            ),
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
    showDialog(context: context, builder: (_) => const _LyricsSettingsDialog());
  }
}

class _LyricsSettingsDialog extends StatefulWidget {
  const _LyricsSettingsDialog();
  @override
  State<_LyricsSettingsDialog> createState() => _LyricsSettingsDialogState();
}

class _LyricsSettingsDialogState extends State<_LyricsSettingsDialog> {
  final _scroll = ScrollController();
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('歌词设置'),
    content: SizedBox(
      width: 720,
      height: MediaQuery.sizeOf(context).height * 0.65,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: Scrollbar(
          controller: _scroll,
          thumbVisibility: true,
          thickness: 6,
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.only(right: 24),
            child: const FullscreenLyricsSettingsPanel(),
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('完成'),
      ),
    ],
  );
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
    final hasCover = cover != null && cover!.isNotEmpty;
    // 模糊在 128px 的小图上**离线烘焙**（CoverBlurCache），渲染期只做一次放大。
    // 以前是在铺满窗口的图层上跑 14σ 高斯，4K 下一帧就是千万元素级的多 pass 卷积。
    final sigma = blur ? 2.0 + 3.0 * blurStrength : 0.0;
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: scheme.surface),
        if (style == LyricsBackgroundStyle.gradient)
          _GradientBackground(
            baseColor: scheme.surface,
            colors: [
              scheme.primary.withOpacity(dark ? 0.20 : 0.12),
              scheme.surface,
              scheme.tertiary.withOpacity(dark ? 0.12 : 0.08),
            ],
          ),
        if (style == LyricsBackgroundStyle.cover && hasCover)
          BlurredCoverBackground(
            path: cover,
            sigma: sigma,
            fallbackColor: scheme.surface,
          ),
        if (style == LyricsBackgroundStyle.cover)
          DecoratedBox(
            decoration: BoxDecoration(
              color: dark
                  ? const Color(0xFF080A12).withOpacity(0.74)
                  : const Color(0xFFE8EDF6).withOpacity(0.84),
            ),
          ),
        if (style == LyricsBackgroundStyle.coriander && hasCover)
          CorianderCoverBackground(path: cover!, fallbackColor: scheme.surface),
      ],
    );
  }
}

class _GradientBackground extends StatefulWidget {
  const _GradientBackground({required this.baseColor, required this.colors});

  final Color baseColor;
  final List<Color> colors;

  @override
  State<_GradientBackground> createState() => _GradientBackgroundState();
}

class _GradientBackgroundState extends State<_GradientBackground> {
  static const int _rasterWidth = 512;
  ui.Image? _image;
  String? _requestedKey;
  int _token = 0;

  @override
  void didUpdateWidget(covariant _GradientBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.baseColor != widget.baseColor ||
        !listEquals(oldWidget.colors, widget.colors)) {
      _requestedKey = null;
    }
  }

  void _ensureRaster(Size size) {
    if (!size.width.isFinite ||
        !size.height.isFinite ||
        size.width <= 0 ||
        size.height <= 0) {
      return;
    }
    const width = _rasterWidth;
    final height = (width * size.height / size.width).round().clamp(1, 2048);
    final key =
        '${width}x$height:${widget.baseColor.value}:'
        '${widget.colors.map((color) => color.value).join(',')}';
    if (_requestedKey == key) return;
    _requestedKey = key;
    unawaited(_rasterize(key, width, height));
  }

  Future<void> _rasterize(String key, int width, int height) async {
    final token = ++_token;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final rect = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
    canvas.drawColor(widget.baseColor, BlendMode.src);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: widget.colors,
        ).createShader(rect),
    );
    final picture = recorder.endRecording();
    ui.Image image;
    try {
      image = await picture.toImage(width, height);
    } catch (_) {
      return;
    } finally {
      picture.dispose();
    }
    if (!mounted || token != _token || key != _requestedKey) {
      image.dispose();
      return;
    }
    final old = _image;
    setState(() => _image = image);
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  @override
  void dispose() {
    ++_token;
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      _ensureRaster(Size(constraints.maxWidth, constraints.maxHeight));
      final image = _image;
      if (image == null) {
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: widget.colors,
            ),
          ),
        );
      }
      return RawImage(
        image: image,
        fit: BoxFit.fill,
        filterQuality: FilterQuality.medium,
      );
    },
  );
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
    if (song == null) {
      // 空队列时也要有可点的标题区，点击即可关闭全屏（与播放中一致）。
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: np.close,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '静听',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '此刻有声 · 点击收起',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final center =
        layout == LyricsLayout.cover || layout == LyricsLayout.mixVertical;
    final big = layout != LyricsLayout.lyrics;

    return Column(
      crossAxisAlignment: center
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          song.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: center ? TextAlign.center : TextAlign.start,
          style:
              (big
                      ? theme.textTheme.headlineMedium
                      : theme.textTheme.titleMedium)
                  ?.copyWith(fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 6),
        Wrap(
          alignment: center ? WrapAlignment.center : WrapAlignment.start,
          spacing: 6,
          runSpacing: 2,
          children: [
            Icon(
              Icons.person_rounded,
              size: 16,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            for (final a in song.artists)
              _Link(
                text: a,
                onTap: () {
                  np.close();
                  AppNav.openArtist(a);
                },
              ),
            const SizedBox(width: 4),
            Icon(
              Icons.album_rounded,
              size: 16,
              color: theme.colorScheme.onSurfaceVariant,
            ),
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
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}

class _HudButton extends StatelessWidget {
  const _HudButton({
    required this.icon,
    required this.onTap,
    this.tooltip,
    this.active = false,
    this.disabled = false,
    this.mode = false,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;
  final bool active;
  final bool disabled;
  final bool mode;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return TooltipSemanticsBoundary(
      child: Tooltip(
        message: tooltip ?? '',
        child: Opacity(
          opacity: disabled ? 0.35 : 1,
          child: Material(
            color: mode
                ? (active
                      ? scheme.onSurface.withOpacity(0.2)
                      : Colors.transparent)
                : (active
                      ? scheme.primary.withOpacity(0.3)
                      : scheme.onSurface.withOpacity(0.1)),
            borderRadius: BorderRadius.circular(mode ? 8 : 10),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: disabled ? null : onTap,
              child: SizedBox(
                width: mode ? 36 : 40,
                height: mode ? 36 : 40,
                child: Icon(
                  icon,
                  size: 20,
                  color: !mode && active ? scheme.primary : scheme.onSurface,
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

/// 歌词源切换（本地 LRC / TLRC / TXT / 内嵌）：图标按钮 + 左侧弹出菜单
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
    return Builder(
      builder: (btnCtx) {
        return _HudButton(
          icon: Icons.layers_outlined,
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
      },
    );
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 20,
                      child: s.id == player.lyrics.id
                          ? Icon(
                              Icons.check_rounded,
                              size: 16,
                              color: scheme.primary,
                            )
                          : null,
                    ),
                    Expanded(
                      child: Text(
                        s.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${s.kind == 'local' ? '本地' : '内嵌'} · ${_lyricSyncLabel(s)}',
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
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
}
