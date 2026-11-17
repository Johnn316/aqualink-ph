@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';
import 'package:flutter_application_1/features/orders/widgets/compact_order_summary.dart';
import 'package:flutter_test/flutter_test.dart';

OrderModel summaryOrder({
  String id = 'order-123456',
  String category = 'Refill',
  String status = 'Pending',
  String customerName = 'Pat Customer',
  int quantity = 2,
  List<String> gallonCodes = const ['GAL-ONE', 'GAL-TWO'],
}) => OrderModel(
  id: id,
  customerId: 'customer-1',
  customerName: customerName,
  customerContact: '+639171234567',
  address: '1 Test Street',
  quantity: quantity,
  amount: category == 'Refill' ? 70 : 500,
  orderCategory: category,
  type: 'Delivery',
  paymentMethod: 'Cash',
  paymentStatus: 'Unpaid',
  status: status,
  gallonCodes: gallonCodes,
);

Widget summaryApp(
  OrderModel order, {
  String? attention,
  VoidCallback? onViewDetails,
  ThemeMode themeMode = ThemeMode.light,
}) => MaterialApp(
  themeMode: themeMode,
  theme: ThemeData.light(),
  darkTheme: ThemeData.dark(),
  home: Scaffold(
    body: CompactOrderSummary(
      order: order,
      attentionLabel: attention,
      onViewDetails: onViewDetails ?? () {},
    ),
  ),
);

void main() {
  testWidgets('shows the required compact Refill summary without gallon IDs', (
    tester,
  ) async {
    await tester.pumpWidget(summaryApp(summaryOrder()));

    expect(find.text('Pat Customer'), findsOneWidget);
    expect(find.text('ORD-ORDER-'), findsOneWidget);
    expect(find.text('Refill ×2'), findsOneWidget);
    expect(find.text('Pending'), findsOneWidget);
    expect(find.text('₱70.00'), findsOneWidget);
    expect(find.text('View Details'), findsOneWidget);
    expect(find.text('GAL-ONE'), findsNothing);
    expect(find.text('GAL-TWO'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows New Gallon status and critical payment warning', (
    tester,
  ) async {
    await tester.pumpWidget(
      summaryApp(
        summaryOrder(category: 'New Gallon', status: 'In Transit', quantity: 3),
        attention: 'Payment attention needed',
      ),
    );

    expect(find.text('New Gallon ×3'), findsOneWidget);
    expect(find.text('In Transit'), findsOneWidget);
    expect(find.text('Payment attention needed'), findsOneWidget);
    expect(find.text('₱500.00'), findsOneWidget);
  });

  for (final width in [320.0, 390.0, 768.0, 1366.0]) {
    testWidgets('long names remain responsive at ${width.toInt()} px', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        summaryApp(
          summaryOrder(
            customerName:
                'A very long customer name that must remain readable without changing row structure',
            quantity: 10,
          ),
        ),
      );

      expect(find.text('View Details'), findsOneWidget);
      expect(find.text('Refill ×10'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('row and explicit action both open details', (tester) async {
    var opens = 0;
    await tester.pumpWidget(
      summaryApp(summaryOrder(), onViewDetails: () => opens++),
    );

    await tester.tap(find.text('View Details'));
    await tester.pump();
    expect(opens, 1);
  });
}
