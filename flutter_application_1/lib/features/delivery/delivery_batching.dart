import 'package:flutter_application_1/core/models/staff_role.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

enum DeliveryBatchAction { confirm, dispatch }

extension DeliveryBatchActionDetails on DeliveryBatchAction {
  String get sourceStatus => switch (this) {
    DeliveryBatchAction.confirm => 'Pending',
    DeliveryBatchAction.dispatch => 'Refilling',
  };

  String get targetStatus => switch (this) {
    DeliveryBatchAction.confirm => 'Confirmed',
    DeliveryBatchAction.dispatch => 'In Transit',
  };

  String get label => switch (this) {
    DeliveryBatchAction.confirm => 'Confirm orders',
    DeliveryBatchAction.dispatch => 'Dispatch trip',
  };

  String get confirmation => switch (this) {
    DeliveryBatchAction.confirm =>
      'Confirm the selected delivery orders? Each customer keeps an individual order and status update.',
    DeliveryBatchAction.dispatch =>
      'Mark the selected prepared orders as Out for Delivery for this trip? Final delivery remains individual.',
  };
}

class DeliveryBatchPolicy {
  const DeliveryBatchPolicy._();

  static const maxOrders = 10;

  static List<DeliveryBatchAction> actionsFor(String role, String staffRole) =>
      role != 'admin' && role != 'staff'
      ? const []
      : [
          for (final action in DeliveryBatchAction.values)
            if (StaffRole.canSetStatus(role, staffRole, action.targetStatus))
              action,
        ];

  static bool isEligible(
    OrderModel order,
    DeliveryBatchAction action, {
    required String role,
    required String staffRole,
  }) =>
      order.id != null &&
      (role == 'admin' || role == 'staff') &&
      order.type == 'Delivery' &&
      order.status == action.sourceStatus &&
      StaffRole.canSetStatus(role, staffRole, action.targetStatus);
}

class DeliveryBatchSelection {
  final Set<String> _ids = {};

  Set<String> get ids => Set.unmodifiable(_ids);
  int get count => _ids.length;
  bool contains(String id) => _ids.contains(id);

  void toggle(String id, bool selected) {
    if (selected) {
      if (_ids.length < DeliveryBatchPolicy.maxOrders) _ids.add(id);
    } else {
      _ids.remove(id);
    }
  }

  void selectAll(
    Iterable<OrderModel> orders,
    DeliveryBatchAction action, {
    required String role,
    required String staffRole,
  }) {
    _ids
      ..clear()
      ..addAll(
        orders
            .where(
              (order) => DeliveryBatchPolicy.isEligible(
                order,
                action,
                role: role,
                staffRole: staffRole,
              ),
            )
            .map((order) => order.id!)
            .take(DeliveryBatchPolicy.maxOrders),
      );
  }

  void reconcile(
    Iterable<OrderModel> orders,
    DeliveryBatchAction action, {
    required String role,
    required String staffRole,
  }) {
    final eligible = orders
        .where(
          (order) => DeliveryBatchPolicy.isEligible(
            order,
            action,
            role: role,
            staffRole: staffRole,
          ),
        )
        .map((order) => order.id!)
        .toSet();
    _ids.retainAll(eligible);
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
        if (!DeliveryBatchPolicy.isEligible(
          order,
          action,
          role: role,
          staffRole: staffRole,
        )) {
          skipped[id] = 'No longer eligible for ${action.label.toLowerCase()}';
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
