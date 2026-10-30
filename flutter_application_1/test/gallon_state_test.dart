import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/core/orders/gallon_state.dart';

void main() {
  group('effectiveGallonStatus', () {
    test('repairs stale active out-for-delivery projection', () {
      expect(
        effectiveGallonStatus(
          status: 'At Station',
          location: 'Out for delivery',
          activeOrderId: 'order-1',
        ),
        'In Transit',
      );
    });

    test('uses station location for an active refill', () {
      expect(
        effectiveGallonStatus(
          status: 'In Use',
          location: 'At station · Refilling',
          activeOrderId: 'order-1',
        ),
        'At Station',
      );
    });

    test('does not reinterpret an inactive gallon', () {
      expect(
        effectiveGallonStatus(
          status: 'Damaged',
          location: 'Out for delivery',
          activeOrderId: '',
        ),
        'Damaged',
      );
    });
  });
}
