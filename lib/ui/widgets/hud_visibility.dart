import 'package:flutter/material.dart';

/// Keep layout/state alive while hiding the entire HUD, including its background.
class HudVisibility extends StatelessWidget {
  const HudVisibility({super.key, required this.visible, required this.child});
  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !visible,
    child: ExcludeSemantics(
      excluding: !visible,
      // 隐藏时同时停表：频谱 / 逐字这类 Ticker 驱动的组件在 opacity=0 时
      // 以前仍然 60Hz setState，等于白烧 GPU。
      child: TickerMode(
        enabled: visible,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 220),
          opacity: visible ? 1 : 0,
          child: child,
        ),
      ),
    ),
  );
}
