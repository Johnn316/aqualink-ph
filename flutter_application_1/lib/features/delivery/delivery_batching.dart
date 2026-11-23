import 'package:flutter_application_1/core/models/staff_role.dart';
import 'package:flutter_application_1/core/services/delivery_finalization_service.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

enum DeliveryBatchAction {
  confirm,
  headOutForPickup,
  collectVerifiedPickup,
  startRefilling,
  startPreparing,
  dispatch,
  completeDelivery,
}

extension DeliveryBatchActionDetails on DeliveryBatchAction {
  String get sourceStatus => switch (this) {
    DeliveryBatchAction.confirm => 'Pending',
    DeliveryBatchAction.headOutForPickup => 'Confirmed',
    DeliveryBatchAction.collectVerifiedPickup => 'On the Way to Pick Up',
    DeliveryBatchAction.startRefilling => 'Gallons Collected',
    DeliveryBatchAction.startPreparing => 'Confirmed',
    DeliveryBatchAction.dispatch => 'Refilling',
    DeliveryBatchAction.completeDelivery => 'In Transit',
  };

  String get targetStatus => switch (this) {
    DeliveryBatchAction.confirm => 'Confirmed',
    DeliveryBatchAction.headOutForPickup => 'On the Way to Pick Up',
    DeliveryBatchAction.collectVerifiedPickup => 'Gallons Collected',
    DeliveryBatchAction.startRefilling ||
    DeliveryBatchAction.startPreparing => 'Refilling',
    DeliveryBatchAction.dispatch => 'In Transit',
    DeliveryBatchAction.completeDelivery => 'Delivered',
  };

  String get label => switch (this) {
    DeliveryBatchAction.confirm => 'Confirm orders',
    DeliveryBatchAction.headOutForPickup => 'Head out for pickup',
    DeliveryBatchAction.collectVerifiedPickup =>
      'Mark verified gallons collected',
    DeliveryBatchAction.startRefilling => 'Start refilling',
    DeliveryBatchAction.startPreparing => 'Start preparing',
    DeliveryBatchAction.dispatch => 'Out for delivery',
    DeliveryBatchAction.completeDelivery => 'Deliver reviewed orders',
  };

  String get confirmation => switch (this) {
    DeliveryBatchAction.confirm =>
      'Confirm the selected delivery orders? Each customer keeps an individual order and status update.',
    DeliveryBatchAction.headOutForPickup =>
      'Confirm that the eligible refill orders belong to this intended pickup run. This does not mean the physical gallons have been collected.',
    DeliveryBatchAction.collectVerifiedPickup =>
      'Finalize only the selected Refill orders whose physical gallons have all been individually verified. The server rechecks every order and gallon before collection.',
    DeliveryBatchAction.startRefilling =>
      'Start refilling only the eligible refill orders whose linked gallons were already collected and verified?',
    DeliveryBatchAction.startPreparing =>
      'Start preparing only the eligible New Gallon orders? Existing reserved stock will be used; no stock is deducted again.',
    DeliveryBatchAction.dispatch =>
      'Mark the selected prepared orders as Out for Delivery for this trip? Final delivery remains individual.',
    DeliveryBatchAction.completeDelivery =>
      'Every customer handoff and payment choice must be reviewed individually before final delivery.',
  };

  bool supports(OrderModel order) => switch (this) {
    DeliveryBatchAction.confirm ||
    DeliveryBatchAction.dispatch ||
    DeliveryBatchAction.completeDelivery =>
      order.isRefill || order.orderCategory == 'New Gallon',
    DeliveryBatchAction.headOutForPickup ||
    DeliveryBatchAction.collectVerifiedPickup ||
    DeliveryBatchAction.startRefilling => order.isRefill,
    DeliveryBatchAction.startPreparing => order.orderCategory == 'New Gallon',
  };

  bool get requiresLinkedRefillGallons => switch (this) {
    DeliveryBatchAction.headOutForPickup ||
    DeliveryBatchAction.collectVerifiedPickup ||
    DeliveryBatchAction.startRefilling ||
    DeliveryBatchAction.dispatch ||
    DeliveryBatchAction.completeDelivery => true,
    _ => false,
  };

  /// Delivered is never a generic status transition; it uses the dedicated
  /// reviewed finalization executor and trusted callable below.
  bool get isBatchExecutable => this != DeliveryBatchAction.completeDelivery;
}

class DeliveryBatchPolicy {
  const DeliveryBatchPolicy._();

