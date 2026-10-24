import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import 'now_playing_controller.dart';

const Duration kCoverMoveDuration = Duration(milliseconds: 360);
const Curve kCoverMoveCurve = Curves.easeOutCubic;

/// 唯一的「当前播放封面」。挂在根 Stack 上，在底栏槽位与全屏四种布局之间移动。
/// 等价于原项目 framer-motion 的 `layoutId="active-cover"`。
///
/// 彻底版：单驱动同步位移/圆角/阴影，避免之前
/// `AnimatedPositioned + AnimatedContainer` 双 ticker 不同步导致的“先变圆”；
/// 封面圆角与阴影与位移同 `t` 插值，保持 `radius/width` 比例平滑。
class CoverLayer extends StatefulWidget {
  const CoverLayer({super.key});

  @override
  State<CoverLayer> createState() => _CoverLayerState();
}

class _CoverLayerState extends State<CoverLayer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  CoverPlacement? _from;
  CoverPlacement? _to;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: kCoverMoveDuration);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  CoverPlacement? _pending;
  bool _scheduled = false;

  void _maybeAnimate(CoverPlacement next) {
    if (_to == null) {
      // 首帧直接到位，不做 0→fallback→slot 的二段动画
      _from = next;
      _to = next;
      _ctrl.value = 1;
      return;
    }
    // 同一落点不重开动画（0.5px 噪声已在 controller 过滤）
    if (_to!.rect == next.rect &&
        _to!.radius == next.radius &&
        _to!.elevation == next.elevation) return;

    // 若上一段仍在跑，从当前插值处截断重启，避免跳变
    _from = CoverPlacement(
      rect: _ctrl.isAnimating
          ? _lerpRect(_from!.rect, _to!.rect, _ctrl.value)
          : _to!.rect,
      radius: _ctrl.isAnimating
          ? ui.lerpDouble(_from!.radius, _to!.radius, _ctrl.value)!
          : _to!.radius,
      elevation: _ctrl.isAnimating
          ? ui.lerpDouble(_from!.elevation, _to!.elevation, _ctrl.value)!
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
      // 若中间又被同一 rect 覆盖，直接到位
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
  void didChangeDependencies() {
    super.didChangeDependencies();
    // placement 变化放到 didChangeDependencies + postFrame，避免在 build 内 forward()
    _maybeAnimate(context.read<NowPlayingController>().placement);
  }

  @override
  Widget build(BuildContext context) {
    final np = context.watch<NowPlayingController>();
    final player = context.watch<PlayerService>();
    final scheme = Theme.of(context).colorScheme;
    final placement = np.placement;
    final cover = player.current?.coverPath;

    // placement 可能在这帧已变（stage/footer 更新），补调度一次
    _maybeAnimate(placement);

    // 首帧无 from/to 时直接用 placement，避免 0 尺寸飞走
    if (_from == null || _to == null) {
      return const SizedBox.shrink();
    }

    return AnimatedBuilder(
      animation: CurvedAnimation(parent: _ctrl, curve: kCoverMoveCurve),
      builder: (_, __) {
        final t = _ctrl.value;
        // 若 controller 未在跑（t==0/1 且 from==to），直接用 to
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
                  child: cover != null && File(cover).existsSync()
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

/// 底栏里的封面「空槽」：只负责占位并上报自己在 Stack 内的局部矩形，真正的封面由 [CoverLayer] 绘制。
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
    if (box == null) return;
    if (!box.hasSize) {
      // 首帧 0 尺寸时不报 (24,0) 回退，下一帧再试
      WidgetsBinding.instance.addPostFrameCallback((_) => _report());
      return;
    }
    // 转为 Stack 局部坐标：遍历 Render 树找到 RenderStack（AppShell 的 Stack），
    // 用 stack 全局偏移相减，避免窗口全屏/最大化时 global 坐标漂移导致封面飞到 (24,0)。
    RenderBox? stackBox;
    RenderObject? cur = box.parent as RenderObject?;
    while (cur != null) {
      if (cur is RenderStack) {
        stackBox = cur as RenderBox;
        break;
      }
      cur = cur.parent as RenderObject?;
    }
    final global = box.localToGlobal(Offset.zero);
    final stackOrigin = stackBox?.localToGlobal(Offset.zero) ?? Offset.zero;
    final offset = global - stackOrigin;
    context.read<NowPlayingController>().updateFooterSlot(offset & box.size);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _report());
    return SizedBox(key: _key, width: widget.size, height: widget.size);
  }
}
