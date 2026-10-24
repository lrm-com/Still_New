import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../services/settings_service.dart';
import 'now_playing_controller.dart';

const Duration kCoverMoveDuration = Duration(milliseconds: 360);
const Curve kCoverMoveCurve = Curves.easeOutCubic;

/// 唯一的「当前播放封面」。挂在根 Stack 上，在底栏槽位与全屏四种布局之间移动。
/// 等价于原项目 framer-motion 的 `layoutId="active-cover"`。
///
/// 单驱动同步位移/圆角/阴影：
/// * 仅在「展开/收起全屏」或「切换歌词布局」时播放 360ms 过渡动画；
/// * 窗口缩放 / 最大化 / 首次槽位测量时直接贴合目标矩形，杜绝滞后与飞入标题栏。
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

  CoverPlacement? _pending;
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: kCoverMoveDuration);
    _curved = CurvedAnimation(parent: _ctrl, curve: kCoverMoveCurve);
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
  }) {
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

    if (!modeChanged) {
      // 窗口缩放 / 最大化 / 槽位微调：不触发过渡动画，若正在开合动画中则实时修正终点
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
    _from = CoverPlacement(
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
      if (_from!.rect == next.rect &&
          _from!.radius == next.radius &&
          _from!.elevation == next.elevation) {
        _to = next;
        return;
      }
      _to = next;
      _ctrl
        ..value = 0
        ..forward();
    });
  }

  static Rect _lerpRect(Rect a, Rect b, double t) => Rect.lerp(a, b, t)!;

  @override
  Widget build(BuildContext context) {
    final np = context.watch<NowPlayingController>();
    final cover = context.select<PlayerService, String?>(
      (p) => p.current?.coverPath,
    );
    final scheme = Theme.of(context).colorScheme;
    final placement = np.placement;

    _syncPlacement(
      placement,
      isOpen: np.isOpen,
      layout: np.layout,
    );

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
          child: GestureDetector(
            // 底栏封面只负责“开”，不负责“关”（关由标题/艺术家承担）
            onTap: () {
              if (!np.isOpen) np.open();
            },
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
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

/// 底栏里的封面「空槽」：只负责占位并上报自己在根 Stack 内的局部矩形，真正的封面由 [CoverLayer] 绘制。
class FooterCoverSlot extends StatefulWidget {
  const FooterCoverSlot({super.key, this.size = 56});
  final double size;

  @override
  State<FooterCoverSlot> createState() => _FooterCoverSlotState();
}

class _FooterCoverSlotState extends State<FooterCoverSlot> {
  final GlobalKey _key = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _report());
  }

  void _report() {
    if (!mounted) return;
    final box = _key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return;
    if (!box.hasSize) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _report());
      return;
    }

    final np = context.read<NowPlayingController>();
    RenderBox? rootStackBox =
        np.rootStackKey.currentContext?.findRenderObject() as RenderBox?;

    // 兜底：若 rootStackKey 尚未挂载（如独立组件测试），向上遍历取最外层 RenderStack，
    // 绝不能在遇到底栏自身的局部 RenderStack 时提前 break。
    if (rootStackBox == null || !rootStackBox.attached || !rootStackBox.hasSize) {
      RenderObject? cur = box.parent;
      while (cur != null) {
        if (cur is RenderStack) {
          rootStackBox = cur;
        }
        cur = cur.parent;
      }
    }

    final Offset offset;
    if (rootStackBox != null && rootStackBox.attached && rootStackBox.hasSize) {
      offset = box.localToGlobal(Offset.zero, ancestor: rootStackBox);
    } else {
      offset = box.localToGlobal(Offset.zero);
    }
    np.updateFooterSlot(offset & box.size);
  }

  @override
  Widget build(BuildContext context) {
    // 订阅窗口尺寸：即使父级 BottomBar 为 const，窗口缩放 / 最大化 / 全屏切换时也会重新上报槽位坐标
    MediaQuery.sizeOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => _report());
    return SizedBox(key: _key, width: widget.size, height: widget.size);
  }
}
