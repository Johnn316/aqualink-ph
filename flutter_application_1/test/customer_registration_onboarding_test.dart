import 'package:flutter_application_1/core/customer/customer_registration.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('initial customer record defers delivery details to onboarding', () {
    final record = initialCustomerRecord(
      uid: 'customer-1',
      fullName: 'Juan Cruz',
      firstName: 'Juan',
      lastName: 'Cruz',
      email: 'juan@example.com',
      contact: '+639171234567',
      createdAt: 'server-time',
      termsAcceptedAt: 'server-time',
    );

    expect(record['onboardingComplete'], isFalse);
    expect(record, isNot(contains('address')));
    expect(record, isNot(contains('landmark')));
  });
}
