// Pure path-mapping helpers for URL routing — no dart:js_interop dependency.
// Importable in unit tests and on any platform.
class UrlSyncPaths {
  UrlSyncPaths._();

  // ── Staff path ↔ nav-item id ───────────────────────────────────────────

  static const Map<String, String> _staffUrlToId = {
    '/staff/dashboard': 'dashboard',
    '/staff/orders':    'orders',
    '/staff/delivery':  'delivery',
    '/staff/customers': 'customers',
    '/staff/inventory': 'inventory',
    '/staff/analytics': 'analytics',
    '/staff/logbook':   'logbook',
    '/staff/expenses':  'expenses',
    '/staff/sms':       'sms',
    '/staff/settings':  'payments',
    '/staff/archive':   'archive',
    '/admin/dashboard': 'dashboard',
    '/admin/orders':    'orders',
    '/admin/delivery':  'delivery',
    '/admin/customers': 'customers',
    '/admin/inventory': 'inventory',
    '/admin/analytics': 'analytics',
    '/admin/logbook':   'logbook',
    '/admin/expenses':  'expenses',
    '/admin/sms':       'sms',
    '/admin/settings':  'payments',
    '/admin/archive':   'archive',
  };

  static String? staffIdFromPath(String path, {bool isAdmin = false}) {
    final id = _staffUrlToId[path];
    if (id != null) return id;
    final prefix = isAdmin ? '/admin/' : '/staff/';
    if (path.startsWith(prefix)) {
      return path.substring(prefix.length).split('/').first;
    }
    return null;
  }

  static String staffPathForId(String id, {bool isAdmin = false}) {
    const canonicalSuffix = {'payments': 'settings'};
    final suffix = canonicalSuffix[id] ?? id;
    return '${isAdmin ? '/admin' : '/staff'}/$suffix';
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
    '/home':     0,
    '/order':    1,
    '/gallons':  2,
    '/history':  3,
    '/track':    4,
    '/rewards':  5,
    '/messages': 6,
    '/profile':  7,
  };

  static int? customerIndexFromPath(String path) =>
      _customerPathToIndex[path];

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