  static const maxOrders = 10;
  static const selectableStatuses = {
    'Pending',
    'Confirmed',
    'On the Way to Pick Up',
    'Gallons Collected',
    'Refilling',
    'In Transit',
  };

  static bool canReviewDelivery(String role, String staffRole) =>
      role == 'admin' ||
      (role == 'staff' &&
          {StaffRole.all, StaffRole.rider}.contains(StaffRole.of(staffRole)));

  static List<DeliveryBatchAction> actionsFor(String role, String staffRole) =>
      role != 'admin' && role != 'staff'
      ? const []
      : [
          for (final action in DeliveryBatchAction.values)
            if (action.isBatchExecutable &&
                StaffRole.canSetStatus(role, staffRole, action.targetStatus))
              action,
        ];

  static bool hasValidRefillGallonLinks(OrderModel order) {
    if (!order.isRefill || order.gallonConflict) return false;
    final ids = order.gallonIds.map((id) => id.trim()).toList();
    return ids.isNotEmpty &&
        ids.length == order.quantity &&
        ids.every((id) => id.isNotEmpty) &&
        ids.toSet().length == ids.length;
  }

  static String? ineligibilityReason(
    OrderModel order,
    DeliveryBatchAction action, {
    required String role,
    required String staffRole,
    DeliveryPickupEvidence? pickupState,
    bool requirePickupEvidence = true,
  }) {
    if (order.id == null || order.id!.isEmpty) return 'Order ID is missing';
    if (role != 'admin' && role != 'staff') return 'Staff access is required';
    if (order.type != 'Delivery') {
      return 'Pickup and walk-in orders are excluded';
    }
    if (action == DeliveryBatchAction.completeDelivery && order.isHistorical) {
      return 'Historical orders cannot be delivered again';
    }
    if (!action.supports(order)) {
      return switch (action) {
        DeliveryBatchAction.headOutForPickup ||
        DeliveryBatchAction.collectVerifiedPickup ||
        DeliveryBatchAction.startRefilling => 'Refill orders only',
        DeliveryBatchAction.startPreparing => 'New Gallon orders only',
        _ => 'Only Refill and New Gallon orders are supported',
      };
    }
    if (!StaffRole.canSetStatus(role, staffRole, action.targetStatus)) {
      return 'Your role cannot set ${action.targetStatus}';
    }
    if (order.status != action.sourceStatus) {
      return 'Requires ${action.sourceStatus}; currently ${order.status}';
    }
    if (action == DeliveryBatchAction.completeDelivery &&
        order.gallonConflict) {
      return 'Linked gallons have a conflict; review this order individually';
    }
    if (order.isRefill && action.requiresLinkedRefillGallons) {
      if (order.gallonConflict) {
        return 'Linked gallons have a lock conflict; review this order individually';
      }
      if (!hasValidRefillGallonLinks(order)) {
        return 'Linked gallon IDs are missing or do not match the order quantity';
      }
    }
    if (action == DeliveryBatchAction.collectVerifiedPickup &&
        requirePickupEvidence) {
      return pickupVerificationSummary(order, pickupState).message;
    }
    return null;
  }

  static DeliveryPickupVerificationSummary pickupVerificationSummary(
    OrderModel order,
    DeliveryPickupEvidence? state,
  ) {
    if (state == null || state.attemptId == null || state.attemptId!.isEmpty) {
      return const DeliveryPickupVerificationSummary(
        DeliveryPickupVerificationKind.incomplete,
        'Verification has not started; open Verify Pickup',
      );
    }
    if (state.state != 'draft') {
      return DeliveryPickupVerificationSummary(
        DeliveryPickupVerificationKind.invalid,
        'Verification state is ${state.state.isEmpty ? 'invalid' : state.state}; reopen Verify Pickup',
      );
    }
    final linked = order.gallonIds.map((id) => id.trim()).toList()..sort();
    final expected = state.expectedGallonIds.map((id) => id.trim()).toList()
      ..sort();
    if (linked.length != expected.length ||
        linked.asMap().entries.any(
          (entry) => expected[entry.key] != entry.value,
        )) {
      return const DeliveryPickupVerificationSummary(
        DeliveryPickupVerificationKind.invalid,
        'Verification no longer matches the linked gallons; reopen Verify Pickup',
      );
    }
    final verified = state.verifiedGallonIds;
    if (state.entryCount != verified.length ||
        verified.any((id) => !expected.contains(id))) {
      return const DeliveryPickupVerificationSummary(
        DeliveryPickupVerificationKind.invalid,
        'Verification evidence is inconsistent; reopen Verify Pickup',
      );
    }
    final missing = expected.where((id) => !verified.contains(id)).length;
    if (missing > 0) {
      return DeliveryPickupVerificationSummary(
        DeliveryPickupVerificationKind.incomplete,
        '${verified.length}/${expected.length} verified; verify $missing remaining gallon${missing == 1 ? '' : 's'}',
      );
    }
    return const DeliveryPickupVerificationSummary(
      DeliveryPickupVerificationKind.verified,
      null,
    );
  }

