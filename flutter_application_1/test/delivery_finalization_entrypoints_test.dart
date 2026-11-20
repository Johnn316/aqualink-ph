import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('both individual entry points use only trusted Delivered finalization', () {
    final orders = File(
      'lib/features/orders/screens/orders_screen.dart',
    ).readAsStringSync();
    final delivery = File(
      'lib/features/delivery/screens/delivery_screen.dart',
    ).readAsStringSync();

    expect(orders, contains('DeliveryFinalizationService.instance.loadOrder'));
    expect(
      delivery,
      contains('DeliveryFinalizationService.instance.loadOrder'),
    );
    expect(orders, contains('DeliveryPaymentDecision.alreadyPaid'));
    expect(delivery, contains('DeliveryPaymentDecision.alreadyPaid'));
    expect(
      delivery,
      isNot(
        contains(
          "updateOrderStatusTx(\n                                  o.id!, 'Delivered'",
        ),
      ),
    );
    expect(
      orders,
      isNot(
        contains(
          "nextStatus == 'Delivered' ||\n                                      nextStatus == 'Picked Up'",
        ),
      ),
    );
  });
}
