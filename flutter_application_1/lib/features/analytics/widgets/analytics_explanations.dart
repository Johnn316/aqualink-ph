import 'package:flutter/material.dart';

class AnalyticsExplanations {
  const AnalyticsExplanations._();

  static String financial({
    required double sales,
    required double collected,
    required double expenses,
    required double net,
  }) {
    final definition =
        'Sales is eligible order value; Collected is dated net '
        'payment movement; Net cash result is Collected minus Expenses.';
    if (sales == 0 && collected == 0 && expenses == 0) {
      return '$definition No recorded financial activity appears in this period.';
    }
    if (collected > sales) {
      return '$definition Collected exceeds Sales, so payments from older '
          'orders may contribute; examine the dated payment movements.';
    }
    if (collected < sales) {
      return '$definition Not all selected-period sales value was collected '
          'in the same period; examine eligible outstanding orders.';
    }
    if (net < 0) {
      return '$definition Recorded Expenses exceeded Collected in this period.';
    }
    return '$definition Sales and Collected are equal for this period.';
  }

  static String performance(String periodLabel, {required bool dayView}) =>
      dayView
      ? 'Hourly order activity for $periodLabel using the existing Day '
            'view. Financial totals still follow the selected date.'
      : 'Sales and Collected follow the active $periodLabel filter. '
            'The chart uses the existing period buckets.';

  static String outstanding(double amount) => amount > 0
      ? '\u20B1${amount.toStringAsFixed(0)} remains on eligible orders created in '
            'the selected period. Review those unpaid orders; this may differ '
            'from all-time customer or household balances.'
      : 'No eligible handed-over debt remains in the selected order cohort. '
            'This does not describe every all-time customer balance.';

  static String product(double refillSales, double newGallonSales) {
    if (refillSales == 0 && newGallonSales == 0) {
      return 'No eligible product sales value is available for this period.';
    }
    if (refillSales == newGallonSales) {
      return 'Refill and New Gallon contribute the same sales value: 50% each '
          'of eligible recorded sales this period. This is not a profitability '
          'comparison.';
    }
    final leader = refillSales > newGallonSales ? 'Refill' : 'New Gallon';
    final total = refillSales + newGallonSales;
    final leaderShare =
        (leader == 'Refill' ? refillSales : newGallonSales) / total * 100;
    return '$leader contributes ${leaderShare.toStringAsFixed(0)}% of eligible '
        'recorded sales value this period. '
        'This compares sales value, not profitability.';
  }

  static String forecast({required bool hasData, required int sampleCount}) =>
      hasData
      ? 'WMA estimates future sales from qualifying historical monthly '
            'records. The historical backtest has $sampleCount qualifying '
            'sample${sampleCount == 1 ? '' : 's'}; accuracy is not a guarantee.'
      : 'The WMA sample requirement was not met. More qualifying completed '
            'months are needed before management should use an estimate.';

  static String forecastMonthLabel(DateTime now) {
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    final target = DateTime(now.year, now.month + 1);
    return '${months[target.month - 1]} ${target.year}';
  }

  static const forecastRangeCaveat =
      'This range is an uncertainty estimate, not a guaranteed minimum or maximum.';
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
        Text(
          title,
          style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 3),
        Text(explanation, style: textTheme.bodySmall?.copyWith(height: 1.4)),
      ],
    );
  }
}
