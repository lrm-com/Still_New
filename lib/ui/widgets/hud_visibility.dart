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
        child: child,
      ),
    ),
  );
}