  static bool isEligible(
    OrderModel order,
    DeliveryBatchAction action, {
    required String role,
    required String staffRole,
    DeliveryPickupEvidence? pickupState,
  }) =>
      ineligibilityReason(
        order,
        action,
        role: role,
        staffRole: staffRole,
        pickupState: pickupState,
      ) ==
      null;

  /// Whether an order may be intentionally added to the temporary working
  /// batch. Membership is independent of the currently selected action;
  /// detailed action validation still runs immediately before execution.
  static bool canJoinWorkingBatch(
    OrderModel order, {
    required String role,
    required String staffRole,
  }) {
    return (role == 'admin' || role == 'staff') &&
        order.id != null &&
        order.id!.isNotEmpty &&
        !order.isHistorical &&
        order.type == 'Delivery' &&
        (order.isRefill || order.orderCategory == 'New Gallon') &&
        selectableStatuses.contains(order.status);
  }
}

enum DeliveryPickupVerificationKind { verified, incomplete, invalid }

class DeliveryPickupEvidence {
  const DeliveryPickupEvidence({
    required this.attemptId,
    required this.state,
    required this.expectedGallonIds,
    required this.verifiedGallonIds,
    required this.entryCount,
  });

  final String? attemptId;
  final String state;
  final List<String> expectedGallonIds;
  final Set<String> verifiedGallonIds;
  final int entryCount;
}

class DeliveryPickupVerificationSummary {
  const DeliveryPickupVerificationSummary(this.kind, this.message);

  final DeliveryPickupVerificationKind kind;
  final String? message;
}

class DeliveryBatchSelection {
  final Set<String> _ids = {};

  Set<String> get ids => Set.unmodifiable(_ids);
  int get count => _ids.length;
  bool contains(String id) => _ids.contains(id);

  bool toggle(String id, bool selected) {
    if (selected) {
      if (_ids.length >= DeliveryBatchPolicy.maxOrders && !_ids.contains(id)) {
        return false;
      }
      _ids.add(id);
    } else {
      _ids.remove(id);
    }
    return true;
  }

  void selectAll(
    Iterable<OrderModel> orders,
    DeliveryBatchAction action, {
    required String role,
    required String staffRole,
    bool Function(OrderModel order)? eligibilityOverride,
  }) {
    for (final order in orders) {
      if (_ids.length >= DeliveryBatchPolicy.maxOrders) break;
      final eligible =
          eligibilityOverride?.call(order) ??
          DeliveryBatchPolicy.isEligible(
            order,
            action,
            role: role,
            staffRole: staffRole,
          );
      if (eligible) {
        _ids.add(order.id!);
      }
    }
  }

  /// Removes only orders that left the supported active Delivery workflow.
  /// Filters, pages, actions and compatible status changes do not alter
  /// intentional working-batch membership.
  Set<String> reconcileActive(Iterable<OrderModel> orders) {
    final active = orders
        .where(
          (order) =>
              order.id != null &&
              order.id!.isNotEmpty &&
              !order.isHistorical &&
              order.type == 'Delivery' &&
              (order.isRefill || order.orderCategory == 'New Gallon') &&
              DeliveryBatchPolicy.selectableStatuses.contains(order.status),
        )
        .map((order) => order.id!)
        .toSet();
    final removed = _ids.difference(active);
    _ids.retainAll(active);
    return removed;
  }

  void removeAll(Iterable<String> ids) => _ids.removeAll(ids);
  void clear() => _ids.clear();
}

enum DeliveryReviewState {
  reviewable,
  needsReview,
  ready,
  blocked,
  finalized,
  failed,
  ambiguous,
}

enum DeliveryReviewOutcome {
  completed,
  duplicateSuccess,
  deterministicConflict,
  ambiguousNetworkOutcome,
  needsReview,
  skipped,
}

class DeliveryReviewSnapshot {
  const DeliveryReviewSnapshot({
    required this.status,
    required this.type,
    required this.category,
    required this.isHistorical,
    required this.quantity,
    required this.gallonIds,
    required this.gallonConflict,
    required this.paymentStatus,
    required this.amountPaidCents,
    required this.balanceDueCents,
    required this.paymentMethod,
    required this.overpaid,
    required this.overpaymentStatus,
  });

