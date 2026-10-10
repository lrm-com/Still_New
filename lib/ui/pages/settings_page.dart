import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../desktop_lyrics/desktop_lyrics_controller.dart';
import '../../main.dart' show kAppVersion;
import '../../services/library_service.dart';
import '../../services/settings_service.dart';
import 'page_header.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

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
          child: ListView(
            padding: const EdgeInsets.fromLTRB(32, 0, 32, 28),
            children: [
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
                      secondary: const Icon(Icons.colorize_rounded),
                      title: const Text('使用系统强调色'),
                      value: settings.useSystemAccent,
                      onChanged: (v) => settings.useSystemAccent = v,
                    ),
                    if (!settings.useSystemAccent)
                      ListTile(
                        leading: const Icon(Icons.palette_outlined),
                        title: const Text('主题色'),
                        trailing: Wrap(
                          spacing: 8,
                          children: [
                            for (final c in const [
                              Color(0xFF4A6FF0),
                              Color(0xFF3DBE7A),
                              Color(0xFFE2574C),
                              Color(0xFF9B59B6),
                              Color(0xFFF2994A),
                              Color(0xFF00A6A6),
                            ])
                              GestureDetector(
                                onTap: () => settings.seedColor = c,
                                child: Container(
                                  width: 26,
                                  height: 26,
                                  decoration: BoxDecoration(
                                    color: c,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      width: 2,
                                      color: settings.seedColor.value == c.value
                                          ? theme.colorScheme.onSurface
                                          : Colors.transparent,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    SwitchListTile(
                      secondary: const Icon(Icons.nightlight_round),
                      title: const Text('纯黑深色模式 (AMOLED)'),
                      value: settings.amoledDark,
                      onChanged: (v) => settings.amoledDark = v,
                    ),
                  ],
                ),
              ),

              _Section(title: '音乐库'),
              Card(
                child: Column(
                  children: [
                    for (final f in library.folders)
                      ListTile(
                        leading: const Icon(Icons.folder_outlined),
                        title: Text(f),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline_rounded),
                          onPressed: () => library.removeFolder(f),
                        ),
                      ),
                    ListTile(
                      leading: const Icon(Icons.add_rounded),
                      title: const Text('添加文件夹'),
                      onTap: () async {
                        final dir = await FilePicker.platform.getDirectoryPath();
                        if (dir != null) await library.addFolder(dir);
                      },
                    ),
                  ],
                ),
              ),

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
                    SwitchListTile(
                      secondary: const Icon(Icons.blur_on_rounded),
                      title: const Text('歌词界面模糊封面背景'),
                      value: settings.lyricBackgroundBlur,
                      onChanged: (v) => settings.lyricBackgroundBlur = v,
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
                          _ColorDot(
                            color: Color(settings.desktopLyricPlayedColor),
                            onPick: (c) =>
                                settings.desktopLyricPlayedColor = c.value,
                          ),
                          _ColorDot(
                            color: Color(settings.desktopLyricPendingColor),
                            onPick: (c) =>
                                settings.desktopLyricPendingColor = c.value,
                          ),
                          _ColorDot(
                            color: Color(settings.desktopLyricStrokeColor),
                            onPick: (c) =>
                                settings.desktopLyricStrokeColor = c.value,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              _Section(title: '音频'),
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
                    SwitchListTile(
                      secondary: const Icon(Icons.graphic_eq_rounded),
                      title: const Text('显示频谱'),
                      value: settings.showSpectrum,
                      onChanged: (v) => settings.showSpectrum = v,
                    ),
                    ListTile(
                      leading: const Icon(Icons.tune_rounded),
                      title: const Text('均衡器 / EQ'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(context).pushNamed('/eq'),
                    ),
                  ],
                ),
              ),

              _Section(title: '关于'),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.info_outline_rounded),
                  title: const Text('Still'),
                  subtitle: Text('版本 $kAppVersion · Flutter · Material Design 3'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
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


/// 设置页里的小色块：点一下从预置色里挑一个
class _ColorDot extends StatelessWidget {
  const _ColorDot({required this.color, required this.onPick});

  final Color color;
  final ValueChanged<Color> onPick;

  static const _palette = [
    Color(0xFFFFFFFF),
    Color(0xFFCCCCCC),
    Color(0xFF000000),
    Color(0xB0000000),
    Color(0xFF00B7C3),
    Color(0xFF00897B),
    Color(0xFF4F8CFF),
    Color(0xFFB388FF),
    Color(0xFFFF8A65),
    Color(0xFFFFD54F),
    Color(0xFFEC407A),
    Color(0xFF66BB6A),
  ];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () async {
          final picked = await showDialog<Color>(
            context: context,
            builder: (c) => AlertDialog(
              title: const Text('选择颜色'),
              content: SizedBox(
                width: 280,
                child: Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final p in _palette)
                      InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () => Navigator.of(c).pop(p),
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: p,
                            shape: BoxShape.circle,
                            border: Border.all(
                                color: Theme.of(c).dividerColor, width: 1),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
          if (picked != null) onPick(picked);
        },
        child: Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: Theme.of(context).dividerColor),
          ),
        ),
      ),
    );
  }
}
