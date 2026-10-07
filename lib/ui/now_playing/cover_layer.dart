import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import 'now_playing_controller.dart';

const Duration kCoverMoveDuration = Duration(milliseconds: 420);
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

    return AnimatedPositioned(
      duration: kCoverMoveDuration,
      curve: kCoverMoveCurve,
      left: placement.rect.left,
      top: placement.rect.top,
      width: placement.rect.width,
      height: placement.rect.height,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        // 全屏未打开且没有歌曲时隐藏
        opacity: 1,
        child: GestureDetector(
          onTap: () {
            if (!np.isOpen) {
              np.open();
            } else {
              np.revealHud();
            }
          },
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: TweenAnimationBuilder<double>(
              duration: kCoverMoveDuration,
              curve: kCoverMoveCurve,
              tween: Tween(begin: placement.radius, end: placement.radius),
              builder: (context, radius, _) => DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.32),
                      blurRadius: placement.elevation * 3.2,
                      offset: Offset(0, placement.elevation),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(radius),
                  child: cover != null && File(cover).existsSync()
                      ? Image.file(
                          File(cover),
                          fit: BoxFit.cover,
                          filterQuality: FilterQuality.medium,
                          gaplessPlayback: true,
                          errorBuilder: (_, __, ___) => _Placeholder(scheme: scheme),
                        )
                      : _Placeholder(scheme: scheme),
                ),
              ),
            ),
          ),
        ),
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
    final offset = box.localToGlobal(Offset.zero);
    context.read<NowPlayingController>().updateFooterSlot(offset & box.size);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _report());
    return SizedBox(key: _key, width: widget.size, height: widget.size);
  }
}
