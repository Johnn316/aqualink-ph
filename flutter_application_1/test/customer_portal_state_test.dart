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
    test('financial data distinguishes loading, error and ready states', () {
      expect(
        CustomerFinancialState.resolve(hasData: false, hasError: false),
        CustomerFinancialLoadState.loading,
      );
      expect(
        CustomerFinancialState.resolve(hasData: false, hasError: true),
        CustomerFinancialLoadState.error,
      );
      expect(
        CustomerFinancialState.resolve(hasData: true, hasError: false),
        CustomerFinancialLoadState.ready,
      );
    });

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

    test('mobile widths stack and 1366px keeps the wide product layout', () {
      for (final width in [320.0, 375.0, 390.0, 430.0]) {
        expect(
          CustomerOrderReadiness.productLayoutForViewport(width),
          CustomerOrderProductLayout.stacked,
          reason: '$width px should use the constrained product layout',
        );
      }
      expect(
        CustomerOrderReadiness.productLayoutForViewport(1366),
        CustomerOrderProductLayout.sideBySide,
      );
    });
  });

  group('refill gallon pagination and selection', () {
    List<String> gallons(int count) => [for (var i = 1; i <= count; i++) 'g$i'];

    test('zero and five gallons fit without pagination', () {
      expect(CustomerGallonPagination.totalPagesFor(0), 0);
      expect(CustomerGallonPagination.pageItems(<String>[], 0), isEmpty);
      expect(CustomerGallonPagination.totalPagesFor(5), 1);
      expect(CustomerGallonPagination.shouldShowControls(0), isFalse);
      expect(CustomerGallonPagination.shouldShowControls(5), isFalse);
      expect(CustomerGallonPagination.pageItems(gallons(5), 0), gallons(5));
    });

    test('six, ten and twenty gallons use five entries per page', () {
      expect(CustomerGallonPagination.totalPagesFor(6), 2);
      expect(CustomerGallonPagination.shouldShowControls(6), isTrue);
      expect(CustomerGallonPagination.totalPagesFor(10), 2);
      expect(CustomerGallonPagination.totalPagesFor(20), 4);
      expect(CustomerGallonPagination.pageItems(gallons(6), 1), ['g6']);
      expect(CustomerGallonPagination.pageItems(gallons(20), 3), [
        'g16',
        'g17',
        'g18',
        'g19',
        'g20',
      ]);
    });

    test('selection persists independently of the visible page', () {
      var selected = CustomerGallonPagination.toggleSelection(
        selectedIds: <String>{},
        gallonId: 'g2',
        eligibleIds: gallons(10),
      );
      selected = CustomerGallonPagination.toggleSelection(
        selectedIds: selected,
        gallonId: 'g8',
        eligibleIds: gallons(10),
      );

      expect(selected, {'g2', 'g8'});
      expect(
        CustomerGallonPagination.pageItems(gallons(10), 0),
        contains('g2'),
      );
      expect(
        CustomerGallonPagination.pageItems(gallons(10), 1),
        contains('g8'),
      );
    });

    test('busy gallons stay unselected and realtime changes remove them', () {
      final eligibleWithoutBusy = gallons(6).where((id) => id != 'g3');
      expect(
        CustomerGallonPagination.toggleSelection(
          selectedIds: <String>{},
          gallonId: 'g3',
          eligibleIds: eligibleWithoutBusy,
        ),
        isEmpty,
      );
      expect(
        CustomerGallonPagination.reconcileSelection(
          selectedIds: {'g2', 'g3', 'g6'},
          eligibleIds: eligibleWithoutBusy,
        ),
        {'g2', 'g6'},
      );
    });

    test('select all spans pages and respects the callable limit of ten', () {
      final selected = CustomerGallonPagination.selectAcrossAllPages(
        selectedIds: <String>{},
        eligibleIds: gallons(20),
      );
      expect(selected.length, CustomerGallonPagination.maxSelection);
      expect(selected, gallons(10).toSet());
      expect(
        CustomerGallonPagination.selectAcrossAllPages(
          selectedIds: selected,
          eligibleIds: gallons(20),
        ),
        isEmpty,
      );
    });

    test('manual selection cannot exceed the callable limit', () {
      var selected = gallons(10).toSet();
      selected = CustomerGallonPagination.toggleSelection(
        selectedIds: selected,
        gallonId: 'g11',
        eligibleIds: gallons(20),
      );
      expect(selected.length, 10);
      expect(selected, isNot(contains('g11')));
    });

    test('removed gallons are stale selections and are discarded', () {
      expect(
        CustomerGallonPagination.reconcileSelection(
          selectedIds: {'g1', 'g6'},
          eligibleIds: gallons(5),
        ),
        {'g1'},
      );
    });

    test('page index clamps when realtime data shrinks', () {
      expect(
        CustomerGallonPagination.clampPageIndex(pageIndex: 3, itemCount: 6),
        1,
      );
      expect(
        CustomerGallonPagination.clampPageIndex(pageIndex: 3, itemCount: 0),
        0,
      );
    });

    test('selected count produces the unchanged refill total', () {
      expect(
        CustomerGallonPagination.totalPrice(selectedCount: 6, price: 35),
        210,
      );
    });

    test('390px and 1366px use stable pagination control layouts', () {
      expect(
        CustomerGallonPagination.controlsLayoutForViewport(390),
        CustomerGallonPaginationLayout.stacked,
      );
      expect(
        CustomerGallonPagination.controlsLayoutForViewport(1366),
        CustomerGallonPaginationLayout.inline,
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

  group('compact checkout state', () {
    test('changed address cannot inherit a mismatched saved map pin', () {
      expect(
        CustomerCheckoutAddress.canReuseSavedCoordinates(
          savedAddress: ' 12 Rizal Street ',
          orderAddress: '12 rizal street',
          savedLat: 14.5,
          savedLng: 121.0,
        ),
        isTrue,
      );
      expect(
        CustomerCheckoutAddress.canReuseSavedCoordinates(
          savedAddress: '12 Rizal Street',
          orderAddress: '99 Mabini Street',
          savedLat: 14.5,
          savedLng: 121.0,
        ),
        isFalse,
      );
      expect(
        CustomerCheckoutAddress.canReuseSavedCoordinates(
          savedAddress: '12 Rizal Street',
          orderAddress: '12 Rizal Street',
          savedLat: null,
          savedLng: 121.0,
        ),
        isFalse,
      );
    });

    test('submission gate rejects a duplicate until the request finishes', () {
      final gate = CustomerCheckoutSubmissionGate();
      expect(gate.tryStart(), isTrue);
      expect(gate.inFlight, isTrue);
      expect(gate.tryStart(), isFalse);
      gate.finish();
      expect(gate.inFlight, isFalse);
      expect(gate.tryStart(), isTrue);
    });

    test('review keeps checkout details and calculates the exact total', () {
      final review = CustomerCheckoutReview(
        category: 'Refill',
        quantity: 3,
        gallonCodes: const ['G-001', 'G-002', 'G-003'],
        orderType: 'Delivery',
        address: '12 Rizal Street',
        paymentMethod: 'GCash',
        notes: 'Blue gate',
        unitPrice: 35,
      );

      expect(review.total, 105);
      expect(review.gallonCodes, hasLength(3));
      expect(review.deliverySummary, '12 Rizal Street');
      expect(review.paymentMethod, 'GCash');
      expect(review.notes, 'Blue gate');
    });

    test('pickup review does not require or display a delivery address', () {
      final review = CustomerCheckoutReview(
        category: 'New Gallon',
        quantity: 2,
        gallonCodes: const [],
        orderType: 'Pick-up',
        address: '',
        paymentMethod: 'Cash',
        notes: '',
        unitPrice: 220,
      );

      expect(review.total, 440);
      expect(review.deliverySummary, 'Pick-up');
    });
  });
}
