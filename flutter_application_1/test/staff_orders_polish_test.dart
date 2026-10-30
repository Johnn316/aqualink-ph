import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/orders/order_debt.dart';
import 'package:flutter_application_1/core/paging/paged_query.dart';
import 'package:flutter_application_1/core/payments/payment_collection_error.dart';
import 'package:flutter_application_1/core/payments/payment_request_id.dart';
import 'package:flutter_application_1/core/widgets/responsive_date_range_picker.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('collect payment error handling', () {
    test('stale balance is refreshable and requires review', () {
      final failure = classifyPaymentCollectionFailure({
        'code': 'firebase_functions/failed-precondition',
        'message': 'The outstanding balance changed to P350.00.',
      });

      expect(failure.kind, PaymentCollectionFailureKind.staleBalance);
      expect(
        failure.message,
        'The outstanding balance has changed. Please review the updated amount before confirming.',
      );
    });

    test('internal callable failure is not mislabeled as refreshed', () {
      final failure = classifyPaymentCollectionFailure({
        'code': 'firebase_functions/internal',
        'message': 'internal',
      });

      expect(failure.kind, PaymentCollectionFailureKind.internal);
      expect(failure.message, isNot(contains('refreshed')));
      expect(failure.message, isNot(equals('internal')));
    });

    test('other callable validation remains actionable', () {
      final failure = classifyPaymentCollectionFailure({
        'code': 'firebase_functions/invalid-argument',
        'message': 'Payment exceeds the current outstanding balance.',
      });

      expect(failure.kind, PaymentCollectionFailureKind.other);
      expect(
        failure.message,
        'Payment exceeds the current outstanding balance.',
      );
    });
  });

  group('staff Orders RangeError regression', () {
    test('payment request ids never use a zero or 32-bit boundary', () {
      final random = _RecordingRandom();
      final id = newPaymentRequestId(
        now: DateTime.fromMicrosecondsSinceEpoch(123456),
        random: random,
      );

      expect(id, '123456_0000000100020003');
      expect(random.maxValues, everyElement(1 << 16));
      expect(random.maxValues, isNot(contains(0)));
      expect(random.maxValues, isNot(contains(1 << 32)));
    });

    test('empty and newly filtered local pages remain on a valid page', () {
      final pager = LocalPager<int>(pageSize: 10);
      addTearDown(pager.dispose);

      pager.setItems(List.generate(20, (index) => index));
      pager.last();
      expect(pager.page, 1);

      pager.setItems(const [], resetPage: true);
      expect(pager.page, 0);
      expect(pager.pageCount, 1);
      expect(pager.items, isEmpty);
      expect(pager.hasNext, isFalse);
      expect(pager.hasPrev, isFalse);
    });
  });

  group('responsive date-range picker', () {
    test('390px uses safe full-screen layout', () {
      final layout = DateRangePickerLayout.forViewport(const Size(390, 844));
      expect(layout.fullScreen, isTrue);
      expect(layout.insetPadding, EdgeInsets.zero);
    });

    test('1366px constrains the dialog to 560 by 640', () {
      final layout = DateRangePickerLayout.forViewport(const Size(1366, 768));
      expect(layout.fullScreen, isFalse);
      expect(layout.dialogSize, const Size(560, 640));
      expect(layout.insetPadding.horizontal, 806);
      expect(layout.insetPadding.vertical, 128);
      expect(1366 - layout.insetPadding.horizontal, 560);
      expect(768 - layout.insetPadding.vertical, 640);
    });

    test('768px tablet uses the same bounded desktop dialog', () {
      final layout = DateRangePickerLayout.forViewport(const Size(768, 900));
      expect(layout.fullScreen, isFalse);
      expect(layout.dialogSize, const Size(560, 640));
    });

    for (final viewport in [
      const Size(390, 844),
      const Size(768, 900),
      const Size(1366, 768),
    ]) {
      testWidgets(
        'applies visible dialog bounds at ${viewport.width.toInt()}px',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = viewport;
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: ResponsiveDateRangePicker(
                  child: Dialog(
                    child: SizedBox(
                      key: const Key('calendar-content'),
                      width: viewport.width * 2,
                      height: viewport.height * 2,
                    ),
                  ),
                ),
              ),
            ),
          );
          final size = tester.getSize(
            find.byKey(const Key('calendar-content')),
          );

          if (viewport.width < 600) {
            expect(size.width, viewport.width);
            expect(size.height, viewport.height);
          } else {
            expect(size, const Size(560, 640));
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('shared staff payment eligibility', () {
    test('Orders and Customers expose only authorized debt orders', () {
      final debt = _order(id: 'debt', status: 'Delivered');
      final pending = _order(id: 'pending', status: 'Pending');
      final settled = _order(
        id: 'settled',
        status: 'Completed',
        paymentStatus: 'Paid',
        amountPaid: 250,
      );

      expect(canCollectPayment(debt, authorized: true), isTrue);
      expect(canCollectPayment(debt, authorized: false), isFalse);
      expect(canCollectPayment(pending, authorized: true), isFalse);
      expect(canCollectPayment(settled, authorized: true), isFalse);
    });

    test('partial balance reopens at the latest remaining amount', () {
      final partial = _order(
        id: 'partial',
        status: 'Picked Up',
        amount: 4385,
        amountPaid: 2000,
      );
      final summary = DebtSummary.fromOrders([partial]);

      expect(summary.orderTotal, 4385);
      expect(summary.confirmedPayments, 2000);
      expect(summary.remaining, 2385);
      expect(canCollectPayment(partial, authorized: true), isTrue);
    });

    test('household candidates are de-duplicated by order id', () {
      final ownCopy = _order(id: 'shared', status: 'Delivered');
      final householdCopy = _order(id: 'shared', status: 'Delivered');
      final householdOrder = _order(id: 'household', status: 'Completed');

      final eligible = eligibleCollectionOrders([
        ownCopy,
        householdCopy,
        householdOrder,
      ], authorized: true);
      expect(eligible.map((order) => order.id), ['shared', 'household']);
      expect(DebtSummary.fromOrders(eligible).remaining, 500);
    });

    test('stale or fully settled balances disappear on refresh', () {
      final before = _order(
        id: 'order-1',
        status: 'Completed',
        amountPaid: 100,
      );
      final after = _order(
        id: 'order-1',
        status: 'Completed',
        paymentStatus: 'Paid',
        amountPaid: 250,
      );

      expect(
        eligibleCollectionOrders([before], authorized: true),
        hasLength(1),
      );
      expect(eligibleCollectionOrders([after], authorized: true), isEmpty);
    });
  });
}

OrderModel _order({
  required String id,
  required String status,
  double amount = 250,
  double amountPaid = 0,
  String paymentStatus = 'Unpaid',
}) => OrderModel(
  id: id,
  customerId: 'customer-1',
  customerName: 'Pat Customer',
  customerContact: '+639171234567',
  address: '1 Test Street',
  quantity: 1,
  amount: amount,
  type: 'Delivery',
  paymentMethod: 'Cash',
  paymentStatus: paymentStatus,
  status: status,
  amountPaid: amountPaid,
);

class _RecordingRandom implements Random {
  final List<int> maxValues = [];
  int _value = 0;

  @override
  int nextInt(int max) {
    maxValues.add(max);
    return _value++;
  }

  @override
  bool nextBool() => false;

  @override
  double nextDouble() => 0;
}
