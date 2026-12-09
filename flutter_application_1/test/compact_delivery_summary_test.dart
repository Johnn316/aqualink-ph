@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_application_1/features/delivery/widgets/compact_delivery_summary.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';
import 'package:flutter_test/flutter_test.dart';

OrderModel deliveryOrder({
  String id = 'delivery-123456',
  String status = 'Pending',
  String category = 'Refill',
  String customerName = 'Delivery Customer',
  String address = '123 Long Delivery Street, Barangay Test, Makati City',
  int quantity = 2,
  List<String> gallonCodes = const ['GAL-ONE', 'GAL-TWO'],
}) => OrderModel(
  id: id,
  customerId: 'customer-1',
  customerName: customerName,
  customerContact: '+639171234567',
  address: address,
  quantity: quantity,
  amount: category == 'Refill' ? 70 : 500,
  orderCategory: category,
  type: 'Delivery',
  paymentMethod: 'Cash',
  paymentStatus: 'Unpaid',
  status: status,
  gallonCodes: gallonCodes,
);

Widget summaryApp({
  required OrderModel order,
  required ValueChanged<bool?> onSelectionChanged,
  required VoidCallback onViewDetails,
  bool selected = false,
  bool selectionEnabled = true,
  List<String> warnings = const [],
  Size size = const Size(390, 844),
}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(size: size),
    child: Scaffold(
      body: SizedBox(
        width: size.width,
        child: CompactDeliverySummary(
          order: order,
          stopNumber: 3,
          selected: selected,
          selectionEnabled: selectionEnabled,
          onSelectionChanged: onSelectionChanged,
          onViewDetails: onViewDetails,
          sameStop: true,
          warnings: warnings,
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('compact row shows operational summary without gallon ID list', (
    tester,
  ) async {
    await tester.pumpWidget(
      summaryApp(
        order: deliveryOrder(status: 'In Transit'),
        onSelectionChanged: (_) {},
        onViewDetails: () {},
        warnings: const ['Payment attention', 'Gallon conflict'],
      ),
    );

    expect(find.text('Delivery Customer'), findsOneWidget);
    expect(find.text('Refill x2'), findsOneWidget);
    expect(find.text('In Transit'), findsWidgets);
    expect(find.text('Same stop'), findsOneWidget);
    expect(find.text('Payment attention'), findsOneWidget);
    expect(find.text('Gallon conflict'), findsOneWidget);
    expect(find.text('GAL-ONE'), findsNothing);
    expect(find.text('GAL-TWO'), findsNothing);
    expect(find.text('View Details'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('checkbox selection does not open details', (tester) async {
    var selectionChanges = 0;
    var detailsOpened = 0;
    final order = deliveryOrder();
    await tester.pumpWidget(
      summaryApp(
        order: order,
        onSelectionChanged: (_) => selectionChanges++,
        onViewDetails: () => detailsOpened++,
      ),
    );

    await tester.tap(find.byKey(ValueKey('select-delivery-${order.id}')));
    await tester.pump();

    expect(selectionChanges, 1);
    expect(detailsOpened, 0);

    await tester.tap(find.byKey(ValueKey('view-delivery-${order.id}')));
    await tester.pump();
    expect(detailsOpened, 1);
  });

  testWidgets('long content remains bounded on mobile and desktop', (
    tester,
  ) async {
    final order = deliveryOrder(
      customerName: 'A very long customer name that must not expand the row',
      address: List.filled(12, 'Long address segment').join(', '),
      quantity: 10,
    );
    for (final size in const [
      Size(320, 700),
      Size(820, 900),
      Size(1366, 900),
    ]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(
        summaryApp(
          order: order,
          onSelectionChanged: (_) {},
          onViewDetails: () {},
          warnings: const [
            'Unverified customer',
            'Payment attention',
            'Gallon conflict',
            'Overpayment attention',
            'Other balance',
          ],
          size: size,
        ),
      );
      expect(tester.takeException(), isNull, reason: 'overflow at $size');
    }
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets('responsive details frame scrolls and closes on narrow screens', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 520));
    var closed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeliveryDetailsDialogFrame(
            title: 'ORD-DELIVERY - A very long customer name',
            onClose: () => closed = true,
            child: Column(
              children: [
                for (var i = 0; i < 30; i++)
                  SizedBox(height: 50, child: Text('Detail $i')),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.byType(SingleChildScrollView), findsOneWidget);
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -400),
    );
    await tester.pump();
    expect(find.text('Detail 20'), findsOneWidget);
    await tester.tap(find.byTooltip('Close delivery details'));
    expect(closed, isTrue);
    expect(tester.takeException(), isNull);
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets('details frame wraps short content on tablet and desktop', (
    tester,
  ) async {
    for (final size in const [Size(820, 900), Size(1366, 900)]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeliveryDetailsDialogFrame(
              title: 'ORD-DELIVERY - Delivery Customer',
              onClose: () {},
              child: const SizedBox(
                height: 120,
                child: Center(child: Text('Short delivery details')),
              ),
            ),
          ),
        ),
      );

      final dialogHeight = tester.getSize(find.byType(Dialog)).height;
      expect(
        dialogHeight,
        lessThan(300),
        reason: 'short details should not fill the viewport at $size',
      );
      expect(tester.takeException(), isNull, reason: 'overflow at $size');
    }
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets('details frame caps tall content and keeps it scrollable', (
    tester,
  ) async {
    const size = Size(820, 700);
    await tester.binding.setSurfaceSize(size);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeliveryDetailsDialogFrame(
            title: 'ORD-DELIVERY - Delivery Customer',
            onClose: () {},
            child: Column(
              children: [
                for (var i = 0; i < 30; i++)
                  SizedBox(height: 50, child: Text('Tall detail $i')),
              ],
            ),
          ),
        ),
      ),
    );

    expect(tester.getSize(find.byType(Dialog)).height, lessThanOrEqualTo(652));
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -500),
    );
    await tester.pump();
    expect(find.text('Tall detail 20'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.binding.setSurfaceSize(null);
  });
}
