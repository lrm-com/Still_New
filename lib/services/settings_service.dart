import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/sorting.dart';

/// 全屏歌词布局（对齐原项目 LyricMode）
enum LyricsBackgroundStyle {
  cover('封面氛围'),
  gradient('柔和渐变'),
  solid('纯色'),
  // Persisted by enum.index; append new styles to preserve existing preferences.
  coriander('Coriander 封面模糊（对照）');

  const LyricsBackgroundStyle(this.label);
  final String label;
}

enum LyricsLayout {
  lyrics('纯歌词', Icons.lyrics_outlined),
  cover('纯封面', Icons.image_outlined),
  mixHorizontal('混合横屏', Icons.view_column_outlined),
  mixVertical('混合竖屏', Icons.view_agenda_outlined);

  const LyricsLayout(this.label, this.icon);
  final String label;
  final IconData icon;

  bool get isMix => this == mixHorizontal || this == mixVertical;

  /// 该模式下封面是否"占用"底栏槽位（底栏封面留空、信息左移）
  bool get takesFooterCoverSlot => this == cover || isMix;
}

enum LyricPosition { left('左对齐'), center('居中'), right('右对齐');

  const LyricPosition(this.label);
  final String label;
}

enum LyricWordAnimation {
  off('关闭'),
  auto('自动（有逐字数据时启用）'),
  // 追加在末尾：历史版本按 enum.index 持久化，不能插到前面。
  always('始终（无逐字数据时按字均分扫动）');

  const LyricWordAnimation(this.label);
  final String label;

  bool get enabled => this != LyricWordAnimation.off;
  bool get forceSynthetic => this == LyricWordAnimation.always;
}

/// 桌面歌词对齐方式（对齐 SPlayer：`left` / `center` / `right` / `both` 两端交替）
enum DesktopLyricAlign {
  left('左对齐'),
  center('居中对齐'),
  right('右对齐'),
  both('两端对齐');

  const DesktopLyricAlign(this.label);
  final String label;
}

enum AccentMode {
  // Keep the original indices stable: persisted settings use enum.index.
  manual('手动'),
  cover('跟随封面'),
  system('跟随系统');

  const AccentMode(this.label);
  final String label;
}

/// 频谱样式
enum SpectrumStyle {
  bars('柱状', Icons.bar_chart_rounded),
  line('折线', Icons.show_chart_rounded),
  mirror('镜像', Icons.graphic_eq_rounded);

