import 'package:flutter_application_1/core/utils/welcome_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('welcome storage is scoped to the signed-in account', () {
    expect(welcomeStorageKey('customer-a'), 'aqualink_welcome_seen_customer-a');
    expect(
      welcomeStorageKey('customer-a'),
      isNot(welcomeStorageKey('customer-b')),
    );
  });
}
