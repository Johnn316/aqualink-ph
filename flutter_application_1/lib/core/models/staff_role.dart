/// Staff roles (users/{uid}.staffRole). Admins are not limited by these.
/// Existing staff without a value default to "Staff (all)" — the access
/// they had before roles existed. firestore.rules enforces the key
/// boundaries (staffRole() there must stay in sync with this file).
class StaffRole {
  static const all = 'Staff (all)';
  static const cashier = 'Cashier';
  static const rider = 'Rider';
  static const refiller = 'Refiller';
  static const values = [all, cashier, rider, refiller];

  static String of(String? raw) => values.contains(raw) ? raw! : all;

  static const _screens = <String, Set<String>>{
    all: {
      'dashboard',
      'orders',
      'qr',
      'delivery',
      'inventory',
      'customers',
      'inbox',
      'sms',
    },
    cashier: {'orders', 'customers', 'inbox'},
    rider: {'delivery', 'qr'},
    refiller: {'orders', 'delivery', 'inventory', 'qr'},
  };

  /// Admin-only screens.
  static const adminOnly = {
    'analytics',
    'expenses',
    'logbook',
    'staff',
    'resets',
    'payments',
    'archive',
    'audit',
    'faq',
    'trust',
    'branding',
    'settings',
  };

  static bool canSee(String role, String staffRole, String screen) {
    if (role == 'admin') return true;
    if (role != 'staff') return false;
    return _screens[of(staffRole)]!.contains(screen);
  }

  // ── Actions inside shared screens ───────────────────────────────────────
  static bool _isAdmin(String role) => role == 'admin';

  /// Walk-in Quick Sale / New Order on behalf of a customer.
  static bool canSell(String role, String s) =>
      _isAdmin(role) || {all, cashier}.contains(of(s));

  /// Collect payment / mark paid. Riders collect at delivery.
  static bool canTakePayment(String role, String s) =>
      _isAdmin(role) || {all, cashier, rider}.contains(of(s));

  /// Verify, block, or unblock a customer at the counter or delivery door.
  static bool canVerifyCustomer(String role, String s) =>
      _isAdmin(role) || {all, cashier, rider}.contains(of(s));

  /// Statuses a staff role may move an order to.
  static bool canSetStatus(String role, String s, String status) {
    if (_isAdmin(role)) return true;
    switch (of(s)) {
      case refiller:
        return const {
          'Gallons Collected',
          'Refilling',
          'Ready for Pickup',
          'In Transit',
        }.contains(status);
      case rider:
        return const {
          'On the Way to Pick Up',
          'Gallons Collected',
          'In Transit',
          'Delivered',
          'Picked Up',
        }.contains(status);
      case cashier:
        return const {
          'Confirmed',
          'Picked Up',
          'Completed',
          'Cancelled',
        }.contains(status);
      default:
        return true;
    }
  }

  /// Archive orders / customers / gallons.
  static bool canArchive(String role, String s) =>
      _isAdmin(role) || {all, cashier}.contains(of(s));

  /// Change inventory totals (stock in, damaged, new items).
  static bool canEditInventory(String role, String s) =>
      _isAdmin(role) || {all, refiller}.contains(of(s));

  static String describe(String s) => switch (of(s)) {
    cashier => 'Orders, Quick Sale, Collect payment, Customers, Inbox',
    rider => 'Delivery (status steps + collect at delivery), QR',
    refiller => 'Orders and Delivery (pickup / refilling), Inventory, QR',
    _ => 'All staff screens',
  };
}
