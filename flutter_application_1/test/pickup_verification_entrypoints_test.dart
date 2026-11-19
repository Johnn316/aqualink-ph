import 'dart:io';

import 'package:flutter_application_1/core/models/staff_role.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Orders and Delivery use the shared trusted pickup dialog', () {
    final orders = File(
      'lib/features/orders/screens/orders_screen.dart',
    ).readAsStringSync();
    final delivery = File(
      'lib/features/delivery/screens/delivery_screen.dart',
    ).readAsStringSync();

    expect(orders, contains('showPickupVerificationDialog('));
    expect(delivery, contains('showPickupVerificationDialog('));
    expect(
      orders,
      isNot(
        contains(
          "updateOrderStatusTx(\n                                      orderAtPrompt.id!, 'Gallons Collected'",
        ),
      ),
    );
    expect(
      delivery,
      isNot(
        contains("nextSt == 'Gallons Collected' && o.gallonIds.isNotEmpty"),
      ),
    );
    expect(
      delivery,
      contains("if (prev == null || prev == 'Gallons Collected') return;"),
    );
  });

  test('only backend-authorized roles expose individual collection', () {
    for (final role in [StaffRole.all, StaffRole.rider, StaffRole.refiller]) {
      expect(
        StaffRole.canSetStatus('staff', role, 'Gallons Collected'),
        isTrue,
      );
    }
    expect(
      StaffRole.canSetStatus('staff', StaffRole.cashier, 'Gallons Collected'),
      isFalse,
    );
    expect(StaffRole.canSetStatus('admin', '', 'Gallons Collected'), isTrue);
  });
}
