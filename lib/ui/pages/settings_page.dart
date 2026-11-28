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
import '../now_playing/now_playing_controller.dart';
import '../widgets/spectrum.dart';
import '../widgets/color_picker_dialog.dart';
import '../widgets/still_slider.dart';
import '../widgets/tooltip_semantics_boundary.dart';
import 'page_header.dart';

/// 设置页：Material 3 导航栏 + 右侧内容。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  int _tab = 0;
  bool _restored = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_restored) {
      _restored = true;
      _tab =
          (PageStorage.maybeOf(
                context,
              )?.readState(context, identifier: 'settings-tab')
              as int?) ??
          0;
    }
  }

  // 原项目设置页仅三个分页（个性化 / 歌词设置 / 关于）；「音频」为
  // 用户额外要求的 EQ / 频谱设置，属有意新增。
  // 对齐 Still_NEXT 的 NavigationRail；额外保留音频分类。
  static const List<_SettingsTab> _tabs = [
    _SettingsTab('个性化', Icons.palette_outlined),
    _SettingsTab('歌词', Icons.lyrics_outlined),
    _SettingsTab('音频', Icons.graphic_eq_rounded),
    _SettingsTab('关于', Icons.info_outline_rounded),
  ];

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final library = context.watch<LibraryService>();
    final player = context.watch<PlayerService>();
    final theme = Theme.of(context);

    return Column(
      children: [
        const PageHeader(title: '设置'),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 4, 0, 24),
                child: _SettingsRail(
                  tabs: _tabs,
                  index: _tab,
                  onSelected: (i) {
                    PageStorage.maybeOf(
                      context,
                    )?.writeState(context, i, identifier: 'settings-tab');
                    setState(() => _tab = i);
                  },
                ),
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(24, 0, 32, 28),
                  children: _content(context, settings, library, player, theme),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _content(
    BuildContext context,
    SettingsService settings,
    LibraryService library,
    PlayerService player,
    ThemeData theme,
  ) {
    switch (_tab) {
      case 1:
        return [
          const FullscreenLyricsSettingsPanel(),
          _Section(title: '桌面歌词'),
          const LyricStylePreview(desktop: true),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () =>
                  confirmLyricsReset(context, settings, desktop: true),
              icon: const Icon(Icons.restart_alt_rounded, size: 18),
              label: const Text('恢复桌面歌词默认设置'),
            ),
          ),
          _SettingsRow(
            title: '默认开启桌面歌词',
            desc: '启动后自动显示独立桌面歌词窗口，可从托盘或歌词界面随时开关',
            control: Switch(
              value: settings.desktopLyricOpen,
              onChanged: (v) =>
                  DesktopLyricsController.instance.toggle(context),
            ),
          ),
          _SettingsRow(
            title: '锁定桌面歌词位置',
            desc: '锁定后不响应拖动和调整，避免播放时误触或遮挡内容',
            control: Switch(
              value: settings.desktopLyricLocked,
              onChanged: (v) => settings.desktopLyricLocked = v,
            ),
          ),
          _SettingsRow(
            title: '双行歌词',
            desc: '同时显示当前句和下一句；开启翻译时第二行可显示译文',
            control: Switch(
              value: settings.desktopLyricDoubleLine,
              onChanged: (v) => settings.desktopLyricDoubleLine = v,
            ),
          ),
          _SettingsRow(
            title: '显示翻译',
            desc: '歌曲带翻译歌词时第二行显示译文；关闭后双行模式显示下一句原文',
            control: Switch(
              value: settings.desktopLyricShowTranslation,
              onChanged: (v) => settings.desktopLyricShowTranslation = v,
            ),
          ),
          _SettingsRow(
            title: '显示逐字歌词',
            desc: '歌词包含逐字时间轴时，按播放进度填充文字高亮',
            control: _MenuSelect<bool>(
              value: settings.desktopLyricWordByWord,
              options: const [
                _MenuOption(value: true, label: '自动'),
                _MenuOption(value: false, label: '关闭'),
              ],
              onChanged: (v) => settings.desktopLyricWordByWord = v,
            ),
          ),
          _SettingsRow(
            title: '歌词切换动画',
            desc: '换行时使用 SPlayer 同款平滑上移与缩放过渡；关闭后直接切换文本',
            control: Switch(
              value: settings.desktopLyricSwitchAnimation,
              onChanged: (v) => settings.desktopLyricSwitchAnimation = v,
            ),
          ),
          _SettingsRow(
            title: '桌面歌词对齐方式',
            desc: '两端对齐时奇偶句左右分布，下一句预显在原侧平滑上推且不发生横向跳动',
            control: _MenuSelect<DesktopLyricAlign>(
              value: settings.desktopLyricAlign,
              options: [
                for (final a in DesktopLyricAlign.values)
                  _MenuOption(value: a, label: a.label),
              ],
              onChanged: (v) => settings.desktopLyricAlign = v,
            ),
          ),
          _SettingsRow(
            title: '桌面歌词字重',
            desc: '设置桌面歌词主行文字字重',
            control: _NumberControl(
              value: settings.desktopLyricFontWeight,
              min: 300,
              max: 900,
              step: 50,
              onChanged: (v) => settings.desktopLyricFontWeight = v,
            ),
          ),
          _SettingsRow(
            title: '桌面歌词文字大小',
            desc: '设置桌面歌词主行文字字号',
            control: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () => settings.desktopLyricFontSize = 30,
                  child: const Text('恢复默认', style: TextStyle(fontSize: 13)),
                ),
                const SizedBox(width: 8),
                _NumberControl(
                  value: settings.desktopLyricFontSize.round(),
                  min: 20,
                  max: 72,
                  suffix: 'px',
                  resetValue: 30,
                  onChanged: (v) =>
                      settings.desktopLyricFontSize = v.toDouble(),
                ),
              ],
            ),
          ),
          _SettingsRow(
            title: '桌面歌词第二行大小',
            desc: '设置翻译或下一句的字号',
            control: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () => settings.desktopLyricSecondLineScale = 0.8,
                  child: const Text('恢复默认', style: TextStyle(fontSize: 13)),
                ),
                const SizedBox(width: 8),
                _NumberControl(
                  value: ((settings.desktopLyricSecondLineScale * 100).round())
                      .clamp(40, 100),
                  min: 40,
                  max: 100,
                  suffix: '%',
                  step: 5,
                  onChanged: (v) => settings.desktopLyricSecondLineScale =
                      (v / 100).clamp(0.4, 1.0).toDouble(),
                ),
              ],
            ),
          ),
          // Legacy Flutter-specific desktop options — kept but styled as original rows
          _SettingsRow(
            title: '桌面歌词已播放文字',
            desc: '桌面歌词已播放文字颜色',
            control: _ColorFieldButton(
              color: Color(settings.desktopLyricPlayedColor),
              onPick: (c) => settings.desktopLyricPlayedColor = c.value,
            ),
          ),
          _SettingsRow(
            title: '桌面歌词未播放文字',
            desc: '桌面歌词未播放文字颜色',
            control: _ColorFieldButton(
              color: Color(settings.desktopLyricPendingColor),
              onPick: (c) => settings.desktopLyricPendingColor = c.value,
            ),
          ),
          _SettingsRow(
            title: '桌面歌词描边色',
            desc: '使用 RGBA；A 表示不透明度',
            control: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () =>
                      settings.desktopLyricStrokeColor = 0xB3000000,
                  child: const Text('恢复默认', style: TextStyle(fontSize: 13)),
                ),
                _ColorFieldButton(
                  color: Color(settings.desktopLyricStrokeColor),
                  allowAlpha: true,
                  onPick: (c) => settings.desktopLyricStrokeColor = c.value,
                ),
              ],
            ),
          ),
          // Optional: keep strokeWidth & panel options in collapsible section if needed,
          // but styled as settings rows to stay aligned.
          _SettingsRow(
            title: '描边粗细',
            desc: '桌面歌词文字描边宽度',
            control: SizedBox(
              width: 220,
              child: StillSlider(
                min: 0,
                max: 10,
                divisions: 20,
                value: settings.desktopLyricStrokeWidth
                    .clamp(0.0, 10.0)
                    .toDouble(),
                label: settings.desktopLyricStrokeWidth.toStringAsFixed(1),
                onChanged: (v) => settings.desktopLyricStrokeWidth = v,
              ),
            ),
          ),
          _SettingsRow(
            title: '窗口模式',
            desc: settings.desktopLyricStandalone
                ? '独立进程（推荐）：歌词窗口是单独进程，不会连累主窗口'
                : '同进程多窗口：兼容模式',
            control: _MenuSelect<bool>(
              value: settings.desktopLyricStandalone,
              options: const [
                _MenuOption(value: true, label: '独立进程'),
                _MenuOption(value: false, label: '多窗口'),
              ],
              onChanged: (v) async {
                final wasOpen = settings.desktopLyricOpen;
                await DesktopLyricsController.instance.close(terminate: true);
                settings.desktopLyricStandalone = v;
                if (wasOpen && context.mounted) {
                  await DesktopLyricsController.instance.open(player, settings);
                }
              },
            ),
          ),
          _SettingsRow(
            title: '悬停背景不透明度',
            desc: '解锁后鼠标悬停时显示淡背景，鼠标离开后淡出',
            control: SizedBox(
              width: 220,
              child: StillSlider(
                min: 0,
                max: 0.8,
                divisions: 16,
                value: settings.desktopLyricPanelOpacity
                    .clamp(0.0, 0.8)
                    .toDouble(),
                label: '${(settings.desktopLyricPanelOpacity * 100).round()}%',
                onChanged: (v) => settings.desktopLyricPanelOpacity = v,
              ),
            ),
          ),
          _SettingsRow(
            title: '悬停背板模糊',
            desc: '对桌面做毛玻璃；透明置顶窗口里每帧都要全窗模糊，默认关闭',
            control: SizedBox(
              width: 220,
              child: StillSlider(
                min: 0,
                max: 24,
                divisions: 12,
                value: settings.desktopLyricBackdropBlur,
                label: settings.desktopLyricBackdropBlur <= 0.05
                    ? '关闭'
                    : '${settings.desktopLyricBackdropBlur.round()}px',
                onChanged: (v) => settings.desktopLyricBackdropBlur = v,
              ),
            ),
          ),
          _SettingsRow(
            title: '打开后先显形',
            desc: settings.desktopLyricRevealSeconds <= 0
                ? '关闭（打开后不显示顶栏，仅悬停时出现）'
                : '打开后 ${settings.desktopLyricRevealSeconds.toStringAsFixed(0)} 秒内显示顶栏（不再整块变暗）',
            control: SizedBox(
              width: 220,
              child: StillSlider(
                min: 0,
                max: 10,
                divisions: 10,
                value: settings.desktopLyricRevealSeconds
                    .clamp(0.0, 10.0)
                    .toDouble(),
                label:
                    '${settings.desktopLyricRevealSeconds.toStringAsFixed(0)}s',
                onChanged: (v) => settings.desktopLyricRevealSeconds = v,
              ),
            ),
          ),
          if (LyricsNative.isWayland)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHigh.withOpacity(0.5),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 18,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '当前是 Wayland 会话：置顶与鼠标穿透由合成器决定，锁定后可能无法穿透；解锁请用托盘菜单「桌面歌词 → 解锁」',
                      style: TextStyle(
                        fontSize: 13,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            title: const Text('不透明背景'),
            subtitle: const Text('桌面没有合成器时透明窗口会变成黑块（Linux 会自动检测并回退）'),
            value: settings.desktopLyricOpaque,
            onChanged: (v) => settings.desktopLyricOpaque = v,
          ),
        ];
      case 2:
        return [
          _Section(title: 'libmpv 音频引擎'),
          Card(
            child: ListTile(
              leading: const Icon(Icons.tune_rounded),
              title: const Text('均衡器'),
              subtitle: Text(
                settings.eqEnabled ? '已启用 · ${settings.eqPreset}' : '未启用',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).pushNamed('/eq'),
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
                          playing: player.playing,
                          bars: settings.spectrumBars,
                          height: 78,
                          style: settings.spectrumStyle,
                          smoothing: settings.spectrumSmoothing,
                          peakHold: settings.spectrumPeakHold,
                        ),
                      ),
                    ],
                  ),
                ),
                _SettingsRow(
                  title: '在全屏歌词中显示频谱',
                  desc: '底栏的频谱按钮里始终可以查看',
                  control: Switch(
                    value: settings.showSpectrum,
                    onChanged: (v) => settings.showSpectrum = v,
                  ),
                ),
                _SettingsRow(
                  title: '频谱样式',
                  desc: '柱状 / 折线 / 镜像',
                  control: SegmentedButton<SpectrumStyle>(
                    showSelectedIcon: false,
                    segments: [
                      for (final st in SpectrumStyle.values)
                        ButtonSegment(
                          value: st,
                          label: Text(st.label),
                          icon: Icon(st.icon, size: 16),
                        ),
                    ],
                    selected: {settings.spectrumStyle},
                    onSelectionChanged: (v) => settings.spectrumStyle = v.first,
                  ),
                ),
                _SettingsRow(
                  title: '频段数量',
                  desc: '${settings.spectrumBars} 段',
                  control: SizedBox(
                    width: 220,
                    child: StillSlider(
                      min: 16,
                      max: 96,
                      divisions: 20,
                      value: settings.spectrumBars.toDouble(),
                      label: '${settings.spectrumBars}',
                      onChanged: (v) => settings.spectrumBars = v.round(),
                    ),
                  ),
                ),
                _SettingsRow(
                  title: '下落平滑',
                  desc: settings.spectrumSmoothing.toStringAsFixed(2),
                  control: SizedBox(
                    width: 220,
                    child: StillSlider(
                      min: 0.04,
                      max: 0.6,
                      divisions: 28,
                      value: settings.spectrumSmoothing,
                      label: settings.spectrumSmoothing.toStringAsFixed(2),
                      onChanged: (v) => settings.spectrumSmoothing = v,
                    ),
                  ),
                ),
                _SettingsRow(
                  title: '峰值保持',
                  desc: '在柱顶显示峰值小帽',
                  control: Switch(
                    value: settings.spectrumPeakHold,
                    onChanged: (v) => settings.spectrumPeakHold = v,
                  ),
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
                      DropdownMenuItem(value: 'tray', child: Text('最小化到托盘')),
                      DropdownMenuItem(value: 'exit', child: Text('直接退出')),
                    ],
                    onChanged: (v) => settings.closeAction = v!,
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.article_outlined),
                  title: const Text('诊断日志'),
                  subtitle: Text(
                    AppLog.path ?? AppLog.initError ?? '本次会话尚未创建日志文件',
                  ),
                  trailing: AppLog.path == null
                      ? null
                      : TooltipSemanticsBoundary(
                          child: IconButton(
                            tooltip: '复制路径',
                            icon: const Icon(Icons.copy_rounded),
                            onPressed: () {
                              Clipboard.setData(
                                ClipboardData(text: AppLog.path!),
                              );
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('日志路径已复制')),
                              );
                            },
                          ),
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
                      ButtonSegment(
                        value: ThemeMode.system,
                        label: Text('跟随系统'),
                      ),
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
                            color: theme.colorScheme.outlineVariant,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '#${settings.effectiveSeed.value.toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}',
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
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
                        TooltipSemanticsBoundary(
                          child: IconButton(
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

class _SettingsTab {
  const _SettingsTab(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// Still_NEXT uses the Material 3 NavigationRail rather than a wide card.
class _SettingsRail extends StatelessWidget {
  const _SettingsRail({
    required this.tabs,
    required this.index,
    required this.onSelected,
  });

  final List<_SettingsTab> tabs;
  final int index;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) => NavigationRail(
    selectedIndex: index,
    onDestinationSelected: onSelected,
    labelType: NavigationRailLabelType.all,
    destinations: [
      for (final tab in tabs)
        NavigationRailDestination(icon: Icon(tab.icon), label: Text(tab.label)),
    ],
  );
}

class _Section extends StatelessWidget {
  const _Section({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 22, 0, 10),
    child: Text(
      title,
      style: Theme.of(context).textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w700,
        color: Theme.of(context).colorScheme.primary,
      ),
    ),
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
    return TooltipSemanticsBoundary(
      child: Tooltip(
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
      ),
    );
  }
}

/// Matches original `renderSettingsRow`: `flex items-center justify-between gap-4 rounded-xl bg-[var(--surface)]/65 px-4 py-3`
class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.title,
    required this.desc,
    required this.control,
  });
  final String title;
  final String desc;
  final Widget control;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer.withOpacity(0.65),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant.withOpacity(0.28)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final label = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                desc,
                style: TextStyle(
                  fontSize: 12.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          );
          if (constraints.maxWidth < 580) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                label,
                const SizedBox(height: 12),
                Align(alignment: Alignment.centerRight, child: control),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      desc,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Flexible(
                child: Align(alignment: Alignment.centerRight, child: control),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Matches original `renderLyricEffectRow`: `bg-[var(--surface)]/45 px-4 py-4`
class _EffectRow extends StatelessWidget {
  const _EffectRow({
    required this.icon,
    required this.title,
    required this.desc,
    required this.checked,
    required this.onChanged,
  });
  final IconData icon;
  final String title;
  final String desc;
  final bool checked;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer.withOpacity(0.45),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant.withOpacity(0.18)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: scheme.onSurfaceVariant),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  desc,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Switch(value: checked, onChanged: onChanged),
        ],
      ),
    );
  }
}

