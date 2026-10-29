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

enum CustomerOrderProductLayout { stacked, sideBySide }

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

/// Prevents realtime profile snapshots from replacing text the customer has
/// edited locally but has not saved yet.
class CustomerProfileDraftGuard {
  bool _dirty = false;

  bool get shouldAcceptRemoteText => !_dirty;

  void markEdited() => _dirty = true;

  void markSynced() => _dirty = false;
}
