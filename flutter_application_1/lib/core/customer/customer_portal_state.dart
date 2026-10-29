enum CustomerAccountStage {
  profileLoading,
  profileError,
  missingProfile,
  forcePasswordChange,
  onboardingRequired,
  dashboardReady,
}

class CustomerAccountGate {
  const CustomerAccountGate._();

  static CustomerAccountStage resolve({
    required bool profileResolved,
    required bool profileExists,
    required bool hasError,
    Map<String, dynamic>? profile,
  }) {
    if (!profileResolved) return CustomerAccountStage.profileLoading;
    if (hasError) return CustomerAccountStage.profileError;
    if (!profileExists || profile == null) {
      return CustomerAccountStage.missingProfile;
    }
    if (profile['mustChangePassword'] == true) {
      return CustomerAccountStage.forcePasswordChange;
    }
    // Registration explicitly writes false. A missing field belongs to a
    // legacy/existing account and must never restart onboarding.
    if (profile['onboardingComplete'] == false) {
      return CustomerAccountStage.onboardingRequired;
    }
    return CustomerAccountStage.dashboardReady;
  }
}

class CustomerDashboardStats {
  const CustomerDashboardStats({
    required this.totalOrders,
    required this.activeOrders,
    required this.stamps,
  });

  final int totalOrders;
  final int activeOrders;
  final int stamps;

  static CustomerDashboardStats? resolve({
    required bool profileResolved,
    required bool ordersResolved,
    required int stamps,
    required Iterable<String> orderStatuses,
  }) {
    if (!profileResolved || !ordersResolved) return null;
    const done = {'Delivered', 'Picked Up', 'Completed', 'Cancelled'};
    final statuses = orderStatuses.toList();
    return CustomerDashboardStats(
      totalOrders: statuses.length,
      activeOrders: statuses.where((status) => !done.contains(status)).length,
      stamps: stamps,
    );
  }
}

enum CustomerFinancialLoadState { loading, error, ready }

class CustomerFinancialState {
  const CustomerFinancialState._();

  static CustomerFinancialLoadState resolve({
    required bool hasData,
    required bool hasError,
  }) {
    if (hasError) return CustomerFinancialLoadState.error;
    if (!hasData) return CustomerFinancialLoadState.loading;
    return CustomerFinancialLoadState.ready;
  }
}

enum CustomerOrderProductLayout { stacked, sideBySide }

enum CustomerGallonPaginationLayout { stacked, inline }

class CustomerOrderReadiness {
  const CustomerOrderReadiness._();

  static bool isReady({
    required bool profileResolved,
    required bool gallonsResolved,
    required bool inventoryResolved,
  }) => profileResolved && gallonsResolved && inventoryResolved;

  static CustomerOrderProductLayout productLayoutForViewport(double width) {
    final contentWidth = (width - 32).clamp(0, 500).toDouble();
    return contentWidth < 420
        ? CustomerOrderProductLayout.stacked
        : CustomerOrderProductLayout.sideBySide;
  }
}

/// Pure pagination and selection rules for the customer refill selector.
///
/// The 10-gallon maximum mirrors `parseRefillRequest` in
/// `functions/src/refill.ts`; the backend remains the source of truth.
class CustomerGallonPagination {
  const CustomerGallonPagination._();

  static const int pageSize = 5;
  static const int maxSelection = 10;

  static int totalPagesFor(int itemCount) =>
      itemCount <= 0 ? 0 : (itemCount + pageSize - 1) ~/ pageSize;

  static bool shouldShowControls(int itemCount) => itemCount > pageSize;

  static int clampPageIndex({required int pageIndex, required int itemCount}) {
    final pages = totalPagesFor(itemCount);
    if (pages == 0) return 0;
    return pageIndex.clamp(0, pages - 1);
  }

  static List<T> pageItems<T>(List<T> items, int pageIndex) {
    final page = clampPageIndex(pageIndex: pageIndex, itemCount: items.length);
    final start = page * pageSize;
    final end = (start + pageSize).clamp(0, items.length);
    return items.sublist(start, end);
  }

  static Set<String> reconcileSelection({
    required Set<String> selectedIds,
    required Iterable<String> eligibleIds,
  }) {
    final selected = <String>{};
    for (final id in eligibleIds) {
      if (selectedIds.contains(id)) selected.add(id);
      if (selected.length == maxSelection) break;
    }
    return selected;
  }

  static Set<String> toggleSelection({
    required Set<String> selectedIds,
    required String gallonId,
    required Iterable<String> eligibleIds,
  }) {
    final eligible = eligibleIds.toSet();
    final next = reconcileSelection(
      selectedIds: selectedIds,
      eligibleIds: eligible,
    );
    if (next.remove(gallonId)) return next;
    if (!eligible.contains(gallonId) || next.length >= maxSelection) {
      return next;
    }
    return next..add(gallonId);
  }

  /// Selects eligible gallons across every page, capped at the callable's
  /// maximum. Repeating the action deselects those gallons.
  static Set<String> selectAcrossAllPages({
    required Set<String> selectedIds,
    required Iterable<String> eligibleIds,
  }) {
    final eligible = eligibleIds.toList(growable: false);
    final target = eligible.take(maxSelection).toSet();
    if (target.isNotEmpty && target.every(selectedIds.contains)) return {};
    return target;
  }

  static double totalPrice({
    required int selectedCount,
    required double price,
  }) => selectedCount * price;

  static CustomerGallonPaginationLayout controlsLayoutForViewport(
    double width,
  ) => width < 480
      ? CustomerGallonPaginationLayout.stacked
      : CustomerGallonPaginationLayout.inline;
}

class CustomerCheckoutSubmissionGate {
  bool _inFlight = false;

  bool get inFlight => _inFlight;

  bool tryStart() {
    if (_inFlight) return false;
    _inFlight = true;
    return true;
  }

  void finish() => _inFlight = false;
}

class CustomerCheckoutAddress {
  const CustomerCheckoutAddress._();

  static bool canReuseSavedCoordinates({
    required String savedAddress,
    required String orderAddress,
    required double? savedLat,
    required double? savedLng,
  }) =>
      savedLat != null &&
      savedLng != null &&
      savedAddress.trim().toLowerCase() == orderAddress.trim().toLowerCase();
}

class CustomerCheckoutReview {
  const CustomerCheckoutReview({
    required this.category,
    required this.quantity,
    required this.gallonCodes,
    required this.orderType,
    required this.address,
    required this.paymentMethod,
    required this.notes,
    required this.unitPrice,
  });

  final String category;
  final int quantity;
  final List<String> gallonCodes;
  final String orderType;
  final String address;
  final String paymentMethod;
  final String notes;
  final double unitPrice;

  double get total => quantity * unitPrice;
  String get deliverySummary => orderType == 'Delivery' ? address : 'Pick-up';
}

/// Prevents realtime profile snapshots from replacing text the customer has
/// edited locally but has not saved yet.
class CustomerProfileDraftGuard {
  bool _dirty = false;

  bool get shouldAcceptRemoteText => !_dirty;

  void markEdited() => _dirty = true;

  void markSynced() => _dirty = false;
}
