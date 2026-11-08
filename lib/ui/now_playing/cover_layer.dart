import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../services/settings_service.dart';
import 'now_playing_controller.dart';
import '../widgets/hud_visibility.dart';

const Duration kCoverMoveDuration = Duration(milliseconds: 360);
const Curve kCoverMoveCurve = Curves.easeOutCubic;

/// 唯一的「当前播放封面」。挂在根 Stack 上，在底栏槽位与全屏四种布局之间移动。
/// 等价于原项目 framer-motion 的 `layoutId="active-cover"`。
///
/// 单驱动同步位移/圆角/阴影：
/// * 仅在「展开/收起全屏」或「切换歌词布局」时播放 360ms 过渡动画；
/// * 几何完全由 [NowPlayingController] 基于窗口逻辑尺寸计算，窗口缩放/最大化
///   时直接贴合目标矩形，不再依赖底栏槽位的异步测量。
class CoverLayer extends StatefulWidget {
  const CoverLayer({super.key});

  @override
  State<CoverLayer> createState() => _CoverLayerState();
}

class _CoverLayerState extends State<CoverLayer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final CurvedAnimation _curved;
  CoverPlacement? _from;
  CoverPlacement? _to;
  bool? _wasOpen;
  LyricsLayout? _lastLayout;
  Size? _lastShellSize;

  CoverPlacement? _pending;
  CoverPlacement? _pendingFrom;
  bool _scheduled = false;
  double _vacancyFrom = 0;
  double _vacancyTo = 0;
  NowPlayingController? _np;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: kCoverMoveDuration);
    _curved = CurvedAnimation(parent: _ctrl, curve: kCoverMoveCurve);
    _ctrl.addListener(() {
      if (_syncing) return;
      _np?.footerVacancy.value = ui.lerpDouble(_vacancyFrom, _vacancyTo, _curved.value)!;
    });
  }

  @override
  void dispose() {
    _curved.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  void _syncPlacement(
    CoverPlacement next, {
    required bool isOpen,
    required LyricsLayout layout,
    required Size shellSize,
  }) {
    final sizeChanged = _lastShellSize != null && _lastShellSize != shellSize;
    _lastShellSize = shellSize;

    if (_to == null || _wasOpen == null || _lastLayout == null) {
      _from = next;
      _to = next;
      _wasOpen = isOpen;
      _lastLayout = layout;
      _ctrl.value = 1;
      return;
    }

    final modeChanged = _wasOpen != isOpen || _lastLayout != layout;
    _wasOpen = isOpen;
    _lastLayout = layout;

    // 窗口尺寸变化：立即吸附到新几何，绝不保留旧槽位/旧舞台。
    if (sizeChanged) {
      _pending = null;
      _pendingFrom = null;
      _ctrl
        ..stop()
        ..value = 1;
      _from = next;
      _to = next;
      return;
    }

    if (!modeChanged) {
      // 布局未变时只更新终点；正在播开合动画则让它继续，否则直接吸附。
      _to = next;
      if (!_ctrl.isAnimating) {
        _from = next;
      }
      return;
    }

    if (_to!.rect == next.rect &&
        _to!.radius == next.radius &&
        _to!.elevation == next.elevation) {
      return;
    }

    final progress = _curved.value;
    _pendingFrom = CoverPlacement(
      rect: _ctrl.isAnimating ? _lerpRect(_from!.rect, _to!.rect, progress) : _to!.rect,
      radius: _ctrl.isAnimating
          ? ui.lerpDouble(_from!.radius, _to!.radius, progress)!
          : _to!.radius,
      elevation: _ctrl.isAnimating
          ? ui.lerpDouble(_from!.elevation, _to!.elevation, progress)!
          : _to!.elevation,
    );
    _pending = next;
    _scheduleForward();
  }

  void _scheduleForward() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      final next = _pending;
      if (next == null || !mounted) return;
      _pending = null;
      _from = _pendingFrom ?? _from;
      _pendingFrom = null;
      if (_from!.rect == next.rect &&
          _from!.radius == next.radius &&
          _from!.elevation == next.elevation) {
        _to = next;
        return;
      }
      _to = next;
      _vacancyFrom = _np!.footerVacancy.value;
      _vacancyTo = _np!.footerSlotTakenOver ? 1 : 0;
      _ctrl
        ..value = 0
        ..forward();
    });
  }

  static Rect _lerpRect(Rect a, Rect b, double t) => Rect.lerp(a, b, t)!;

  @override
  Widget build(BuildContext context) {
    final np = context.watch<NowPlayingController>();
    _np = np;
    // 订阅窗口尺寸：窗口 resize 时 CoverLayer 必须重建，不能依赖 const 短路。
    final shellSize = MediaQuery.sizeOf(context);
    final cover = context.select<PlayerService, String?>(
      (p) => p.current?.coverPath,
    );
    final scheme = Theme.of(context).colorScheme;

    _syncing = true;
    _syncPlacement(
      np.placement,
      isOpen: np.isOpen,
      layout: np.layout,
      shellSize: shellSize,
    );
    _syncing = false;
    if (!_ctrl.isAnimating && _pending == null) {
      _vacancyFrom = _vacancyTo = np.footerSlotTakenOver ? 1 : 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_ctrl.isAnimating && _pending == null) {
          np.footerVacancy.value = _vacancyTo;
        }
      });
    }

    if (_from == null || _to == null) {
      return const SizedBox.shrink();
    }

    final hasCover = cover != null && cover.isNotEmpty;

    return AnimatedBuilder(
      animation: _curved,
      builder: (_, __) {
        final t = _curved.value;
        final curRect = _ctrl.isAnimating
            ? _lerpRect(_from!.rect, _to!.rect, t)
            : _to!.rect;
        final curRadius = _ctrl.isAnimating
            ? ui.lerpDouble(_from!.radius, _to!.radius, t)!
            : _to!.radius;
        final curElevation = _ctrl.isAnimating
            ? ui.lerpDouble(_from!.elevation, _to!.elevation, t)!
            : _to!.elevation;

        return Positioned(
          left: curRect.left,
          top: curRect.top,
          width: curRect.width,
          height: curRect.height,
          child: HudVisibility(
            visible: !np.isOpen || np.layout.takesFooterCoverSlot || np.hudVisible,
            child: GestureDetector(
              // Only the footer cover opens the overlay. Stage artwork is not a close button.
              onTap: !np.isOpen || !np.layout.takesFooterCoverSlot ? np.open : null,
              child: MouseRegion(
                cursor: !np.isOpen || !np.layout.takesFooterCoverSlot
                    ? SystemMouseCursors.click
                    : SystemMouseCursors.basic,
                // 封面是静态图片，自成一层：底栏 / 页面的高频重绘不再连带它。
                // 注意必须放在 Positioned **内部**：Positioned 是 Stack 的 ParentData，
                // 一旦被 RepaintBoundary 包住就会失效，封面会铺满窗口盖住整个 UI。
                child: RepaintBoundary(
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(curRadius),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.32),
                          blurRadius: curElevation * 3.2,
                          offset: Offset(0, curElevation),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(curRadius),
                      child: hasCover
                          ? Image.file(
                              File(cover),
                              fit: BoxFit.cover,
                              filterQuality: FilterQuality.medium,
                              gaplessPlayback: true,
                              errorBuilder: (_, __, ___) =>
                                  _Placeholder(scheme: scheme),
                            )
                          : _Placeholder(scheme: scheme),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.scheme});
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) => Container(
        color: scheme.surfaceContainerHighest,
        alignment: Alignment.center,
        child: LayoutBuilder(
          builder: (_, c) => Icon(
            Icons.music_note_rounded,
            size: (c.maxWidth * 0.42).clamp(16.0, 120.0),
            color: scheme.onSurfaceVariant.withOpacity(0.6),
          ),
        ),
      );
}