  factory DeliveryReviewSnapshot.fromOrder(OrderModel order) =>
      DeliveryReviewSnapshot(
        status: order.status,
        type: order.type,
        category: order.orderCategory,
        isHistorical: order.isHistorical,
        quantity: order.quantity,
        gallonIds: List.unmodifiable(order.gallonIds),
        gallonConflict: order.gallonConflict,
        paymentStatus: order.paymentStatus,
        amountPaidCents: (order.amountPaid * 100).round(),
        balanceDueCents: (order.balanceDue * 100).round(),
        paymentMethod: order.paymentMethod,
        overpaid: order.overpaid,
        overpaymentStatus: order.overpaymentStatus,
      );

  final String status;
  final String type;
  final String category;
  final bool isHistorical;
  final int quantity;
  final List<String> gallonIds;
  final bool gallonConflict;
  final String paymentStatus;
  final int amountPaidCents;
  final int balanceDueCents;
  final String paymentMethod;
  final bool overpaid;
  final String? overpaymentStatus;

  bool matches(OrderModel order) {
    final other = DeliveryReviewSnapshot.fromOrder(order);
    return status == other.status &&
        type == other.type &&
        category == other.category &&
        isHistorical == other.isHistorical &&
        quantity == other.quantity &&
        _sameStrings(gallonIds, other.gallonIds) &&
        gallonConflict == other.gallonConflict &&
        paymentStatus == other.paymentStatus &&
        amountPaidCents == other.amountPaidCents &&
        balanceDueCents == other.balanceDueCents &&
        paymentMethod == other.paymentMethod &&
        overpaid == other.overpaid &&
        overpaymentStatus == other.overpaymentStatus;
  }

  static bool _sameStrings(List<String> left, List<String> right) {
    if (left.length != right.length) return false;
    for (var i = 0; i < left.length; i++) {
      if (left[i] != right[i]) return false;
    }
    return true;
  }
}

/// In-memory review state only. It deliberately has no serialization API so
/// payment references and immutable attempts cannot be persisted in browser
/// storage by this model.
class DeliveryBatchReview {
  const DeliveryBatchReview._({
    required this.orderId,
    required this.reviewedSnapshot,
    required this.requestId,
    required this.state,
    required this.handoffConfirmed,
    this.paymentDecision,
    this.gcashRefNumber,
    this.duplicateGcashAcknowledged = false,
    this.attempt,
    this.result,
    this.error,
    this.outcome,
    this.message,
  });

  factory DeliveryBatchReview.forOrder(
    OrderModel order, {
    required String requestId,
    required String role,
    required String staffRole,
  }) {
    final reason = DeliveryBatchPolicy.ineligibilityReason(
      order,
      DeliveryBatchAction.completeDelivery,
      role: role,
      staffRole: staffRole,
    );
    return DeliveryBatchReview._(
      orderId: order.id ?? '',
      reviewedSnapshot: DeliveryReviewSnapshot.fromOrder(order),
      requestId: requestId,
      state: reason == null
          ? DeliveryReviewState.reviewable
          : DeliveryReviewState.blocked,
      handoffConfirmed: false,
      outcome: reason == null ? null : DeliveryReviewOutcome.skipped,
      message: reason,
    );
  }

  final String orderId;
  final DeliveryReviewSnapshot reviewedSnapshot;
  final String requestId;
  final DeliveryReviewState state;
  final bool handoffConfirmed;
  final DeliveryPaymentDecision? paymentDecision;
  final String? gcashRefNumber;
  final bool duplicateGcashAcknowledged;
  final DeliveryFinalizationAttempt? attempt;
  final DeliveryFinalizationResult? result;
  final Object? error;
  final DeliveryReviewOutcome? outcome;
  final String? message;

