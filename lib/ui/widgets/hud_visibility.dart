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
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 220),
        opacity: visible ? 1 : 0,
        // 停表必须放在 AnimatedOpacity **里面**：TickerMode 会 mute 子树的
        // Ticker，如果连 AnimatedOpacity 自己也被 mute，淡出会停在半路，
        // HUD 永远是半透明而不是真的消失。
        child: TickerMode(
          enabled: visible,
          child: child,
        ),
      ),
    ),
  );
}
