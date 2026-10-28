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
///  • Collected   — money that moved in the range, on the day it moved:
///                  every dated entry in order.payments (payments, partial
///                  payments, GCash change handed back and refunds — the
///                  last two negative). Orders without payment entries
///                  (older data, walk-ins, logbook records) count their full
///                  amount on paidAt, else createdAt, when Paid and not
///                  Cancelled. Collected-later money counts on the day paid.
///  • Unpaid      — what is still owed (amount − partial payments) on
///                  orders created in the range that are Unpaid and handed
///                  over (Delivered / Picked Up / Completed).
///  • Pay on delivery — Unpaid orders still in progress (not debt yet).
///  • Refunds / Change given — the negative entries above, shown on their own.
///  • Rewards redeemed — stamp reward orders created in the range; never part
///                  of Sales, Orders or Gallons sold.
///  • Expenses    — expenses dated in the range (date, else createdAt).
///  • Net         — Collected − Expenses (cash basis).
///  • Gallons sold — quantity of non-cancelled orders created in the range,
///                  excluding stamp-reward redemptions (given away).
///  • Orders      — non-cancelled, non-reward orders created in the range.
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

  /// A sale: not cancelled and not a free stamp reward.
  static bool isSale(OrderModel o) => o.status != 'Cancelled' && !o.isReward;

  /// When the money for [o] was received, or null if not (yet) collected.
  static DateTime? collectedAt(OrderModel o) {
    if (o.status == 'Cancelled' || o.paymentStatus != 'Paid') return null;
    return o.paidAt ?? o.createdAt;
  }

  /// Sale amount for charts (0 for cancelled orders).
  static double saleAmount(OrderModel o) => isSale(o) ? o.amount : 0;

  static int gallonsOf(OrderModel o) => isSale(o) ? o.quantity : 0;

  /// Dated money movements for [o]. Orders written before payments[] existed
  /// get one implicit full payment (on paidAt, else createdAt) when Paid and
  /// not cancelled — or when a refund was recorded against them.
  static List<OrderPayment> movementsOf(OrderModel o) {
    final hasPayment = o.payments.any((p) => p.kind == 'payment');
    final hasRefund  = o.payments.any((p) => p.kind == 'refund');
    // A cancelled paid order still received the money (counted on its paid
    // day) when a refund is pending or recorded; the refund is its own
    // negative movement on the refund day.
    final implicitPaid = !hasPayment && o.paymentStatus == 'Paid' &&
        (o.status != 'Cancelled' || hasRefund || o.refundStatus != null);
    return [
      if (implicitPaid)
        OrderPayment(amount: o.amount, method: o.paymentMethod,
            kind: 'payment', at: o.paidAt ?? o.createdAt),
      ...o.payments,
    ];
  }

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
    var unpaid = 0.0, payOnDelivery = 0.0, refunds = 0.0, changeGiven = 0.0;
    var gallons = 0, count = 0, unpaidCount = 0, rewards = 0;
    final seen = <String>{};
    for (final o in orders) {
      if (!includeHistorical && o.isHistorical) continue;
      final id = o.id;
      if (id != null && !seen.add(id)) continue; // merged sources may overlap
      final createdIn = _inRange(o.createdAt, start, end);
      if (createdIn && o.isReward && o.status != 'Cancelled') rewards += 1;
      if (createdIn && isSale(o)) {
        sales   += o.amount;
        count   += 1;
        gallons += gallonsOf(o);
        // Unpaid = handed over and not (fully) paid. A logbook record marked
        // Unpaid counts here when history is included (it is an unpaid sale),
        // but never as customer debt — balances use isDebt(), which skips them.
        if (o.paymentStatus == 'Unpaid' && kDebtStatuses.contains(o.status)) {
          unpaid += o.balanceDue;
          unpaidCount += 1;
        } else if (isPayOnDelivery(o)) {
          payOnDelivery += o.balanceDue;
        }
      }
      for (final m in movementsOf(o)) {
        if (!_inRange(m.at, start, end)) continue;
        collected += m.amount;
        if (m.method == 'Cash')  cash  += m.amount;
        if (m.method == 'GCash') gcash += m.amount;
        if (m.kind == 'refund') refunds     += -m.amount;
        if (m.kind == 'change') changeGiven += -m.amount;
      }
    }
    final exp = sumExpenses(expenses, start, end);
    return LedgerTotals(
      sales: sales, collected: collected, collectedCash: cash,
      collectedGCash: gcash, unpaid: unpaid, unpaidCount: unpaidCount,
      payOnDelivery: payOnDelivery, expenses: exp, gallonsSold: gallons,
      orderCount: count, includeHistorical: includeHistorical,
      rewardsRedeemed: rewards, refunds: refunds, changeGiven: changeGiven,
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
  final int    rewardsRedeemed;
  final double refunds;      // money returned (positive number)
  final double changeGiven;  // GCash overpayment change handed back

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
    this.rewardsRedeemed = 0,
    this.refunds = 0,
    this.changeGiven = 0,
  });

  /// Collected − Expenses.
  double get net => collected - expenses;

  String get historyLabel => LedgerCalc.historyLabel(includeHistorical);

  Map<String, num> toMap() => {
    'sales': sales, 'collected': collected, 'collectedCash': collectedCash,
    'collectedGCash': collectedGCash, 'unpaid': unpaid, 'unpaidCount': unpaidCount,
    'payOnDelivery': payOnDelivery, 'expenses': expenses, 'net': net,
    'gallonsSold': gallonsSold, 'orderCount': orderCount,
    'rewardsRedeemed': rewardsRedeemed, 'refunds': refunds, 'changeGiven': changeGiven,
  };
}
