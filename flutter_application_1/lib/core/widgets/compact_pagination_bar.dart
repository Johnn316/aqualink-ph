import 'package:flutter/material.dart';
import '../constants/app_colors.dart';

/// Compact prev / "page / total" / next bar for customer portal screens.
/// Returns [SizedBox.shrink] when [totalPages] ≤ 1.
class CompactPaginationBar extends StatelessWidget {
  final int page;         // 0-based
  final int totalPages;
  final ValueChanged<int> onPageChange;

  const CompactPaginationBar({
    super.key,
    required this.page,
    required this.totalPages,
    required this.onPageChange,
  });

  @override
  Widget build(BuildContext context) {
    if (totalPages <= 1) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        _Btn(
          icon: Icons.chevron_left_rounded,
          enabled: page > 0,
          onTap: page > 0 ? () => onPageChange(page - 1) : null,
        ),
        const SizedBox(width: 16),
        Text(
          '${page + 1} / $totalPages',
          style: TextStyle(
            fontSize: 12,
            color: AppColors.text2,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(width: 16),
        _Btn(
          icon: Icons.chevron_right_rounded,
          enabled: page < totalPages - 1,
          onTap: page < totalPages - 1 ? () => onPageChange(page + 1) : null,
        ),
      ]),
    );
  }
}

class _Btn extends StatelessWidget {
  final IconData icon;
  final bool enabled;
  final VoidCallback? onTap;
  const _Btn({required this.icon, required this.enabled, this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 32, height: 32,
        decoration: BoxDecoration(
          color: enabled ? AppColors.surface : AppColors.surface2,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Icon(icon, size: 18,
            color: enabled ? AppColors.text2 : AppColors.border),
      ),
    );
  }
}
