import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../../features/orders/models/order_model.dart';

class OrderStatusChange {
  final String orderId;
  final String displayId;
  final String newStatus;
  const OrderStatusChange({
    required this.orderId,
    required this.displayId,
    required this.newStatus,
  });
}

/// Singleton that watches the current customer's active orders and fires
/// [onStatusChange] whenever any order's status advances.
/// [unconfirmedCount] = Delivered/Picked Up orders still awaiting customer confirmation.
/// Call [init] after login and [dispose] on logout.
class CustomerOrderNotificationService {
  CustomerOrderNotificationService._();
  static final instance = CustomerOrderNotificationService._();

  final unconfirmedCount = ValueNotifier<int>(0);

  final _ctrl = StreamController<OrderStatusChange>.broadcast();
  Stream<OrderStatusChange> get onStatusChange => _ctrl.stream;

  StreamSubscription<QuerySnapshot>? _sub;
  String? _uid;
  bool _firstSnap = true;
  final Map<String, String> _knownStatuses = {};

  static const _activeStatuses = [
    'Pending', 'Confirmed', 'On the Way to Pick Up',
    'Gallons Collected', 'Refilling', 'In Transit', 'Ready for Pickup',
    'Delivered', 'Picked Up',
  ];

  void init(String uid) {
    if (_uid == uid && _sub != null) return;
    dispose();
    _uid = uid;
    _firstSnap = true;
    _knownStatuses.clear();
    _sub = FirebaseFirestore.instance
        .collection('orders')
        .where('customerId', isEqualTo: uid)
        .where('status', whereIn: _activeStatuses)
        .snapshots()
        .listen(_onSnap);
  }

  void dispose() {
    _sub?.cancel();
    _sub = null;
    _uid = null;
    _firstSnap = true;
    _knownStatuses.clear();
    unconfirmedCount.value = 0;
  }

  void _onSnap(QuerySnapshot snap) {
    final orders = snap.docs
        .map((d) => OrderModel.fromMap(d.id, d.data() as Map<String, dynamic>))
        .toList();

    if (_firstSnap) {
      for (final o in orders) {
        if (o.id != null) _knownStatuses[o.id!] = o.status;
      }
      _firstSnap = false;
    } else {
      for (final o in orders) {
        final id = o.id;
        if (id == null) continue;
        final prev = _knownStatuses[id];
        if (prev != null && prev != o.status) {
          _ctrl.add(OrderStatusChange(
            orderId:   id,
            displayId: o.displayId,
            newStatus: o.status,
          ));
        }
        _knownStatuses[id] = o.status;
      }
    }

    unconfirmedCount.value = orders
        .where((o) =>
            (o.status == 'Delivered' || o.status == 'Picked Up') &&
            o.customerConfirmedAt == null)
        .length;
  }
}
