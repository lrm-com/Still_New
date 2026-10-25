import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// M3 标准缓动曲线：`cubic-bezier(0.2, 0, 0, 1)`（对齐 `@material/web` `.label` 过渡）
const Curve _kM3StandardCurve = Cubic(0.2, 0.0, 0.0, 1.0);
const double _kOverlayRadius = 20.0;
const double _kThumbRadius = 10.0;

/// 共享滑杆组件 —— 像素级复刻原项目 Still 的 `MaterialSlider` (`@material/web` `<md-slider labeled>`)。
///
/// 浮标（`.label`）触发与动效严格对齐 `@material/web@2.4.1`：
/// 1. 悬停在滑块手柄热区（40×40 状态层）时立即弹出（`:hover`）；
/// 2. 按下 / 拖拽滑杆任意位置时立即弹出并实时跟随（`:active`）；
/// 3. 点击或拖拽松手后只要焦点仍在该滑杆内保持显示，点击外部或失焦时收起（`:focus-within`）；
/// 4. 动画：`100ms cubic-bezier(0.2, 0, 0, 1)`，以底部中心为锚点做 `scale(0 -> 1)` 缩放，
///    造型为 28px 胶囊 + 底部 45° 菱形尖角，通过 `OverlayEntry` 渲染，永不被父容器裁剪，
///    且无论连续或离散滑杆（乃至旋转后的垂直 EQ 滑杆）表现完全一致。
class StillSlider extends StatefulWidget {
  const StillSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.divisions,
    this.label,
    this.compact = false,
    this.showThumb = true,
    this.onChangeStart,
    this.onChangeEnd,
    this.showValueIndicator = true,
  });

  final double value;
  final ValueChanged<double>? onChanged;
  final double min;
  final double max;
  final int? divisions;
  final String? label;
  final bool compact;
  final bool showThumb;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;
  final bool showValueIndicator;

  @override
  State<StillSlider> createState() => _StillSliderState();
}

