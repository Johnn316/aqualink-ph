import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';

/// Shared pagination bar used across all data tables in the admin/staff portal.
///
/// Desktop layout:
///   [Showing X–Y of Z records]   [« ‹ 1 2 3 … 22 › »]  [25 ▾]
///
/// Phone (<600 px) layout:
///   [‹ Prev]   [Page 3 of 22]   [Next ›]
///
/// Rows-per-page options: 25, 50, 100 (default 25).
/// Caller must reset [currentPage] to 1 whenever the data set changes
/// (tab switch, filter, search).
class PaginationBar extends StatelessWidget {
  const PaginationBar({
    super.key,
    required this.currentPage,    // 1-based
    required this.totalItems,
    required this.pageSize,
    required this.onPageChanged,  // called with new 1-based page
    required this.onPageSizeChanged,
    this.pageSizeOptions = const [25, 50, 100],
    this.label = 'records',
  });

  final int    currentPage;
  final int    totalItems;
  final int    pageSize;
  final void Function(int page)     onPageChanged;
  final void Function(int pageSize) onPageSizeChanged;
  final List<int> pageSizeOptions;
  /// Word shown in "Showing X–Y of Z <label>" e.g. "records", "orders".
  final String label;

  int get _totalPages => totalItems == 0 ? 1 : (totalItems / pageSize).ceil();

  int get _firstItem => totalItems == 0 ? 0 : (currentPage - 1) * pageSize + 1;
  int get _lastItem  => totalItems == 0 ? 0 : (currentPage * pageSize).clamp(0, totalItems);

  @override
  Widget build(BuildContext context) {
    final isPhone = MediaQuery.sizeOf(context).width < 600;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: isPhone ? _phoneBar() : _desktopBar(),
    );
  }

  // ── Phone ──────────────────────────────────────────────────────────────────

  Widget _phoneBar() {
    return Row(children: [
      _navBtn(Icons.chevron_left, 'Prev',
          currentPage > 1 ? () => onPageChanged(currentPage - 1) : null),
      Expanded(
        child: Center(
          child: Text(
            'Page $currentPage of $_totalPages',
            style: AppTextStyles.bodySmall.copyWith(color: AppColors.text),
          ),
        ),
      ),
      _navBtn(Icons.chevron_right, 'Next',
          currentPage < _totalPages ? () => onPageChanged(currentPage + 1) : null,
          trailing: true),
    ]);
  }

  Widget _navBtn(IconData icon, String text, VoidCallback? onTap,
      {bool trailing = false}) {
    final active  = onTap != null;
    final color   = active ? AppColors.accent : AppColors.muted;
    final content = trailing
        ? Row(mainAxisSize: MainAxisSize.min, children: [
            Text(text, style: TextStyle(fontSize: 13, color: color, fontWeight: FontWeight.w500)),
            const SizedBox(width: 2),
            Icon(icon, size: 18, color: color),
          ])
        : Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 2),
            Text(text, style: TextStyle(fontSize: 13, color: color, fontWeight: FontWeight.w500)),
          ]);
    return SizedBox(
      height: 44,
      child: TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          foregroundColor: color,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          minimumSize: const Size(44, 44),
          tapTargetSize: MaterialTapTargetSize.padded,
        ),
        child: content,
      ),
    );
  }

  // ── Desktop ────────────────────────────────────────────────────────────────

  Widget _desktopBar() {
    return Row(children: [
      // "Showing X–Y of Z records"
      Text(
        totalItems == 0
            ? 'No $label'
            : 'Showing $_firstItem–$_lastItem of $totalItems $label',
        style: AppTextStyles.bodySmall,
      ),
      const Spacer(),
      // Page buttons
      _pageButtons(),
      const SizedBox(width: 16),
      // Rows-per-page selector
      _pageSizeDropdown(),
    ]);
  }

  Widget _pageButtons() {
    final pages = _buildPageList(_totalPages, currentPage);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _iconBtn(Icons.first_page, currentPage > 1, () => onPageChanged(1)),
        _iconBtn(Icons.chevron_left, currentPage > 1,
            () => onPageChanged(currentPage - 1)),
        ...pages.map((p) {
          if (p == null) return _ellipsis();
          return _pageNumBtn(p, p == currentPage);
        }),
        _iconBtn(Icons.chevron_right, currentPage < _totalPages,
            () => onPageChanged(currentPage + 1)),
        _iconBtn(Icons.last_page, currentPage < _totalPages,
            () => onPageChanged(_totalPages)),
      ],
    );
  }

  Widget _iconBtn(IconData icon, bool enabled, VoidCallback onTap) {
    return SizedBox(
      width: 32, height: 32,
      child: IconButton(
        icon: Icon(icon, size: 16),
        color: enabled ? AppColors.text2 : AppColors.muted.withValues(alpha: 0.4),
        onPressed: enabled ? onTap : null,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
        splashRadius: 16,
      ),
    );
  }

  Widget _pageNumBtn(int page, bool active) {
    return SizedBox(
      width: 32, height: 32,
      child: TextButton(
        onPressed: active ? null : () => onPageChanged(page),
        style: TextButton.styleFrom(
          foregroundColor: active ? AppColors.onAccent : AppColors.text2,
          backgroundColor: active ? AppColors.accent : Colors.transparent,
          padding: EdgeInsets.zero,
          minimumSize: const Size(32, 32),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(6)),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Text('$page',
            style: TextStyle(
                fontSize: 12,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? AppColors.onAccent : AppColors.text2)),
      ),
    );
  }

  Widget _ellipsis() {
    return SizedBox(
      width: 24, height: 32,
      child: Center(
        child: Text('…',
            style: TextStyle(fontSize: 12, color: AppColors.muted)),
      ),
    );
  }

  Widget _pageSizeDropdown() {
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: pageSize,
          isDense: true,
          dropdownColor: AppColors.surface2,
          icon: Icon(Icons.arrow_drop_down, size: 16, color: AppColors.muted),
          style: AppTextStyles.bodySmall.copyWith(color: AppColors.text),
          onChanged: (v) { if (v != null) onPageSizeChanged(v); },
          items: pageSizeOptions.map((n) => DropdownMenuItem(
            value: n,
            child: Text('$n / page'),
          )).toList(),
        ),
      ),
    );
  }

  // ── Page list builder ──────────────────────────────────────────────────────
  // Returns a list of page numbers with nulls for ellipsis.
  // Always shows: first, last, current ± 1 window, with ellipsis gaps.
  static List<int?> _buildPageList(int total, int current) {
    if (total <= 7) return List.generate(total, (i) => i + 1);

    final pages = <int?>{};
    pages.add(1);
    pages.add(total);
    for (int p = (current - 1).clamp(1, total);
         p <= (current + 1).clamp(1, total);
         p++) {
      pages.add(p);
    }

    final sorted = pages.whereType<int>().toList()..sort();
    final result = <int?>[];
    int? prev;
    for (final p in sorted) {
      if (prev != null && p - prev > 1) result.add(null); // ellipsis
      result.add(p);
      prev = p;
    }
    return result;
  }
}
