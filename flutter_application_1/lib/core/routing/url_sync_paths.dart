// Pure path-mapping helpers for URL routing — no dart:js_interop dependency.
// Importable in unit tests and on any platform.
class UrlSyncPaths {
  UrlSyncPaths._();

  /// Avoids duplicate browser history entries when the active destination is
  /// tapped again. Back/Forward remains normal browser navigation.
  static bool shouldPush(String currentPath, String targetPath) =>
      currentPath != targetPath;

  // ── Staff path ↔ nav-item id ───────────────────────────────────────────

  static const Map<String, String> _staffUrlToId = {
    '/staff/dashboard': 'dashboard',
    '/staff/orders': 'orders',
    '/staff/delivery': 'delivery',
    '/staff/customers': 'customers',
    '/staff/inventory': 'inventory',
    '/staff/analytics': 'analytics',
    '/staff/logbook': 'logbook',
    '/staff/expenses': 'expenses',
    '/staff/sms': 'sms',
    '/staff/settings': 'settings',
    '/staff/archive': 'settings',
    '/admin/dashboard': 'dashboard',
    '/admin/orders': 'orders',
    '/admin/delivery': 'delivery',
    '/admin/customers': 'customers',
    '/admin/inventory': 'inventory',
    '/admin/analytics': 'analytics',
    '/admin/logbook': 'logbook',
    '/admin/expenses': 'expenses',
    '/admin/sms': 'sms',
    '/admin/settings': 'settings',
    '/admin/archive': 'settings',
    '/admin/audit': 'settings',
    '/admin/payments': 'settings',
    '/admin/branding': 'settings',
    '/admin/trust': 'settings',
    '/admin/faq': 'settings',
    '/admin/staff': 'settings',
    '/admin/resets': 'settings',
  };

  static String? staffIdFromPath(String path, {bool isAdmin = false}) {
    final settingsSection = settingsSectionFromPath(path, isAdmin: isAdmin);
    if (settingsSection != null) return 'settings';
    final id = _staffUrlToId[path];
    if (id != null) return id;
    final prefix = isAdmin ? '/admin/' : '/staff/';
    if (path.startsWith(prefix)) {
      return path.substring(prefix.length).split('/').first;
    }
    return null;
  }

  static String staffPathForId(String id, {bool isAdmin = false}) {
    const settingAliases = {
      'payments': 'store-payments',
      'branding': 'branding',
      'trust': 'quality',
      'faq': 'faq',
      'staff': 'staff',
      'resets': 'staff',
      'archive': 'records',
      'audit': 'records',
    };
    final section = settingAliases[id];
    if (id == 'settings' || section != null) {
      return staffPathForSettingsSection(
        section ?? 'store-payments',
        isAdmin: isAdmin,
      );
    }
    final suffix = id;
    return '${isAdmin ? '/admin' : '/staff'}/$suffix';
  }

  static String staffPathForSettingsSection(
    String section, {
    bool isAdmin = false,
  }) => '${isAdmin ? '/admin' : '/staff'}/settings/$section';

  static String? settingsSectionFromPath(String path, {bool isAdmin = false}) {
    final root = isAdmin ? '/admin' : '/staff';
    if (path == '$root/settings') return 'store-payments';
    if (path.startsWith('$root/settings/')) {
      final section = path.substring('$root/settings/'.length).split('/').first;
      const valid = {
        'store-payments',
        'branding',
        'quality',
        'faq',
        'staff',
        'records',
      };
      return valid.contains(section) ? section : null;
    }
    const legacy = {
      'payments': 'store-payments',
      'branding': 'branding',
      'trust': 'quality',
      'faq': 'faq',
      'staff': 'staff',
      'resets': 'staff',
      'archive': 'records',
      'audit': 'records',
    };
    if (!path.startsWith('$root/')) return null;
    return legacy[path.substring('$root/'.length).split('/').first];
  }

  // ── Customer path ↔ screen index ──────────────────────────────────────

  static const Map<int, String> _customerIndexToPath = {
    0: '/home',
    1: '/order',
    2: '/gallons',
    3: '/history',
    4: '/track',
    5: '/rewards',
    6: '/messages',
    7: '/profile',
  };

  static const Map<String, int> _customerPathToIndex = {
    '/home': 0,
    '/order': 1,
    '/gallons': 2,
    '/history': 3,
    '/track': 4,
    '/rewards': 5,
    '/messages': 6,
    '/profile': 7,
  };

  static int? customerIndexFromPath(String path) => _customerPathToIndex[path];

  static String customerPathForIndex(int index) =>
      _customerIndexToPath[index] ?? '/home';

  // ── Redirect-after-login ───────────────────────────────────────────────

  static String? pendingRedirectPath;

  static void saveRedirectPath(String path) {
    if (path == '/' ||
        path == '/staff' ||
        path == '/admin' ||
        path == '/customer' ||
        path.startsWith('/register') ||
        path.startsWith('/join')) {
      return;
    }
    pendingRedirectPath ??= path;
  }

  static String? consumeRedirectPath() {
    final p = pendingRedirectPath;
    pendingRedirectPath = null;
    return p;
  }
}
