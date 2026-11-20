import 'package:flutter_application_1/core/models/staff_role.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('missing / unknown staff role = Staff (all)', () {
    expect(StaffRole.of(null), StaffRole.all);
    expect(StaffRole.of('Janitor'), StaffRole.all);
    expect(StaffRole.of('Rider'), StaffRole.rider);
  });

  test('screens per role', () {
    Set<String> screens(String s) => {
      for (final id in ['dashboard', 'orders', 'qr', 'delivery', 'inventory', 'customers',
                        'inbox', 'sms', ...StaffRole.adminOnly])
        if (StaffRole.canSee('staff', s, id)) id,
    };
    expect(screens(StaffRole.cashier), {'orders', 'customers', 'inbox'});
    expect(screens(StaffRole.rider), {'delivery', 'qr'});
    expect(screens(StaffRole.refiller), {'orders', 'delivery', 'inventory', 'qr'});
    expect(screens(StaffRole.all),
        {'dashboard', 'orders', 'qr', 'delivery', 'inventory', 'customers', 'inbox', 'sms'});
    for (final id in StaffRole.adminOnly) {
      expect(StaffRole.canSee('staff', StaffRole.all, id), isFalse, reason: id);
      expect(StaffRole.canSee('admin', '', id), isTrue, reason: id);
    }
    expect(StaffRole.canSee('customer', StaffRole.all, 'orders'), isFalse);
  });

  test('actions per role', () {
    expect(StaffRole.canSell('staff', StaffRole.cashier), isTrue);
    expect(StaffRole.canSell('staff', StaffRole.rider), isFalse);
    expect(StaffRole.canTakePayment('staff', StaffRole.rider), isTrue);
    expect(StaffRole.canTakePayment('staff', StaffRole.refiller), isFalse);
    expect(StaffRole.canVerifyCustomer('staff', StaffRole.refiller), isFalse);
    expect(StaffRole.canVerifyCustomer('staff', StaffRole.rider), isTrue);
    expect(StaffRole.canEditInventory('staff', StaffRole.refiller), isTrue);
    expect(StaffRole.canEditInventory('staff', StaffRole.cashier), isFalse);
    expect(StaffRole.canSetStatus('staff', StaffRole.refiller, 'Ready for Pickup'), isTrue);
    expect(StaffRole.canSetStatus('staff', StaffRole.refiller, 'Delivered'), isFalse);
    expect(StaffRole.canSetStatus('staff', StaffRole.rider, 'Delivered'), isTrue);
    expect(StaffRole.canSetStatus('staff', StaffRole.rider, 'Cancelled'), isFalse);
    expect(StaffRole.canSetStatus('admin', '', 'Cancelled'), isTrue);
    expect(StaffRole.canArchive('staff', StaffRole.refiller), isFalse);
  });
}
