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
