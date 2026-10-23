import 'package:flutter/material.dart';
import '../constants/app_colors.dart';
import '../constants/app_text_styles.dart';

enum BadgeType { delivered, transit, pending, cancelled, damaged, ok, low, inUse, available, walkin, newCustomer }

class _BC { final Color bg, bd, fg; const _BC(this.bg, this.bd, this.fg); }

class StatusBadge extends StatelessWidget {
  final String label;
  final BadgeType type;
  const StatusBadge({super.key, required this.label, required this.type});

  @override
  Widget build(BuildContext context) {
    final c = _c(type);
    // Row(min) lets the Container size to its content even when placed inside
    // an Expanded or flex table cell (the Row spans full width, the Container
    // takes only its text + padding, and stays left-aligned).
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: c.bg, border: Border.all(color: c.bd), borderRadius: BorderRadius.circular(4)),
        child: Text(label, style: AppTextStyles.badge.copyWith(color: c.fg)),
      ),
    ]);
  }

  _BC _c(BadgeType t) {
    switch (t) {
      case BadgeType.delivered:
      case BadgeType.ok:
      case BadgeType.available:
        return _BC(AppColors.accent2.withValues(alpha: 0.1), AppColors.accent2.withValues(alpha: 0.3), AppColors.accent2);
      case BadgeType.transit:
      case BadgeType.inUse:
        return _BC(AppColors.accent.withValues(alpha: 0.1), AppColors.accent.withValues(alpha: 0.3), AppColors.accent);
      case BadgeType.pending:
      case BadgeType.low:
      case BadgeType.newCustomer:
        return _BC(AppColors.warn.withValues(alpha: 0.1), AppColors.warn.withValues(alpha: 0.3), AppColors.warn);
      case BadgeType.cancelled:
      case BadgeType.damaged:
        return _BC(AppColors.danger.withValues(alpha: 0.1), AppColors.danger.withValues(alpha: 0.3), AppColors.danger);
      case BadgeType.walkin:
        return _BC(AppColors.surface2, AppColors.border, AppColors.text2);
    }
  }
}