  DeliveryBatchReview prepare({
    required OrderModel order,
    required String role,
    required String staffRole,
    required String? sessionId,
    required bool handoffConfirmed,
    required DeliveryPaymentDecision? paymentDecision,
    String? paymentMethod,
    String? gcashRefNumber,
    bool duplicateGcashAcknowledged = false,
  }) {
    if (attempt != null) {
      return _with(
        message: state == DeliveryReviewState.ambiguous
            ? 'Reconcile the uncertain request before changing its review.'
            : 'The prepared review is immutable; start a new review to change it.',
      );
    }
    final eligibility = DeliveryBatchPolicy.ineligibilityReason(
      order,
      DeliveryBatchAction.completeDelivery,
      role: role,
      staffRole: staffRole,
    );
    if (eligibility != null) {
      return _replacement(
        order: order,
        state: DeliveryReviewState.blocked,
        outcome: DeliveryReviewOutcome.skipped,
        message: eligibility,
      );
    }
    final validation = _paymentValidation(
      order,
      handoffConfirmed: handoffConfirmed,
      decision: paymentDecision,
      paymentMethod: paymentMethod,
      gcashRefNumber: gcashRefNumber,
    );
    if (validation != null) {
      return _replacement(
        order: order,
        state: DeliveryReviewState.needsReview,
        outcome: DeliveryReviewOutcome.needsReview,
        message: validation,
        handoffConfirmed: handoffConfirmed,
        paymentDecision: paymentDecision,
        gcashRefNumber: gcashRefNumber,
        duplicateGcashAcknowledged: duplicateGcashAcknowledged,
      );
    }
    final normalizedMethod = paymentMethod == 'COD' ? 'Cash' : paymentMethod;
    final prepared = DeliveryFinalizationAttempt.forOrder(
      order: order,
      paymentDecision: paymentDecision!,
      requestId: requestId,
      sessionId: sessionId,
      paymentMethod: normalizedMethod,
      gcashRefNumber: gcashRefNumber,
      duplicateGcashAcknowledged: duplicateGcashAcknowledged,
    );
    return DeliveryBatchReview._(
      orderId: orderId,
      reviewedSnapshot: DeliveryReviewSnapshot.fromOrder(order),
      requestId: requestId,
      state: DeliveryReviewState.ready,
      handoffConfirmed: true,
      paymentDecision: paymentDecision,
      gcashRefNumber: gcashRefNumber,
      duplicateGcashAcknowledged: duplicateGcashAcknowledged,
      attempt: prepared,
    );
  }

  DeliveryBatchReview reconcile({
    required OrderModel order,
    required String role,
    required String staffRole,
  }) {
    if (state == DeliveryReviewState.ambiguous && attempt != null) return this;
    if (state == DeliveryReviewState.finalized) return this;
    if (order.status == 'Delivered') {
      return _replacement(
        order: order,
        state: DeliveryReviewState.finalized,
        outcome: DeliveryReviewOutcome.skipped,
        message: 'Order was already finalized outside this review.',
      );
    }
    final reason = DeliveryBatchPolicy.ineligibilityReason(
      order,
      DeliveryBatchAction.completeDelivery,
      role: role,
      staffRole: staffRole,
    );
    if (reason != null) {
      return _replacement(
        order: order,
        state: DeliveryReviewState.blocked,
        outcome: DeliveryReviewOutcome.skipped,
        message: reason,
      );
    }
    if (!reviewedSnapshot.matches(order)) {
      return _replacement(
        order: order,
        state: DeliveryReviewState.needsReview,
        outcome: DeliveryReviewOutcome.needsReview,
        message: 'Order, payment, or gallon details changed; review again.',
      );
    }
    return this;
  }

  DeliveryBatchReview recordResult(DeliveryFinalizationResult saved) => _with(
    state: DeliveryReviewState.finalized,
    result: saved,
    outcome: saved.duplicate
        ? DeliveryReviewOutcome.duplicateSuccess
        : DeliveryReviewOutcome.completed,
    clearError: true,
    clearMessage: true,
  );

  DeliveryBatchReview requireReview(String reason) => _with(
    state: DeliveryReviewState.needsReview,
    outcome: DeliveryReviewOutcome.needsReview,
    message: reason,
    clearError: true,
  );

  DeliveryBatchReview recordError(Object failure) {
    final kind = classifyDeliveryFinalizationFailure(failure);
    return _with(
      state: kind == DeliveryFinalizationFailureKind.ambiguousNetworkOutcome
          ? DeliveryReviewState.ambiguous
          : DeliveryReviewState.failed,
      error: failure,
      outcome: kind == DeliveryFinalizationFailureKind.ambiguousNetworkOutcome
          ? DeliveryReviewOutcome.ambiguousNetworkOutcome
          : DeliveryReviewOutcome.deterministicConflict,
      message: kind == DeliveryFinalizationFailureKind.ambiguousNetworkOutcome
          ? 'Outcome unknown; retry only with the same prepared request.'
          : 'The server rejected the prepared delivery review.',
    );
  }

