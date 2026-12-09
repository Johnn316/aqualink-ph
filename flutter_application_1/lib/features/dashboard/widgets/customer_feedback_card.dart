import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/widgets/wf_card.dart';
import 'package:flutter_application_1/features/dashboard/widgets/customer_feedback_summary.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

class CustomerFeedbackCard extends StatelessWidget {
  const CustomerFeedbackCard({
    super.key,
    required this.orders,
    this.isLoading = false,
    this.errorMessage,
  });

  final List<OrderModel> orders;
  final bool isLoading;
  final String? errorMessage;

  @override
  Widget build(BuildContext context) {
    return WfCard(title: 'Customer Feedback', child: _content());
  }

  Widget _content() {
    if (isLoading) {
      return const SizedBox(
        height: 88,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (errorMessage != null) {
      return _message(
        Icons.cloud_off_outlined,
        'Could not load customer feedback.',
        errorMessage!,
      );
    }

    final summary = CustomerFeedbackSummary.fromOrders(orders);
    if (summary.totalRatings == 0) {
      return _message(
        Icons.rate_review_outlined,
        'No customer feedback yet.',
        'Ratings and comments will appear after customers submit them.',
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final overview = _overview(summary);
        final recent = _recentFeedback(summary.recent);
        if (constraints.maxWidth < 700) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              overview,
              const SizedBox(height: 14),
              Divider(color: AppColors.border, height: 1),
              const SizedBox(height: 12),
              recent,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 190, child: overview),
            const SizedBox(width: 20),
            Container(width: 1, height: 116, color: AppColors.border),
            const SizedBox(width: 20),
            Expanded(child: recent),
          ],
        );
      },
    );
  }

  Widget _overview(CustomerFeedbackSummary summary) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            summary.averageRating.toStringAsFixed(1),
            style: TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w800,
              color: AppColors.text,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 5, left: 5),
            child: Text('/ 5', style: AppTextStyles.bodySmall),
          ),
        ],
      ),
      const SizedBox(height: 2),
      _stars(summary.averageRating.round(), size: 18),
      const SizedBox(height: 7),
      Text(
        '${summary.totalRatings} eligible '
        '${summary.totalRatings == 1 ? 'rating' : 'ratings'}',
        style: AppTextStyles.bodySmall,
      ),
    ],
  );

  Widget _recentFeedback(List<CustomerFeedbackEntry> entries) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Recent feedback', style: AppTextStyles.labelMd),
      const SizedBox(height: 8),
      for (var index = 0; index < entries.length; index++) ...[
        if (index > 0) const SizedBox(height: 9),
        _feedbackRow(entries[index]),
      ],
    ],
  );

  Widget _feedbackRow(CustomerFeedbackEntry entry) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      CircleAvatar(
        radius: 15,
        backgroundColor: AppColors.accent.withValues(alpha: 0.1),
        child: Text(
          entry.customerName.characters.first.toUpperCase(),
          style: TextStyle(
            color: AppColors.accent,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      const SizedBox(width: 9),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    entry.customerName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.labelMd,
                  ),
                ),
                const SizedBox(width: 7),
                Text(_formatDate(entry.createdAt), style: AppTextStyles.micro),
              ],
            ),
            const SizedBox(height: 2),
            _stars(entry.rating, size: 13),
            const SizedBox(height: 2),
            Text(
              entry.comment.isEmpty ? 'Rating only' : entry.comment,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.bodySmall,
            ),
          ],
        ),
      ),
    ],
  );

  Widget _stars(int rating, {required double size}) => Row(
    mainAxisSize: MainAxisSize.min,
    children: List.generate(
      5,
      (index) => Icon(
        index < rating ? Icons.star_rounded : Icons.star_outline_rounded,
        size: size,
        color: index < rating ? AppColors.warn : AppColors.border,
      ),
    ),
  );

  Widget _message(IconData icon, String title, String detail) => SizedBox(
    width: double.infinity,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Column(
        children: [
          Icon(icon, color: AppColors.muted, size: 28),
          const SizedBox(height: 7),
          Text(title, style: AppTextStyles.labelMd),
          const SizedBox(height: 3),
          Text(
            detail,
            textAlign: TextAlign.center,
            style: AppTextStyles.bodySmall,
          ),
        ],
      ),
    ),
  );

  String _formatDate(DateTime? date) {
    if (date == null) return 'Date unavailable';
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${months[date.month - 1]} ${date.day}';
  }
}
