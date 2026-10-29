import 'package:flutter_application_1/core/analytics/analytics_metrics.dart';
import 'package:flutter_application_1/core/services/ledger_calc.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';
import 'package:flutter_test/flutter_test.dart';

OrderModel order({
  required String id,
  required String customer,
  double amount = 100,
  int quantity = 2,
  String status = 'Delivered',
  String? reason,
  DateTime? createdAt,
  DateTime? deliveredAt,
}) => OrderModel(
  id: id,
  customerId: customer,
  customerName: 'Customer $customer',
  customerContact: '',
  address: '',
  quantity: quantity,
  amount: amount,
  type: 'Delivery',
  paymentMethod: 'Cash',
  paymentStatus: status == 'Cancelled' ? 'Unpaid' : 'Paid',
  status: status,
  cancelReason: reason,
  createdAt: createdAt,
  statusHistory: deliveredAt == null ? const {} : {'Delivered': deliveredAt},
);

LedgerTotals totals({
  double sales = 300,
  double collected = 240,
  double unpaid = 60,
  int orders = 3,
  int gallons = 6,
  int rewards = 1,
}) => LedgerTotals(
  sales: sales,
  collected: collected,
  collectedCash: collected,
  collectedGCash: 0,
  unpaid: unpaid,
  unpaidCount: unpaid > 0 ? 1 : 0,
  payOnDelivery: 0,
  expenses: 0,
  gallonsSold: gallons,
  orderCount: orders,
  includeHistorical: true,
  rewardsRedeemed: rewards,
);

void main() {
  test('calculates operational KPIs and top customers consistently', () {
    final start = DateTime(2026, 10, 1, 8);
    final metrics = AnalyticsMetrics.calculate(
      periodOrders: [
        order(
          id: '1',
          customer: 'a',
          amount: 200,
          createdAt: start,
          deliveredAt: start.add(const Duration(minutes: 90)),
        ),
        order(
          id: '2',
          customer: 'a',
          createdAt: start,
          deliveredAt: start.add(const Duration(minutes: 30)),
        ),
        order(id: '3', customer: 'b'),
        order(
          id: '4',
          customer: 'c',
          status: 'Cancelled',
          reason: 'Customer unreachable',
        ),
      ],
      totals: totals(),
      previousTotals: totals(unpaid: 20),
    );

    expect(metrics.averageOrderValue, 100);
    expect(metrics.repeatRate, 50);
    expect(metrics.cancellationRate, 25);
    expect(metrics.topCancellationReasons, {'Customer unreachable': 1});
    expect(metrics.averageDeliveryMinutes, 60);
    expect(metrics.gallonsPerCustomer, 3);
    expect(metrics.collectionRate, 80);
    expect(metrics.outstandingChange, 40);
    expect(metrics.topCustomers.first.name, 'Customer a');
    expect(metrics.topCustomers.first.sales, 300);
  });

  test('insight generator returns deterministic 3 to 5 sentence summary', () {
    final metrics = AnalyticsMetrics.calculate(
      periodOrders: [order(id: '1', customer: 'a')],
      totals: totals(orders: 1, sales: 100, collected: 100, unpaid: 0),
      previousTotals: totals(unpaid: 0),
    );
    final insights = AnalyticsInsights.generate(metrics);

    expect(insights.length, inInclusiveRange(3, 5));
    expect(insights.join(' '), contains('Average order value'));
    expect(AnalyticsInsights.short(metrics), isNotEmpty);
  });

  test('peak hours are ranked by count then hour', () {
    final ranked = peakHours({8: 4, 9: 7, 10: 7, 11: 1}, count: 3);
    expect(ranked.map((entry) => entry.key), [9, 10, 8]);
    expect(ranked.map((entry) => entry.value), [7, 7, 4]);
  });
}