  static String? _paymentValidation(
    OrderModel order, {
    required bool handoffConfirmed,
    required DeliveryPaymentDecision? decision,
    required String? paymentMethod,
    required String? gcashRefNumber,
  }) {
    if (!handoffConfirmed) return 'Confirm this customer handoff.';
    if (order.overpaid && order.overpaymentStatus != 'Change given') {
      return 'Resolve the overpayment and confirm change given first.';
    }
    if (decision == null) return 'Choose a payment decision.';
    if (order.paymentStatus == 'Paid') {
      return decision == DeliveryPaymentDecision.alreadyPaid
          ? null
          : 'This order is already paid.';
    }
    if (order.paymentStatus != 'Unpaid') {
      return 'The payment status is invalid.';
    }
    if (decision == DeliveryPaymentDecision.alreadyPaid) {
      return 'Review the unpaid balance before delivery.';
    }
    if (decision == DeliveryPaymentDecision.keepPending) return null;
    if (order.balanceDue <= 0) {
      return 'There is no remaining balance to collect.';
    }
    final normalizedStored = order.paymentMethod == 'COD'
        ? 'Cash'
        : order.paymentMethod;
    final normalizedGiven = paymentMethod == 'COD' ? 'Cash' : paymentMethod;
    if (normalizedGiven != normalizedStored ||
        (normalizedGiven != 'Cash' && normalizedGiven != 'GCash')) {
      return 'Use the order payment method: $normalizedStored.';
    }
    if (normalizedGiven == 'GCash' &&
        !RegExp(r'^\d{10,13}$').hasMatch(gcashRefNumber ?? '')) {
      return 'GCash reference number must be 10-13 digits.';
    }
    return null;
  }

  DeliveryBatchReview _replacement({
    required OrderModel order,
    required DeliveryReviewState state,
    required DeliveryReviewOutcome outcome,
    required String message,
    bool handoffConfirmed = false,
    DeliveryPaymentDecision? paymentDecision,
    String? gcashRefNumber,
    bool duplicateGcashAcknowledged = false,
  }) => DeliveryBatchReview._(
    orderId: orderId,
    reviewedSnapshot: DeliveryReviewSnapshot.fromOrder(order),
    requestId: requestId,
    state: state,
    handoffConfirmed: handoffConfirmed,
    paymentDecision: paymentDecision,
    gcashRefNumber: gcashRefNumber,
    duplicateGcashAcknowledged: duplicateGcashAcknowledged,
    outcome: outcome,
    message: message,
  );

  DeliveryBatchReview _with({
    DeliveryReviewState? state,
    DeliveryFinalizationResult? result,
    Object? error,
    DeliveryReviewOutcome? outcome,
    String? message,
    bool clearError = false,
    bool clearMessage = false,
  }) => DeliveryBatchReview._(
    orderId: orderId,
    reviewedSnapshot: reviewedSnapshot,
    requestId: requestId,
    state: state ?? this.state,
    handoffConfirmed: handoffConfirmed,
    paymentDecision: paymentDecision,
    gcashRefNumber: gcashRefNumber,
    duplicateGcashAcknowledged: duplicateGcashAcknowledged,
    attempt: attempt,
    result: result ?? this.result,
    error: clearError ? null : error ?? this.error,
    outcome: outcome ?? this.outcome,
    message: clearMessage ? null : message ?? this.message,
  );
}

class DeliveryBatchReviewStore {
  final Map<String, DeliveryBatchReview> _reviews = {};

  Map<String, DeliveryBatchReview> get reviews => Map.unmodifiable(_reviews);
  DeliveryBatchReview? forOrder(String orderId) => _reviews[orderId];
  void save(DeliveryBatchReview review) => _reviews[review.orderId] = review;
  void remove(String orderId) => _reviews.remove(orderId);

  /// Sign-out/account switching must discard actor-scoped prepared attempts.
  void clear() => _reviews.clear();
}

class DeliveryBatchDeliveryResult {
  const DeliveryBatchDeliveryResult({
    required this.delivered,
    required this.failed,
    required this.ambiguous,
    required this.needsReview,
    required this.skipped,
  });

  final List<String> delivered;
  final Map<String, Object> failed;
  final List<String> ambiguous;
  final Map<String, String> needsReview;
  final Map<String, String> skipped;

  bool get fullySuccessful =>
      delivered.isNotEmpty &&
      failed.isEmpty &&
      ambiguous.isEmpty &&
      needsReview.isEmpty &&
      skipped.isEmpty;
}

