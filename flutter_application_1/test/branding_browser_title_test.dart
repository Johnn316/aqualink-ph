import 'package:flutter/foundation.dart';
import 'package:flutter_application_1/core/services/staff_browser_title_sync.dart';
import 'package:flutter_application_1/features/admin/branding_editor_sync.dart';
import 'package:flutter_test/flutter_test.dart';

class _TrackingNotifier extends ChangeNotifier {
  int listenerCount = 0;

  @override
  void addListener(VoidCallback listener) {
    listenerCount++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    listenerCount--;
    super.removeListener(listener);
  }
}

void main() {
  group('Staff/Admin browser title synchronization', () {
    test('branding and notification changes preserve title formatting', () {
      final branding = _TrackingNotifier();
      var stationName = 'First Station';
      var count = 0;
      final writes = <String>[];
      final sync = StaffBrowserTitleSync(
        brandingNotifier: branding,
        stationName: () => stationName,
        notificationCount: () => count,
        setTitle: writes.add,
      )..start();

      expect(writes, ['First Station · AquaLink PH']);

      count = 3;
      sync.update();
      expect(writes.last, '(3) First Station · AquaLink PH');

      stationName = 'Updated Station';
      branding.notifyListeners();
      expect(writes.last, '(3) Updated Station · AquaLink PH');

      count = 0;
      sync.update();
      expect(writes.last, 'Updated Station · AquaLink PH');

      sync.dispose();
      branding.dispose();
    });

    test('fallback notification resets title after sign-out', () {
      final branding = _TrackingNotifier();
      var stationName = 'Authenticated Station';
      final writes = <String>[];
      final sync = StaffBrowserTitleSync(
        brandingNotifier: branding,
        stationName: () => stationName,
        notificationCount: () => 0,
        setTitle: writes.add,
      )..start();

      stationName = 'Edelycalie';
      branding.notifyListeners();

      expect(writes.last, 'Edelycalie · AquaLink PH');
      sync.dispose();
      branding.dispose();
    });

    test(
      'start is idempotent, duplicate writes are skipped, and dispose detaches',
      () {
        final branding = _TrackingNotifier();
        var stationName = 'Station';
        final writes = <String>[];
        final sync = StaffBrowserTitleSync(
          brandingNotifier: branding,
          stationName: () => stationName,
          notificationCount: () => 1,
          setTitle: writes.add,
        );

        sync.start();
        sync.start();
        expect(branding.listenerCount, 1);
        expect(writes, hasLength(1));

        branding.notifyListeners();
        sync.update();
        expect(writes, hasLength(1));

        sync.dispose();
        expect(branding.listenerCount, 0);
        stationName = 'Stale Station';
        branding.notifyListeners();
        expect(writes, hasLength(1));

        branding.dispose();
      },
    );
  });

  test('Admin Branding description states the supported scope only', () {
    expect(
      adminBrandingScopeDescription,
      'Station name and tagline appear in supported signed-in headers, '
      'navigation, and receipts.',
    );
    expect(adminBrandingScopeDescription, isNot(contains('throughout')));
    expect(adminBrandingScopeDescription, isNot(contains('logo')));
    expect(adminBrandingScopeDescription, isNot(contains('login')));
  });
}
