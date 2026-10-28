import 'package:flutter_application_1/core/orders/order_debt.dart';
import 'package:flutter_application_1/features/expenses/models/expense_model.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

/// One set of money/volume rules for every screen (Dashboard, Orders,
/// Logbook, Analytics, Expenses, CSV). Pure Dart — no Firestore — so it is
/// unit-tested with one fixture (test/ledger_calc_test.dart).
///
/// Definitions for a range [start, end):
///  • Sales       — orders created in the range that are not Cancelled,
///                  paid or unpaid (unpaid IS a sale, just not collected).
///  • Collected   — money received in the range: not Cancelled, Paid, and
///                  paidAt in the range. Orders born paid without a paidAt
///                  (walk-ins, logbook records) count on their createdAt.
///                  Collected-later orders count on the day they were paid.
///  • Unpaid      — debt among orders created in the range: Unpaid and
///                  handed over (Delivered / Picked Up / Completed).
///  • Pay on delivery — Unpaid orders still in progress (not debt yet).
///  • Expenses    — expenses dated in the range (date, else createdAt).
///  • Net         — Collected − Expenses (cash basis).
///  • Gallons sold — quantity of non-cancelled orders created in the range,
///                  excluding stamp-reward redemptions (given away).
///  • Orders      — non-cancelled orders created in the range.
///
/// Logbook (isHistorical) records: each screen passes [includeHistorical]
/// and shows the matching label ([historyLabel]).
class LedgerCalc {
  LedgerCalc._();

  static const liveOnlyLabel     = 'Live orders only';
  static const withHistoryLabel  = 'Includes logbook history';

  static String historyLabel(bool includeHistorical) =>
      includeHistorical ? withHistoryLabel : liveOnlyLabel;

  static bool _inRange(DateTime? t, DateTime start, DateTime end) =>
      t != null && !t.isBefore(start) && t.isBefore(end);

  /// A sale: not cancelled.
  static bool isSale(OrderModel o) => o.status != 'Cancelled';

  /// When the money for [o] was received, or null if not (yet) collected.
  static DateTime? collectedAt(OrderModel o) {
    if (o.status == 'Cancelled' || o.paymentStatus != 'Paid') return null;
    return o.paidAt ?? o.createdAt;
  }

  /// Sale amount for charts (0 for cancelled orders).
  static double saleAmount(OrderModel o) => isSale(o) ? o.amount : 0;

  static int gallonsOf(OrderModel o) =>
      isSale(o) && !o.isRewardRedemption ? o.quantity : 0;

  static double sumExpenses(Iterable<ExpenseModel> expenses,
      DateTime start, DateTime end) =>
      expenses
          .where((e) => _inRange(e.date, start, end))
          .fold(0.0, (s, e) => s + e.amount);

  /// Totals for [start, end). [orders] may contain orders outside the range
  /// (e.g. ones created earlier and paid inside it) — they count only where
  /// the definitions above say so.
  static LedgerTotals compute({
    required Iterable<OrderModel> orders,
    Iterable<ExpenseModel> expenses = const [],
    required DateTime start,
    required DateTime end,
    required bool includeHistorical,
  }) {
    var sales = 0.0, collected = 0.0, cash = 0.0, gcash = 0.0;
    var unpaid = 0.0, payOnDelivery = 0.0;
    var gallons = 0, count = 0, unpaidCount = 0;
    final seen = <String>{};
    for (final o in orders) {
      if (!includeHistorical && o.isHistorical) continue;
      final id = o.id;
      if (id != null && !seen.add(id)) continue; // merged sources may overlap
      final createdIn = _inRange(o.createdAt, start, end);
      if (createdIn && isSale(o)) {
        sales   += o.amount;
        count   += 1;
        gallons += gallonsOf(o);
        // Unpaid = handed over and not paid. A logbook record marked Unpaid
        // counts here when history is included (it is an unpaid sale), but
        // never as customer debt — balances use isDebt(), which skips them.
        if (o.paymentStatus == 'Unpaid' && kDebtStatuses.contains(o.status)) {
          unpaid += o.amount;
          unpaidCount += 1;
        } else if (isPayOnDelivery(o)) {
          payOnDelivery += o.amount;
        }
      }
      if (_inRange(collectedAt(o), start, end)) {
        collected += o.amount;
        if (o.paymentMethod == 'Cash')  cash  += o.amount;
        if (o.paymentMethod == 'GCash') gcash += o.amount;
      }
    }
    final exp = sumExpenses(expenses, start, end);
    return LedgerTotals(
      sales: sales, collected: collected, collectedCash: cash,
      collectedGCash: gcash, unpaid: unpaid, unpaidCount: unpaidCount,
      payOnDelivery: payOnDelivery, expenses: exp, gallonsSold: gallons,
      orderCount: count, includeHistorical: includeHistorical,
    );
  }

  /// Convenience ranges.
  static (DateTime, DateTime) dayRange(DateTime day) {
    final s = DateTime(day.year, day.month, day.day);
    return (s, DateTime(s.year, s.month, s.day + 1));
  }
  static (DateTime, DateTime) weekRange(DateTime weekStart) {
    final s = DateTime(weekStart.year, weekStart.month, weekStart.day);
    return (s, DateTime(s.year, s.month, s.day + 7));
  }
  static (DateTime, DateTime) monthRange(DateTime month) =>
      (DateTime(month.year, month.month), DateTime(month.year, month.month + 1));
  static (DateTime, DateTime) yearRange(int year) =>
      (DateTime(year), DateTime(year + 1));
}

class LedgerTotals {
  final double sales;
  final double collected;
  final double collectedCash;
  final double collectedGCash;
  final double unpaid;
  final int    unpaidCount;
  final double payOnDelivery;
  final double expenses;
  final int    gallonsSold;
  final int    orderCount;
  final bool   includeHistorical;

  const LedgerTotals({
    required this.sales,
    required this.collected,
    required this.collectedCash,
    required this.collectedGCash,
    required this.unpaid,
    required this.unpaidCount,
    required this.payOnDelivery,
    required this.expenses,
    required this.gallonsSold,
    required this.orderCount,
    required this.includeHistorical,
  });

  /// Collected − Expenses.
  double get net => collected - expenses;

  String get historyLabel => LedgerCalc.historyLabel(includeHistorical);

  Map<String, num> toMap() => {
    'sales': sales, 'collected': collected, 'collectedCash': collectedCash,
    'collectedGCash': collectedGCash, 'unpaid': unpaid, 'unpaidCount': unpaidCount,
    'payOnDelivery': payOnDelivery, 'expenses': expenses, 'net': net,
    'gallonsSold': gallonsSold, 'orderCount': orderCount,
  };
}
