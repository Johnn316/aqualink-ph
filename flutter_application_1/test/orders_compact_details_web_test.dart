@TestOn('browser')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/models/staff_role.dart';
import 'package:flutter_application_1/core/services/current_user.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';
import 'package:flutter_application_1/features/orders/screens/orders_screen.dart';
import 'package:flutter_test/flutter_test.dart';

OrderModel detailOrder({
  String status = 'Pending',
  String category = 'Refill',
  String paymentStatus = 'Unpaid',
  double amountPaid = 0,
  bool overpaid = false,
}) => OrderModel(
  id: 'order-detail-1',
  customerId: 'customer-1',
  customerName: 'Pat Customer With A Long Presentation Name',
  customerContact: '+639171234567',
  address: '1 Test Street',
  quantity: 2,
  amount: 70,
  orderCategory: category,
  type: 'Delivery',
  paymentMethod: overpaid ? 'GCash' : 'Cash',
  paymentStatus: paymentStatus,
  status: status,
  amountPaid: amountPaid,
  gallonIds: const ['gallon-1', 'gallon-2'],
  gallonCodes: const ['GAL-ONE', 'GAL-TWO'],
  overpaid: overpaid,
  amountSent: overpaid ? 100 : null,
  changeDue: overpaid ? 30 : 0,
);

Widget detailLauncher({
  required OrderModel order,
  required Stream<OrderModel> updates,
  VoidCallback? onArchive,
}) => MaterialApp(
  home: Scaffold(
    body: Builder(
      builder: (context) => ElevatedButton(
        onPressed: () => showDialog<void>(
          context: context,
          builder: (_) => OrderDetailDialog(
            order: order,
            orderUpdates: updates,
            loadAuxiliaryStreams: false,
            customerUnpaidBalance: 70,
            customerUnpaidCount: 1,
            hasGallonConflict: true,
            onArchive: onArchive == null ? null : (_) => onArchive(),
          ),
        ),
        child: const Text('Open order'),
      ),
    ),
  ),
);

void main() {
  late StreamController<OrderModel> updates;

  setUp(() {
    updates = StreamController<OrderModel>();
    CurrentUser.role = 'staff';
    CurrentUser.staffRole = StaffRole.all;
  });

  tearDown(() async {
    await updates.close();
    CurrentUser.clear();
  });

  for (final width in [390.0, 768.0, 1366.0]) {
    testWidgets('details open, scroll and close at ${width.toInt()} px', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        detailLauncher(order: detailOrder(), updates: updates.stream),
      );
      await tester.tap(find.text('Open order'));
      await tester.pumpAndSettle();

      expect(find.text('Order & Customer'), findsOneWidget);
      expect(find.text('Gallon / QR Information'), findsOneWidget);
      expect(find.text('Payment'), findsOneWidget);
      expect(find.text('Relevant Alerts'), findsOneWidget);
      expect(find.text('Confirm Order'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('Close order details'));
      await tester.pumpAndSettle();
      expect(find.text('Order & Customer'), findsNothing);
    });
  }

  testWidgets('realtime status updates refresh action eligibility', (
    tester,
  ) async {
    await tester.pumpWidget(
      detailLauncher(order: detailOrder(), updates: updates.stream),
    );
    await tester.tap(find.text('Open order'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm Order'), findsOneWidget);

    updates.add(detailOrder(status: 'Confirmed'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm Order'), findsNothing);
    expect(find.text('Head Out for Pickup'), findsOneWidget);
  });

  testWidgets('live update errors block stale actions until recovery', (
    tester,
  ) async {
    await tester.pumpWidget(
      detailLauncher(order: detailOrder(), updates: updates.stream),
    );
    await tester.tap(find.text('Open order'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm Order'), findsOneWidget);

    updates.addError(Exception('permission-denied'));
    await tester.pumpAndSettle();
    expect(find.textContaining('cannot be refreshed'), findsOneWidget);
    expect(find.text('Confirm Order'), findsNothing);
    expect(find.text('Order & Customer'), findsNothing);

    updates.add(detailOrder(status: 'Confirmed'));
    await tester.pumpAndSettle();
    expect(find.textContaining('cannot be refreshed'), findsNothing);
    expect(find.text('Head Out for Pickup'), findsOneWidget);
  });

  testWidgets('role-specific actions stay gated', (tester) async {
    CurrentUser.staffRole = StaffRole.rider;
    var archived = false;
    await tester.pumpWidget(
      detailLauncher(
        order: detailOrder(),
        updates: updates.stream,
        onArchive: () => archived = true,
      ),
    );
    await tester.tap(find.text('Open order'));
    await tester.pumpAndSettle();

    expect(find.text('Confirm Order'), findsNothing);
    expect(find.text('Archive Order'), findsNothing);
    expect(archived, isFalse);
  });

  testWidgets('authorized archive action remains accessible', (tester) async {
    var archived = false;
    await tester.pumpWidget(
      detailLauncher(
        order: detailOrder(),
        updates: updates.stream,
        onArchive: () => archived = true,
      ),
    );
    await tester.tap(find.text('Open order'));
    await tester.pumpAndSettle();

    expect(find.text('Archive Order'), findsOneWidget);
    await tester.tap(find.text('Archive Order'));
    await tester.pumpAndSettle();
    expect(archived, isTrue);
  });

  testWidgets('GCash overpayment remains visible and actionable', (
    tester,
  ) async {
    await tester.pumpWidget(
      detailLauncher(
        order: detailOrder(overpaid: true),
        updates: updates.stream,
      ),
    );
    await tester.tap(find.text('Open order'));
    await tester.pumpAndSettle();

    expect(find.textContaining('GCash overpaid'), findsOneWidget);
    expect(find.textContaining('Payment attention needed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('finished unpaid orders retain receipt access', (tester) async {
    await tester.pumpWidget(
      detailLauncher(
        order: detailOrder(status: 'Delivered'),
        updates: updates.stream,
      ),
    );
    await tester.tap(find.text('Open order'));
    await tester.pumpAndSettle();

    expect(find.text('Print Receipt / Invoice'), findsOneWidget);
  });

  testWidgets('status actions retain confirmation dialogs', (tester) async {
    await tester.pumpWidget(
      detailLauncher(order: detailOrder(), updates: updates.stream),
    );
    await tester.tap(find.text('Open order'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Confirm Order'));
    await tester.pumpAndSettle();
    expect(find.text('Advance Order Status?'), findsOneWidget);
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm Order'), findsOneWidget);
  });

  testWidgets('unpaid completion reuses the shared payment dialog', (
    tester,
  ) async {
    await tester.pumpWidget(
      detailLauncher(
        order: detailOrder(status: 'In Transit'),
        updates: updates.stream,
      ),
    );
    await tester.tap(find.text('Open order'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Mark Delivered'));
    await tester.pumpAndSettle();
    expect(find.text('Order Delivered?'), findsOneWidget);
    expect(
      find.text('Payment Received — Paid + Delivered'),
      findsOneWidget,
    );
    expect(find.text('Delivered — Keep Payment Pending'), findsOneWidget);
  });
}
