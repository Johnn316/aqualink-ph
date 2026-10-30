import 'package:flutter_application_1/core/services/ledger_calc.dart';
import 'package:flutter_application_1/features/expenses/models/expense_model.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

class MonthlyFinancialPoint {
  final DateTime month;
  final LedgerTotals totals;
  final bool isPartial;
  final bool hasEvidence;

  const MonthlyFinancialPoint({
    required this.month,
    required this.totals,
    required this.isPartial,
    required this.hasEvidence,
  });

  String get shortLabel {
    const names = [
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
    return '${names[month.month - 1]}${isPartial ? '*' : ''}';
  }
}

class MonthlyFinancialComparison {
  const MonthlyFinancialComparison._();

  static List<MonthlyFinancialPoint> build({
    required Iterable<OrderModel> orders,
    required Iterable<ExpenseModel> expenses,
    required DateTime firstMonth,
    required int monthCount,
    required DateTime now,
  }) {
    return List.generate(monthCount, (index) {
      final month = DateTime(firstMonth.year, firstMonth.month + index);
      final (start, end) = LedgerCalc.monthRange(month);
      final totals = LedgerCalc.compute(
        orders: orders,
        expenses: expenses,
        start: start,
        end: end,
        includeHistorical: true,
      );
      final isCurrent = month.year == now.year && month.month == now.month;
      final hasEvidence =
          totals.sales != 0 ||
          totals.collected != 0 ||
          totals.expenses != 0 ||
          totals.unpaid != 0 ||
          totals.orderCount != 0 ||
          totals.rewardsRedeemed != 0;
      return MonthlyFinancialPoint(
        month: month,
        totals: totals,
        isPartial: isCurrent,
        hasEvidence: hasEvidence,
      );
    });
  }

  static String interpretation(List<MonthlyFinancialPoint> points) {
    final complete = points
        .where((point) => !point.isPartial && point.hasEvidence)
        .toList();
    if (complete.length < 2) {
      return 'Not enough complete months with recorded activity for a '
          'month-on-month comparison.';
    }
    final previous = complete[complete.length - 2];
    final current = complete.last;
    final partialShown = points.any((point) => point.isPartial);
    return '${_change('Sales', previous.totals.sales, current.totals.sales)} '
        '${_change('Collected', previous.totals.collected, current.totals.collected)} '
        '${_change('Expenses', previous.totals.expenses, current.totals.expenses)}'
        '${partialShown ? ' The current partial month is shown but excluded from this comparison.' : ''}';
  }

  static String _change(String label, double previous, double current) {
    final delta = current - previous;
    if (delta.abs() < 0.005) return '$label was unchanged.';
    final direction = delta > 0 ? 'rose' : 'fell';
    final amount = delta.abs().toStringAsFixed(0);
    final negligibleBaseline =
        previous.abs() < 100 ||
        (current.abs() > 0 && previous.abs() < current.abs() * 0.05);
    if (previous == 0 || negligibleBaseline) {
      return '$label $direction by \u20B1$amount; the prior baseline was too small '
          'for a useful percentage.';
    }
    final percent = (delta.abs() / previous.abs() * 100).round();
    return '$label $direction by \u20B1$amount ($percent%).';
  }
}
