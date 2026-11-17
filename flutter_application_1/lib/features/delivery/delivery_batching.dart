import 'package:flutter_application_1/core/models/staff_role.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

enum DeliveryBatchAction {
  confirm,
  headOutForPickup,
  startRefilling,
  startPreparing,
  dispatch,
}

extension DeliveryBatchActionDetails on DeliveryBatchAction {
  String get sourceStatus => switch (this) {
    DeliveryBatchAction.confirm => 'Pending',
    DeliveryBatchAction.headOutForPickup => 'Confirmed',
    DeliveryBatchAction.startRefilling => 'Gallons Collected',
    DeliveryBatchAction.startPreparing => 'Confirmed',
    DeliveryBatchAction.dispatch => 'Refilling',
  };

  String get targetStatus => switch (this) {
    DeliveryBatchAction.confirm => 'Confirmed',
    DeliveryBatchAction.headOutForPickup => 'On the Way to Pick Up',
    DeliveryBatchAction.startRefilling ||
    DeliveryBatchAction.startPreparing => 'Refilling',
    DeliveryBatchAction.dispatch => 'In Transit',
  };

  String get label => switch (this) {
    DeliveryBatchAction.confirm => 'Confirm orders',
    DeliveryBatchAction.headOutForPickup => 'Head out for pickup',
    DeliveryBatchAction.startRefilling => 'Start refilling',
    DeliveryBatchAction.startPreparing => 'Start preparing',
    DeliveryBatchAction.dispatch => 'Out for delivery',
  };

  String get confirmation => switch (this) {
    DeliveryBatchAction.confirm =>
      'Confirm the selected delivery orders? Each customer keeps an individual order and status update.',
    DeliveryBatchAction.headOutForPickup =>
      'Confirm that the eligible refill orders belong to this intended pickup run. This does not mean the physical gallons have been collected.',
    DeliveryBatchAction.startRefilling =>
      'Start refilling only the eligible refill orders whose linked gallons were already collected and verified?',
    DeliveryBatchAction.startPreparing =>
      'Start preparing only the eligible New Gallon orders? Existing reserved stock will be used; no stock is deducted again.',
    DeliveryBatchAction.dispatch =>
      'Mark the selected prepared orders as Out for Delivery for this trip? Final delivery remains individual.',
  };

  bool supports(OrderModel order) => switch (this) {
    DeliveryBatchAction.confirm || DeliveryBatchAction.dispatch =>
      order.isRefill || order.orderCategory == 'New Gallon',
    DeliveryBatchAction.headOutForPickup ||
    DeliveryBatchAction.startRefilling => order.isRefill,
    DeliveryBatchAction.startPreparing => order.orderCategory == 'New Gallon',
  };

  bool get requiresLinkedRefillGallons => switch (this) {
    DeliveryBatchAction.headOutForPickup ||
    DeliveryBatchAction.startRefilling ||
    DeliveryBatchAction.dispatch => true,
    _ => false,
  };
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

  static List<DeliveryBatchAction> actionsFor(String role, String staffRole) =>
      role != 'admin' && role != 'staff'
      ? const []
      : [
          for (final action in DeliveryBatchAction.values)
            if (StaffRole.canSetStatus(role, staffRole, action.targetStatus))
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
  }) {
    if (order.id == null || order.id!.isEmpty) return 'Order ID is missing';
    if (role != 'admin' && role != 'staff') return 'Staff access is required';
    if (order.type != 'Delivery') {
      return 'Pickup and walk-in orders are excluded';
    }
    if (!action.supports(order)) {
      return switch (action) {
        DeliveryBatchAction.headOutForPickup ||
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
    if (order.isRefill && action.requiresLinkedRefillGallons) {
      if (order.gallonConflict) {
        return 'Linked gallons have a lock conflict; review this order individually';
      }
      if (!hasValidRefillGallonLinks(order)) {
        return 'Linked gallon IDs are missing or do not match the order quantity';
      }
    }
    return null;
  }

  static bool isEligible(
    OrderModel order,
    DeliveryBatchAction action, {
    required String role,
    required String staffRole,
  }) =>
      ineligibilityReason(order, action, role: role, staffRole: staffRole) ==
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
  }) {
    for (final order in orders) {
      if (_ids.length >= DeliveryBatchPolicy.maxOrders) break;
      if (DeliveryBatchPolicy.isEligible(
        order,
        action,
        role: role,
        staffRole: staffRole,
      )) {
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
