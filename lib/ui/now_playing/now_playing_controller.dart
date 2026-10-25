import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/settings_service.dart';

/// 底栏与全屏舞台共享的几何常量（单一事实源，保证窗口任意缩放时同帧零误差对齐）
const double kShellFooterHeight = 94.0;
const double kShellFooterHorizontalPadding = 20.0;
const double kShellFooterTopProgressHeight = 4.0;
const double kShellFooterCoverSize = 56.0;
const double kShellStageTop = 64.0;

/// 空播放列表时的默认曲目信息（对齐原项目 `IDLE_TRACK_INFO`）
const String kIdleTrackTitle = '静听';
const String kIdleTrackArtist = '此刻有声';
const String kIdleTrackAlbum = 'Still';

/// 全屏歌词的开合状态 + 共享封面的同步纯函数几何计算。
///
/// 根治窗口缩放封面错位：
/// * 不再依赖「布局期静默改 `_footerSlot` + 帧末异步回调测量」的双轨机制；
/// * 底栏封面槽位与全屏舞台矩形均由当前 `shellSize` 在同一次 `LayoutBuilder` 布局帧内同步算出，
///   拖动窗口边缘缩放、最大化、分屏贴靠时每一帧都与底栏 0ms 严丝合缝跟手。
class NowPlayingController extends ChangeNotifier {
  NowPlayingController(this._settings) {
    HardwareKeyboard.instance.addHandler(_handleKey);
  }

