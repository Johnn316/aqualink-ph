import 'package:flutter_application_1/core/routing/staff_navigation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('laptop width uses grouped collapsible sidebar', () {
    expect(StaffNavigation.modeForWidth(1366), StaffNavigationMode.sidebar);
    expect(
      StaffNavigation.visibleGroup({
        'dashboard',
        'orders',
        'inventory',
        'settings',
      }, StaffNavigation.dailyIds),
      ['dashboard', 'orders'],
    );
    expect(
      StaffNavigation.visibleGroup({
        'dashboard',
        'orders',
        'inventory',
        'settings',
      }, StaffNavigation.businessIds),
      ['inventory'],
    );
  });

  test('phone width uses four role-relevant items plus More', () {
    expect(StaffNavigation.modeForWidth(390), StaffNavigationMode.bottom);
    expect(
      StaffNavigation.bottomPrimaryIds({
        'dashboard',
        'orders',
        'delivery',
        'qr',
        'customers',
        'inbox',
        'inventory',
      }),
      ['dashboard', 'orders', 'delivery', 'inbox'],
    );
  });

  test(
    'empty role groups stay hidden and small roles keep all primary items',
    () {
      expect(
        StaffNavigation.visibleGroup({
          'delivery',
          'qr',
        }, StaffNavigation.businessIds),
        isEmpty,
      );
      expect(StaffNavigation.bottomPrimaryIds({'delivery', 'qr'}), [
        'delivery',
        'qr',
      ]);
    },
  );
}
