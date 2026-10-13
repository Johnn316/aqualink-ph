import 'package:flutter/material.dart';
import '../constants/app_colors.dart';
import '../constants/app_dimensions.dart';
import '../constants/app_text_styles.dart';

enum SubType { up, down, neutral }

class KpiCard extends StatelessWidget {
  // emoji string kept for backward compat (dashboard uses emoji icons)
  final String icon;
  // Material icon — used in horizontal mode; takes priority over [icon]
  final IconData? iconData;
  final String label;
  final String value;
  final String sub;
  final Color? accentColor;
  final SubType subType;
  // When true: icon box left + label/value column right
  final bool horizontal;

  const KpiCard({
    super.key,
    this.icon = '',
    this.iconData,
    required this.label,
    required this.value,
    this.sub = '',
    this.accentColor,
    this.subType = SubType.neutral,
    this.horizontal = false,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveAccent = accentColor ?? AppColors.accent;
    final subColor = subType == SubType.up
        ? AppColors.accent2
        : subType == SubType.down
            ? AppColors.danger
            : AppColors.muted;

    final decoration = BoxDecoration(
      color: AppColors.surface,
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(kRadiusMd),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: AppColors.isDark ? 0.22 : 0.06),
          blurRadius: 6,
          offset: const Offset(0, 2),
        ),
      ],
    );

    if (horizontal && iconData != null) {
      return Container(
        padding: const EdgeInsets.all(kSpace4),
        decoration: decoration,
        child: Row(children: [
          Container(
            padding: const EdgeInsets.all(kSpace2),
            decoration: BoxDecoration(
              color: effectiveAccent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(kRadiusMd),
            ),
            child: Icon(iconData, color: effectiveAccent, size: 18),
          ),
          const SizedBox(width: kSpace3),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label.toUpperCase(),
                style: AppTextStyles.label,
                overflow: TextOverflow.visible,
                softWrap: true),
            const SizedBox(height: 2),
            Text(value,
                style: AppTextStyles.kpiValue.copyWith(
                    color: effectiveAccent, fontSize: 22)),
          ])),
        ]),
      );
    }

    // Vertical mode (default)
    return Container(
      padding: const EdgeInsets.all(kSpace4),
      decoration: decoration,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (iconData != null)
          Padding(
            padding: const EdgeInsets.only(bottom: kSpace2),
            child: Container(
              padding: const EdgeInsets.all(kSpace2),
              decoration: BoxDecoration(
                color: effectiveAccent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(kRadiusMd),
              ),
              child: Icon(iconData, color: effectiveAccent, size: 18),
            ),
          )
        else if (icon.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: kSpace2 - 2),
            child: Text(icon, style: const TextStyle(fontSize: 18)),
          ),
        Text(label.toUpperCase(), style: AppTextStyles.label),
        const SizedBox(height: kSpace1),
        Text(value,
            style: AppTextStyles.kpiValue.copyWith(
                color: effectiveAccent, fontSize: 22)),
        if (sub.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(sub, style: AppTextStyles.kpiSub.copyWith(color: subColor)),
        ],
      ]),
    );
  }
}
