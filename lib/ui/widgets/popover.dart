import 'package:flutter/material.dart';

import 'tooltip_semantics_boundary.dart';

/// 锚定浮层：从某个按钮上方弹出的卡片（对齐原项目 `absolute bottom-12 right-0` 那套）。
///
/// 原项目的倍速 / 音量 / 歌词源都是「贴着按钮弹出的小面板」，不是居中对话框。
Future<T?> showPopover<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double width = 320,
  double gap = 10,

  /// true = 弹在按钮左侧（歌词源那种竖排按钮条用）
  bool toLeft = false,
}) {
  final box = context.findRenderObject() as RenderBox?;
  final overlay =
      Navigator.of(context).overlay!.context.findRenderObject() as RenderBox;
  final screen = overlay.size;
  final target = box == null
      ? Offset(screen.width - 40, screen.height - 120)
      : box.localToGlobal(Offset.zero, ancestor: overlay);
  final boxSize = box?.size ?? const Size(40, 40);

  final right = (screen.width - (target.dx + boxSize.width)).clamp(
    8.0,
    screen.width - width - 8 < 8 ? 8.0 : screen.width - width - 8,
  );
  final bottom = toLeft
      ? (screen.height - target.dy - boxSize.height).clamp(8.0, screen.height)
      : (screen.height - target.dy + gap).clamp(8.0, screen.height);
  final rightForLeft = (screen.width - target.dx + gap).clamp(
    8.0,
    screen.width - 8,
  );

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'popover',
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 160),
    pageBuilder: (ctx, _, __) => Stack(
      children: [
        Positioned(
          right: toLeft ? rightForLeft : right,
          bottom: bottom,
          child: PopoverCard(
            width: width,
            child: Builder(builder: builder),
          ),
        ),
      ],
    ),
    transitionBuilder: (ctx, anim, __, child) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween(
            begin: toLeft ? const Offset(0.03, 0) : const Offset(0, 0.08),
            end: Offset.zero,
          ).animate(curved),
          child: ScaleTransition(
            scale: Tween(begin: 0.98, end: 1.0).animate(curved),
            alignment: toLeft ? Alignment.centerRight : Alignment.bottomRight,
            child: child,
          ),
        ),
      );
    },
  );
}

/// 浮层卡片外观（半透明 + 圆角 20 + 阴影，和原项目 `bg-[var(--bg-soft)]/95 backdrop-blur` 对应）
class PopoverCard extends StatelessWidget {
  const PopoverCard({super.key, required this.child, this.width});

  final Widget child;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh.withOpacity(0.97),
      elevation: 10,
      shadowColor: Colors.black.withOpacity(0.35),
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: width ?? 360,
          minWidth: width ?? 0,
        ),
        child: child,
      ),
    );
  }
}

/// 圆形小按钮（面板标题栏上的「清空 / 关闭」那种描边圆钮）
class CircleIconButton extends StatelessWidget {
  const CircleIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.size = 30,
    this.iconSize = 16,
    this.danger = false,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;
  final double iconSize;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final disabled = onPressed == null;
    return TooltipSemanticsBoundary(
      child: Tooltip(
        message: tooltip ?? '',
        child: Opacity(
          opacity: disabled ? 0.35 : 1,
          child: Material(
            color: Colors.transparent,
            shape: CircleBorder(side: BorderSide(color: scheme.outlineVariant)),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              hoverColor: (danger ? scheme.error : scheme.primary).withOpacity(
                0.12,
              ),
              child: SizedBox(
                width: size,
                height: size,
                child: Icon(
                  icon,
                  size: iconSize,
                  color: danger ? scheme.error : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