  const SpectrumStyle(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// Baseline sizes are Flutter logical pixels, not raw WinUI font units.
class FullscreenLyricDefaults {
  static const fontSize = 48.0;
  static const translationFontSize = 24.0;
  static const fontWeight = 700;
  static const scrollPosition = 0.5;
  static const fontMin = 32;
  static const fontMax = 96;
  static const translationMin = 18;
  static const translationMax = 72;
}

class SettingsService extends ChangeNotifier {
  SettingsService._(this._prefs);
  final SharedPreferences _prefs;

  static Future<SettingsService> create() async =>
      SettingsService._(await SharedPreferences.getInstance());

  void _set(String key, Object? value) {
    if (value is bool) {
      _prefs.setBool(key, value);
    } else if (value is int) {
      _prefs.setInt(key, value);
    } else if (value is double) {
      _prefs.setDouble(key, value);
    } else if (value is String) {
      _prefs.setString(key, value);
    } else if (value is List<String>) {
      _prefs.setStringList(key, value);
    }
    notifyListeners();
  }

  // ------------------------------------------------------------ 主题
  ThemeMode get themeMode =>
      ThemeMode.values[_prefs.getInt('themeMode') ?? ThemeMode.system.index];
  set themeMode(ThemeMode v) => _set('themeMode', v.index);

  AccentMode get accentMode =>
      AccentMode.values[_prefs.getInt('accentMode') ?? AccentMode.cover.index];
  set accentMode(AccentMode v) => _set('accentMode', v.index);

  /// 用户手动指定的主题强调色（accentMode=manual 时使用）。
  Color get seedColor => Color(_prefs.getInt('seedColor') ?? 0xFF008B8B);
  set seedColor(Color v) => _set('seedColor', v.value);

  /// 由当前封面提取的强调色（accentMode = cover 时生效）
  Color? get coverAccent {
    final v = _prefs.getInt('coverAccent');
    return v == null ? null : Color(v);
  }

  set coverAccent(Color? v) {
    if (v == null) {
      _prefs.remove('coverAccent');
      notifyListeners();
    } else {
      _set('coverAccent', v.value);
    }
  }

  /// The resolved system accent is supplied by the platform bridge when available.
  /// Unsupported desktops fall back to the user's saved manual color.
  Color get systemAccent =>
      Color(_prefs.getInt('systemAccent') ?? 0xFF008B8B);
  set systemAccent(Color value) => _set('systemAccent', value.value);

  Color get effectiveSeed => switch (accentMode) {
        AccentMode.manual => seedColor,
        AccentMode.cover => coverAccent ?? seedColor,
        AccentMode.system =>
          _prefs.getInt('systemAccent') == null ? seedColor : systemAccent,
      };

  bool get pureBlackDarkMode => _prefs.getBool('pureBlackDarkMode') ?? false;
  set pureBlackDarkMode(bool value) => _set('pureBlackDarkMode', value);


  /// 标题栏是否提示「N 首无法读取」（音乐库页可关）
  bool get warnUnreadable => _prefs.getBool('warnUnreadable') ?? true;
  set warnUnreadable(bool v) => _set('warnUnreadable', v);


  // ------------------------------------------------------- 全屏歌词
  LyricsLayout get lyricsLayout {
    final index = _prefs.getInt('lyricsLayout') ?? LyricsLayout.mixHorizontal.index;
    // Legacy index 4 was the removed '沉浸歌词' layout; fall back to pure lyrics.
    if (index < 0 || index >= LyricsLayout.values.length) {
      _prefs.setInt('lyricsLayout', LyricsLayout.lyrics.index);
      return LyricsLayout.lyrics;
    }
    return LyricsLayout.values[index];
  }
  set lyricsLayout(LyricsLayout v) => _set('lyricsLayout', v.index);

  /// 用户偏好（有翻译时才真正生效）
  bool get translationPreference => _prefs.getBool('translationPreference') ?? true;
  set translationPreference(bool v) => _set('translationPreference', v);

  LyricPosition get lyricPosition =>
      LyricPosition.values[_prefs.getInt('lyricPosition') ?? 0];
  set lyricPosition(LyricPosition v) => _set('lyricPosition', v.index);

  /// 左/右对齐时的边距百分比
  double get lyricSideOffset => _prefs.getDouble('lyricSideOffset') ?? 0;
  set lyricSideOffset(double v) => _set('lyricSideOffset', v);

  /// 当前行在视口中的垂直位置 0..1
  double get lyricScrollPosition => _prefs.getDouble('lyricScrollPosition') ?? FullscreenLyricDefaults.scrollPosition;
  set lyricScrollPosition(double v) => _set('lyricScrollPosition', v);

  double get lyricFontSize => _prefs.getDouble('lyricFontSize') ?? FullscreenLyricDefaults.fontSize;
  set lyricFontSize(double v) => _set('lyricFontSize', v);

  double get lyricTranslationFontSize =>
      _prefs.getDouble('lyricTranslationFontSize') ?? FullscreenLyricDefaults.translationFontSize;
  set lyricTranslationFontSize(double v) => _set('lyricTranslationFontSize', v);

  int get lyricFontWeight => _prefs.getInt('lyricFontWeight') ?? FullscreenLyricDefaults.fontWeight;
  set lyricFontWeight(int v) => _set('lyricFontWeight', v);

  bool get lyricAutoScale => _prefs.getBool('lyricAutoScale') ?? true;
  set lyricAutoScale(bool v) => _set('lyricAutoScale', v);

  /// 非当前行轻微模糊（默认关闭：Flutter 的 ImageFiltered 在桌面端代价高，
  /// 开启后也只对相邻行生效，且不参与缩放动画）
  bool get lyricAutoBlur => _prefs.getBool('lyricAutoBlur') ?? false;
  set lyricAutoBlur(bool v) => _set('lyricAutoBlur', v);

  /// 远近淡出
  bool get lyricFadeEffect => _prefs.getBool('lyricFadeEffect') ?? true;
  set lyricFadeEffect(bool v) => _set('lyricFadeEffect', v);

  /// 远景（非当前行轻微缩小后移）
  bool get lyricDistantView => _prefs.getBool('lyricDistantView') ?? true;
  set lyricDistantView(bool v) => _set('lyricDistantView', v);

  /// Modulates the existing blur/fade/perspective effects without overriding
  /// their individual on/off switches.
  double get lyricMotionIntensity =>
      (_prefs.getDouble('lyricMotionIntensity') ?? 0.7).clamp(0.0, 1.0).toDouble();
  set lyricMotionIntensity(double v) =>
      _set('lyricMotionIntensity', v.clamp(0.0, 1.0).toDouble());

  /// 非当前行模糊的最大半径（逻辑像素，对齐 BetterLyrics 的 0~5px 区间）。
  double get lyricMaxBlur =>
      (_prefs.getDouble('lyricMaxBlur') ?? 4.0).clamp(0.0, 8.0).toDouble();
  set lyricMaxBlur(double v) =>
      _set('lyricMaxBlur', v.clamp(0.0, 8.0).toDouble());

  /// 歌词区上下边缘羽化比例（0 = 关闭；0.25 = 上下各羽化 1/4 高度）。
  double get lyricEdgeFeather =>
      (_prefs.getDouble('lyricEdgeFeather') ?? 0.10).clamp(0.0, 0.25).toDouble();
  set lyricEdgeFeather(double v) =>
      _set('lyricEdgeFeather', v.clamp(0.0, 0.25).toDouble());

  /// 首尾句边界吸附：开启后不再用 padding 制造空白，首句贴顶、末句贴底。
  bool get lyricAnchorClamp => _prefs.getBool('lyricAnchorClamp') ?? true;
  set lyricAnchorClamp(bool v) => _set('lyricAnchorClamp', v);

  /// 歌词行间距（逻辑像素，加在行高之外）。
  double get lyricLineSpacing =>
      (_prefs.getDouble('lyricLineSpacing') ?? 6.0).clamp(0.0, 40.0).toDouble();
  set lyricLineSpacing(double v) =>
      _set('lyricLineSpacing', v.clamp(0.0, 40.0).toDouble());

  /// 前奏 / 间奏指示器（BetterLyrics 的 gap indicator）。
  bool get lyricGapIndicator => _prefs.getBool('lyricGapIndicator') ?? true;
  set lyricGapIndicator(bool v) => _set('lyricGapIndicator', v);

  /// 已唱/未唱颜色：0 = 跟随主题（与桌面歌词的拾色器共用同一套存取方式）。
  int get lyricPlayedColor => _prefs.getInt('lyricPlayedColor') ?? 0;
  set lyricPlayedColor(int v) => _set('lyricPlayedColor', v);

  int get lyricPendingColor => _prefs.getInt('lyricPendingColor') ?? 0;
  set lyricPendingColor(int v) => _set('lyricPendingColor', v);

  /// Fullscreen HUD idle timeout in milliseconds.
  int get lyricHudHideDelayMs =>
      (_prefs.getInt('lyricHudHideDelayMs') ?? 1600).clamp(0, 10000).toInt();
  set lyricHudHideDelayMs(int v) =>
      _set('lyricHudHideDelayMs', v.clamp(0, 10000).toInt());

  LyricWordAnimation get lyricWordAnimation => LyricWordAnimation
      .values[_prefs.getInt('lyricWordAnimation') ?? LyricWordAnimation.auto.index];
  set lyricWordAnimation(LyricWordAnimation v) => _set('lyricWordAnimation', v.index);

  bool get lyricBackgroundBlur => _prefs.getBool('lyricBackgroundBlur') ?? true;
  set lyricBackgroundBlur(bool v) => _set('lyricBackgroundBlur', v);

  double get lyricBackgroundBlurStrength =>
      (_prefs.getDouble('lyricBackgroundBlurStrength') ?? 1.0)
          .clamp(0.0, 1.0).toDouble();
  set lyricBackgroundBlurStrength(double v) =>
      _set('lyricBackgroundBlurStrength', v.clamp(0.0, 1.0).toDouble());

  LyricsBackgroundStyle get lyricsBackgroundStyle => LyricsBackgroundStyle
      .values[(_prefs.getInt('lyricsBackgroundStyle') ?? 0)
          .clamp(0, LyricsBackgroundStyle.values.length - 1)
          .toInt()];
  set lyricsBackgroundStyle(LyricsBackgroundStyle v) =>
      _set('lyricsBackgroundStyle', v.index);

  /// 歌词时间偏移（毫秒，正数 = 歌词提前）
  int get lyricOffsetMs => _prefs.getInt('lyricOffsetMs') ?? 0;
  set lyricOffsetMs(int v) => _set('lyricOffsetMs', v);

  // ------------------------------------------------------- 桌面歌词
  bool get desktopLyricOpen => _prefs.getBool('desktopLyricOpen') ?? false;
  set desktopLyricOpen(bool v) => _set('desktopLyricOpen', v);

  bool get desktopLyricLocked => _prefs.getBool('desktopLyricLocked') ?? false;
  set desktopLyricLocked(bool v) => _set('desktopLyricLocked', v);

  bool get desktopLyricDoubleLine => _prefs.getBool('desktopLyricDoubleLine') ?? true;
  set desktopLyricDoubleLine(bool v) => _set('desktopLyricDoubleLine', v);

  bool get desktopLyricShowTranslation =>
      _prefs.getBool('desktopLyricShowTranslation') ?? true;
  set desktopLyricShowTranslation(bool v) => _set('desktopLyricShowTranslation', v);

  bool get desktopLyricWordByWord => _prefs.getBool('desktopLyricWordByWord') ?? true;
  set desktopLyricWordByWord(bool v) => _set('desktopLyricWordByWord', v);

  bool get desktopLyricSwitchAnimation =>
      _prefs.getBool('desktopLyricSwitchAnimation') ?? true;
  set desktopLyricSwitchAnimation(bool v) => _set('desktopLyricSwitchAnimation', v);

  DesktopLyricAlign get desktopLyricAlign {
    final idx = _prefs.getInt('desktopLyricAlign') ?? DesktopLyricAlign.both.index;
    if (idx < 0 || idx >= DesktopLyricAlign.values.length) {
      return DesktopLyricAlign.both;
    }
    return DesktopLyricAlign.values[idx];
  }
  set desktopLyricAlign(DesktopLyricAlign v) => _set('desktopLyricAlign', v.index);

  double get desktopLyricFontSize => _prefs.getDouble('desktopLyricFontSize') ?? 30;
  set desktopLyricFontSize(double v) => _set('desktopLyricFontSize', v);

  double get desktopLyricSecondLineScale =>
      _prefs.getDouble('desktopLyricSecondLineScale') ?? 0.8;
  set desktopLyricSecondLineScale(double v) => _set('desktopLyricSecondLineScale', v);

  /// 桌面歌词窗口几何记忆（上次的位置 / 尺寸）
  double get desktopLyricX => _prefs.getDouble('desktopLyricX') ?? 240;
  set desktopLyricX(double v) => _set('desktopLyricX', v);
  double get desktopLyricY => _prefs.getDouble('desktopLyricY') ?? 80;
  set desktopLyricY(double v) => _set('desktopLyricY', v);
  double get desktopLyricW =>
      (_prefs.getDouble('desktopLyricW') ?? 760).clamp(360.0, 760.0);
  set desktopLyricW(double v) => _set('desktopLyricW', v);
  double get desktopLyricH => _prefs.getDouble('desktopLyricH') ?? 170;
  set desktopLyricH(double v) => _set('desktopLyricH', v);

  /// 点击主窗口关闭按钮时的行为：'ask' 每次询问 / 'tray' 最小化到托盘 / 'exit' 直接退出
  String get closeAction => _prefs.getString('closeAction') ?? 'ask';
  set closeAction(String v) => _set('closeAction', v);

  /// 桌面歌词打开瞬间「先显形几秒」，否则全透明面板在 Windows 上看起来像没打开
  double get desktopLyricRevealSeconds =>
      _prefs.getDouble('desktopLyricRevealSeconds') ?? 3;
  set desktopLyricRevealSeconds(double v) =>
      _set('desktopLyricRevealSeconds', v);

  int get desktopLyricFontWeight => _prefs.getInt('desktopLyricFontWeight') ?? 900;
  set desktopLyricFontWeight(int v) => _set('desktopLyricFontWeight', v);

  int get desktopLyricPlayedColor =>
      _prefs.getInt('desktopLyricPlayedColor') ?? 0xFF22FF66;
  set desktopLyricPlayedColor(int v) => _set('desktopLyricPlayedColor', v);

  int get desktopLyricPendingColor =>
      _prefs.getInt('desktopLyricPendingColor') ?? 0xFFFFFFFF;
  set desktopLyricPendingColor(int v) => _set('desktopLyricPendingColor', v);

  int get desktopLyricStrokeColor =>
      _prefs.getInt('desktopLyricStrokeColor') ?? 0xCC000000;
  set desktopLyricStrokeColor(int v) => _set('desktopLyricStrokeColor', v);

  double get desktopLyricStrokeWidth =>
      _prefs.getDouble('desktopLyricStrokeWidth') ?? 0;
  set desktopLyricStrokeWidth(double v) =>
      _set('desktopLyricStrokeWidth', v.clamp(0.0, 10.0).toDouble());

  /// Restore fullscreen lyrics and HUD preferences to their shipped defaults.
  void resetFullscreenLyrics() {
    _prefs
      ..setInt('lyricsLayout', LyricsLayout.mixHorizontal.index)
      ..setBool('translationPreference', true)
      ..setInt('lyricPosition', LyricPosition.left.index)
      ..setDouble('lyricSideOffset', 0)
      ..setDouble('lyricScrollPosition', FullscreenLyricDefaults.scrollPosition)
      ..setDouble('lyricFontSize', FullscreenLyricDefaults.fontSize)
      ..setDouble('lyricTranslationFontSize', FullscreenLyricDefaults.translationFontSize)
      ..setInt('lyricFontWeight', FullscreenLyricDefaults.fontWeight)
      ..setBool('lyricAutoScale', true)
      ..setBool('lyricAutoBlur', false)
      ..setBool('lyricFadeEffect', true)
      ..setBool('lyricDistantView', true)
      ..setDouble('lyricMotionIntensity', 0.7)
      ..setDouble('lyricMaxBlur', 4)
      ..setDouble('lyricEdgeFeather', 0.10)
      ..setBool('lyricAnchorClamp', true)
      ..setDouble('lyricLineSpacing', 6)
      ..setBool('lyricGapIndicator', true)
      ..setInt('lyricPlayedColor', 0)
      ..setInt('lyricPendingColor', 0)
      ..setInt('lyricWordAnimation', LyricWordAnimation.auto.index)
      ..setBool('lyricBackgroundBlur', true)
      ..setDouble('lyricBackgroundBlurStrength', 1)
      ..setInt('lyricsBackgroundStyle', LyricsBackgroundStyle.cover.index)
      ..setInt('lyricOffsetMs', 0)
      ..setInt('lyricHudHideDelayMs', 1600);
    notifyListeners();
  }

  /// Restore desktop lyric window preferences to their shipped defaults.
  void resetDesktopLyrics() {
    _prefs
      ..setBool('desktopLyricOpen', false)
      ..setBool('desktopLyricLocked', false)
      ..setBool('desktopLyricDoubleLine', true)
      ..setBool('desktopLyricShowTranslation', true)
      ..setBool('desktopLyricWordByWord', true)
      ..setBool('desktopLyricSwitchAnimation', true)
      ..setInt('desktopLyricAlign', DesktopLyricAlign.both.index)
      ..setDouble('desktopLyricFontSize', 30)
      ..setDouble('desktopLyricSecondLineScale', 0.8)
      ..setInt('desktopLyricFontWeight', 900)
      ..setInt('desktopLyricPlayedColor', 0xFF22FF66)
      ..setInt('desktopLyricPendingColor', 0xFFFFFFFF)
      ..setInt('desktopLyricStrokeColor', 0xCC000000)
      ..setDouble('desktopLyricStrokeWidth', 0)
      ..setBool('desktopLyricStandalone', true)
      ..setDouble('desktopLyricPanelOpacity', 0.32)
      ..setDouble('desktopLyricBackdropBlur', 0)
      ..setBool('desktopLyricOpaque', false)
      ..setDouble('desktopLyricRevealSeconds', 3);
    notifyListeners();
  }

  // ------------------------------------------------------------ 排序
  SortSpec get songSort => SortSpec.decode(_prefs.getString('sort.songs'));
  set songSort(SortSpec v) => _set('sort.songs', v.encode());

  SortSpec get albumSort => SortSpec.decode(
      _prefs.getString('sort.albums'), const SortSpec(SortField.title));
  set albumSort(SortSpec v) => _set('sort.albums', v.encode());

  SortSpec get artistSort => SortSpec.decode(
      _prefs.getString('sort.artists'), const SortSpec(SortField.title));
  set artistSort(SortSpec v) => _set('sort.artists', v.encode());

  // ------------------------------------------------------------ 播放
  double get volume => _prefs.getDouble('volume') ?? 100;
  set volume(double v) => _set('volume', v);

  bool get muted => _prefs.getBool('muted') ?? false;
  set muted(bool v) => _set('muted', v);

  double get playbackRate => _prefs.getDouble('playbackRate') ?? 1.0;
  set playbackRate(double v) => _set('playbackRate', v);

  int get playMode => _prefs.getInt('playMode') ?? 1; // 默认列表循环
  set playMode(int v) => _set('playMode', v);

  bool get eqEnabled => _prefs.getBool('eqEnabled') ?? false;
  set eqEnabled(bool v) => _set('eqEnabled', v);

  List<double> get eqGains {
    final raw = _prefs.getStringList('eqGains');
    if (raw == null || raw.length != 10) return List.filled(10, 0.0);
    return raw.map((e) => double.tryParse(e) ?? 0).toList();
  }

  set eqGains(List<double> v) =>
      _set('eqGains', v.map((e) => e.toStringAsFixed(2)).toList());

  String get eqPreset => _prefs.getString('eqPreset') ?? '关闭';
  set eqPreset(String v) => _set('eqPreset', v);

  double get preamp => _prefs.getDouble('preamp') ?? 0;
  set preamp(double v) => _set('preamp', v);

  // ---------------------------------------------------------- 频谱可视化
  /// 是否在全屏歌词页与均衡器面板中显示实时频谱
  /// 桌面歌词窗口模式：true = 独立进程（默认，稳定）/ false = 同进程多窗口
  bool get desktopLyricStandalone =>
      _prefs.getBool('desktopLyricStandalone') ?? true;
  set desktopLyricStandalone(bool v) => _set('desktopLyricStandalone', v);

  /// 桌面歌词悬停时底板的不透明度（鼠标离开恒为全透明）。
  /// 默认 0.32：对齐 SPlayer 的「悬停淡淡一层背景」，而不是整窗玻璃面板。
  double get desktopLyricPanelOpacity =>
      (_prefs.getDouble('desktopLyricPanelOpacity') ?? 0.32)
          .clamp(0.0, 1.0)
          .toDouble();
  set desktopLyricPanelOpacity(double v) =>
      _set('desktopLyricPanelOpacity', v.clamp(0.0, 1.0).toDouble());

  /// 桌面歌词悬停底板背后的桌面模糊半径（0 = 关闭）。
  /// BackdropFilter 在透明置顶窗口里等于每帧对桌面做一次全窗模糊，
  /// 默认关闭；需要玻璃感时再开。
  double get desktopLyricBackdropBlur =>
      (_prefs.getDouble('desktopLyricBackdropBlur') ?? 0.0)
          .clamp(0.0, 24.0)
          .toDouble();
  set desktopLyricBackdropBlur(double v) =>
      _set('desktopLyricBackdropBlur', v.clamp(0.0, 24.0).toDouble());

  /// 歌词窗口背景不透明（没有桌面合成器的环境下透明会变成黑块，此时打开它）
  bool get desktopLyricOpaque => _prefs.getBool('desktopLyricOpaque') ?? false;
  set desktopLyricOpaque(bool v) => _set('desktopLyricOpaque', v);

  bool get showSpectrum => _prefs.getBool('showSpectrum') ?? true;
  set showSpectrum(bool v) => _set('showSpectrum', v);

  /// 频谱样式：bars 柱状 / line 折线 / mirror 镜像
  SpectrumStyle get spectrumStyle =>
      SpectrumStyle.values[_prefs.getInt('spectrumStyle') ?? 0];
  set spectrumStyle(SpectrumStyle v) => _set('spectrumStyle', v.index);

  /// 频段数量（柱子数）
  int get spectrumBars => _prefs.getInt('spectrumBars') ?? 48;
  set spectrumBars(int v) => _set('spectrumBars', v.clamp(16, 96));

  /// 下落平滑系数，越小落得越慢
  double get spectrumSmoothing => _prefs.getDouble('spectrumSmoothing') ?? 0.14;
  set spectrumSmoothing(double v) =>
      _set('spectrumSmoothing', v.clamp(0.04, 0.6));

  /// 峰值保持小帽
  bool get spectrumPeakHold => _prefs.getBool('spectrumPeakHold') ?? true;
  set spectrumPeakHold(bool v) => _set('spectrumPeakHold', v);

  // ------------------------------------------------------------ 其它
  bool get warnOnMetaMissing => _prefs.getBool('warnOnMetaMissing') ?? true;
  set warnOnMetaMissing(bool v) => _set('warnOnMetaMissing', v);

  /// 每首歌选用的歌词源：path -> sourceId
  String? lyricSourceOf(String songPath) =>
      _prefs.getString('lyricSource:$songPath');
  void setLyricSourceOf(String songPath, String sourceId) =>
      _set('lyricSource:$songPath', sourceId);
}
