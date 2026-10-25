import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../services/settings_service.dart';
import 'now_playing_controller.dart';

const Duration kCoverMoveDuration = Duration(milliseconds: 340);
const Curve kCoverMoveCurve = Curves.easeOutCubic;

/// 唯一的「当前播放封面」。挂在根 Stack 上，在底栏槽位与全屏四种布局之间移动。
/// 等价于原项目 framer-motion 的 `layoutId="active-cover"`。
///
/// 接收根 `LayoutBuilder` 传入的 [shellSize]：
/// * 展开/收起全屏或切换四种歌词布局时，以单 `AnimationController` 同步插值位置、圆角与阴影；
/// * 窗口缩放 / 最大化 / 分屏时，在同一次布局帧内即时更新目标坐标，0ms 紧贴底栏绝不脱节；
/// * 空播放列表与播放音乐时一视同仁：处于底栏槽位时点击均可开关全屏歌词。
class CoverLayer extends StatefulWidget {
  const CoverLayer({super.key, required this.shellSize});

  final Size shellSize;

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
  bool _pendingStart = false;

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
      // 窗口缩放 / 最大化：同一帧立即贴合最新几何，若正处于开合动画中则实时修正终点
      _to = next;
      if (!_ctrl.isAnimating && !_pendingStart) {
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
    final inFlight = _ctrl.isAnimating || _pendingStart;
    final curT = _pendingStart ? 0.0 : progress;
    _from = CoverPlacement(
      rect: inFlight ? _lerpRect(_from!.rect, _to!.rect, curT) : _to!.rect,
      radius: inFlight
          ? ui.lerpDouble(_from!.radius, _to!.radius, curT)!
          : _to!.radius,
      elevation: inFlight
          ? ui.lerpDouble(_from!.elevation, _to!.elevation, curT)!
          : _to!.elevation,
    );
    _to = next;
    if (!_pendingStart) {
      _pendingStart = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _pendingStart = false;
        _ctrl.forward(from: 0);
      });
    }
  }

  static Rect _lerpRect(Rect a, Rect b, double t) => Rect.lerp(a, b, t)!;

  @override
  Widget build(BuildContext context) {
    final np = context.watch<NowPlayingController>();
    final cover = context.select<PlayerService, String?>(
      (p) => p.current?.coverPath,
    );
    final scheme = Theme.of(context).colorScheme;
    final placement = np.placementFor(widget.shellSize);

    _syncPlacement(
      placement,
      isOpen: np.isOpen,
      layout: np.layout,
    );

    if (_from == null || _to == null) {
      return const SizedBox.shrink();
    }

    final hasCover = cover != null && cover.isNotEmpty;
    final clickable = !np.footerSlotTakenOver;

    return AnimatedBuilder(
      animation: _curved,
      builder: (_, __) {
        final inFlight = _ctrl.isAnimating || _pendingStart;
        final t = _pendingStart ? 0.0 : _curved.value;
        final curRect = inFlight
            ? _lerpRect(_from!.rect, _to!.rect, t)
            : _to!.rect;
        final curRadius = inFlight
            ? ui.lerpDouble(_from!.radius, _to!.radius, t)!
            : _to!.radius;
        final curElevation = inFlight
            ? ui.lerpDouble(_from!.elevation, _to!.elevation, t)!
            : _to!.elevation;

        return Positioned(
          left: curRect.left,
          top: curRect.top,
          width: curRect.width,
          height: curRect.height,
          child: GestureDetector(
            // 封面处于底栏槽位时（收起态或「纯歌词」模式），无论有无歌曲点击均可开/关全屏歌词
            onTap: clickable ? np.toggle : null,
            child: MouseRegion(
              cursor:
                  clickable ? SystemMouseCursors.click : MouseCursor.defer,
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

/// 底栏里的封面「空槽」：负责为底栏左侧预留 56x56 空间，并同步水平偏移。
class FooterCoverSlot extends StatefulWidget {
  const FooterCoverSlot({super.key, this.size = kShellFooterCoverSize});
  final double size;

  @override
  State<FooterCoverSlot> createState() => _FooterCoverSlotState();
}

class _FooterCoverSlotState extends State<FooterCoverSlot> {
  void _report() {
    if (!mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final np = context.read<NowPlayingController>();
    final rootCtx = np.rootStackKey.currentContext;
    final rootBox = rootCtx?.findRenderObject() as RenderBox?;
    if (rootBox == null || !rootBox.hasSize) return;
    final offset = box.localToGlobal(Offset.zero, ancestor: rootBox);
    np.updateFooterSlot(offset & box.size);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _report());
    return SizedBox(width: widget.size, height: widget.size);
  }
}