/// Executes only immutable, individually reviewed delivery attempts. The
/// generic status-transition executor intentionally remains unable to mark an
/// order Delivered.
class DeliveryBatchFinalizationExecutor {
  bool _running = false;
  bool get running => _running;

  Future<DeliveryBatchDeliveryResult?> run({
    required Iterable<DeliveryBatchReview> reviews,
    required String role,
    required String staffRole,
    required String? Function() currentSessionId,
    required Future<OrderModel?> Function(String orderId) loadOrder,
    required Future<DeliveryFinalizationResult> Function(
      DeliveryFinalizationAttempt attempt,
    )
    submitPrepared,
    required void Function(DeliveryBatchReview review) onReviewChanged,
    bool retryOnly = false,
    void Function(int processed, int total)? onProgress,
  }) async {
    if (_running) return null;
    _running = true;
    final delivered = <String>[];
    final failed = <String, Object>{};
    final ambiguous = <String>[];
    final needsReview = <String, String>{};
    final skipped = <String, String>{};

    try {
      final unique = <String, DeliveryBatchReview>{};
      for (final review in reviews) {
        if (review.orderId.isEmpty) continue;
        unique.putIfAbsent(review.orderId, () => review);
      }
      final input = unique.values.toList(growable: false);
      if (!DeliveryBatchPolicy.canReviewDelivery(role, staffRole)) {
        for (final review in input) {
          skipped[review.orderId] =
              'Admin, Staff (all), or Rider access is required.';
        }
        return DeliveryBatchDeliveryResult(
          delivered: delivered,
          failed: failed,
          ambiguous: ambiguous,
          needsReview: needsReview,
          skipped: skipped,
        );
      }

      final candidates = <DeliveryBatchReview>[];
      for (final review in input) {
        final eligibleState = retryOnly
            ? review.state == DeliveryReviewState.failed ||
                  review.state == DeliveryReviewState.ambiguous
            : review.state == DeliveryReviewState.ready;
        if (!eligibleState) {
          skipped[review.orderId] = switch (review.state) {
            DeliveryReviewState.finalized => 'Already delivered',
            DeliveryReviewState.blocked => review.message ?? 'Blocked',
            DeliveryReviewState.needsReview || DeliveryReviewState.reviewable =>
              review.message ?? 'Individual review is required',
            DeliveryReviewState.failed ||
            DeliveryReviewState.ambiguous => 'Use Retry Failed / Ambiguous',
            DeliveryReviewState.ready => 'Ready for initial delivery',
          };
          continue;
        }
        if (candidates.length >= DeliveryBatchPolicy.maxOrders) {
          skipped[review.orderId] = 'Batch limit reached';
          continue;
        }
        candidates.add(review);
      }

      var processed = 0;
      for (var review in candidates) {
        final id = review.orderId;
        final attempt = review.attempt;
        if (attempt == null || !review.handoffConfirmed) {
          const reason = 'Handoff and payment review are incomplete.';
          review = review.requireReview(reason);
          needsReview[id] = reason;
          onReviewChanged(review);
          processed++;
          onProgress?.call(processed, candidates.length);
          continue;
        }
        final sessionId = currentSessionId();
        if (sessionId == null || attempt.sessionId != sessionId) {
          final reason = review.state == DeliveryReviewState.ambiguous
              ? 'Session changed; this uncertain request requires manual reconciliation.'
              : 'Session changed; review this order again.';
          needsReview[id] = reason;
          if (review.state != DeliveryReviewState.ambiguous) {
            review = review.requireReview(reason);
            onReviewChanged(review);
          }
          processed++;
          onProgress?.call(processed, candidates.length);
          continue;
        }

        try {
          // An ambiguous attempt must be replayed byte-for-byte so the trusted
          // backend can return its saved result. Never rebuild its payload.
          if (review.state != DeliveryReviewState.ambiguous) {
            final live = await loadOrder(id);
            if (live == null) {
              final error = StateError('Order is no longer available.');
              review = review.recordError(error);
              failed[id] = error;
              onReviewChanged(review);
              continue;
            }
            final reconciled = review.reconcile(
              order: live,
              role: role,
              staffRole: staffRole,
            );
            if (reconciled.state != DeliveryReviewState.ready &&
                reconciled.state != DeliveryReviewState.failed) {
              review = reconciled;
              final reason =
                  review.message ?? 'Current order details require review.';
              if (review.state == DeliveryReviewState.finalized ||
                  review.state == DeliveryReviewState.blocked) {
                skipped[id] = reason;
              } else {
                needsReview[id] = reason;
              }
              onReviewChanged(review);
              continue;
            }
            if (!review.reviewedSnapshot.matches(live)) {
              needsReview[id] =
                  'Order, payment, or gallon details changed; review again.';
              onReviewChanged(reconciled);
              continue;
            }
          }

          final result = await submitPrepared(attempt);
          review = review.recordResult(result);
          delivered.add(id);
          onReviewChanged(review);
        } catch (error) {
          if (classifyDeliveryFinalizationFailure(error) ==
              DeliveryFinalizationFailureKind.ambiguousNetworkOutcome) {
            review = review.recordError(error);
            ambiguous.add(id);
            onReviewChanged(review);
          } else {
            OrderModel? live;
            try {
              live = await loadOrder(id);
            } catch (_) {
              live = null;
            }
            if (live != null && !review.reviewedSnapshot.matches(live)) {
              review = review.reconcile(
                order: live,
                role: role,
                staffRole: staffRole,
              );
              final reason =
                  review.message ?? 'Current order details require review.';
              if (review.state == DeliveryReviewState.finalized ||
                  review.state == DeliveryReviewState.blocked) {
                skipped[id] = reason;
              } else {
                needsReview[id] = reason;
              }
              onReviewChanged(review);
            } else {
              review = review.recordError(error);
              failed[id] = error;
              onReviewChanged(review);
            }
          }
        } finally {
          processed++;
          onProgress?.call(processed, candidates.length);
        }
      }

      return DeliveryBatchDeliveryResult(
        delivered: delivered,
        failed: failed,
        ambiguous: ambiguous,
        needsReview: needsReview,
        skipped: skipped,
      );
    } finally {
      _running = false;
    }
  }
}

