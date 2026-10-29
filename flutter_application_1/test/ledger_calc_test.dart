import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter_application_1/core/orders/order_debt.dart';
import 'package:flutter_application_1/core/services/ledger_calc.dart';
import 'package:flutter_application_1/features/expenses/models/expense_model.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// One fixture, every order shape. Hand-computed expectations below are the
/// numbers every screen must show for the same range (Dashboard → day,
/// live only; Analytics Day/Week/Month and Logbook → with logbook history;
/// Expenses → expenses; CSV summary → the same LedgerTotals).
DateTime d(int month, int day, [int hour = 9]) => DateTime(2026, month, day, hour);

OrderModel order(String id, {
  required String status, required String pay, required double amount,
  required int qty, required DateTime created, DateTime? paidAt,
  String method = 'Cash', String type = 'Delivery', String category = 'Refill',
  bool historical = false, bool reward = false, String customerId = 'cust-1',
  bool collectedLater = false,
}) => OrderModel(
  id: id, customerId: customerId, customerName: 'C', customerContact: '',
  address: '', quantity: qty, amount: amount, orderCategory: category,
  type: type, paymentMethod: method, paymentStatus: pay, status: status,
  createdAt: created, paidAt: paidAt, isHistorical: historical,
  isRewardRedemption: reward, collectedLater: collectedLater,
);

final fixture = <OrderModel>[
  // o1 New Gallon delivered, paid cash on the day.
  order('o1', status: 'Delivered', pay: 'Paid', amount: 500, qty: 2,
      created: d(10, 15, 8), paidAt: d(10, 15, 10), category: 'New Gallon'),
  // o2 Refill delivered, NOT paid → debt.
  order('o2', status: 'Delivered', pay: 'Unpaid', amount: 105, qty: 3, created: d(10, 15)),
  // o3 Refill pending, unpaid → pay on delivery (sale, not debt).
  order('o3', status: 'Pending', pay: 'Unpaid', amount: 35, qty: 1, created: d(10, 15)),
  // o4 Cancelled (was paid) → excluded everywhere.
  order('o4', status: 'Cancelled', pay: 'Paid', amount: 250, qty: 1,
      created: d(10, 15), paidAt: d(10, 15, 11), category: 'New Gallon'),
  // o5 Walk-in Quick Sale: Completed + Paid, no paidAt → collected on createdAt.
  order('o5', status: 'Completed', pay: 'Paid', amount: 70, qty: 2,
      created: d(10, 15, 12), type: 'Walk-in', customerId: ''),
  // o6 Created Oct 10 unpaid, collected later on Oct 15 (GCash).
  order('o6', status: 'Delivered', pay: 'Paid', amount: 105, qty: 3,
      created: d(10, 10), paidAt: d(10, 15, 16), method: 'GCash', collectedLater: true),
  // o7 Logbook record, paid, no paidAt (Oct 12).
  order('o7', status: 'Delivered', pay: 'Paid', amount: 140, qty: 4,
      created: d(10, 12, 12), historical: true, customerId: ''),
  // o8 Logbook record marked unpaid (Oct 12).
  order('o8', status: 'Delivered', pay: 'Unpaid', amount: 35, qty: 1,
      created: d(10, 12, 12), historical: true, customerId: ''),
  // o9 Stamp reward redemption (free): counted as "Rewards redeemed", never
  // as a sale, an order or gallons sold.
  order('o9', status: 'Pending', pay: 'Paid', amount: 0, qty: 1,
      created: d(10, 15), method: 'Stamps', category: 'Reward', reward: true),
  // o10 Pick-up, paid GCash on Oct 14.
  order('o10', status: 'Picked Up', pay: 'Paid', amount: 35, qty: 1,
      created: d(10, 14), paidAt: d(10, 14, 10), method: 'GCash', type: 'Pick-up'),
  // o11 Previous month.
  order('o11', status: 'Delivered', pay: 'Paid', amount: 250, qty: 1,
      created: d(9, 30), paidAt: d(9, 30, 10), category: 'New Gallon'),
];

final expenses = <ExpenseModel>[
  ExpenseModel(amount: 300,  category: 'Supplies',  description: '', date: d(10, 15), createdBy: 'a'),
  ExpenseModel(amount: 1000, category: 'Rent',      description: '', date: d(10, 1),  createdBy: 'a'),
  ExpenseModel(amount: 50,   category: 'Utilities', description: '', date: d(9, 30),  createdBy: 'a'),
  // Saved without a date → ExpenseModel falls back to createdAt (Oct 15).
  ExpenseModel.fromMap('e4', {'amount': 20, 'category': 'Other', 'createdAt': null})
      .copyWithDate(d(10, 15, 18)),
];