/// Matches original `NumberControl`: `overflow-hidden rounded-lg border bg-[var(--bg-soft)]` with -/+/input
class _NumberControl extends StatefulWidget {
  const _NumberControl({
    required this.value,
    required this.min,
    required this.max,
    this.step = 1,
    this.suffix = '',
    this.resetValue,
    required this.onChanged,
  });
  final int value;
  final int min;
  final int max;
  final int step;
  final String suffix;
  final int? resetValue;
  final ValueChanged<int> onChanged;

  @override
  State<_NumberControl> createState() => _NumberControlState();
}

class _NumberControlState extends State<_NumberControl> {
  late TextEditingController _ctl;
  late String _draft;

  @override
  void initState() {
    super.initState();
    _draft = widget.value.toString();
    _ctl = TextEditingController(text: _draft);
  }

  @override
  void didUpdateWidget(covariant _NumberControl old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) {
      _draft = widget.value.toString();
      _ctl.text = _draft;
    }
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  void _commit() {
    final parsed = int.tryParse(_ctl.text.trim());
    if (parsed == null) {
      _ctl.text = widget.value.toString();
      return;
    }
    final next = parsed.clamp(widget.min, widget.max);
    widget.onChanged(next);
    _ctl.text = next.toString();
  }

  void _nudge(int delta) {
    final next = (widget.value + delta).clamp(widget.min, widget.max);
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: 40,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withOpacity(0.9),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () => _nudge(-widget.step),
            borderRadius: const BorderRadius.horizontal(
              left: Radius.circular(8),
            ),
            child: SizedBox(
              width: 36,
              height: 40,
              child: Icon(
                Icons.remove_rounded,
                size: 16,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          SizedBox(
            width: 64,
            child: TextField(
              controller: _ctl,
              textAlign: TextAlign.center,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              decoration: const InputDecoration(
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.symmetric(vertical: 8),
              ),
              onSubmitted: (_) => _commit(),
              onTapOutside: (_) => _commit(),
            ),
          ),
          if (widget.suffix.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Text(
                widget.suffix,
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ),
          InkWell(
            onTap: () => _nudge(widget.step),
            borderRadius: const BorderRadius.horizontal(
              right: Radius.circular(8),
            ),
            child: SizedBox(
              width: 36,
              height: 40,
              child: Icon(
                Icons.add_rounded,
                size: 16,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MenuOption<T> {
  const _MenuOption({required this.value, required this.label});
  final T value;
  final String label;
}

/// Matches original `MenuSelect`: `h-10 w-full flex items-center justify-between rounded-lg border px-3`
class _MenuSelect<T> extends StatelessWidget {
  const _MenuSelect({
    required this.value,
    required this.options,
    required this.onChanged,
    this.width = 160,
  });
  final T value;
  final List<_MenuOption<T>> options;
  final ValueChanged<T> onChanged;
  final double width;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selected = options.firstWhere(
      (o) => o.value == value,
      orElse: () => options.first,
    );
    return PopupMenuButton<T>(
      offset: const Offset(0, 44),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      color: scheme.surfaceContainerHigh,
      onSelected: onChanged,
      itemBuilder: (ctx) => [
        for (final o in options)
          PopupMenuItem<T>(
            value: o.value,
            child: Row(
              children: [
                if (o.value == value)
                  Icon(Icons.check_rounded, size: 16, color: scheme.primary)
                else
                  const SizedBox(width: 16),
                const SizedBox(width: 8),
                Text(o.label),
              ],
            ),
          ),
      ],
      child: Container(
        width: width,
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: scheme.outlineVariant),
          color: scheme.surfaceContainerLow,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              selected.label,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
            ),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 18,
              color: scheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

class _ColorFieldButton extends StatelessWidget {
  const _ColorFieldButton({
    required this.color,
    required this.onPick,
    this.allowAlpha = false,
  });
  final Color color;
  final ValueChanged<Color> onPick;
  final bool allowAlpha;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hex =
        '#${color.value.toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';
    final display = allowAlpha
        ? 'RGBA(${color.red},${color.green},${color.blue},${(color.alpha / 255 * 100).round()}%)'
        : hex;
    return InkWell(
      onTap: () async {
        final picked = await showColorPickerDialog(
          context,
          initialColor: color,
          allowAlpha: allowAlpha,
        );
        if (picked != null) onPick(picked);
      },
      borderRadius: BorderRadius.circular(8),
      child: Container(
        height: 40,
        constraints: const BoxConstraints(minWidth: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: scheme.outlineVariant),
          color: scheme.surfaceContainerLow,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: scheme.outlineVariant),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              display,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> confirmLyricsReset(
  BuildContext context,
  SettingsService settings, {
  required bool desktop,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('恢复默认设置？'),
      content: Text(
        desktop ? '桌面歌词的选项、字号和颜色将恢复默认值。' : '全屏歌词的布局、偏移、字号和效果将恢复默认值。',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('恢复默认'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  if (desktop) {
    await DesktopLyricsController.instance.close(terminate: true);
    settings.resetDesktopLyrics();
  } else {
    settings.resetFullscreenLyrics();
    context.read<NowPlayingController>().setLayout(LyricsLayout.mixHorizontal);
  }
}

class FullscreenLyricsSettingsPanel extends StatelessWidget {
  const FullscreenLyricsSettingsPanel({super.key});
  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const LyricStylePreview(),
        _Section(title: '全屏歌词'),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () =>
                confirmLyricsReset(context, settings, desktop: false),
            icon: const Icon(Icons.restart_alt_rounded, size: 18),
            label: const Text('恢复全屏歌词默认设置'),
          ),
        ),
        Text(
          '歌词样式实时预览会在上方更新，调整下方控件即可看到变化。',
          style: TextStyle(
            fontSize: 12,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        _SettingsRow(
          title: '默认歌词布局',
          desc: '选择进入全屏歌词时使用的排版',
          control: _MenuSelect<LyricsLayout>(
            value: settings.lyricsLayout,
            width: 180,
            options: [
              for (final layout in LyricsLayout.values)
                _MenuOption(value: layout, label: layout.label),
            ],
            onChanged: (v) {
              settings.lyricsLayout = v;
              context.read<NowPlayingController>().setLayout(v);
            },
          ),
        ),
        _SettingsRow(
          title: '全屏歌词背景',
          desc: '封面氛围、渐变、纯色，或 Coriander 全窗模糊对照模式',
          control: _MenuSelect<LyricsBackgroundStyle>(
            value: settings.lyricsBackgroundStyle,
            options: [
              for (final style in LyricsBackgroundStyle.values)
                _MenuOption(value: style, label: style.label),
            ],
            onChanged: (v) => settings.lyricsBackgroundStyle = v,
          ),
        ),
        if (settings.lyricsBackgroundStyle == LyricsBackgroundStyle.cover) ...[
          _SettingsRow(
            title: '封面背景模糊',
            desc: '降低背景细节对歌词阅读的干扰',
            control: Switch(
              value: settings.lyricBackgroundBlur,
              onChanged: (v) => settings.lyricBackgroundBlur = v,
            ),
          ),
          _SettingsRow(
            title: '背景模糊程度',
            desc: '调整封面背景的柔化强度',
            control: SizedBox(
              width: 250,
              child: Row(
                children: [
                  Expanded(
                    child: StillSlider(
                      min: 0,
                      max: 1,
                      divisions: 10,
                      value: settings.lyricBackgroundBlurStrength,
                      label:
                          '${(settings.lyricBackgroundBlurStrength * 100).round()}%',
                      onChanged: (v) =>
                          settings.lyricBackgroundBlurStrength = v,
                    ),
                  ),
                  SizedBox(
                    width: 42,
                    child: Text(
                      '${(settings.lyricBackgroundBlurStrength * 100).round()}%',
                      textAlign: TextAlign.right,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        _SettingsRow(
          title: '自适应歌词大小',
          desc: '根据窗口高度自动缩放，避免全屏过小或窗口过大',
          control: Switch(
            value: settings.lyricAutoScale,
            onChanged: (v) => settings.lyricAutoScale = v,
          ),
        ),
        _SettingsRow(
          title: '歌词字体大小',
          desc: '作为基准大小（以歌词区域 800 逻辑像素高度为准）',
          control: Wrap(
            alignment: WrapAlignment.end,
            runSpacing: 8,
            children: [
              FilledButton.tonal(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () =>
                    settings.lyricFontSize = FullscreenLyricDefaults.fontSize,
                child: const Text('恢复默认', style: TextStyle(fontSize: 13)),
              ),
              const SizedBox(width: 8),
              _NumberControl(
                value: settings.lyricFontSize.round(),
                min: FullscreenLyricDefaults.fontMin,
                max: FullscreenLyricDefaults.fontMax,
                suffix: 'px',
                resetValue: FullscreenLyricDefaults.fontSize.toInt(),
                onChanged: (v) => settings.lyricFontSize = v.toDouble(),
              ),
            ],
          ),
        ),
        _SettingsRow(
          title: '翻译歌词大小',
          desc: '翻译行显示字号',
          control: Wrap(
            alignment: WrapAlignment.end,
            runSpacing: 8,
            children: [
              FilledButton.tonal(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () => settings.lyricTranslationFontSize =
                    FullscreenLyricDefaults.translationFontSize,
                child: const Text('恢复默认', style: TextStyle(fontSize: 13)),
              ),
              const SizedBox(width: 8),
              _NumberControl(
                value: settings.lyricTranslationFontSize.round(),
                min: FullscreenLyricDefaults.translationMin,
                max: FullscreenLyricDefaults.translationMax,
                suffix: 'px',
                resetValue: FullscreenLyricDefaults.translationFontSize.toInt(),
                onChanged: (v) =>
                    settings.lyricTranslationFontSize = v.toDouble(),
              ),
            ],
          ),
        ),
        _SettingsRow(
          title: '歌词字重设置',
          desc: '设置歌词显示的字重',
          control: _NumberControl(
            value: settings.lyricFontWeight,
            min: 300,
            max: 900,
            step: 50,
            onChanged: (v) => settings.lyricFontWeight = v,
          ),
        ),
        _SettingsRow(
          title: '歌词位置',
          desc: '歌词的默认水平位置',
          control: _MenuSelect<LyricPosition>(
            value: settings.lyricPosition,
            options: const [
              _MenuOption(value: LyricPosition.left, label: '居左'),
              _MenuOption(value: LyricPosition.center, label: '居中'),
              _MenuOption(value: LyricPosition.right, label: '居右'),
            ],
            onChanged: (v) => settings.lyricPosition = v,
          ),
        ),
        _SettingsRow(
          title: '歌词左侧边距',
          desc: '调整全屏模式下歌词的起始位置',
          control: SizedBox(
            width: 288,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                StillSlider(
                  min: 0,
                  max: 36,
                  divisions: 36,
                  value: settings.lyricSideOffset.clamp(0, 36).toDouble(),
                  label: '${settings.lyricSideOffset.round()}%',
                  onChanged: (v) => settings.lyricSideOffset = v,
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 10, top: 2),
                  child: Text(
                    settings.lyricSideOffset == 0
                        ? '默认'
                        : '${settings.lyricSideOffset.round()}%',
                    style: TextStyle(
                      fontSize: 12,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        _SettingsRow(
          title: '歌词滚动位置',
          desc: '歌词高亮时在屏幕中的垂直位置',
          control: SizedBox(
            width: 288,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StillSlider(
                  min: 8,
                  max: 78,
                  divisions: 70,
                  // settings stores 0..1, original stores 8..78 %
                  value: (settings.lyricScrollPosition * 100)
                      .clamp(8, 78)
                      .toDouble(),
                  label: '${(settings.lyricScrollPosition * 100).round()}%',
                  onChanged: (v) => settings.lyricScrollPosition = (v / 100)
                      .clamp(0.08, 0.78)
                      .toDouble(),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '靠上',
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        '靠下',
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        _SettingsRow(
          title: '逐字高亮',
          desc: '自动＝有逐字时间轴才扫动；始终＝普通 LRC 也按字均分扫动',
          control: _MenuSelect<LyricWordAnimation>(
            value: settings.lyricWordAnimation,
            options: const [
              _MenuOption(value: LyricWordAnimation.auto, label: '自动'),
              _MenuOption(value: LyricWordAnimation.always, label: '始终'),
              _MenuOption(value: LyricWordAnimation.off, label: '关闭'),
            ],
            onChanged: (v) => settings.lyricWordAnimation = v,
          ),
        ),
        _SettingsRow(
          title: '已唱文字颜色',
          desc: '当前行已唱过的字与静态歌词的颜色',
          control: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ColorFieldButton(
                color: Color(
                  settings.lyricPlayedColor == 0
                      ? theme.colorScheme.onSurface.value
                      : settings.lyricPlayedColor,
                ),
                onPick: (c) => settings.lyricPlayedColor = c.value,
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: settings.lyricPlayedColor == 0
                    ? null
                    : () => settings.lyricPlayedColor = 0,
                child: const Text('跟随主题'),
              ),
            ],
          ),
        ),
        _SettingsRow(
          title: '未唱文字颜色',
          desc: '当前行还没唱到的字',
          control: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ColorFieldButton(
                color: Color(
                  settings.lyricPendingColor == 0
                      ? theme.colorScheme.onSurface.withOpacity(0.42).value
                      : settings.lyricPendingColor,
                ),
                onPick: (c) => settings.lyricPendingColor = c.value,
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: settings.lyricPendingColor == 0
                    ? null
                    : () => settings.lyricPendingColor = 0,
                child: const Text('跟随主题'),
              ),
            ],
          ),
        ),
        _EffectRow(
          icon: Icons.blur_on_rounded,
          title: '模糊效果',
          desc: '非当前行按离焦点行的距离逐渐模糊（越远越糊）',
          checked: settings.lyricAutoBlur,
          onChanged: (v) => settings.lyricAutoBlur = v,
        ),
        if (settings.lyricAutoBlur)
          _SettingsRow(
            title: '模糊半径',
            desc: '最远一行使用的最大模糊半径（BetterLyrics 默认 5px）',
            control: SizedBox(
              width: 250,
              child: Row(
                children: [
                  Expanded(
                    child: StillSlider(
                      min: 0,
                      max: 8,
                      divisions: 16,
                      value: settings.lyricMaxBlur,
                      label: '${settings.lyricMaxBlur.toStringAsFixed(1)}px',
                      onChanged: (v) => settings.lyricMaxBlur = v,
                    ),
                  ),
                  SizedBox(
                    width: 48,
                    child: Text(
                      '${settings.lyricMaxBlur.toStringAsFixed(1)}px',
                      textAlign: TextAlign.right,
                    ),
                  ),
                ],
              ),
            ),
          ),
        _EffectRow(
          icon: Icons.gradient_rounded,
          title: '淡出效果',
          desc: '让非当前行按距离逐渐淡出',
          checked: settings.lyricFadeEffect,
          onChanged: (v) => settings.lyricFadeEffect = v,
        ),
        _EffectRow(
          icon: Icons.layers_outlined,
          title: '远离视野',
          desc: '使非当前行按距离轻微缩小并后退',
          checked: settings.lyricDistantView,
          onChanged: (v) => settings.lyricDistantView = v,
        ),
        _SettingsRow(
          title: '歌词动效强度',
          desc: '统一调节非当前行的模糊、淡出和远景幅度',
          control: SizedBox(
            width: 250,
            child: Row(
              children: [
                Expanded(
                  child: StillSlider(
                    min: 0,
                    max: 1,
                    divisions: 10,
                    value: settings.lyricMotionIntensity,
                    label: '${(settings.lyricMotionIntensity * 100).round()}%',
                    onChanged: (v) => settings.lyricMotionIntensity = v,
                  ),
                ),
                SizedBox(
                  width: 42,
                  child: Text(
                    '${(settings.lyricMotionIntensity * 100).round()}%',
                    textAlign: TextAlign.right,
                  ),
                ),
              ],
            ),
          ),
        ),
        _SettingsRow(
          title: '上下边缘羽化',
          desc: '歌词靠近上下边缘时淡进背景，避免被硬切一刀',
          control: SizedBox(
            width: 250,
            child: Row(
              children: [
                Expanded(
                  child: StillSlider(
                    min: 0,
                    max: 0.25,
                    divisions: 25,
                    value: settings.lyricEdgeFeather,
                    label: settings.lyricEdgeFeather <= 0.005
                        ? '关闭'
                        : '${(settings.lyricEdgeFeather * 100).round()}%',
                    onChanged: (v) => settings.lyricEdgeFeather = v,
                  ),
                ),
                SizedBox(
                  width: 48,
                  child: Text(
                    settings.lyricEdgeFeather <= 0.005
                        ? '关闭'
                        : '${(settings.lyricEdgeFeather * 100).round()}%',
                    textAlign: TextAlign.right,
                  ),
                ),
              ],
            ),
          ),
        ),
        _SettingsRow(
          title: '首尾边界吸附',
          desc: '开启后首句贴顶、末句贴底，不再用留白把焦点行钉在中间',
          control: Switch(
            value: settings.lyricAnchorClamp,
            onChanged: (v) => settings.lyricAnchorClamp = v,
          ),
        ),
        _SettingsRow(
          title: '歌词行间距',
          desc: '行与行之间额外的垂直间距',
          control: SizedBox(
            width: 250,
            child: Row(
              children: [
                Expanded(
                  child: StillSlider(
                    min: 0,
                    max: 40,
                    divisions: 20,
                    value: settings.lyricLineSpacing,
                    label: '${settings.lyricLineSpacing.round()}px',
                    onChanged: (v) => settings.lyricLineSpacing = v,
                  ),
                ),
                SizedBox(
                  width: 48,
                  child: Text(
                    '${settings.lyricLineSpacing.round()}px',
                    textAlign: TextAlign.right,
                  ),
                ),
              ],
            ),
          ),
        ),
        _SettingsRow(
          title: '间奏指示器',
          desc: '前奏 / 长间奏时在焦点行位置显示三个呼吸圆点',
          control: Switch(
            value: settings.lyricGapIndicator,
            onChanged: (v) => settings.lyricGapIndicator = v,
          ),
        ),
        _SettingsRow(
          title: 'HUD 自动隐藏',
          desc: '全屏歌词操作栏在无操作后隐藏；设为 0 则保持显示',
          control: SizedBox(
            width: 250,
            child: Row(
              children: [
                Expanded(
                  child: StillSlider(
                    min: 0,
                    max: 10000,
                    divisions: 20,
                    value: settings.lyricHudHideDelayMs.toDouble(),
                    label: settings.lyricHudHideDelayMs == 0
                        ? '不隐藏'
                        : '${(settings.lyricHudHideDelayMs / 1000).toStringAsFixed(1)}s',
                    onChanged: (v) =>
                        settings.lyricHudHideDelayMs = (v / 500).round() * 500,
                  ),
                ),
                SizedBox(
                  width: 42,
                  child: Text(
                    settings.lyricHudHideDelayMs == 0
                        ? '不隐藏'
                        : '${(settings.lyricHudHideDelayMs / 1000).toStringAsFixed(1)}s',
                    textAlign: TextAlign.right,
                  ),
                ),
              ],
            ),
          ),
        ),
        _SettingsRow(
          title: '默认显示翻译',
          desc: '进入全屏歌词时优先显示已匹配的翻译行；没有翻译时自动只显示原文',
          control: Switch(
            value: settings.translationPreference,
            onChanged: (v) => settings.translationPreference = v,
          ),
        ),
      ],
    );
  }
}
