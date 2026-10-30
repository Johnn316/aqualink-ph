import 'package:flutter_application_1/core/analytics/analytics_metrics.dart';
import 'package:flutter_application_1/core/services/ledger_calc.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';
import 'package:flutter_test/flutter_test.dart';

OrderModel order({
  required String id,
  String customer = 'customer',
  double amount = 100,
  int quantity = 2,
  String status = 'Delivered',
  String type = 'Delivery',
  String paymentStatus = 'Paid',
  String? reason,
  DateTime? createdAt,
  DateTime? deliveredAt,
  DateTime? customerConfirmedAt,
  bool historical = false,
  bool reward = false,
  bool testData = false,
  double amountPaid = 0,
  List<OrderPayment> payments = const [],
}) => OrderModel(
  id: id,
  customerId: customer,
  customerName: customer.isEmpty ? 'Walk-in' : 'Customer $customer',
  customerContact: '',
  address: '',
  quantity: quantity,
  amount: amount,
  orderCategory: reward ? 'Reward' : 'Refill',
  isRewardRedemption: reward,
  type: type,
  paymentMethod: 'Cash',
  paymentStatus: status == 'Cancelled' ? 'Unpaid' : paymentStatus,
  status: status,
  cancelReason: reason,
  createdAt: createdAt,
  customerConfirmedAt: customerConfirmedAt,
  statusHistory: deliveredAt == null ? const {} : {'Delivered': deliveredAt},
  isHistorical: historical,
  isTestData: testData,
  amountPaid: amountPaid,
  payments: payments,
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

AnalyticsMetrics calculate(List<OrderModel> orders) =>
    AnalyticsMetrics.calculate(
      periodOrders: orders,
      totals: totals(
        sales: orders
            .where(LedgerCalc.isSale)
            .fold(0, (sum, o) => sum + o.amount),
        orders: orders.where(LedgerCalc.isSale).length,
        gallons: orders
            .where(LedgerCalc.isSale)
            .fold(0, (sum, o) => sum + o.quantity),
      ),
      previousTotals: totals(unpaid: 20),
    );

void main() {
  group('median delivery time', () {
    test('uses Delivered history, reports n, and keeps disclosed extremes', () {
      final start = DateTime.utc(2026, 10, 1, 8);
      final metrics = calculate([
        order(
          id: '30',
          createdAt: start,
          deliveredAt: start.add(const Duration(minutes: 30)),
        ),
        order(
          id: '60',
          createdAt: start,
          deliveredAt: start.add(const Duration(minutes: 60)),
        ),
        order(
          id: '90',
          createdAt: start,
          deliveredAt: start.add(const Duration(minutes: 90)),
        ),
        order(
          id: 'extreme',
          createdAt: start,
          deliveredAt: start.add(const Duration(hours: 30)),
        ),
      ]);

      expect(metrics.medianDeliveryMinutes, 75);
      expect(metrics.deliverySampleSize, 4);
      expect(metrics.deliveryOmittedCount, 0);
      expect(metrics.deliveryExtremeCount, 1);
    });

    test(
      'omits historical, missing, inverted, and confirmation-only records',
      () {
        final start = DateTime.utc(2026, 10, 1, 8);
        final metrics = calculate([
          order(
            id: 'valid',
            createdAt: start,
            deliveredAt: start.add(const Duration(minutes: 45)),
          ),
          order(
            id: 'historical',
            historical: true,
            createdAt: start,
            deliveredAt: start.add(const Duration(minutes: 20)),
          ),
          order(id: 'missing', createdAt: start),
          order(
            id: 'inverted',
            createdAt: start,
            deliveredAt: start.subtract(const Duration(minutes: 1)),
          ),
          order(
            id: 'confirmation',
            createdAt: start,
            customerConfirmedAt: start.add(const Duration(minutes: 10)),
          ),
        ]);

        expect(metrics.medianDeliveryMinutes, 45);
        expect(metrics.deliverySampleSize, 1);
        expect(metrics.deliveryOmittedCount, 4);
      },
    );

    test('shows insufficient data when no valid deliveries exist', () {
      final metrics = calculate([order(id: 'missing')]);
      expect(metrics.medianDeliveryMinutes, isNull);
      expect(metrics.deliverySampleSize, 0);
    });
  });

  test('gallons per identified customer excludes unidentified walk-ins', () {
    final metrics = calculate([
      order(id: 'a1', customer: 'a', quantity: 2),
      order(id: 'a2', customer: 'a', quantity: 3),
      order(id: 'b1', customer: 'b', quantity: 1),
      order(id: 'walk-in', customer: '', type: 'Walk-in', quantity: 20),
      order(id: 'cancelled', customer: 'c', status: 'Cancelled', quantity: 9),
      order(id: 'reward', customer: 'd', reward: true, quantity: 5),
    ]);

    expect(metrics.identifiedCustomerCount, 2);
    expect(metrics.gallonsPerIdentifiedCustomer, 3);
  });

  group('order collection rate', () {
    test(
      'uses full and partial payments associated with the period cohort',
      () {
        final at = DateTime.utc(2026, 10, 2);
        final metrics = calculate([
          order(id: 'paid', amount: 100, createdAt: at),
          order(
            id: 'partial',
            amount: 200,
            paymentStatus: 'Unpaid',
            createdAt: at,
            payments: [
              OrderPayment(amount: 50, method: 'Cash', kind: 'payment', at: at),
            ],
          ),
        ]);

        expect(metrics.cohortChargeAmount, 300);
        expect(metrics.cohortCollectedAmount, 150);
        expect(metrics.orderCollectionRate, 50);
      },
    );

    test('does not mix an older debt collection into the new-order cohort', () {
      final at = DateTime.utc(2026, 10, 2);
      final current = order(
        id: 'current',
        amount: 100,
        paymentStatus: 'Unpaid',
        createdAt: at,
      );
      final metrics = AnalyticsMetrics.calculate(
        periodOrders: [current],
        totals: totals(sales: 100, collected: 500, orders: 1),
        previousTotals: totals(),
      );

      expect(metrics.orderCollectionRate, 0);
      expect(metrics.cohortCollectedAmount, 0);
    });

    test('applies refunds and change adjustments without clamping', () {
      final at = DateTime.utc(2026, 10, 2);
      final metrics = calculate([
        order(
          id: 'adjusted',
          amount: 100,
          paymentStatus: 'Unpaid',
          createdAt: at,
          payments: [
            OrderPayment(amount: 120, method: 'GCash', kind: 'payment', at: at),
            OrderPayment(amount: -20, method: 'GCash', kind: 'change', at: at),
          ],
        ),
        order(
          id: 'refunded',
          amount: 100,
          paymentStatus: 'Unpaid',
          createdAt: at,
          payments: [
            OrderPayment(amount: 100, method: 'Cash', kind: 'payment', at: at),
            OrderPayment(amount: -25, method: 'Cash', kind: 'refund', at: at),
          ],
        ),
      ]);

      expect(metrics.cohortCollectedAmount, 175);
      expect(metrics.orderCollectionRate, 87.5);
      expect(metrics.collectionInconsistentCount, 0);
    });

    test('excludes cancelled orders and discloses inconsistent evidence', () {
      final at = DateTime.utc(2026, 10, 2);
      final metrics = calculate([
        order(id: 'cancelled', amount: 100, status: 'Cancelled', createdAt: at),
        order(
          id: 'over',
          amount: 100,
          paymentStatus: 'Unpaid',
          createdAt: at,
          payments: [
            OrderPayment(amount: 150, method: 'Cash', kind: 'payment', at: at),
          ],
        ),
      ]);

      expect(metrics.orderCollectionRate, isNull);
      expect(metrics.collectionInconsistentCount, 1);
    });

    test('returns no rate when there are no eligible sales', () {
      final metrics = calculate([
        order(id: 'cancelled', status: 'Cancelled'),
        order(id: 'reward', reward: true),
      ]);
      expect(metrics.orderCollectionRate, isNull);
    });
  });

  test('period breakdown excludes cancellations and reward orders', () {
    final breakdown = orderTypeBreakdown([
      order(id: 'd', type: 'Delivery'),
      order(id: 'w', type: 'Walk-in'),
      order(id: 'p', type: 'Pick-up'),
      order(id: 'cancelled', type: 'Delivery', status: 'Cancelled'),
      order(id: 'reward', type: 'Delivery', reward: true),
    ]);
    expect(breakdown.total, 3);
    expect(breakdown.delivery, 1);
    expect(breakdown.walkIn, 1);
    expect(breakdown.pickup, 1);
  });

  test('test-order filtering is explicit and leaves normal orders intact', () {
    final orders = [order(id: 'normal'), order(id: 'test', testData: true)];
    expect(filterAnalyticsOrders(orders, excludeTestOrders: true).length, 1);
    expect(filterAnalyticsOrders(orders, excludeTestOrders: false).length, 2);
  });

  test('peak hours use Asia/Manila order-creation time', () {
    final hourly = hourlyOrdersInManila([
      order(id: 'one', createdAt: DateTime.utc(2026, 10, 1, 0)),
      order(id: 'two', createdAt: DateTime.utc(2026, 10, 1, 0, 30)),
      order(
        id: 'cancelled',
        status: 'Cancelled',
        createdAt: DateTime.utc(2026, 10, 1, 1),
      ),
    ]);
    expect(hourly, {8: 2});
  });

  test('insights are deterministic and limited to three statements', () {
    final start = DateTime.utc(2026, 10, 1, 8);
    final metrics = calculate([
      order(
        id: 'one',
        createdAt: start,
        deliveredAt: start.add(const Duration(minutes: 45)),
      ),
    ]);
    final insights = AnalyticsInsights.generate(metrics);
    expect(insights.length, lessThanOrEqualTo(3));
    expect(insights.join(' '), contains('Median delivery time'));
  });

  test('peak hours are ranked by count then hour', () {
    final ranked = peakHours({8: 4, 9: 7, 10: 7, 11: 1}, count: 3);
    expect(ranked.map((entry) => entry.key), [9, 10, 8]);
    expect(ranked.map((entry) => entry.value), [7, 7, 4]);
  });
}
