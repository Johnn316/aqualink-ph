import 'package:flutter_application_1/features/analytics/widgets/monthly_financial_comparison.dart';
import 'package:flutter_application_1/features/expenses/models/expense_model.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';
import 'package:flutter_test/flutter_test.dart';

OrderModel sale(
  String id,
  DateTime created,
  double amount, {
  DateTime? paidAt,
  List<OrderPayment> payments = const [],
  String category = 'Refill',
  bool testData = false,
}) => OrderModel(
  id: id,
  customerId: 'c',
  customerName: 'C',
  customerContact: '',
  address: '',
  quantity: 1,
  amount: amount,
  orderCategory: category,
  type: 'Delivery',
  paymentMethod: 'Cash',
  paymentStatus: 'Paid',
  status: 'Delivered',
  createdAt: created,
  paidAt: paidAt,
  payments: payments,
  isTestData: testData,
);

void main() {
  test('uses LedgerCalc month semantics across December and January', () {
    final points = MonthlyFinancialComparison.build(
      orders: [
        sale('dec', DateTime(2025, 12, 31, 23, 59), 100),
        sale('jan', DateTime(2026, 1, 1), 200),
      ],
      expenses: const [],
      firstMonth: DateTime(2025, 12),
      monthCount: 2,
      now: DateTime(2026, 2, 1),
    );
    expect(points.map((point) => point.totals.sales), [100, 200]);
    expect(points.map((point) => point.shortLabel), ['Dec', 'Jan']);
  });

  test('leap-day records remain in February', () {
    final points = MonthlyFinancialComparison.build(
      orders: [sale('leap', DateTime(2024, 2, 29, 23, 59), 350)],
      expenses: const [],
      firstMonth: DateTime(2024, 2),
      monthCount: 2,
      now: DateTime(2024, 4),
    );
    expect(points[0].totals.sales, 350);
    expect(points[1].totals.sales, 0);
  });

  test('collection stays in payment month rather than order month', () {
    final points = MonthlyFinancialComparison.build(
      orders: [
        sale(
          'debt',
          DateTime(2026, 1, 20),
          250,
          payments: [
            OrderPayment(
              amount: 250,
              method: 'Cash',
              kind: 'payment',
              at: DateTime(2026, 2, 2),
            ),
          ],
        ),
      ],
      expenses: const [],
      firstMonth: DateTime(2026, 1),
      monthCount: 2,
      now: DateTime(2026, 3),
    );
    expect([points[0].totals.sales, points[0].totals.collected], [250, 0]);
    expect([points[1].totals.sales, points[1].totals.collected], [0, 250]);
  });

  test('expenses and net use the same monthly ledger totals', () {
    final points = MonthlyFinancialComparison.build(
      orders: [sale('sale', DateTime(2026, 3, 1), 500)],
      expenses: [
        ExpenseModel(
          amount: 125,
          category: 'Supplies',
          description: '',
          date: DateTime(2026, 3, 2),
          createdBy: 'a',
        ),
      ],
      firstMonth: DateTime(2026, 3),
      monthCount: 1,
      now: DateTime(2026, 4),
    );
    expect(points.single.totals.expenses, 125);
    expect(points.single.totals.net, 375);
  });

  test(
    'current incomplete month is labeled and excluded from interpretation',
    () {
      final points = MonthlyFinancialComparison.build(
        orders: [
          sale('jan', DateTime(2026, 1, 2), 100),
          sale('feb', DateTime(2026, 2, 2), 200),
          sale('mar', DateTime(2026, 3, 2), 1000),
        ],
        expenses: const [],
        firstMonth: DateTime(2026, 1),
        monthCount: 3,
        now: DateTime(2026, 3, 15),
      );
      expect(points.last.shortLabel, 'Mar*');
      final text = MonthlyFinancialComparison.interpretation(points);
      expect(text, contains('Sales rose by \u20B1100 (100%)'));
      expect(text, contains('partial month'));
    },
  );

  test('zero and negligible baselines never produce giant percentages', () {
    final points = MonthlyFinancialComparison.build(
      orders: [
        sale('jan', DateTime(2026, 1, 2), 1),
        sale('feb', DateTime(2026, 2, 2), 1000),
      ],
      expenses: const [],
      firstMonth: DateTime(2026, 1),
      monthCount: 2,
      now: DateTime(2026, 3),
    );
    final text = MonthlyFinancialComparison.interpretation(points);
    expect(text, contains('too small for a useful percentage'));
    expect(text, isNot(contains('99900%')));
  });

  test('empty and one-month histories report insufficient comparison data', () {
    final empty = MonthlyFinancialComparison.build(
      orders: const [],
      expenses: const [],
      firstMonth: DateTime(2026, 1),
      monthCount: 2,
      now: DateTime(2026, 3),
    );
    expect(
      MonthlyFinancialComparison.interpretation(empty),
      startsWith('Not enough complete months'),
    );

    final one = MonthlyFinancialComparison.build(
      orders: [sale('only', DateTime(2026, 2, 1), 100)],
      expenses: const [],
      firstMonth: DateTime(2026, 1),
      monthCount: 2,
      now: DateTime(2026, 3),
    );
    expect(
      MonthlyFinancialComparison.interpretation(one),
      startsWith('Not enough complete months'),
    );
  });

  test('uses the local Manila midnight cutoff for adjacent months', () {
    final beforeMidnight = DateTime.utc(2026, 9, 30, 15, 59).toLocal();
    final atMidnight = DateTime.utc(2026, 9, 30, 16).toLocal();
    expect(beforeMidnight, DateTime(2026, 9, 30, 23, 59));
    expect(atMidnight, DateTime(2026, 10, 1));

    final points = MonthlyFinancialComparison.build(
      orders: [sale('sep', beforeMidnight, 100), sale('oct', atMidnight, 200)],
      expenses: const [],
      firstMonth: DateTime(2026, 9),
      monthCount: 2,
      now: DateTime(2026, 11),
    );
    expect(points.map((point) => point.totals.sales), [100, 200]);
  });
}
