import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Admin updates store hours only through the trusted callable', () {
    final source = File(
      'lib/features/admin/screens/admin_payment_settings_screen.dart',
    ).readAsStringSync();
    expect(source, contains("httpsCallable('setStoreHours')"));
    expect(
      source,
      isNot(contains("doc('settings/storeHours').set(")),
    );
  });

  test('Customer Order listens only to the readable store-hours document', () {
    final source = File(
      'lib/features/customer_portal/screens/customer_order_screen.dart',
    ).readAsStringSync();
    expect(source, contains(".doc('settings/storeHours')"));
    expect(source, isNot(contains("collection('settings').snapshots()")));
  });
}
