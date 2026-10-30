// Unit tests for UrlSync path-mapping helpers (item 1 — URL routing).
// These functions are pure Dart and never call dart:js_interop, so they work
// in every test environment without mocking browser APIs.
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/core/routing/url_sync_paths.dart';

void main() {
  group('browser history', () {
    test('pushes real navigation but suppresses duplicate destinations', () {
      expect(UrlSyncPaths.shouldPush('/home', '/order'), isTrue);
      expect(UrlSyncPaths.shouldPush('/home', '/home'), isFalse);
      expect(
        UrlSyncPaths.shouldPush(
          '/admin/settings/faq',
          '/admin/settings/quality',
        ),
        isTrue,
      );
    });
  });

  // ── staffIdFromPath ─────────────────────────────────────────────────────

  group('staffIdFromPath (staff portal)', () {
    test('exact match for all canonical paths', () {
      final expected = {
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
      };
      for (final e in expected.entries) {
        expect(
          UrlSyncPaths.staffIdFromPath(e.key),
          e.value,
          reason: '${e.key} → ${e.value}',
        );
      }
    });

    test('falls back to segment after /staff/ for unknown paths', () {
      expect(UrlSyncPaths.staffIdFromPath('/staff/qr'), 'qr');
      expect(UrlSyncPaths.staffIdFromPath('/staff/audit'), 'settings');
      expect(UrlSyncPaths.staffIdFromPath('/staff/resets'), 'settings');
    });

    test('returns null for truly unrelated paths', () {
      expect(UrlSyncPaths.staffIdFromPath('/'), isNull);
      expect(UrlSyncPaths.staffIdFromPath('/order'), isNull);
      expect(UrlSyncPaths.staffIdFromPath('/customer/home'), isNull);
    });
  });

  group('staffIdFromPath (admin portal)', () {
    test('exact match for all canonical admin paths', () {
      final expected = {
        '/admin/dashboard': 'dashboard',
        '/admin/orders': 'orders',
        '/admin/settings': 'settings',
      };
      for (final e in expected.entries) {
        expect(
          UrlSyncPaths.staffIdFromPath(e.key, isAdmin: true),
          e.value,
          reason: '${e.key} → ${e.value}',
        );
      }
    });

    test('fallback works for admin portal', () {
      expect(
        UrlSyncPaths.staffIdFromPath('/admin/staff', isAdmin: true),
        'settings',
      );
    });
  });

  // ── staffPathForId ──────────────────────────────────────────────────────

  group('staffPathForId', () {
    test('generates correct staff paths', () {
      expect(UrlSyncPaths.staffPathForId('dashboard'), '/staff/dashboard');
      expect(UrlSyncPaths.staffPathForId('orders'), '/staff/orders');
      expect(
        UrlSyncPaths.staffPathForId('settings'),
        '/staff/settings/store-payments',
      );
    });

    test('generates correct admin paths', () {
      expect(
        UrlSyncPaths.staffPathForId('dashboard', isAdmin: true),
        '/admin/dashboard',
      );
      expect(
        UrlSyncPaths.staffPathForId('settings', isAdmin: true),
        '/admin/settings/store-payments',
      );
    });

    test('round-trips: staffIdFromPath ∘ staffPathForId = id', () {
      for (final id in [
        'dashboard',
        'orders',
        'delivery',
        'analytics',
        'sms',
        'settings',
      ]) {
        final path = UrlSyncPaths.staffPathForId(id);
        expect(
          UrlSyncPaths.staffIdFromPath(path),
          id,
          reason: 'round-trip for $id',
        );
      }
    });

    test('legacy settings ids map into the settings hub', () {
      expect(
        UrlSyncPaths.staffPathForId('payments'),
        '/staff/settings/store-payments',
      );
      expect(
        UrlSyncPaths.staffPathForId('branding'),
        '/staff/settings/branding',
      );
      expect(UrlSyncPaths.staffIdFromPath('/staff/settings'), 'settings');
      expect(UrlSyncPaths.staffIdFromPath('/staff/archive'), 'settings');
    });

    test('each settings section has a stable staff and admin URL', () {
      for (final section in [
        'store-payments',
        'branding',
        'quality',
        'faq',
        'staff',
        'records',
      ]) {
        final staffPath = UrlSyncPaths.staffPathForSettingsSection(section);
        final adminPath = UrlSyncPaths.staffPathForSettingsSection(
          section,
          isAdmin: true,
        );
        expect(UrlSyncPaths.settingsSectionFromPath(staffPath), section);
        expect(
          UrlSyncPaths.settingsSectionFromPath(adminPath, isAdmin: true),
          section,
        );
        expect(UrlSyncPaths.staffIdFromPath(staffPath), 'settings');
        expect(
          UrlSyncPaths.staffIdFromPath(adminPath, isAdmin: true),
          'settings',
        );
      }
    });
  });

  // ── customerIndexFromPath ───────────────────────────────────────────────

  group('customerIndexFromPath', () {
    test('maps all known paths to correct indices', () {
      final expected = {
        '/home': 0,
        '/order': 1,
        '/gallons': 2,
        '/history': 3,
        '/track': 4,
        '/rewards': 5,
        '/messages': 6,
        '/profile': 7,
      };
      for (final e in expected.entries) {
        expect(
          UrlSyncPaths.customerIndexFromPath(e.key),
          e.value,
          reason: '${e.key} → ${e.value}',
        );
      }
    });

    test('returns null for unknown paths', () {
      expect(UrlSyncPaths.customerIndexFromPath('/'), isNull);
      expect(UrlSyncPaths.customerIndexFromPath('/unknown'), isNull);
      expect(UrlSyncPaths.customerIndexFromPath('/staff/orders'), isNull);
    });
  });

  // ── customerPathForIndex ────────────────────────────────────────────────

  group('customerPathForIndex', () {
    test('maps all indices to correct paths', () {
      final expected = {
        0: '/home',
        1: '/order',
        2: '/gallons',
        3: '/history',
        4: '/track',
        5: '/rewards',
        6: '/messages',
        7: '/profile',
      };
      for (final e in expected.entries) {
        expect(
          UrlSyncPaths.customerPathForIndex(e.key),
          e.value,
          reason: '${e.key} → ${e.value}',
        );
      }
    });

    test('unknown index falls back to /home', () {
      expect(UrlSyncPaths.customerPathForIndex(99), '/home');
    });

    test(
      'round-trips: customerIndexFromPath ∘ customerPathForIndex = index',
      () {
        for (var i = 0; i <= 7; i++) {
          final path = UrlSyncPaths.customerPathForIndex(i);
          expect(
            UrlSyncPaths.customerIndexFromPath(path),
            i,
            reason: 'round-trip for $i',
          );
        }
      },
    );
  });

  // ── redirect path ───────────────────────────────────────────────────────

  group('pendingRedirectPath save/consume', () {
    setUp(() {
      // Clear any state from prior tests.
      UrlSyncPaths.pendingRedirectPath = null;
    });

    test('saveRedirectPath stores a non-root path', () {
      UrlSyncPaths.saveRedirectPath('/staff/orders');
      expect(UrlSyncPaths.pendingRedirectPath, '/staff/orders');
    });

    test('saveRedirectPath ignores root, portal roots, /register, /join', () {
      for (final ignored in [
        '/',
        '/staff',
        '/admin',
        '/customer',
        '/register',
        '/join/abc123',
      ]) {
        UrlSyncPaths.pendingRedirectPath = null;
        UrlSyncPaths.saveRedirectPath(ignored);
        expect(
          UrlSyncPaths.pendingRedirectPath,
          isNull,
          reason: '"$ignored" should be ignored',
        );
      }
    });

    test('saveRedirectPath does not overwrite an existing value', () {
      UrlSyncPaths.saveRedirectPath('/staff/orders');
      UrlSyncPaths.saveRedirectPath('/staff/dashboard');
      expect(UrlSyncPaths.pendingRedirectPath, '/staff/orders');
    });

    test('consumeRedirectPath returns and clears the saved path', () {
      UrlSyncPaths.saveRedirectPath('/admin/analytics');
      final path = UrlSyncPaths.consumeRedirectPath();
      expect(path, '/admin/analytics');
      expect(UrlSyncPaths.pendingRedirectPath, isNull);
    });

    test('consumeRedirectPath returns null when nothing was saved', () {
      expect(UrlSyncPaths.consumeRedirectPath(), isNull);
    });
  });
}
