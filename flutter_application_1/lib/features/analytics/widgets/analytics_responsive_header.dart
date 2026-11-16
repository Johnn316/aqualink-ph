import 'package:flutter/material.dart';

/// Responsive Analytics title and controls without owning filter state.
class AnalyticsResponsiveHeader extends StatelessWidget {
  final String title;
  final String subtitle;
  final TextStyle titleStyle;
  final TextStyle subtitleStyle;
  final List<Widget> controls;
  final double desktopBreakpoint;

  const AnalyticsResponsiveHeader({
    super.key,
    required this.title,
    required this.subtitle,
    required this.titleStyle,
    required this.subtitleStyle,
    required this.controls,
    this.desktopBreakpoint = 1100,
  });

  Widget _titleBlock() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(title, style: titleStyle),
      Text(subtitle, style: subtitleStyle),
    ],
  );

  Widget _controls() => Wrap(
    key: const Key('analytics-header-controls'),
    spacing: 10,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: controls,
  );

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < desktopBreakpoint) {
          return Column(
            key: const Key('analytics-header-stacked'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [_titleBlock(), const SizedBox(height: 10), _controls()],
          );
        }

        return Row(
          key: const Key('analytics-header-horizontal'),
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: _titleBlock()),
            const SizedBox(width: 16),
            _controls(),
          ],
        );
      },
    );
  }
}

/// Width-safe period selector used by the Analytics header.
class AnalyticsPeriodSelector extends StatelessWidget {
  final String selectedPeriod;
  final ValueChanged<String> onSelected;
  final Color borderColor;
  final Color selectedColor;
  final Color unselectedColor;
  final Color selectedTextColor;
  final Color unselectedTextColor;

  const AnalyticsPeriodSelector({
    super.key,
    required this.selectedPeriod,
    required this.onSelected,
    required this.borderColor,
    required this.selectedColor,
    required this.unselectedColor,
    required this.selectedTextColor,
    required this.unselectedTextColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: borderColor),
        borderRadius: BorderRadius.circular(6),
      ),
      clipBehavior: Clip.antiAlias,
      child: Wrap(
        spacing: 0,
        runSpacing: 0,
        children: [
          for (final label in ['Day', 'Week', 'Month', 'Year', 'Custom'])
            _button(label),
        ],
      ),
    );
  }

  Widget _button(String label) {
    final value = label.toLowerCase();
    final active = selectedPeriod == value;
    return InkWell(
      onTap: () => onSelected(value),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
        decoration: BoxDecoration(
          color: active ? selectedColor : unselectedColor,
          border: Border(right: BorderSide(color: borderColor)),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: active ? selectedTextColor : unselectedTextColor,
            fontWeight: active ? FontWeight.w600 : FontWeight.normal,
          ),
        ),
      ),
    );
  }
}
