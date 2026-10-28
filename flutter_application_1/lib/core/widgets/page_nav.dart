import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/paging/paged_query.dart';
import 'package:flutter_application_1/core/utils/errors.dart';

/// "Showing 11–20 of 312" + First / Prev / Next / Last for a [PagedQuery].
class PageNav extends StatelessWidget {
  const PageNav({super.key, required this.pager, this.label = 'records'});
  final PagedQuery<dynamic> pager;
  final String label;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: pager,
      builder: (context, _) {
        final p = pager;
        final info = p.total == 0
            ? 'No $label'
            : 'Showing ${p.firstIndex}–${p.lastIndex} of ${p.total} $label';
        Widget btn(IconData icon, String tip, VoidCallback? onTap) => Tooltip(
              message: tip,
              child: SizedBox(
                width: 44, height: 44,
                child: IconButton(
                  onPressed: p.loading ? null : onTap,
                  icon: Icon(icon, size: 20),
                  color: AppColors.text2,
                  disabledColor: AppColors.border,
                ),
              ),
            );
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: AppColors.surface,
            border: Border(top: BorderSide(color: AppColors.border)),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 4,
            spacing: 12,
            children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                if (p.loading) ...[
                  const SizedBox(width: 14, height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 8),
                ],
                Flexible(child: Text(
                    p.error != null ? friendlyError(p.error!) : info,
                    style: AppTextStyles.bodySmall.copyWith(
                        color: p.error != null ? AppColors.danger : AppColors.muted))),
              ]),
              Row(mainAxisSize: MainAxisSize.min, children: [
                btn(Icons.first_page, 'First page', p.hasPrev ? p.first : null),
                btn(Icons.chevron_left, 'Previous page', p.hasPrev ? p.prev : null),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text('${p.page + 1} / ${p.pageCount}',
                      style: AppTextStyles.labelMd.copyWith(color: AppColors.text2)),
                ),
                btn(Icons.chevron_right, 'Next page', p.hasNext ? p.next : null),
                btn(Icons.last_page, 'Last page', p.hasNext ? p.last : null),
              ]),
            ],
          ),
        );
      },
    );
  }
}

/// Placeholder rows while a page loads.
class PageSkeleton extends StatelessWidget {
  const PageSkeleton({super.key, this.rows = 5, this.rowHeight = 64});
  final int rows;
  final double rowHeight;

  @override
  Widget build(BuildContext context) => Column(children: [
        for (var i = 0; i < rows; i++)
          Container(
            height: rowHeight,
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(10),
            ),
          ),
      ]);
}
