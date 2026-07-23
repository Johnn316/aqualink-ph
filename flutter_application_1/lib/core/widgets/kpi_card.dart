import 'package:flutter/material.dart';
import '../constants/app_colors.dart';
import '../constants/app_text_styles.dart';

enum SubType { up, down, neutral }

class KpiCard extends StatelessWidget {
  final String icon;
  final String label;
  final String value;
  final String sub;
  final Color? accentColor;
  final SubType subType;

  const KpiCard({
    super.key,
    this.icon = '',
    required this.label,
    required this.value,
    this.sub = '',
    this.accentColor,
    this.subType = SubType.neutral,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveAccent = accentColor ?? AppColors.accent;
    final subColor = subType == SubType.up
        ? AppColors.accent2
        : subType == SubType.down
            ? AppColors.danger
            : AppColors.muted;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (icon.isNotEmpty)
          Padding(padding: const EdgeInsets.only(bottom: 6),
              child: Text(icon, style: const TextStyle(fontSize: 18))),
        Text(label.toUpperCase(), style: AppTextStyles.label),
        const SizedBox(height: 4),
        Text(value, style: AppTextStyles.kpiValue.copyWith(color: effectiveAccent)),
        if (sub.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(sub, style: AppTextStyles.kpiSub.copyWith(color: subColor)),
        ],
      ]),
    );
  }
}
