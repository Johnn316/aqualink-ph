import 'package:flutter/material.dart';

/// Gives a full-height screen (header + `Expanded` body) at least [minHeight].
///
/// On short viewports (laptop at 150 % zoom, phone landscape) the `Expanded`
/// body would otherwise be squeezed below its content and overflow; instead
/// the whole page scrolls and the body keeps a usable height. Above
/// [minHeight] the child is laid out unchanged.
class MinHeightScroll extends StatelessWidget {
  final double minHeight;
  final Widget child;
  const MinHeightScroll({super.key, this.minHeight = 640, required this.child});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      if (!c.hasBoundedHeight || c.maxHeight >= minHeight) return child;
      return SingleChildScrollView(
        child: SizedBox(height: minHeight, child: child),
      );
    });
  }
}