extension on ExpenseModel {
  ExpenseModel copyWithDate(DateTime date) => ExpenseModel(
      id: id, amount: amount, category: category, description: description,
      date: date, createdBy: createdBy, createdAt: createdAt);
}

LedgerTotals calc((DateTime, DateTime) r, {required bool history}) =>
    LedgerCalc.compute(orders: fixture, expenses: expenses,
        start: r.$1, end: r.$2, includeHistorical: history);

void main() {
  group('Day Oct 15 (Dashboard "today", Analytics Day)', () {
    for (final history in [false, true]) {
      test('history=$history', () {
        final t = calc(LedgerCalc.dayRange(d(10, 15)), history: history);
        expect(t.sales, 710);            // o1+o2+o3+o5+o9
        expect(t.collected, 675);        // o1 + o5 + o6 (paid today)
        expect(t.collectedCash, 570);
        expect(t.collectedGCash, 105);
        expect(t.unpaid, 105);           // o2
        expect(t.unpaidCount, 1);
        expect(t.payOnDelivery, 35);     // o3
        expect(t.expenses, 320);         // 300 + 20 (createdAt fallback)
        expect(t.net, 355);
        expect(t.gallonsSold, 8);        // reward o9 excluded
        expect(t.orderCount, 4);         // reward o9 is not an order/sale
        expect(t.rewardsRedeemed, 1);
      });
    }
  });

  group('Week Oct 12–18 (Analytics Week)', () {
    test('with logbook history', () {
      final t = calc(LedgerCalc.weekRange(d(10, 12)), history: true);
      expect(t.sales, 920);
      expect(t.collected, 850);
      expect(t.unpaid, 140);
      expect(t.gallonsSold, 14);
      expect(t.orderCount, 7);
      expect(t.rewardsRedeemed, 1);
      expect(t.net, 530);
    });
    test('live orders only', () {
      final t = calc(LedgerCalc.weekRange(d(10, 12)), history: false);
      expect(t.sales, 745);
      expect(t.collected, 710);
      expect(t.unpaid, 105);
      expect(t.gallonsSold, 9);
      expect(t.orderCount, 5);
      expect(t.net, 390);
    });
  });

  group('Month Oct (Analytics Month = Logbook month = Expenses month)', () {
    test('with logbook history', () {
      final t = calc(LedgerCalc.monthRange(d(10, 1)), history: true);
      expect(t.sales, 1025);
      expect(t.collected, 850);
      expect(t.unpaid, 140);
      expect(t.gallonsSold, 17);
      expect(t.orderCount, 8);
      expect(t.expenses, 1320);
      expect(t.net, -470);
    });
    test('live orders only', () {
      final t = calc(LedgerCalc.monthRange(d(10, 1)), history: false);
      expect(t.sales, 850);
      expect(t.collected, 710);
      expect(t.unpaid, 105);
      expect(t.gallonsSold, 12);
      expect(t.orderCount, 6);
      expect(t.net, -610);
    });
    test('Expenses screen total = calculator expenses', () {
      final (s, e) = LedgerCalc.monthRange(d(10, 1));
      expect(LedgerCalc.sumExpenses(expenses, s, e), 1320);
    });
    test('Logbook merges paid-this-month orders without double counting', () {
      final (s, e) = LedgerCalc.monthRange(d(10, 1));
      // Logbook passes month orders + orders paid this month (overlap: o1, o6…).
      final merged = [...fixture, ...fixture.where((o) => o.paidAt != null)];
      final t = LedgerCalc.compute(orders: merged, expenses: expenses,
          start: s, end: e, includeHistorical: true);
      expect(t.toMap(), calc(LedgerCalc.monthRange(d(10, 1)), history: true).toMap());
    });
  });

  group('Views agree with each other', () {
    test('sum of days = week = (part of) month', () {
      for (final history in [false, true]) {
        var sales = 0.0, collected = 0.0, unpaid = 0.0, gallons = 0, count = 0;
        for (var day = 12; day <= 18; day++) {
          final t = calc(LedgerCalc.dayRange(d(10, day)), history: history);
          sales += t.sales; collected += t.collected; unpaid += t.unpaid;
          gallons += t.gallonsSold; count += t.orderCount;
        }
        final w = calc(LedgerCalc.weekRange(d(10, 12)), history: history);
        expect([sales, collected, unpaid, gallons, count],
            [w.sales, w.collected, w.unpaid, w.gallonsSold, w.orderCount]);
      }
    });
    test('charts (saleAmount by createdAt) sum to Sales', () {
      final (s, e) = LedgerCalc.monthRange(d(10, 1));
      final chartTotal = fixture
          .where((o) => !o.createdAt!.isBefore(s) && o.createdAt!.isBefore(e))
          .fold(0.0, (sum, o) => sum + LedgerCalc.saleAmount(o));
      expect(chartTotal, calc((s, e), history: true).sales);
    });
    test('year total = sum of months', () {
      final y = calc(LedgerCalc.yearRange(2026), history: true);
      final sep = calc(LedgerCalc.monthRange(d(9, 1)), history: true);
      final oct = calc(LedgerCalc.monthRange(d(10, 1)), history: true);
      expect(y.sales, sep.sales + oct.sales);
      expect(y.collected, sep.collected + oct.collected);
      expect(y.expenses, sep.expenses + oct.expenses);
    });
  });

  group('Rules', () {
    test('cancelled excluded from every total', () {
      final t = calc(LedgerCalc.dayRange(d(10, 15)), history: true);
      final withoutO4 = LedgerCalc.compute(
          orders: fixture.where((o) => o.id != 'o4'), expenses: expenses,
          start: LedgerCalc.dayRange(d(10, 15)).$1, end: LedgerCalc.dayRange(d(10, 15)).$2,
          includeHistorical: true);
      expect(t.toMap(), withoutO4.toMap());
    });
    test('unpaid counts as a sale but not as collected', () {
      final o2 = [fixture.firstWhere((o) => o.id == 'o2')];
      final (s, e) = LedgerCalc.dayRange(d(10, 15));
      final t = LedgerCalc.compute(orders: o2, start: s, end: e, includeHistorical: false);
      expect([t.sales, t.collected, t.unpaid], [105, 0, 105]);
    });
    test('collected-later counts on the paidAt day', () {
      final o6 = [fixture.firstWhere((o) => o.id == 'o6')];
      final oct10 = LedgerCalc.dayRange(d(10, 10));
      final oct15 = LedgerCalc.dayRange(d(10, 15));
      final a = LedgerCalc.compute(orders: o6, start: oct10.$1, end: oct10.$2, includeHistorical: false);
      final b = LedgerCalc.compute(orders: o6, start: oct15.$1, end: oct15.$2, includeHistorical: false);
      expect([a.sales, a.collected], [105, 0]);
      expect([b.sales, b.collected], [0, 105]);
    });
    test('customer balance (Customers screen) = debt only, never logbook', () {
      final debt = fixture.where(isDebt).fold(0.0, (s, o) => s + o.amount);
      expect(debt, 105); // o2 only — o3 is pay on delivery, o8 is a logbook record
    });
    test('labels', () {
      expect(LedgerCalc.historyLabel(false), 'Live orders only');
      expect(LedgerCalc.historyLabel(true), 'Includes logbook history');
    });
  });

  group('partial payments', () {
    // ₱250 delivered Oct 15; ₱100 cash Oct 15, ₱150 GCash Oct 16.
    OrderModel partial({bool second = false}) => OrderModel(
      id: 'p1', customerId: 'cust-1', customerName: 'C', customerContact: '',
      address: '', quantity: 1, amount: 250, orderCategory: 'New Gallon',
      type: 'Delivery', paymentMethod: second ? 'GCash' : 'Cash',
      paymentStatus: second ? 'Paid' : 'Unpaid', status: 'Delivered',
      createdAt: d(10, 15, 8), paidAt: second ? d(10, 16, 9) : null,
      amountPaid: second ? 250 : 100,
      payments: [
        OrderPayment(amount: 100, method: 'Cash', kind: 'payment', at: d(10, 15, 10)),
        if (second)
          OrderPayment(amount: 150, method: 'GCash', kind: 'payment', at: d(10, 16, 9)),
      ],
    );
    test('partly paid: balanceDue is the remainder and still debt', () {
      final o = partial();
      expect(o.balanceDue, 150);
      expect(isDebt(o), isTrue);
      expect(paymentLabel(o), 'Partly paid');
      final r = LedgerCalc.dayRange(d(10, 15));
      final t = LedgerCalc.compute(orders: [o], start: r.$1, end: r.$2, includeHistorical: false);
      expect([t.sales, t.collected, t.collectedCash, t.unpaid], [250, 100, 100, 150]);
    });
    test('each payment counts on its own day, never twice', () {
      final o = partial(second: true);
      final a = LedgerCalc.dayRange(d(10, 15));
      final b = LedgerCalc.dayRange(d(10, 16));
      final t1 = LedgerCalc.compute(orders: [o], start: a.$1, end: a.$2, includeHistorical: false);
      final t2 = LedgerCalc.compute(orders: [o], start: b.$1, end: b.$2, includeHistorical: false);
      expect([t1.collected, t1.collectedCash], [100, 100]);
      expect([t2.collected, t2.collectedGCash, t2.unpaid], [150, 150, 0]);
      expect(o.balanceDue, 0);
    });

    test('customer debt summary shows total, confirmed paid and remaining', () {
      final summary = DebtSummary.fromOrders([partial()]);
      expect(summary.orderCount, 1);
      expect(summary.orderTotal, 250);
      expect(summary.confirmedPayments, 100);
      expect(summary.remaining, 150);
    });

    test('confirmed final payment clears the customer debt summary', () {
      final summary = DebtSummary.fromOrders([partial(second: true)]);
      expect(summary.orderCount, 0);
      expect(summary.orderTotal, 0);
      expect(summary.confirmedPayments, 0);
      expect(summary.remaining, 0);
    });

    test('merged household orders are not double-counted', () {
      final householdDebt = partial();
      final summary = DebtSummary.fromOrders([householdDebt, householdDebt]);
      expect(summary.orderCount, 1);
      expect(summary.remaining, 150);
    });
  });
  group('GCash overpayment and refunds', () {
    OrderModel base({required String status, required String pay,
        List<OrderPayment> payments = const [], DateTime? paidAt}) => OrderModel(
      id: 'g1', customerId: 'cust-1', customerName: 'C', customerContact: '',
      address: '', quantity: 1, amount: 250, orderCategory: 'New Gallon',
      type: 'Delivery', paymentMethod: 'GCash', paymentStatus: pay, status: status,
      createdAt: d(10, 15, 8), paidAt: paidAt, payments: payments,
    );
    test('overpaid ₱300, change ₱50 cash → collected ₱250 (GCash 300, cash −50)', () {
      final o = base(status: 'Delivered', pay: 'Paid', paidAt: d(10, 15, 9), payments: [
        OrderPayment(amount: 300, method: 'GCash', kind: 'payment', at: d(10, 15, 9)),
        OrderPayment(amount: -50, method: 'Cash', kind: 'change', at: d(10, 15, 11)),
      ]);
      final r = LedgerCalc.dayRange(d(10, 15));
      final t = LedgerCalc.compute(orders: [o], start: r.$1, end: r.$2, includeHistorical: false);
      expect([t.sales, t.collected, t.collectedGCash, t.collectedCash, t.changeGiven],
          [250, 250, 300, 0 - 50, 50]);
    });
    test('refund reduces cash on the refund day, not the payment day', () {
      final o = base(status: 'Cancelled', pay: 'Paid', paidAt: d(10, 15, 9), payments: [
        OrderPayment(amount: -250, method: 'Cash', kind: 'refund', at: d(10, 17, 10)),
      ]);
      final a = LedgerCalc.dayRange(d(10, 15));
      final b = LedgerCalc.dayRange(d(10, 17));
      final t1 = LedgerCalc.compute(orders: [o], start: a.$1, end: a.$2, includeHistorical: false);
      final t2 = LedgerCalc.compute(orders: [o], start: b.$1, end: b.$2, includeHistorical: false);
      expect([t1.sales, t1.collected], [0, 250]);
      expect([t2.collected, t2.collectedCash, t2.refunds], [-250, -250, 250]);
    });
    test('refund pending: money received still counts on the paid day', () {
      final o = OrderModel.fromMap('g2', {
        'customerId': 'cust-1', 'amount': 250, 'quantity': 1, 'orderCategory': 'New Gallon',
        'type': 'Delivery', 'paymentMethod': 'GCash', 'paymentStatus': 'Paid',
        'status': 'Cancelled', 'refundStatus': 'Pending',
        'paidAt': Timestamp.fromDate(d(10, 15, 9)), 'createdAt': Timestamp.fromDate(d(10, 15, 8)),
      });
      final r = LedgerCalc.dayRange(d(10, 15));
      final t = LedgerCalc.compute(orders: [o], start: r.$1, end: r.$2, includeHistorical: false);
      expect([t.sales, t.collected], [0, 250]);
    });
  });
  test('payment undone then paid again nets to one payment', () {
    final o = OrderModel(
      id: 'u1', customerId: 'cust-1', customerName: 'C', customerContact: '',
      address: '', quantity: 1, amount: 35, orderCategory: 'Refill',
      type: 'Pick-up', paymentMethod: 'Cash', paymentStatus: 'Paid', status: 'Picked Up',
      createdAt: d(10, 15, 8), paidAt: d(10, 15, 12), amountPaid: 35,
      payments: [
        OrderPayment(amount: 35, method: 'Cash', kind: 'payment', at: d(10, 15, 9)),
        OrderPayment(amount: -35, method: 'Cash', kind: 'payment', at: d(10, 15, 10)),
        OrderPayment(amount: 35, method: 'Cash', kind: 'payment', at: d(10, 15, 12)),
      ],
    );
    final r = LedgerCalc.dayRange(d(10, 15));
    final t = LedgerCalc.compute(orders: [o], start: r.$1, end: r.$2, includeHistorical: false);
    expect([t.collected, t.collectedCash], [35, 35]);
  });
}
