import 'package:flutter_application_1/core/utils/delivery_address.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DeliveryAddress', () {
    test('requires a complete delivery address', () {
      expect(DeliveryAddress.validateAddress(''), isNotNull);
      expect(DeliveryAddress.validateAddress('   '), isNotNull);
      expect(
        DeliveryAddress.validateAddress('12 Mabini St, Brgy. San Jose, Manila'),
        isNull,
      );
    });

    test('enforces address and optional landmark length limits', () {
      expect(DeliveryAddress.validateAddress('a' * 200), isNull);
      expect(DeliveryAddress.validateAddress('a' * 201), isNotNull);
      expect(DeliveryAddress.validateLandmark(''), isNull);
      expect(DeliveryAddress.validateLandmark('a' * 100), isNull);
      expect(DeliveryAddress.validateLandmark('a' * 101), isNotNull);
    });

    test(
      'order snapshot is trimmed, immutable, and independent of profile',
      () {
        var profileAddress = '  1 Main St, Brgy. Uno, Manila  ';
        var profileLandmark = '  Green gate  ';
        final snapshot = DeliveryAddress.orderSnapshot(
          address: profileAddress,
          landmark: profileLandmark,
        );

        profileAddress = '2 Other St';
        profileLandmark = 'Blue gate';

        expect(snapshot, {
          'address': '1 Main St, Brgy. Uno, Manila',
          'landmark': 'Green gate',
        });
        expect(
          () => snapshot['address'] = profileAddress,
          throwsUnsupportedError,
        );
        expect(snapshot['landmark'], isNot(profileLandmark));
      },
    );
  });
}