  bool _handleKey(KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        _open) {
      close();
      return true;
    }
    return false;
  }

  final SettingsService _settings;

  final GlobalKey rootStackKey = GlobalKey();

  bool _open = false;
  bool _hudVisible = true;
  double _footerSlotLeft = kShellFooterHorizontalPadding;
  Size _shellSize = const Size(1280, 820);
  Timer? _hudTimer;

  bool get isOpen => _open;
  bool get hudVisible => !_open || _hudVisible;
  Size get shellSize => _shellSize;

  LyricsLayout get layout => _settings.lyricsLayout;

  /// 该状态下底栏封面槽位是否让位给全屏封面
  bool get footerSlotTakenOver => _open && layout.takesFooterCoverSlot;

  void open() {
    if (_open) return;
    _open = true;
    revealHud();
    notifyListeners();
  }

  void close() {
    if (!_open) return;
    _open = false;
    _hudTimer?.cancel();
    _hudVisible = true;
    notifyListeners();
  }

  void toggle() => _open ? close() : open();

  void setLayout(LyricsLayout value) {
    _settings.lyricsLayout = value;
    revealHud();
    notifyListeners();
  }

  /// 鼠标移动时显示 HUD，无操作后自动隐藏（与原项目一致）
  void revealHud({bool keep = false}) {
    _hudTimer?.cancel();
    if (!_hudVisible) {
      _hudVisible = true;
      notifyListeners();
    }
    if (!_open || keep || _settings.lyricHudHideDelayMs == 0) return;
    _hudTimer = Timer(Duration(milliseconds: _settings.lyricHudHideDelayMs), () {
      _hudVisible = false;
      notifyListeners();
    });
  }

  /// 在 [AppShell] 根部 `LayoutBuilder` 中记录最新窗口尺寸。
  /// 子组件通过显式传入 `shellSize` 在同一帧重算几何，无需等下一帧回调。
  void syncShellSize(Size size) {
    if (size.isEmpty) return;
    _shellSize = size;
  }

  /// 仅当底栏左内边距发生变化时修正水平起点；垂直坐标始终由 `shellSize.height` 同步决定。
  void updateFooterSlot(Rect rect) {
    if ((rect.left - _footerSlotLeft).abs() < 0.5) return;
    if (rect.left < 0 || rect.left > 120) return;
    _footerSlotLeft = rect.left;
    notifyListeners();
  }

  void updateStage(Rect rect) {
    // 兼容保留：舞台尺寸现已由 `stageFor(shellSize)` 同步计算
  }

  // -------------------------------------------------------------- 同步纯函数几何

  Size _effectiveSize([Size? size]) =>
      (size != null && !size.isEmpty) ? size : _shellSize;

  /// 底栏封面槽在根 Stack 中的精确矩形：
  /// 底栏高 94px，顶部 4px 为进度条区，下方 90px 内容区垂直居中放置 56x56 封面 → 距底 `73.0px`。
  Rect footerSlotFor([Size? size]) {
    final s = _effectiveSize(size);
    const contentHeight = kShellFooterHeight - kShellFooterTopProgressHeight;
    const bottomGap = (contentHeight - kShellFooterCoverSize) / 2.0;
    final top = (s.height - bottomGap - kShellFooterCoverSize)
        .clamp(0.0, math.max(0.0, s.height - kShellFooterCoverSize));
    return Rect.fromLTWH(
      _footerSlotLeft,
      top,
      kShellFooterCoverSize,
      kShellFooterCoverSize,
    );
  }

  Rect get footerSlot => footerSlotFor();

  /// 全屏舞台矩形（顶部 HUD 与底栏之间）
  Rect stageFor([Size? size]) {
    final s = _effectiveSize(size);
    return Rect.fromLTWH(
      0,
      kShellStageTop,
      math.max(320.0, s.width),
      (s.height - kShellStageTop - kShellFooterHeight).clamp(120.0, 4000.0),
    );
  }

  Rect get stage => stageFor();

  /// 封面在指定窗口尺寸下的目标位置（根 Stack 局部坐标）
  CoverPlacement placementFor([Size? size]) {
    final footer = footerSlotFor(size);
    if (!_open || layout == LyricsLayout.lyrics) {
      return CoverPlacement(rect: footer, radius: 10, elevation: 2);
    }
    final s = stageFor(size);
    final w = s.width;
    final h = s.height;

    switch (layout) {
      case LyricsLayout.cover:
        final coverSize = math.min(560.0, math.min(w * 0.46, h * 0.68));
        return CoverPlacement(
          rect: Rect.fromLTWH(
            s.left + (w - coverSize) / 2,
            s.top + (h - coverSize) / 2 - 20,
            coverSize,
            coverSize,
          ),
          radius: 24,
          elevation: 10,
        );

      case LyricsLayout.mixHorizontal:
        final geo = mixHorizontalGeometry(s);
        return CoverPlacement(rect: geo.cover, radius: 18, elevation: 8);

      case LyricsLayout.mixVertical:
        final geo = mixVerticalGeometry(s);
        return CoverPlacement(rect: geo.cover, radius: 14, elevation: 8);

      case LyricsLayout.lyrics:
        return CoverPlacement(rect: footer, radius: 10, elevation: 2);
    }
  }

  CoverPlacement get placement => placementFor();

  /// 混合横屏：左封面列 + 右歌词列（比例对齐原项目 `mixHorizontalBase`）
  ({Rect cover, Rect lyrics, Rect title}) mixHorizontalGeometry(Rect s) {
    const baseCover = 660.0,
        baseLyric = 1040.0,
        baseGap = 128.0,
        baseHeight = 720.0;
    const baseWidth = baseCover + baseLyric + baseGap;
    final availW = math.max(360.0, s.width - 80);
    final availH = math.max(280.0, s.height - 120);
    final scale =
        math.min(1.0, math.min(availW / baseWidth, availH / baseHeight));
    final coverCol = baseCover * scale;
    final lyricCol = baseLyric * scale;
    final gap = baseGap * scale;
    final total = coverCol + lyricCol + gap;
    final left = s.left + (s.width - total) / 2;
    final coverSize = math.min(coverCol, s.height * 0.62);
    final coverTop = s.top + (s.height - coverSize) / 2 - 26;
    return (
      cover: Rect.fromLTWH(
        left + (coverCol - coverSize) / 2,
        coverTop,
        coverSize,
        coverSize,
      ),
      lyrics: Rect.fromLTWH(left + coverCol + gap, s.top, lyricCol, s.height),
      title: Rect.fromLTWH(
        left + (coverCol - coverSize) / 2,
        coverTop + coverSize + 20,
        coverSize,
        96,
      ),
    );
  }

  /// 混合竖屏：顶部居中 `[96x96 封面 + 16px 间距 + 标题/艺术家]` 横排组合 + 下方歌词区
  /// （对齐原项目 `lyricsMode === "mix-vertical"` 的 `flex items-center gap-4` 布局）
  ({Rect cover, Rect title, Rect lyrics}) mixVerticalGeometry(Rect s) {
    const coverSize = 96.0;
    const gap = 18.0;
    final titleWidth = math.min(360.0, math.max(180.0, s.width * 0.34));
    final groupWidth = coverSize + gap + titleWidth;
    final groupLeft = s.left + (s.width - groupWidth) / 2;
    final top = s.top + 20.0;
    final lyricsTop = top + coverSize + 24.0;
    return (
      cover: Rect.fromLTWH(groupLeft, top, coverSize, coverSize),
      title: Rect.fromLTWH(
        groupLeft + coverSize + gap,
        top + 12.0,
        titleWidth,
        coverSize - 16.0,
      ),
      lyrics: Rect.fromLTWH(
        s.left,
        lyricsTop,
        s.width,
        math.max(120.0, s.bottom - lyricsTop),
      ),
    );
  }

  /// 歌词区域
  Rect lyricsRectFor([Size? size]) {
    final s = stageFor(size);
    switch (layout) {
      case LyricsLayout.lyrics:
        return s;
      case LyricsLayout.cover:
        return Rect.fromLTWH(s.left, s.bottom, s.width, 0);
      case LyricsLayout.mixHorizontal:
        return mixHorizontalGeometry(s).lyrics;
      case LyricsLayout.mixVertical:
        return mixVerticalGeometry(s).lyrics;
    }
  }

  Rect get lyricsRect => lyricsRectFor();

  /// 歌名 / 艺术家 / 专辑 区块
  Rect titleRectFor([Size? size]) {
    final s = stageFor(size);
    switch (layout) {
      case LyricsLayout.lyrics:
        return Rect.fromLTWH(
          s.left + 40,
          s.top - 42,
          math.max(200.0, math.min(620.0, s.width - 320)),
          92,
        );
      case LyricsLayout.cover:
        final coverSize = math.min(560.0, math.min(s.width * 0.46, s.height * 0.68));
        return Rect.fromLTWH(
          s.left + (s.width - coverSize) / 2,
          s.top + (s.height - coverSize) / 2 - 20 + coverSize + 24,
          coverSize,
          96,
        );
      case LyricsLayout.mixHorizontal:
        return mixHorizontalGeometry(s).title;
      case LyricsLayout.mixVertical:
        return mixVerticalGeometry(s).title;
    }
  }

  Rect get titleRect => titleRectFor();

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKey);
    _hudTimer?.cancel();
    super.dispose();
  }
}

class CoverPlacement {
  const CoverPlacement({
    required this.rect,
    required this.radius,
    required this.elevation,
  });

  final Rect rect;
  final double radius;
  final double elevation;
}