class DeliveryBatchResult {
  const DeliveryBatchResult({
    required this.successes,
    required this.failures,
    required this.skipped,
  });

  final List<String> successes;
  final Map<String, Object> failures;
  final Map<String, String> skipped;

  bool get fullySuccessful => failures.isEmpty && skipped.isEmpty;
}

class DeliveryPickupRequestIds {
  DeliveryPickupRequestIds({required String Function() create})
    : _create = create;

  final String Function() _create;
  final Map<String, String> _ids = {};

  String forOrder(String orderId) => _ids.putIfAbsent(orderId, _create);
  void remove(String orderId) => _ids.remove(orderId);
}

class DeliveryBatchExecutor {
  bool _running = false;
  bool get running => _running;

  Future<DeliveryBatchResult?> run({
    required DeliveryBatchAction action,
    required Iterable<OrderModel> orders,
    required String role,
    required String staffRole,
    required Future<void> Function(OrderModel order, String targetStatus)
    transition,
    String? Function(OrderModel order, DeliveryBatchAction action)?
    eligibilityOverride,
    void Function(int processed, int total)? onProgress,
  }) async {
    if (_running) return null;
    if (!action.isBatchExecutable) {
      final skipped = <String, String>{};
      for (final order in orders) {
        final id = order.id;
        if (id != null && id.isNotEmpty) {
          skipped[id] =
              'Per-order delivery review is required before execution';
        }
      }
      return DeliveryBatchResult(
        successes: const [],
        failures: const {},
        skipped: skipped,
      );
    }
    _running = true;
    final input = orders.toList(growable: false);
    final successes = <String>[];
    final failures = <String, Object>{};
    final skipped = <String, String>{};
    final seen = <String>{};
    final candidates = <OrderModel>[];

    try {
      for (final order in input) {
        final id = order.id;
        if (id == null || id.isEmpty) continue;
        if (!seen.add(id)) {
          skipped[id] = 'Duplicate selection';
          continue;
        }
        final reason = eligibilityOverride != null
            ? eligibilityOverride(order, action)
            : DeliveryBatchPolicy.ineligibilityReason(
                order,
                action,
                role: role,
                staffRole: staffRole,
              );
        if (reason != null) {
          skipped[id] = reason;
          continue;
        }
        if (candidates.length >= DeliveryBatchPolicy.maxOrders) {
          skipped[id] = 'Batch limit reached';
          continue;
        }
        candidates.add(order);
      }
      var processed = 0;
      for (final order in candidates) {
        final id = order.id!;
        try {
          await transition(order, action.targetStatus);
          successes.add(id);
        } catch (error) {
          failures[id] = error;
        }
        processed++;
        onProgress?.call(processed, candidates.length);
      }
      return DeliveryBatchResult(
        successes: successes,
        failures: failures,
        skipped: skipped,
      );
    } finally {
      _running = false;
    }
  }
}
