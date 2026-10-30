import 'package:flutter/material.dart';

class AnalyticsExplanations {
  const AnalyticsExplanations._();

  static const financial =
      'Sales is eligible order value. Collected is dated net payment '
      'movement. Net cash result is Collected minus Expenses.';

  static String performance(String periodLabel, {required bool dayView}) =>
      dayView
          ? 'Hourly order activity for $periodLabel using the existing Day '
              'view. Financial totals still follow the selected date.'
          : 'Sales and Collected follow the active $periodLabel filter. '
              'The chart uses the existing period buckets.';

  static const outstanding =
      'Remaining eligible debt on orders created in the selected period. '
      'This may differ from all-time customer balances.';

  static String product(double refillSales, double newGallonSales) {
    if (refillSales == 0 && newGallonSales == 0) {
      return 'No eligible product sales value is available for this period.';
    }
    if (refillSales == newGallonSales) {
      return 'Refill and New Gallon contribute the same sales value this period.';
    }
    final leader = refillSales > newGallonSales ? 'Refill' : 'New Gallon';
    return '$leader contributes more sales value this period. '
        'This compares sales value, not profitability.';
  }

  static const forecast =
      'WMA estimates future sales from qualifying historical monthly records. '
      'MAPE and backtest accuracy describe past fit, not a guarantee.';
}

class AnalyticsSectionIntro extends StatelessWidget {
  final String title;
  final String explanation;

  const AnalyticsSectionIntro({
    super.key,
    required this.title,
    required this.explanation,
  });

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700)),
        const SizedBox(height: 3),
        Text(explanation, style: textTheme.bodySmall?.copyWith(height: 1.4)),
      ],
    );
  }
}