class _StillSliderState extends State<StillSlider>
    with SingleTickerProviderStateMixin {
  final GlobalKey _sliderBoxKey = GlobalKey();
  late final FocusNode _focusNode;
  late final AnimationController _badgeCtrl;
  late final Animation<double> _badgeScale;

  OverlayEntry? _overlayEntry;
  ScrollPosition? _scrollPosition;
  bool _handleHovered = false;
  bool _dragging = false;
  bool _focused = false;

  bool get _badgeEnabled =>
      !widget.compact &&
      widget.showThumb &&
      widget.showValueIndicator &&
      widget.onChanged != null;

  String get _effectiveLabel {
    final explicit = widget.label;
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final clamped = widget.value.clamp(widget.min, widget.max).toDouble();
    if ((clamped - clamped.roundToDouble()).abs() < 0.0005) {
      return clamped.round().toString();
    }
    return clamped.toStringAsFixed(2);
  }

  bool get _shouldShowBadge =>
      _badgeEnabled && (_handleHovered || _dragging || _focused);

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode(debugLabel: 'StillSlider')
      ..addListener(_onFocusChanged);
    _badgeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 100),
      reverseDuration: const Duration(milliseconds: 100),
    )
      ..addListener(_markOverlayNeedsBuild)
      ..addStatusListener((status) {
        if (status == AnimationStatus.dismissed && !_shouldShowBadge) {
          _removeOverlay();
        }
      });
    _badgeScale = CurvedAnimation(
      parent: _badgeCtrl,
      curve: _kM3StandardCurve,
      reverseCurve: _kM3StandardCurve,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextScroll = Scrollable.maybeOf(context)?.position;
    if (_scrollPosition != nextScroll) {
      _scrollPosition?.removeListener(_markOverlayNeedsBuild);
      _scrollPosition = nextScroll;
      _scrollPosition?.addListener(_markOverlayNeedsBuild);
    }
  }

  @override
  void didUpdateWidget(covariant StillSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncBadgeVisibility();
    if (_overlayEntry != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _markOverlayNeedsBuild();
      });
    }
  }

  @override
  void deactivate() {
    _handleHovered = false;
    _dragging = false;
    _focused = false;
    _removeOverlay();
    super.deactivate();
  }

  @override
  void dispose() {
    _scrollPosition?.removeListener(_markOverlayNeedsBuild);
    _scrollPosition = null;
    _removeOverlay();
    _badgeCtrl.dispose();
    _focusNode
      ..removeListener(_onFocusChanged)
      ..dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    final hasFocus = _focusNode.hasFocus;
    if (_focused == hasFocus) return;
    _focused = hasFocus;
    _syncBadgeVisibility();
  }

  void _syncBadgeVisibility() {
    if (!mounted) return;
    if (_shouldShowBadge) {
      _ensureOverlay();
      _badgeCtrl.forward();
      _markOverlayNeedsBuild();
    } else {
      if (_overlayEntry != null) {
        _badgeCtrl.reverse();
      }
    }
  }

  void _ensureOverlay() {
    if (_overlayEntry != null || !mounted) return;
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    _overlayEntry = OverlayEntry(builder: _buildOverlayBadge);
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _overlayEntry != null && !_overlayEntry!.mounted) {
          Overlay.maybeOf(context)?.insert(_overlayEntry!);
        }
      });
    } else {
      overlay.insert(_overlayEntry!);
    }
  }

  void _markOverlayNeedsBuild() {
    final entry = _overlayEntry;
    if (entry != null && entry.mounted) {
      entry.markNeedsBuild();
    }
  }

  void _removeOverlay() {
    final entry = _overlayEntry;
    _overlayEntry = null;
    if (entry != null && entry.mounted) {
      entry.remove();
    }
  }

  double _normalizedFraction() {
    final span = widget.max - widget.min;
    if (span <= 0) return 0.0;
    return ((widget.value.clamp(widget.min, widget.max) - widget.min) / span)
        .clamp(0.0, 1.0)
        .toDouble();
  }

  /// 计算滑块圆心在 Slider 本地的坐标（与 `RoundedRectSliderTrackShape` + `RoundSliderOverlayShape(20)` 完全一致）
  Offset _localThumbCenter(Size boxSize) {
    final trackLeft = _kOverlayRadius;
    final trackRight = math.max(trackLeft, boxSize.width - _kOverlayRadius);
    final thumbX =
        trackLeft + (trackRight - trackLeft) * _normalizedFraction();
    return Offset(thumbX, boxSize.height / 2);
  }

  void _updateHoverFromLocal(Offset localPosition) {
    final ctx = _sliderBoxKey.currentContext;
    if (ctx == null) return;
    final box = ctx.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final thumb = _localThumbCenter(box.size);
    final nearThumb = (localPosition.dx - thumb.dx).abs() <= _kOverlayRadius &&
        (localPosition.dy - thumb.dy).abs() <= _kOverlayRadius;
    if (_handleHovered != nearThumb) {
      _handleHovered = nearThumb;
      _syncBadgeVisibility();
    }
  }

  Widget _buildOverlayBadge(BuildContext overlayContext) {
    if (!mounted) return const SizedBox.shrink();
    final sliderCtx = _sliderBoxKey.currentContext;
    final overlayObj = Overlay.maybeOf(context)?.context.findRenderObject();
    if (sliderCtx == null || overlayObj is! RenderBox || !overlayObj.hasSize) {
      return const SizedBox.shrink();
    }
    final box = sliderCtx.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) {
      return const SizedBox.shrink();
    }

    final localThumb = _localThumbCenter(box.size);
    final globalThumb = box.localToGlobal(localThumb, ancestor: overlayObj);
    final scheme = Theme.of(context).colorScheme;
    final scale = _badgeScale.value;
    if (scale <= 0.001) return const SizedBox.shrink();

    // 对齐 `@material/web` `.label`：`inset-block-end: 100%`（位于 40px 状态层顶端，即圆心上方 20px）
    const anchorGapAboveCenter = _kOverlayRadius + 2.0;
    final anchorY = math.max(36.0, globalThumb.dy - anchorGapAboveCenter);

    return Positioned(
      left: globalThumb.dx - 80,
      width: 160,
      top: anchorY - 40,
      height: 40,
      child: IgnorePointer(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Transform.scale(
            scale: scale,
            alignment: Alignment.bottomCenter,
            child: _M3SliderBadge(
              label: _effectiveLabel,
              backgroundColor: scheme.primary,
              foregroundColor: scheme.onPrimary,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final clampedValue = widget.value.clamp(widget.min, widget.max).toDouble();

    // Compact = 底栏进度条：3px 轨道，无浮标
    if (widget.compact) {
      return SliderTheme(
        data: SliderThemeData(
          trackHeight: 3,
          thumbShape: RoundSliderThumbShape(
            enabledThumbRadius: widget.showThumb ? 4 : 0,
            pressedElevation: 0,
            elevation: 0,
          ),
          overlayShape: RoundSliderOverlayShape(
              overlayRadius: widget.showThumb ? 12 : 0),
          activeTrackColor: scheme.primary,
          inactiveTrackColor: scheme.outlineVariant.withOpacity(0.5),
          thumbColor: scheme.primary,
          overlayColor: scheme.primary.withOpacity(0.12),
          showValueIndicator: ShowValueIndicator.never,
          trackShape: const RoundedRectSliderTrackShape(),
        ),
        child: Slider(
          value: clampedValue,
          min: widget.min,
          max: widget.max,
          divisions: widget.divisions,
          onChanged: widget.onChanged,
          onChangeStart: widget.onChangeStart,
          onChangeEnd: widget.onChangeEnd,
        ),
      );
    }

    return TapRegion(
      onTapOutside: (_) {
        if (_focusNode.hasFocus) {
          _focusNode.unfocus();
        }
        if (_focused || _dragging) {
          _focused = false;
          _dragging = false;
          _syncBadgeVisibility();
        }
      },
      child: MouseRegion(
        onHover: (e) => _updateHoverFromLocal(e.localPosition),
        onExit: (_) {
          if (_handleHovered) {
            _handleHovered = false;
            _syncBadgeVisibility();
          }
        },
        child: Listener(
          onPointerDown: (e) {
            if (!_badgeEnabled) return;
            _dragging = true;
            if (!_focusNode.hasFocus) {
              _focusNode.requestFocus();
            }
            _focused = true;
            _updateHoverFromLocal(e.localPosition);
            _syncBadgeVisibility();
          },
          onPointerMove: (e) {
            if (_dragging) {
              _markOverlayNeedsBuild();
            }
          },
          onPointerUp: (_) {
            if (_dragging) {
              _dragging = false;
              _syncBadgeVisibility();
            }
          },
          onPointerCancel: (_) {
            if (_dragging) {
              _dragging = false;
              _syncBadgeVisibility();
            }
          },
          child: Container(
            key: _sliderBoxKey,
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 4,
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: _kThumbRadius,
                  pressedElevation: 1,
                  elevation: 0,
                  disabledThumbRadius: 9,
                ),
                overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: _kOverlayRadius),
                activeTrackColor: scheme.primary,
                inactiveTrackColor: scheme.outlineVariant.withOpacity(0.5),
                secondaryActiveTrackColor: scheme.primary,
                thumbColor: scheme.primary,
                overlayColor: scheme.primary.withOpacity(0.12),
                // 统一使用自定义 M3 `<md-slider labeled>` 浮标，禁用内置浮标避免形态/时机不一致
                showValueIndicator: ShowValueIndicator.never,
                trackShape: const RoundedRectSliderTrackShape(),
                tickMarkShape:
                    const RoundSliderTickMarkShape(tickMarkRadius: 0),
              ),
              child: Slider(
                focusNode: _focusNode,
                value: clampedValue,
                min: widget.min,
                max: widget.max,
                divisions: widget.divisions,
                onChanged: widget.onChanged == null
                    ? null
                    : (v) {
                        widget.onChanged!(v);
                        _markOverlayNeedsBuild();
                      },
                onChangeStart: (v) {
                  _dragging = true;
                  _focused = true;
                  _syncBadgeVisibility();
                  widget.onChangeStart?.call(v);
                },
                onChangeEnd: (v) {
                  _dragging = false;
                  _syncBadgeVisibility();
                  widget.onChangeEnd?.call(v);
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 严格对齐 `@material/web@2.4.1` `.label` + `.label::before` + `.label::after` 的水滴胶囊造型：
/// 28px 最小圆角胶囊 + 底部旋转 45° 的 14×14 同色菱形尖角。
class _M3SliderBadge extends StatelessWidget {
  const _M3SliderBadge({
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
  });

  final String label;
  final Color backgroundColor;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.bottomCenter,
        children: [
          Positioned(
            bottom: -2.8,
            child: Transform.rotate(
              angle: math.pi / 4,
              child: Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: backgroundColor,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
          Container(
            constraints: const BoxConstraints(
              minWidth: 28,
              minHeight: 28,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: backgroundColor,
              borderRadius: BorderRadius.circular(999),
            ),
            alignment: Alignment.center,
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                color: foregroundColor,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                height: 1.0,
                decoration: TextDecoration.none,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
