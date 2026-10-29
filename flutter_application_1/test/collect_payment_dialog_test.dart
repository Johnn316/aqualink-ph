@TestOn('browser')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/core/orders/order_filters.dart';
import 'package:flutter_application_1/core/widgets/collect_payment_dialog.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

OrderModel order({
  required String id,
  required double amount,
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
  orderCategory: 'New Gallon',
  type: 'Delivery',
  paymentMethod: 'Cash',
  paymentStatus: paymentStatus,
  status: 'Delivered',
  amountPaid: amountPaid,
  createdAt: DateTime(2026, 10, 29),
);

Widget launcher(
  List<OrderModel> orders, {
  String customerName = 'Pat Customer',
  CollectPaymentSubmitter? submitPayment,
}) => MaterialApp(
  home: Scaffold(
    body: Builder(
      builder: (context) => ElevatedButton(
        onPressed: () => unawaited(
          showCollectPaymentDialog(
            context: context,
            customerName: customerName,
            orders: orders,
            submitPayment: submitPayment ?? _successfulSubmit,
          ),
        ),
        child: const Text('Open'),
      ),
    ),
  ),
);

Future<Map<String, dynamic>> _successfulSubmit({
  required List<String> orderIds,
  required String paymentMethod,
  required double amountReceived,
  required double expectedOutstanding,
  required String requestId,
  String? gcashRefNumber,
  double? cashTendered,
}) async => {'remainingAfter': 0};

void main() {
  group('Collect Payment presentation', () {
    for (final width in [390.0, 1366.0]) {
      testWidgets(
        'shows authoritative payment breakdown at ${width.toInt()} px',
        (tester) async {
          tester.view.physicalSize = Size(width, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(
            launcher([
              order(id: 'order-a', amount: 35),
              order(id: 'order-b', amount: 4350, amountPaid: 2000),
            ]),
          );
          await tester.tap(find.text('Open'));
          await tester.pumpAndSettle();

          expect(find.text('Collect Payment'), findsOneWidget);
          expect(find.text('Original selected total'), findsOneWidget);
          expect(find.text('Previously confirmed payments'), findsOneWidget);
          expect(find.text('Current outstanding balance'), findsOneWidget);
          expect(find.text('₱4,385.00'), findsOneWidget);
          expect(find.text('₱2,000.00'), findsOneWidget);
          expect(find.text('₱2,385.00'), findsOneWidget);
          expect(find.text('Amount to record'), findsOneWidget);
          expect(find.text('Remaining after payment'), findsOneWidget);
          expect(find.text('Cancel'), findsOneWidget);
          expect(find.textContaining('Confirm Payment'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'partial payment shows the proposed remainder and explanation',
      (tester) async {
        tester.view.physicalSize = const Size(390, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(launcher([order(id: 'order-a', amount: 4385)]));
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Partial payment'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Amount received now'),
          '2000',
        );
        await tester.pump();

        expect(find.text('₱2,385.00'), findsWidgets);
        expect(
          find.textContaining('Keep the remaining balance unpaid'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Confirm Payment ₱2,000.00'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'internal callable error remains readable in the fixed footer',
      (tester) async {
        tester.view.physicalSize = const Size(390, 700);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          launcher(
            [order(id: 'order-a', amount: 350)],
            customerName:
                'A very long customer name that must remain readable on phones',
            submitPayment:
                ({
                  required orderIds,
                  required paymentMethod,
                  required amountReceived,
                  required expectedOutstanding,
                  required requestId,
                  gcashRefNumber,
                  cashTendered,
                }) async {
                  throw {
                    'code': 'firebase_functions/internal',
                    'message': 'internal',
                  };
                },
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Cash tendered'),
          '350',
        );
        await tester.pump();
        await tester.tap(find.textContaining('Confirm Payment'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('collect-payment-error')), findsOneWidget);
        expect(find.textContaining('could not be confirmed'), findsOneWidget);
        expect(find.text('Cancel'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('payment-state filtering', () {
    test('partially paid is separate from fully paid and pay-on-delivery', () {
      final partial = order(id: 'partial', amount: 250, amountPaid: 100);
      final paid = order(
        id: 'paid',
        amount: 250,
        amountPaid: 250,
        paymentStatus: 'Paid',
      );
      final inProgress = OrderModel(
        id: 'pod',
        customerId: 'customer-1',
        customerName: 'Pat',
        customerContact: '',
        address: '',
        quantity: 1,
        amount: 35,
        type: 'Delivery',
        paymentMethod: 'Cash',
        paymentStatus: 'Unpaid',
        status: 'Pending',
      );
      final filters = OrderFilters()..payment = 'partial';
      expect(filters.matches(partial), isTrue);
      expect(filters.matches(paid), isFalse);
      expect(filters.matches(inProgress), isFalse);
    });
  });
}
