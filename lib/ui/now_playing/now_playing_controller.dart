import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/settings_service.dart';

/// 全屏歌词的开合状态 + 共享封面的几何计算。
///
/// 几何只依赖**窗口逻辑尺寸**，不再从底栏槽位/舞台实时测量：
/// * 底栏封面槽是固定布局（左边 14、距底 75.5、56×56），窗口一帧内即可算出；
/// * 全屏舞台固定在标题栏 64 与底栏 94 之间；
/// * 这样窗口缩放 / 最大化 / 全屏切换时不存在“旧槽位/旧舞台”把封面钉在标题栏的可能。
class NowPlayingController extends ChangeNotifier {
  NowPlayingController(this._settings) {
    // 全局按键处理：Esc 关闭全屏歌词。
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

  bool _open = false;
  bool _hudVisible = true;
  Size _shellSize = Size.zero;
  Timer? _hudTimer;

  bool get isOpen => _open;
  bool get hudVisible => !_open || _hudVisible;
  Size get shellSize => _shellSize;

  LyricsLayout get layout => _settings.lyricsLayout;

  /// 该状态下底栏封面槽位是否让位给全屏封面
  final footerVacancy = ValueNotifier<double>(0);

  bool get footerSlotTakenOver => _open && layout.takesFooterCoverSlot;

  // ---------------------------------------------------------------- 固定几何
  static const double footerHeight = 94;
  static const double footerCoverInset = 14;
  static const double footerCoverTopOffset = 75.5;
  static const double footerCoverSize = 56;
  static const double stageTop = 64;

  /// 底栏封面槽（根 Stack 局部坐标）
  Rect get footerRect {
    final h = _shellSize.height;
    final fallbackH = h > 120 ? h : 820.0;
    return Rect.fromLTWH(
      _shellSize.width < 900 ? 8 : footerCoverInset,
      fallbackH - footerCoverTopOffset,
      footerCoverSize,
      footerCoverSize,
    );
  }

  /// 全屏歌词舞台（根 Stack 局部坐标）
  Rect get stageRect {
    final w = math.max(1.0, _shellSize.width);
    final h = _shellSize.height;
    final usableH = h > 320 ? h : 820.0;
    return Rect.fromLTWH(
      0,
      stageTop,
      w,
      math.max(120.0, usableH - stageTop - footerHeight),
    );
  }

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

  /// 鼠标移动时显示 HUD，1.6s 无操作自动隐藏（与原项目一致）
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

  /// 在 [AppShell] 根部布局阶段同步窗口尺寸（不触发 build 期 notify）。
  /// 所有几何 getter 都基于该尺寸；依赖窗口尺寸的 widget 自己会通过
  /// MediaQuery 重建，因此这里不需要 notifyListeners。
  void syncShellSize(Size size) {
    if (size.isEmpty || size == _shellSize) return;
    _shellSize = size;
  }

  // -------------------------------------------------------------- 几何
  /// 封面当前应该在的位置（根 Stack 局部坐标）
  CoverPlacement get placement {
    final s = stageRect;
    final footer = footerRect;

    if (!_open || layout == LyricsLayout.lyrics) {
      return CoverPlacement(rect: footer, radius: 10, elevation: 2);
    }

    final w = s.width, h = s.height;

    switch (layout) {
      case LyricsLayout.cover:
        final size = math.max(56.0, math.min(w * 0.46, h * 0.74));
        return CoverPlacement(
          rect: Rect.fromLTWH(
              s.left + (w - size) / 2, s.top + (h - size) / 2 - 24, size, size),
          radius: 24,
          elevation: 10,
        );

      case LyricsLayout.mixHorizontal:
        final geo = mixHorizontalGeometry(s);
        return CoverPlacement(rect: geo.cover, radius: 18, elevation: 8);

      case LyricsLayout.mixVertical:
        final size = math.max(56.0, math.min(w * 0.26, h * 0.34));
        return CoverPlacement(
          rect: Rect.fromLTWH(s.left + (w - size) / 2, s.top + h * 0.06, size, size),
          radius: 16,
          elevation: 8,
        );

      case LyricsLayout.lyrics:
        return CoverPlacement(rect: footer, radius: 10, elevation: 2);
    }
  }

  /// 混合横屏：左封面列 + 右歌词列（比例移植自原项目 mixHorizontalBase）
  ({Rect cover, Rect lyrics, Rect title}) mixHorizontalGeometry(Rect s) {
    const baseCover = 660.0, baseLyric = 1040.0, baseGap = 128.0, baseHeight = 720.0;
    const baseWidth = baseCover + baseLyric + baseGap;
    final availW = math.max(200.0, s.width - 40);
    final availH = math.max(200.0, s.height - 80);
    final scale =
        math.min(1.0, math.min(availW / baseWidth, availH / baseHeight));
    final coverCol = math.max(120.0, baseCover * scale);
    final lyricCol = math.max(160.0, baseLyric * scale);
    final gap = math.max(8.0, baseGap * scale);
    final total = coverCol + lyricCol + gap;
    final left = s.left + (s.width - total) / 2;
    final coverSize = math.max(
      56.0,
      math.min(coverCol, math.max(120.0, s.height * 0.62)),
    );
    final coverTop = s.top + math.max(0.0, (s.height - coverSize) / 2 - 26);
    return (
      cover: Rect.fromLTWH(
          left + (coverCol - coverSize) / 2, coverTop, coverSize, coverSize),
      lyrics: Rect.fromLTWH(left + coverCol + gap, s.top, lyricCol, s.height),
      title: Rect.fromLTWH(
          left + (coverCol - coverSize) / 2,
          coverTop + coverSize + 22,
          coverSize,
          math.max(60.0, 96.0)),
    );
  }

  /// 歌词区域
  Rect get lyricsRect {
    final s = stageRect;
    switch (layout) {
      case LyricsLayout.lyrics:
        return s;
      case LyricsLayout.cover:
        return Rect.fromLTWH(s.left, s.bottom, s.width, 0);
      case LyricsLayout.mixHorizontal:
        return _clampRect(mixHorizontalGeometry(s).lyrics, s);
      case LyricsLayout.mixVertical:
        final coverSize = math.max(56.0, math.min(s.width * 0.26, s.height * 0.34));
        final top = s.top + s.height * 0.06 + coverSize + 84;
        return Rect.fromLTWH(
          s.left,
          top,
          s.width,
          math.max(120.0, s.bottom - top),
        );
    }
  }

  /// 歌名 / 艺术家 / 专辑 区块
  Rect get titleRect {
    final s = stageRect;
    switch (layout) {
      case LyricsLayout.lyrics:
        return Rect.fromLTWH(
          s.left + 40,
          s.top + 8,
          math.max(1.0, math.min(560.0, s.width - 80.0)),
          96,
        );
      case LyricsLayout.cover:
        final size = math.max(56.0, math.min(s.width * 0.46, s.height * 0.74));
        return Rect.fromLTWH(
          s.left + (s.width - size) / 2,
          s.top + (s.height - size) / 2 - 24 + size + 26,
          size,
          100,
        );
      case LyricsLayout.mixHorizontal:
        return _clampRect(mixHorizontalGeometry(s).title, s);
      case LyricsLayout.mixVertical:
        final coverSize = math.max(56.0, math.min(s.width * 0.26, s.height * 0.34));
        return Rect.fromLTWH(
          s.left + s.width * 0.1,
          s.top + s.height * 0.06 + coverSize + 16,
          math.max(1.0, s.width * 0.8),
          70,
        );
    }
  }

  static Rect _clampRect(Rect r, Rect bounds) {
    final left = r.left.clamp(bounds.left, bounds.right).toDouble();
    final top = r.top.clamp(bounds.top, bounds.bottom).toDouble();
    final width = math.max(
      1.0,
      math.min(r.width, bounds.right - left),
    );
    final height = math.max(1.0, math.min(r.height, bounds.bottom - top));
    return Rect.fromLTWH(left, top, width, height);
  }

  @override
  void dispose() {
    footerVacancy.dispose();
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
