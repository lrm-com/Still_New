import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../desktop_lyrics/desktop_lyrics_controller.dart';
import '../../main.dart' show kAppVersion;
import '../../services/library_service.dart';
import '../../desktop_lyrics/lyrics_native.dart';
import '../../services/app_log.dart';
import '../../services/settings_service.dart';
import '../now_playing/lyric_preview.dart';
import '../widgets/spectrum.dart';
import '../widgets/color_picker_dialog.dart';
import 'page_header.dart';

/// 设置页：左侧 180px 标签栏 + 右侧内容（对齐原项目 settingsTab 布局）
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  int _tab = 0;

  // 原项目设置页仅三个分页（个性化 / 歌词设置 / 关于）；「音频」为
  // 用户额外要求的 EQ / 频谱设置，属有意新增。
  static const _tabs = ['个性化', '歌词设置', '音频', '关于'];

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final library = context.watch<LibraryService>();
    final player = context.read<PlayerService>();
    final theme = Theme.of(context);

    return Column(
      children: [
        const PageHeader(title: '设置'),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(32, 4, 0, 24),
                child: SizedBox(
                  width: 180,
                  child: Material(
                    color: theme.colorScheme.surfaceContainerHigh
                        .withOpacity(0.6),
                    borderRadius: BorderRadius.circular(14),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < _tabs.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Material(
                                color: _tab == i
                                    ? theme.colorScheme.secondaryContainer
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(10),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: () => setState(() => _tab = i),
                                  child: Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 10),
                                    child: Text(
                                      _tabs[i],
                                      style: TextStyle(
                                        fontWeight: _tab == i
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        color: _tab == i
                                            ? theme
                                                .colorScheme.onSecondaryContainer
                                            : null,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 32, 28),
                  children: _content(context, settings, library, player, theme),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _content(BuildContext context, SettingsService settings,
      LibraryService library, PlayerService player, ThemeData theme) {
    switch (_tab) {
      case 1:
        return [
          // 歌词样式实时预览（原项目 renderLyricStylePreview）
          const LyricStylePreview(),
              _Section(title: '歌词'),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.view_quilt_outlined),
                      title: const Text('默认歌词界面'),
                      trailing: DropdownButton<LyricsLayout>(
                        value: settings.lyricsLayout,
                        underline: const SizedBox.shrink(),
                        items: [
                          for (final l in LyricsLayout.values)
                            DropdownMenuItem(value: l, child: Text(l.label)),
                        ],
                        onChanged: (v) => settings.lyricsLayout = v!,
                      ),
                    ),
                    SwitchListTile(
                      secondary: const Icon(Icons.translate_rounded),
                      title: const Text('显示歌词翻译'),
                      subtitle: const Text('没有翻译的歌曲，底栏翻译按钮会变灰'),
                      value: settings.translationPreference,
                      onChanged: (v) => settings.translationPreference = v,
                    ),
                    ListTile(
                      leading: const Icon(Icons.format_size_rounded),
                      title: const Text('歌词字号'),
                      subtitle: Slider(
                        min: 18,
                        max: 56,
                        divisions: 38,
                        value: settings.lyricFontSize,
                        label: settings.lyricFontSize.toStringAsFixed(0),
                        onChanged: (v) => settings.lyricFontSize = v,
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.text_fields_rounded),
                      title: const Text('翻译歌词大小'),
                      subtitle: Slider(
                        min: 12,
                        max: 40,
                        divisions: 28,
                        value: settings.lyricTranslationFontSize,
                        label: settings.lyricTranslationFontSize
                            .toStringAsFixed(0),
                        onChanged: (v) =>
                            settings.lyricTranslationFontSize = v,
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.line_weight_rounded),
                      title: const Text('歌词字重设置'),
                      subtitle: Slider(
                        min: 300,
                        max: 900,
                        divisions: 12,
                        value: settings.lyricFontWeight.toDouble(),
                        label: '${settings.lyricFontWeight}',
                        onChanged: (v) =>
                            settings.lyricFontWeight = (v / 50).round() * 50,
                      ),
                    ),
                    SwitchListTile(
                      secondary: const Icon(Icons.fit_screen_rounded),
                      title: const Text('自适应歌词大小'),
                      subtitle: const Text('根据窗口高度自动缩放'),
                      value: settings.lyricAutoScale,
                      onChanged: (v) => settings.lyricAutoScale = v,
                    ),
                    ListTile(
                      leading: const Icon(Icons.format_align_center_rounded),
                      title: const Text('歌词位置'),
                      subtitle: const Text('歌词的默认水平位置'),
                      trailing: SegmentedButton<LyricPosition>(
                        showSelectedIcon: false,
                        segments: [
                          for (final p in LyricPosition.values)
                            ButtonSegment(value: p, label: Text(p.label)),
                        ],
                        selected: {settings.lyricPosition},
                        onSelectionChanged: (v) =>
                            settings.lyricPosition = v.first,
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.space_bar_rounded),
                      title: const Text('歌词左右边距'),
                      subtitle: Slider(
                        min: 0,
                        max: 30,
                        divisions: 30,
                        value: settings.lyricSideOffset,
                        label: '${settings.lyricSideOffset.round()}%',
                        onChanged: (v) => settings.lyricSideOffset = v,
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.swap_vert_rounded),
                      title: const Text('歌词滚动位置'),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Slider(
                            min: 0.15,
                            max: 0.75,
                            value: settings.lyricScrollPosition,
                            label:
                                settings.lyricScrollPosition.toStringAsFixed(2),
                            onChanged: (v) =>
                                settings.lyricScrollPosition = v,
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: const [
                              Text('靠上', style: TextStyle(fontSize: 11)),
                              Text('靠下', style: TextStyle(fontSize: 11)),
                            ],
                          ),
                        ],
                      ),
                    ),
                    SwitchListTile(
                      secondary: const Icon(Icons.auto_awesome_rounded),
                      title: const Text('逐字高亮'),
                      subtitle: const Text('歌词包含逐字时间轴时，按播放进度填充文字'),
                      value:
                          settings.lyricWordAnimation == LyricWordAnimation.auto,
                      onChanged: (v) => settings.lyricWordAnimation = v
                          ? LyricWordAnimation.auto
                          : LyricWordAnimation.off,
                    ),
                    SwitchListTile(
                      secondary: const Icon(Icons.blur_on_rounded),
                      title: const Text('歌词界面模糊封面背景'),
                      value: settings.lyricBackgroundBlur,
                      onChanged: (v) => settings.lyricBackgroundBlur = v,
                    ),
                    SwitchListTile(
                      secondary: const Icon(Icons.gradient_rounded),
                      title: const Text('非当前行模糊'),
                      value: settings.lyricAutoBlur,
                      onChanged: (v) => settings.lyricAutoBlur = v,
                    ),
                    SwitchListTile(
                      secondary: const Icon(Icons.filter_drama_rounded),
                      title: const Text('淡出效果'),
                      value: settings.lyricFadeEffect,
                      onChanged: (v) => settings.lyricFadeEffect = v,
                    ),
                    SwitchListTile(
                      secondary: const Icon(Icons.zoom_out_map_rounded),
                      title: const Text('远景（非当前行缩小后移）'),
                      value: settings.lyricDistantView,
                      onChanged: (v) => settings.lyricDistantView = v,
                    ),
                  ],
                ),
              ),
              _Section(title: '桌面歌词'),
              Card(
                child: Column(
                  children: [
                    SwitchListTile(
                      secondary: const Icon(Icons.subtitles_outlined),
                      title: const Text('显示桌面歌词'),
                      subtitle: const Text('独立置顶窗口，可拖动、可锁定穿透'),
                      value: settings.desktopLyricOpen,
                      onChanged: (v) =>
                          DesktopLyricsController.instance.toggle(context),
                    ),
                    ListTile(
                      leading: const Icon(Icons.open_in_new_rounded),
                      title: const Text('窗口模式'),
                      subtitle: Text(settings.desktopLyricStandalone
                          ? '独立进程（推荐）：歌词窗口是单独进程，不会连累主窗口'
                          : '同进程多窗口：兼容模式，部分系统上会黑屏并导致崩溃'),
                      trailing: SegmentedButton<bool>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: true, label: Text('独立进程')),
                          ButtonSegment(value: false, label: Text('多窗口')),
                        ],
                        selected: {settings.desktopLyricStandalone},
                        onSelectionChanged: (v) async {
                          final wasOpen = settings.desktopLyricOpen;
                          if (wasOpen) {
                            await DesktopLyricsController.instance.close();
                          }
                          settings.desktopLyricStandalone = v.first;
                          if (wasOpen && context.mounted) {
                            await DesktopLyricsController.instance
                                .open(player, settings);
                          }
                        },
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.gradient_rounded),
                      title: const Text('悬停底板不透明度'),
                      subtitle: Text(
                          '鼠标离开歌词窗口时恒为全透明；悬停时底板深浅 '
                          '${(settings.desktopLyricPanelOpacity * 100).round()}%'),
                      trailing: SizedBox(
                        width: 220,
                        child: Slider(
                          min: 0,
                          max: 0.8,
                          divisions: 16,
                          value: settings.desktopLyricPanelOpacity
                              .clamp(0.0, 0.8).toDouble(),
                          label:
                              '${(settings.desktopLyricPanelOpacity * 100).round()}%',
                          onChanged: (v) =>
                              settings.desktopLyricPanelOpacity = v,
                        ),
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.visibility_rounded),
                      title: const Text('打开后先显形'),
                      subtitle: Text(settings.desktopLyricRevealSeconds <= 0
                          ? '关闭（打开后立刻全透明，可能会以为没打开）'
                          : '打开后 ${settings.desktopLyricRevealSeconds.toStringAsFixed(0)} 秒内显示面板，之后鼠标移开即隐形'),
                      trailing: SizedBox(
                        width: 220,
                        child: Slider(
                          min: 0,
                          max: 10,
                          divisions: 10,
                          value: settings.desktopLyricRevealSeconds
                              .clamp(0.0, 10.0).toDouble(),
                          label:
                              '${settings.desktopLyricRevealSeconds.toStringAsFixed(0)}s',
                          onChanged: (v) =>
                              settings.desktopLyricRevealSeconds = v,
                        ),
                      ),
                    ),
                    if (LyricsNative.isWayland)
                      const ListTile(
                        leading: Icon(Icons.warning_amber_rounded),
                        title: Text('当前是 Wayland 会话'),
                        subtitle: Text(
                            '置顶与鼠标穿透由合成器决定，锁定后可能无法穿透；解锁请用托盘菜单「桌面歌词 → 解锁」'),
                      ),
                    SwitchListTile(
                      secondary: const Icon(Icons.blur_on_rounded),
                      title: const Text('不透明背景'),
                      subtitle: const Text(
                          '桌面没有合成器时透明窗口会变成黑块（Linux 会自动检测并回退），也可手动打开'),
                      value: settings.desktopLyricOpaque,
                      onChanged: (v) => settings.desktopLyricOpaque = v,
                    ),
                    SwitchListTile(
                      secondary: const Icon(Icons.lock_outline_rounded),
                      title: const Text('锁定'),
                      subtitle: const Text('隐藏背景与按钮，鼠标可穿透'),
                      value: settings.desktopLyricLocked,
                      onChanged: (v) => settings.desktopLyricLocked = v,
                    ),
                    SwitchListTile(
                      secondary: const Icon(Icons.table_rows_rounded),
                      title: const Text('双行显示'),
                      subtitle: const Text('第二行显示翻译，没有翻译时显示下一句'),
                      value: settings.desktopLyricDoubleLine,
                      onChanged: (v) => settings.desktopLyricDoubleLine = v,
                    ),
                    SwitchListTile(
                      secondary: const Icon(Icons.translate_rounded),
                      title: const Text('第二行优先显示翻译'),
                      value: settings.desktopLyricShowTranslation,
                      onChanged: (v) => settings.desktopLyricShowTranslation = v,
                    ),
                    SwitchListTile(
                      secondary: const Icon(Icons.text_fields_rounded),
                      title: const Text('逐字高亮'),
                      subtitle: const Text('增强 LRC 才有逐字时间轴'),
                      value: settings.desktopLyricWordByWord,
                      onChanged: (v) => settings.desktopLyricWordByWord = v,
                    ),
                    SwitchListTile(
                      secondary: const Icon(Icons.animation_rounded),
                      title: const Text('切换动画'),
                      subtitle: const Text('换行时上移淡出 / 下移淡入'),
                      value: settings.desktopLyricSwitchAnimation,
                      onChanged: (v) => settings.desktopLyricSwitchAnimation = v,
                    ),
                    ListTile(
                      leading: const Icon(Icons.format_size_rounded),
                      title: const Text('桌面歌词字号'),
                      subtitle: Slider(
                        min: 16,
                        max: 60,
                        divisions: 44,
                        value: settings.desktopLyricFontSize,
                        label: settings.desktopLyricFontSize.toStringAsFixed(0),
                        onChanged: (v) => settings.desktopLyricFontSize = v,
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.vertical_align_bottom_rounded),
                      title: const Text('第二行字号比例'),
                      subtitle: Slider(
                        min: 0.4,
                        max: 1.0,
                        divisions: 12,
                        value: settings.desktopLyricSecondLineScale,
                        label: settings.desktopLyricSecondLineScale
                            .toStringAsFixed(2),
                        onChanged: (v) =>
                            settings.desktopLyricSecondLineScale = v,
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.line_weight_rounded),
                      title: const Text('字重'),
                      subtitle: Slider(
                        min: 400,
                        max: 900,
                        divisions: 5,
                        value: settings.desktopLyricFontWeight.toDouble(),
                        label: '${settings.desktopLyricFontWeight}',
                        onChanged: (v) =>
                            settings.desktopLyricFontWeight = v.round(),
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.palette_outlined),
                      title: const Text('颜色'),
                      subtitle: const Text('已唱 / 未唱 / 描边'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _ColorSwatch(
                            tooltip: '已唱颜色',
                            color: Color(settings.desktopLyricPlayedColor),
                            onPick: (c) => settings.desktopLyricPlayedColor = c.value,
                          ),
                          _ColorSwatch(
                            tooltip: '未唱颜色',
                            color: Color(settings.desktopLyricPendingColor),
                            onPick: (c) => settings.desktopLyricPendingColor = c.value,
                          ),
                          _ColorSwatch(
                            tooltip: '描边颜色（含透明度）',
                            color: Color(settings.desktopLyricStrokeColor),
                            allowAlpha: true,
                            onPick: (c) => settings.desktopLyricStrokeColor = c.value,
                          ),
                        ],
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.border_color_rounded),
                      title: const Text('描边粗细'),
                      subtitle: Slider(
                        min: 0,
                        max: 10,
                        divisions: 20,
                        value: settings.desktopLyricStrokeWidth.clamp(0.0, 10.0).toDouble(),
                        label: settings.desktopLyricStrokeWidth.toStringAsFixed(1),
                        onChanged: (v) => settings.desktopLyricStrokeWidth = v,
                      ),
                    ),
                  ],
                ),
              ),
        ];
      case 2:
        return [
              _Section(title: '音频引擎'),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.memory_rounded),
                      title: const Text('音频引擎'),
                      subtitle: Text(settings.backend.desc),
                      trailing: DropdownButton<AudioBackend>(
                        value: settings.backend,
                        underline: const SizedBox.shrink(),
                        items: [
                          for (final b in AudioBackend.values)
                            DropdownMenuItem(value: b, child: Text(b.label)),
                        ],
                        onChanged: (v) => player.switchBackend(v!),
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.tune_rounded),
                      title: const Text('均衡器'),
                      subtitle: Text(settings.eqEnabled
                          ? '已启用 · ${settings.eqPreset}'
                          : '未启用'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(context).pushNamed('/eq'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              _Section(title: '频谱'),
              Card(
                child: Column(
                  children: [
                    // 实时预览：改样式/柱数时立刻看得到效果
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: SpectrumView(
                              engine: player.engine,
                              playing: player.playing || !settings.showSpectrum,
                              bars: settings.spectrumBars,
                              height: 78,
                              style: settings.spectrumStyle,
                              smoothing: settings.spectrumSmoothing,
                              peakHold: settings.spectrumPeakHold,
                            ),
                          ),
                          if (!player.engine.supportsSpectrum)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                '当前音频引擎不提供 FFT 数据，频谱显示为包络动画；'
                                '切换到 SoLoud 引擎可获得真实频谱。',
                                style: theme.textTheme.labelSmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant),
                              ),
                            ),
                        ],
                      ),
                    ),
                    SwitchListTile(
                      secondary: const Icon(Icons.graphic_eq_rounded),
                      title: const Text('在全屏歌词中显示频谱'),
                      subtitle: const Text('底栏的频谱按钮里始终可以查看'),
                      value: settings.showSpectrum,
                      onChanged: (v) => settings.showSpectrum = v,
                    ),
                    ListTile(
                      leading: const Icon(Icons.bar_chart_rounded),
                      title: const Text('频谱样式'),
                      trailing: SegmentedButton<SpectrumStyle>(
                        showSelectedIcon: false,
                        segments: [
                          for (final st in SpectrumStyle.values)
                            ButtonSegment(
                                value: st,
                                label: Text(st.label),
                                icon: Icon(st.icon, size: 16)),
                        ],
                        selected: {settings.spectrumStyle},
                        onSelectionChanged: (v) =>
                            settings.spectrumStyle = v.first,
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.view_column_rounded),
                      title: const Text('频段数量'),
                      subtitle: Slider(
                        min: 16,
                        max: 96,
                        divisions: 20,
                        value: settings.spectrumBars.toDouble(),
                        label: '${settings.spectrumBars}',
                        onChanged: (v) => settings.spectrumBars = v.round(),
                      ),
                      trailing: Text('${settings.spectrumBars}'),
                    ),
                    ListTile(
                      leading: const Icon(Icons.speed_rounded),
                      title: const Text('下落平滑'),
                      subtitle: Slider(
                        min: 0.04,
                        max: 0.6,
                        divisions: 28,
                        value: settings.spectrumSmoothing,
                        label: settings.spectrumSmoothing.toStringAsFixed(2),
                        onChanged: (v) => settings.spectrumSmoothing = v,
                      ),
                      trailing:
                          Text(settings.spectrumSmoothing.toStringAsFixed(2)),
                    ),
                    SwitchListTile(
                      secondary: const Icon(Icons.vertical_align_top_rounded),
                      title: const Text('峰值保持'),
                      value: settings.spectrumPeakHold,
                      onChanged: (v) => settings.spectrumPeakHold = v,
                    ),
                  ],
                ),
              ),
        ];
      case 3:
        return [
              _Section(title: '关于'),
              Card(
                child: ListTile(
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.asset(
                      Theme.of(context).brightness == Brightness.dark
                          ? 'assets/logo/still_logo_black.png'
                          : 'assets/logo/still_logo_white.png',
                      width: 40,
                      height: 40,
                      fit: BoxFit.contain,
                    ),
                  ),
                  title: const Text('Still'),
                  subtitle: Text('版本 $kAppVersion · Flutter · Material Design 3'),
                ),
              ),
        ];
      default:
        return [
              _Section(title: '窗口与托盘'),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.close_rounded),
                      title: const Text('点击关闭按钮时'),
                      subtitle: const Text('程序会常驻托盘，可在托盘菜单恢复或退出'),
                      trailing: DropdownButton<String>(
                        value: settings.closeAction,
                        underline: const SizedBox.shrink(),
                        items: const [
                          DropdownMenuItem(value: 'ask', child: Text('每次询问')),
                          DropdownMenuItem(
                              value: 'tray', child: Text('最小化到托盘')),
                          DropdownMenuItem(value: 'exit', child: Text('直接退出')),
                        ],
                        onChanged: (v) => settings.closeAction = v!,
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.article_outlined),
                      title: const Text('诊断日志'),
                      subtitle: Text(AppLog.path ?? '本次会话尚未创建日志文件'),
                      trailing: AppLog.path == null
                          ? null
                          : IconButton(
                              tooltip: '复制路径',
                              icon: const Icon(Icons.copy_rounded),
                              onPressed: () {
                                Clipboard.setData(
                                    ClipboardData(text: AppLog.path!));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('日志路径已复制')),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              _Section(title: '外观'),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.brightness_6_rounded),
                      title: const Text('深浅色模式'),
                      trailing: SegmentedButton<ThemeMode>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: ThemeMode.system, label: Text('跟随系统')),
                          ButtonSegment(value: ThemeMode.light, label: Text('浅色')),
                          ButtonSegment(value: ThemeMode.dark, label: Text('深色')),
                        ],
                        selected: {settings.themeMode},
                        onSelectionChanged: (s) => settings.themeMode = s.first,
                      ),
                    ),
                    SwitchListTile(
                      secondary: const Icon(Icons.dark_mode_outlined),
                      title: const Text('纯黑深色模式（AMOLED）'),
                      subtitle: const Text('仅在深色主题下将主要背景改为纯黑'),
                      value: settings.pureBlackDarkMode,
                      onChanged: (v) => settings.pureBlackDarkMode = v,
                    ),
                    ListTile(
                      leading: const Icon(Icons.auto_fix_high_rounded),
                      title: const Text('主题强调色'),
                      subtitle: Row(
                        children: [
                          Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              color: settings.effectiveSeed,
                              shape: BoxShape.circle,
                              border: Border.all(
                                  color: theme.colorScheme.outlineVariant),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '#${settings.effectiveSeed.value.toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}',
                            style: TextStyle(
                                fontSize: 12,
                                color: theme.colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                      trailing: DropdownButton<AccentMode>(
                        value: settings.accentMode,
                        underline: const SizedBox.shrink(),
                        items: [
                          for (final mode in AccentMode.values)
                            DropdownMenuItem(value: mode, child: Text(mode.label)),
                        ],
                        onChanged: (value) {
                          if (value != null) settings.accentMode = value;
                        },
                      ),
                    ),
                    if (settings.accentMode == AccentMode.manual)
                      ListTile(
                        leading: const Icon(Icons.palette_outlined),
                        title: const Text('主题色'),
                        subtitle: Text(_colorHex(settings.seedColor)),
                        trailing: Wrap(
                          spacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            for (final c in const [
                              Color(0xFF4A6FF0),
                              Color(0xFF3DBE7A),
                              Color(0xFFE2574C),
                              Color(0xFF9B59B6),
                              Color(0xFFF2994A),
                              Color(0xFF00A6A6),
                            ])
                              _PaletteDot(
                                color: c,
                                selected: settings.seedColor.value == c.value,
                                onTap: () => settings.seedColor = c,
                              ),
                            IconButton(
                              tooltip: '自定义主题色（HEX / RGB）',
                              icon: const Icon(Icons.colorize_rounded),
                              onPressed: () async {
                                final color = await showColorPickerDialog(
                                  context,
                                  initialColor: settings.seedColor,
                                );
                                if (color != null) settings.seedColor = color;
                              },
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
        ];
    }
  }
}


class _Section extends StatelessWidget {
  const _Section({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 22, 0, 10),
        child: Text(title,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: Theme.of(context).colorScheme.primary,
                )),
      );
}


String _colorHex(Color color) =>
    '#${color.value.toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';

class _PaletteDot extends StatelessWidget {
  const _PaletteDot({
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: _colorHex(color),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(
              width: selected ? 2.5 : 1,
              color: selected ? scheme.onSurface : scheme.outlineVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _ColorSwatch extends StatelessWidget {
  const _ColorSwatch({
    required this.tooltip,
    required this.color,
    required this.onPick,
    this.allowAlpha = false,
  });

  final String tooltip;
  final Color color;
  final ValueChanged<Color> onPick;
  final bool allowAlpha;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Tooltip(
          message: '$tooltip · ${_colorHex(color)}',
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () async {
              final picked = await showColorPickerDialog(
                context,
                initialColor: color,
                allowAlpha: allowAlpha,
              );
              if (picked != null) onPick(picked);
            },
            child: Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(color: Theme.of(context).dividerColor),
              ),
              child: const Icon(Icons.colorize_rounded, size: 14),
            ),
          ),
        ),
      );
}
