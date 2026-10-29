import 'package:flutter_application_1/features/orders/models/order_model.dart';

/// Statuses where the order has been handed over, so an unpaid one is debt.
const kDebtStatuses = ['Delivered', 'Picked Up', 'Completed'];

/// Debt ("utang") = a live (non-logbook) order, paymentStatus 'Unpaid', in a
/// handed-over status. Mirrors isDebtOrder() in functions/src/index.ts, which
/// maintains customers/households unpaidCount + unpaidBalance.
bool isDebt(OrderModel o) =>
    !o.isHistorical &&
    o.paymentStatus == 'Unpaid' &&
    kDebtStatuses.contains(o.status);

/// Read-only customer debt totals derived from the same handed-over order rule
/// used by the unpaid-balance Cloud Function.
class DebtSummary {
  const DebtSummary({
    required this.orderTotal,
    required this.confirmedPayments,
    required this.remaining,
    required this.orderCount,
  });

  final double orderTotal;
  final double confirmedPayments;
  final double remaining;
  final int orderCount;

  static DebtSummary fromOrders(Iterable<OrderModel> orders) {
    final seenIds = <String>{};
    var orderTotal = 0.0;
    var confirmedPayments = 0.0;
    var remaining = 0.0;
    var orderCount = 0;

    for (final order in orders) {
      final id = order.id;
      if (id != null && !seenIds.add(id)) continue;
      if (!isDebt(order)) continue;
      orderTotal += order.amount;
      confirmedPayments += order.amountPaid.clamp(0, order.amount).toDouble();
      remaining += order.balanceDue;
      orderCount++;
    }

    return DebtSummary(
      orderTotal: orderTotal,
      confirmedPayments: confirmedPayments,
      remaining: remaining,
      orderCount: orderCount,
    );
  }
}

/// Unpaid but still in progress — the customer pays on hand-over. Not debt.
bool isPayOnDelivery(OrderModel o) =>
    o.paymentStatus == 'Unpaid' &&
    o.status != 'Cancelled' &&
    !kDebtStatuses.contains(o.status);

/// Short payment label for badges: Paid / Pay on delivery / Unpaid.
String paymentLabel(OrderModel o) {
  if (o.paymentStatus == 'Paid') return 'Paid';
  if (o.amountPaid > 0 && o.status != 'Cancelled') return 'Partly paid';
  if (isPayOnDelivery(o)) return 'Pay on delivery';
  if (o.status == 'Cancelled') return 'Not charged';
  return 'Unpaid';
}
