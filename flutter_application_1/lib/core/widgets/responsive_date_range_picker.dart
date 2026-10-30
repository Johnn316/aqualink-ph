import 'dart:math' as math;

import 'package:flutter/material.dart';

Future<DateTimeRange?> showResponsiveDateRangePicker({
  required BuildContext context,
  required DateTime firstDate,
  required DateTime lastDate,
  DateTimeRange? initialDateRange,
  String? helpText,
}) => showDateRangePicker(
  context: context,
  firstDate: firstDate,
  lastDate: lastDate,
  initialDateRange: initialDateRange,
  helpText: helpText,
  builder: (context, child) => ResponsiveDateRangePicker(child: child!),
);

class DateRangePickerLayout {
  const DateRangePickerLayout({
    required this.fullScreen,
    required this.insetPadding,
    required this.dialogSize,
  });

  final bool fullScreen;
  final EdgeInsets insetPadding;
  final Size? dialogSize;

  static DateRangePickerLayout forViewport(Size size) {
    if (size.width < 600) {
      return const DateRangePickerLayout(
        fullScreen: true,
        insetPadding: EdgeInsets.zero,
        dialogSize: null,
      );
    }
    const width = 560.0;
    final height = math.min(640.0, math.max(520.0, size.height - 48));
    return DateRangePickerLayout(
      fullScreen: false,
      insetPadding: EdgeInsets.symmetric(
        horizontal: math.max(24, (size.width - width) / 2),
        vertical: math.max(24, (size.height - height) / 2),
      ),
      dialogSize: Size(width, height),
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
          // The outer SizedBox owns desktop sizing. Leaving Material's own
          // inset here can make DateRangePickerDialog expand against the
          // viewport before the theme padding is applied.
          insetPadding: EdgeInsets.zero,
        ),
      ),
      child: child,
    );
    if (layout.fullScreen) return SafeArea(child: wrapped);
    return Center(
      child: SizedBox.fromSize(
        key: const Key('responsive-date-range-dialog'),
        size: layout.dialogSize,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: wrapped,
        ),
      ),
    );
  }
}
