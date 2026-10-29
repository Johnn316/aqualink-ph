import 'package:flutter_application_1/core/customer/customer_location_flow.dart';
import 'package:flutter_application_1/core/customer/customer_portal_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('customer account gate', () {
    test('delayed profile stays loading instead of showing the dashboard', () {
      expect(
        CustomerAccountGate.resolve(
          profileResolved: false,
          profileExists: false,
          hasError: false,
        ),
        CustomerAccountStage.profileLoading,
      );
    });

    test('completed existing account goes directly to the dashboard', () {
      expect(
        CustomerAccountGate.resolve(
          profileResolved: true,
          profileExists: true,
          hasError: false,
          profile: const {'onboardingComplete': true},
        ),
        CustomerAccountStage.dashboardReady,
      );
    });

    test('legacy account with no onboarding flag is not restarted', () {
      expect(
        CustomerAccountGate.resolve(
          profileResolved: true,
          profileExists: true,
          hasError: false,
          profile: const {},
        ),
        CustomerAccountStage.dashboardReady,
      );
    });

    test('new registration enters onboarding before the dashboard', () {
      expect(
        CustomerAccountGate.resolve(
          profileResolved: true,
          profileExists: true,
          hasError: false,
          profile: const {'onboardingComplete': false},
        ),
        CustomerAccountStage.onboardingRequired,
      );
    });

    test(
      'missing and failed profiles remain actionable non-dashboard states',
      () {
        expect(
          CustomerAccountGate.resolve(
            profileResolved: true,
            profileExists: false,
            hasError: false,
          ),
          CustomerAccountStage.missingProfile,
        );
        expect(
          CustomerAccountGate.resolve(
            profileResolved: true,
            profileExists: false,
            hasError: true,
          ),
          CustomerAccountStage.profileError,
        );
      },
    );
  });

  group('dashboard loading and real zero values', () {
    test('unresolved orders never become placeholder zeroes', () {
      expect(
        CustomerDashboardStats.resolve(
          profileResolved: true,
          ordersResolved: false,
          stamps: 11,
          orderStatuses: const [],
        ),
        isNull,
      );
    });

    test('real zeroes appear only after both sources resolve', () {
      final stats = CustomerDashboardStats.resolve(
        profileResolved: true,
        ordersResolved: true,
        stamps: 0,
        orderStatuses: const [],
      );
      expect(stats?.totalOrders, 0);
      expect(stats?.activeOrders, 0);
      expect(stats?.stamps, 0);
    });

    test('representative existing customer keeps 31 orders and 11 stamps', () {
      final statuses = [
        ...List.filled(20, 'Delivered'),
        ...List.filled(11, 'Picked Up'),
      ];
      final stats = CustomerDashboardStats.resolve(
        profileResolved: true,
        ordersResolved: true,
        stamps: 11,
        orderStatuses: statuses,
      );
      expect(stats?.totalOrders, 31);
      expect(stats?.activeOrders, 0);
      expect(stats?.stamps, 11);
    });

    test(
      'profile/rewards delay keeps all essential stats loading together',
      () {
        expect(
          CustomerDashboardStats.resolve(
            profileResolved: false,
            ordersResolved: true,
            stamps: 0,
            orderStatuses: const ['Delivered'],
          ),
          isNull,
        );
      },
    );
  });

  group('location capture and persistence', () {
    const point = (lat: 14.5995, lng: 120.9842, accuracy: 8.0);

    test(
      'successful location is returned only after matching read-back',
      () async {
        CustomerLocation? stored;
        final result = await CustomerLocationFlow.capturePersistAndVerify(
          locate: () async => point,
          persist: (value) async => stored = value,
          readBack: () async => stored,
        );
        expect(result, point);
      },
    );

    test('permission denied or unavailable location is propagated', () async {
      expect(
        CustomerLocationFlow.capturePersistAndVerify(
          locate: () => Future.error('Location access denied.'),
          persist: (_) async {},
          readBack: () async => null,
        ),
        throwsA('Location access denied.'),
      );
    });

    test('failed save is propagated and never reports success', () async {
      expect(
        CustomerLocationFlow.capturePersistAndVerify(
          locate: () async => point,
          persist: (_) => Future.error('save failed'),
          readBack: () async => point,
        ),
        throwsA('save failed'),
      );
    });

    test('mismatched or missing read-back fails verification', () async {
      expect(
        CustomerLocationFlow.capturePersistAndVerify(
          locate: () async => point,
          persist: (_) async {},
          readBack: () async => null,
        ),
        throwsStateError,
      );
    });

    test('profile patch contains only location fields', () {
      expect(CustomerLocationFlow.profileFields(point), {
        'lat': point.lat,
        'lng': point.lng,
        'locationAccuracy': point.accuracy,
      });
    });
  });

  group('order initialization and responsive layout', () {
    test('form remains hidden until profile, gallons and stock resolve', () {
      expect(
        CustomerOrderReadiness.isReady(
          profileResolved: true,
          gallonsResolved: false,
          inventoryResolved: true,
        ),
        isFalse,
      );
      expect(
        CustomerOrderReadiness.isReady(
          profileResolved: true,
          gallonsResolved: true,
          inventoryResolved: true,
        ),
        isTrue,
      );
    });

    test('390px stacks and 1366px uses the stable wide product layout', () {
      expect(
        CustomerOrderReadiness.productLayoutForViewport(390),
        CustomerOrderProductLayout.stacked,
      );
      expect(
        CustomerOrderReadiness.productLayoutForViewport(1366),
        CustomerOrderProductLayout.sideBySide,
      );
    });
  });

  group('profile draft protection', () {
    test('realtime snapshots cannot replace an unsaved local edit', () {
      final guard = CustomerProfileDraftGuard();
      expect(guard.shouldAcceptRemoteText, isTrue);

      guard.markEdited();
      expect(guard.shouldAcceptRemoteText, isFalse);

      guard.markSynced();
      expect(guard.shouldAcceptRemoteText, isTrue);
    });
  });
}
