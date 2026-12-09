import 'dart:io';

import 'package:flutter_application_1/core/models/staff_role.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Orders and Delivery use trusted one-click collection', () {
    final orders = File(
      'lib/features/orders/screens/orders_screen.dart',
    ).readAsStringSync();
    final delivery = File(
      'lib/features/delivery/screens/delivery_screen.dart',
    ).readAsStringSync();

    expect(orders, contains('.markCollected('));
    expect(delivery, contains('.markCollected('));
    expect(orders, isNot(contains('showPickupVerificationDialog(')));
    expect(delivery, isNot(contains('showPickupVerificationDialog(')));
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
      contains("prev == 'Gallons Collected' || !Can.setStatus(prev)"),
    );
    expect(delivery, contains('if (Can.takePayment)'));
    expect(delivery, contains('if (canVerifyCustomer) Padding('));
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

  test(
    'batch collection uses trusted one-click callable and no direct write',
    () {
      final delivery = File(
        'lib/features/delivery/screens/delivery_screen.dart',
      ).readAsStringSync();
      expect(
        delivery,
        contains('action == DeliveryBatchAction.collectVerifiedPickup'),
      );
      expect(
        delivery,
        contains('PickupVerificationService.instance.markCollected('),
      );
      expect(
        delivery,
        isNot(
          contains(
            "updateOrderStatusTx(\n              order.id!,\n              'Gallons Collected'",
          ),
        ),
      );
      expect(
        delivery,
        isNot(contains('updateGallonsAtStation(order.gallonIds)')),
      );
    },
  );
}
