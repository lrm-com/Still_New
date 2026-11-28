import 'package:flutter/widgets.dart';

/// Keeps tooltip traversal anchors separate when list semantics are merged.
class TooltipSemanticsBoundary extends StatelessWidget {
  const TooltipSemanticsBoundary({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Semantics(container: true, child: child);
}
