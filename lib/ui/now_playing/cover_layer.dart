import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import 'now_playing_controller.dart';

const Duration kCoverMoveDuration = Duration(milliseconds: 360);
const Curve kCoverMoveCurve = Curves.easeOutCubic;

/// 唯一的「当前播放封面」。挂在根 Stack 上，在底栏槽位与全屏四种布局之间移动。
/// 等价于原项目 framer-motion 的 `layoutId="active-cover"`。
class CoverLayer extends StatelessWidget {
  const CoverLayer({super.key});

  @override
  Widget build(BuildContext context) {
    final np = context.watch<NowPlayingController>();
    final player = context.watch<PlayerService>();
    final scheme = Theme.of(context).colorScheme;
    final placement = np.placement;
    final cover = player.current?.coverPath;

    // 单驱动同步：位移与圆角同由 LayoutBuilder 的约束宽度 t 驱动，
    // 避免 AnimatedPositioned(56→360) 与 AnimatedContainer(10→24) 双 ticker
    // 不同步导致“先变圆再回方”。
    return AnimatedPositioned(
      duration: kCoverMoveDuration,
      curve: kCoverMoveCurve,
      left: placement.rect.left,
      top: placement.rect.top,
      width: placement.rect.width,
      height: placement.rect.height,
      child: LayoutBuilder(
        builder: (_, constraints) {
          final w = constraints.maxWidth;
          // w 56→~360 时，圆角跟随宽度线性插值，保持 radius/width 比例平滑
          const minW = 56.0;
          const maxW = 360.0;
          final t = ((w - minW) / (maxW - minW)).clamp(0.0, 1.0);
          // 目标圆角由 placement.radius 决定（底栏 10 / cover 24 / mix 16）
          final radius = 10.0 + (placement.radius - 10.0) * t;
          final elevation = placement.elevation * (0.6 + 0.4 * t);
          return GestureDetector(
            onTap: np.toggle,
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.32),
                      blurRadius: elevation * 3.2,
                      offset: Offset(0, elevation),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(radius),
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
          );
        },
      ),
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

/// 底栏里的封面「空槽」：只负责占位并上报自己的全局矩形，真正的封面由 [CoverLayer] 绘制。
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
    if (box == null || !box.hasSize) return;
    // 转为 Stack 局部坐标，避免窗口全屏/最大化时 global 坐标偏移
    // 导致封面飞到 (24,0) 顶部。stackBox 为 AppShell 的 Stack。
    final stackBox =
        context.findAncestorRenderObjectOfType<RenderBox>();
    final global = box.localToGlobal(Offset.zero);
    final stackOrigin =
        stackBox?.localToGlobal(Offset.zero) ?? Offset.zero;
    final offset = global - stackOrigin;
    context.read<NowPlayingController>().updateFooterSlot(offset & box.size);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _report());
    return SizedBox(key: _key, width: widget.size, height: widget.size);
  }
}
