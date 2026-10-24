import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/settings_service.dart';

/// 全屏歌词的开合状态 + 共享封面的几何计算。
///
/// 对齐原项目的做法：
/// * 全屏歌词是 **覆盖层**，不是新页面；底栏 (`BottomBar`) 自始至终是同一个组件实例。
/// * 封面是挂在根 Stack 上的 **唯一一个** widget（相当于 framer-motion 的
///   `layoutId="active-cover"`），在「底栏槽位 / 纯封面 / 混合横屏 / 混合竖屏」
///   四个落点之间用 AnimatedPositioned 直接位移。
/// * 纯歌词模式下封面回到底栏槽位；cover / mix* 模式下底栏槽位留空、歌名左移。
class NowPlayingController extends ChangeNotifier {
  NowPlayingController(this._settings) {
    // 全局按键处理：Esc 关闭全屏歌词。
    // 之前用覆盖层里的 Focus(autofocus) 接 Esc，但列表 / 搜索框拿走焦点后就失效，
    // 真机实测按 Esc 没反应，改为注册到 HardwareKeyboard。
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

  /// 绑定在 [AppShell] 根 [Stack] 上，供 [FooterCoverSlot] 精确换算根局部坐标，
  /// 避免误把底栏内部局部 Stack 当成坐标原点而将封面画到标题栏附近。
  final GlobalKey rootStackKey = GlobalKey();

  bool _open = false;
  bool _hudVisible = true;
  Rect? _footerSlot;
  Rect _stage = Rect.zero;
  Size _shellSize = Size.zero;
  Timer? _hudTimer;

  bool get isOpen => _open;
  bool get hudVisible => !_open || _hudVisible;
  Rect? get footerSlot => _footerSlot;
  Rect get stage => _stage;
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
  /// 窗口缩放 / 最大化 / 还原的同一帧即可把底栏槽位同步到底部正确高度，消除滞后与错位。
  void syncShellSize(Size size) {
    if (size.isEmpty || size == _shellSize) return;
    final prev = _shellSize;
    _shellSize = size;
    if (_footerSlot != null && prev.height > 0) {
      final bottomOffset = prev.height - _footerSlot!.top;
      if (bottomOffset > 0 && bottomOffset <= 160) {
        _footerSlot = Rect.fromLTWH(
          _footerSlot!.left,
          (size.height - bottomOffset).clamp(0.0, size.height),
          _footerSlot!.width,
          _footerSlot!.height,
        );
      }
    }
  }

  void updateFooterSlot(Rect rect) {
    // 防御异常坐标：底栏恒在窗口底部（高度 94），若换算结果落在顶部说明根 Stack 尚未就绪
    if (_shellSize.height > 200 && rect.top < _shellSize.height - 160) {
      return;
    }
    if (_footerSlot == rect) return;
    // 防抖：<0.5px 的抖动不通知，避免每帧 rebuild 导致封面飞
    if (_footerSlot != null &&
        (_footerSlot!.left - rect.left).abs() < 0.5 &&
        (_footerSlot!.top - rect.top).abs() < 0.5 &&
        (_footerSlot!.width - rect.width).abs() < 0.5 &&
        (_footerSlot!.height - rect.height).abs() < 0.5) return;
    _footerSlot = rect;
    notifyListeners();
  }

  void updateStage(Rect rect) {
    if (_stage == rect) return;
    if ((_stage.left - rect.left).abs() < 0.5 &&
        (_stage.top - rect.top).abs() < 0.5 &&
        (_stage.width - rect.width).abs() < 0.5 &&
        (_stage.height - rect.height).abs() < 0.5) return;
    _stage = rect;
    notifyListeners();
  }

  // -------------------------------------------------------------- 几何
  /// 封面当前应该在的位置（根 Stack 局部坐标）
  CoverPlacement get placement {
    Rect fallbackFooter() {
      if (_footerSlot != null) return _footerSlot!;
      if (_shellSize.height >= 120) {
        // BottomBar 高 94：顶边 1px + 进度条 4px + 下边距 6px，83px 内 56px 封面垂直居中 → 距底 75.5px
        return Rect.fromLTWH(14, _shellSize.height - 75.5, 56, 56);
      }
      if (_stage != Rect.zero && _stage.width >= 20) {
        return Rect.fromLTWH(_stage.left + 14, _stage.bottom + 18.5, 56, 56);
      }
      // 兜底按主窗口默认尺寸 1280x820 推算底栏位置，绝不落到标题栏 (16, 0)
      return const Rect.fromLTWH(14, 820 - 75.5, 56, 56);
    }

    final footer = _footerSlot ?? fallbackFooter();
    if (!_open || layout == LyricsLayout.lyrics) {
      return CoverPlacement(rect: footer, radius: 10, elevation: 2);
    }
    final s = _stage;
    // stage 未测量完成（首帧）时保持在底栏，避免 0 尺寸飞走
    if (s == Rect.zero || s.width < 20 || s.height < 20) {
      return CoverPlacement(rect: footer, radius: 10, elevation: 2);
    }
    final w = s.width, h = s.height;

    switch (layout) {
      case LyricsLayout.cover:
        final size = math.min(w * 0.46, h * 0.74);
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
        final size = math.min(w * 0.26, h * 0.34);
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
      cover: Rect.fromLTWH(left + (coverCol - coverSize) / 2, coverTop, coverSize, coverSize),
      lyrics: Rect.fromLTWH(left + coverCol + gap, s.top, lyricCol, s.height),
      title: Rect.fromLTWH(
          left + (coverCol - coverSize) / 2, coverTop + coverSize + 22, coverSize, 96),
    );
  }

  /// 歌词区域
  Rect get lyricsRect {
    final s = _stage;
    switch (layout) {
      case LyricsLayout.lyrics:
        return s;
      case LyricsLayout.cover:
        return Rect.fromLTWH(s.left, s.bottom, s.width, 0);
      case LyricsLayout.mixHorizontal:
        return mixHorizontalGeometry(s).lyrics;
      case LyricsLayout.mixVertical:
        final coverSize = math.min(s.width * 0.26, s.height * 0.34);
        final top = s.top + s.height * 0.06 + coverSize + 84;
        return Rect.fromLTWH(s.left, top, s.width, math.max(120.0, s.bottom - top));
    }
  }

  /// 歌名 / 艺术家 / 专辑 区块
  Rect get titleRect {
    final s = _stage;
    switch (layout) {
      case LyricsLayout.lyrics:
        return Rect.fromLTWH(s.left + 40, s.top + 8, math.min(560, s.width - 320), 96);
      case LyricsLayout.cover:
        final size = math.min(s.width * 0.46, s.height * 0.74);
        return Rect.fromLTWH(s.left + (s.width - size) / 2,
            s.top + (s.height - size) / 2 - 24 + size + 26, size, 100);
      case LyricsLayout.mixHorizontal:
        return mixHorizontalGeometry(s).title;
      case LyricsLayout.mixVertical:
        final coverSize = math.min(s.width * 0.26, s.height * 0.34);
        return Rect.fromLTWH(s.left + s.width * 0.1,
            s.top + s.height * 0.06 + coverSize + 16, s.width * 0.8, 70);
    }
  }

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
