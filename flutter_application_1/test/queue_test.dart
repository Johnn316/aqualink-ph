// Unit tests for Item 2: queue number field on OrderModel.
// Pure Dart — no Firebase dependency.
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

void main() {
  group('OrderModel.queueNumber', () {
    test('defaults to null when field is absent', () {
      final o = OrderModel.fromMap('id1', {
        'customerId': 'c1', 'customerName': 'Test', 'customerContact': '',
        'address': '', 'quantity': 1, 'amount': 35,
        'type': 'Walk-in', 'paymentMethod': 'Cash',
        'paymentStatus': 'Unpaid', 'status': 'Pending',
      });
      expect(o.queueNumber, isNull);
    });

    test('reads queueNumber from map', () {
      final o = OrderModel.fromMap('id2', {
        'customerId': 'c1', 'customerName': 'Test', 'customerContact': '',
        'address': '', 'quantity': 1, 'amount': 35,
        'type': 'Walk-in', 'paymentMethod': 'Cash',
        'paymentStatus': 'Unpaid', 'status': 'Pending',
        'queueNumber': 7,
      });
      expect(o.queueNumber, 7);
    });

    test('queueNumber is not written by toMap()', () {
      final o = OrderModel(
        customerId: 'c1', customerName: 'Test', customerContact: '',
        address: '', quantity: 1, amount: 35,
        type: 'Walk-in', paymentMethod: 'Cash',
        paymentStatus: 'Unpaid', status: 'Pending',
        queueNumber: 3,
      );
      expect(o.toMap().containsKey('queueNumber'), isFalse,
          reason: 'CF writes queueNumber; client must not overwrite it');
    });
  });
}
