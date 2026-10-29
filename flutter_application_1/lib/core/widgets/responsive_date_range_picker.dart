import 'dart:math' as math;

import 'package:flutter/material.dart';

class DateRangePickerLayout {
  const DateRangePickerLayout({
    required this.fullScreen,
    required this.insetPadding,
  });

  final bool fullScreen;
  final EdgeInsets insetPadding;

  static DateRangePickerLayout forViewport(Size size) {
    if (size.width < 600) {
      return const DateRangePickerLayout(
        fullScreen: true,
        insetPadding: EdgeInsets.zero,
      );
    }
    const width = 560.0;
    const height = 640.0;
    return DateRangePickerLayout(
      fullScreen: false,
      insetPadding: EdgeInsets.symmetric(
        horizontal: math.max(24, (size.width - width) / 2),
        vertical: math.max(24, (size.height - height) / 2),
      ),
    );
  }
}

/// Bounds the Material date-range dialog on desktop and keeps its phone layout
/// full-screen and safe-area aware.
class ResponsiveDateRangePicker extends StatelessWidget {
  const ResponsiveDateRangePicker({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final layout = DateRangePickerLayout.forViewport(
      MediaQuery.sizeOf(context),
    );
    final theme = Theme.of(context);
    final wrapped = Theme(
      data: theme.copyWith(
        dialogTheme: theme.dialogTheme.copyWith(
          insetPadding: layout.insetPadding,
        ),
      ),
      child: child,
    );
    return layout.fullScreen ? SafeArea(child: wrapped) : wrapped;
  }
}
