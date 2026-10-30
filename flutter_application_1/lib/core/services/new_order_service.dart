import 'dart:async';
import 'dart:js_interop';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:web/web.dart' as web;
import '../../features/orders/models/order_model.dart';
import 'new_order_alert_logic.dart';

@JS('playNewOrderBeep')
external void _jsPlayBeep();

/// Singleton driving new-order awareness for admin/staff:
/// - [unseenCount]: pending orders arrived since last [markSeen]
/// - [soundEnabled]: per-browser notification sound toggle
/// - [onNewOrder]: fires for each brand-new order that appears while running
///
/// Call [init] after login and [dispose] on logout. Maintains its own
/// lightweight listener: isHistorical==false AND status=='Pending',
/// ordered by createdAt desc, limit 50. Index [isHistorical ASC, status ASC,
/// createdAt DESC] must be deployed (already present in firestore.indexes.json).
class NewOrderService {
  NewOrderService._();
  static final NewOrderService instance = NewOrderService._();

  final unseenCount = ValueNotifier<int>(0);
  final soundEnabled = ValueNotifier<bool>(true);

  final _ctrl = StreamController<OrderModel>.broadcast();
  Stream<OrderModel> get onNewOrder => _ctrl.stream;

  StreamSubscription<QuerySnapshot>? _sub;
  Timer? _retryTimer;
  String? _uid;
  DateTime? _lastSeenAt;
  final _tracker = NewOrderSnapshotTracker();
  int _retryCount = 0;

  static final _db = FirebaseFirestore.instance;

  // ── Lifecycle ─────────────────────────────────────────────────────────────

  void init(String uid) {
    if (_uid == uid && (_sub != null || _retryTimer != null)) return;
    dispose();
    _uid = uid;
    _tracker.reset();
    _loadPrefs();
    _listen();
  }

  void _listen() {
    _sub = _db
        .collection('orders')
        .where('isHistorical', isEqualTo: false)
        .where('status', isEqualTo: 'Pending')
        .orderBy('createdAt', descending: true)
        .limit(50)
        .snapshots()
        .listen(_onSnap, onError: _onError, cancelOnError: true);
  }

  void dispose() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _sub?.cancel();
    _sub = null;
    _uid = null;
    _retryCount = 0;
    _tracker.reset();
    unseenCount.value = 0;
  }

  // ── Public API ────────────────────────────────────────────────────────────

  void markSeen() {
    _lastSeenAt = DateTime.now();
    try {
      web.window.localStorage.setItem(
        'aq_lseen_$_uid',
        _lastSeenAt!.toIso8601String(),
      );
    } catch (_) {}
    unseenCount.value = 0;
  }

  bool isNew(OrderModel o) =>
      _lastSeenAt != null &&
      o.createdAt != null &&
      o.createdAt!.isAfter(_lastSeenAt!);

  void setSoundEnabled(bool v) {
    soundEnabled.value = v;
    try {
      web.window.localStorage.setItem('aq_sound', v ? '1' : '0');
    } catch (_) {}
    if (v) {
      // Runs from the explicit menu tap, satisfying browser audio activation
      // policies and providing immediate confirmation.
      try {
        _jsPlayBeep();
      } catch (_) {}
    }
  }

  // ── Internals ─────────────────────────────────────────────────────────────

  void _loadPrefs() {
    try {
      final ts = web.window.localStorage.getItem('aq_lseen_$_uid');
      _lastSeenAt = ts != null ? DateTime.tryParse(ts) : null;
      // Seed to now on first run so pre-existing orders are never badged.
      _lastSeenAt ??= DateTime.now();
      final s = web.window.localStorage.getItem('aq_sound');
      soundEnabled.value = s != '0'; // default ON
    } catch (_) {
      _lastSeenAt = DateTime.now();
    }
  }

  void _onSnap(QuerySnapshot snap) {
    _retryCount = 0;
    _retryTimer?.cancel();
    _retryTimer = null;
    // Query guarantees isHistorical==false and status=='Pending' — no client filter needed.
    final actives = snap.docs
        .map((d) => OrderModel.fromMap(d.id, d.data() as Map<String, dynamic>))
        .toList();

    final byId = <String, OrderModel>{
      for (final order in actives)
        if (order.id != null) order.id!: order,
    };
    final addedIds = _tracker.process(
      actives.map(
        (order) => NewOrderAlertCandidate(
          id: order.id ?? '',
          status: order.status,
          orderCategory: order.orderCategory,
          isHistorical: order.isHistorical,
        ),
      ),
    );
    for (final id in addedIds) {
      final order = byId[id];
      if (order == null) continue;
      final decision = newOrderAlertDecision(soundEnabled: soundEnabled.value);
      if (decision.showVisibleAlert) _ctrl.add(order);
      if (decision.playSound) {
        try {
          _jsPlayBeep();
        } catch (_) {}
      }
    }

    final lsa = _lastSeenAt;
    if (lsa != null) {
      unseenCount.value = actives
          .where((o) => o.createdAt != null && o.createdAt!.isAfter(lsa))
          .length;
    }
  }

  void _onError(Object error, StackTrace stackTrace) {
    debugPrint('[NewOrderService] listener interrupted; retrying: $error');
    _sub = null;
    final uid = _uid;
    if (uid == null || FirebaseAuth.instance.currentUser?.uid != uid) return;
    if (_retryCount >= 5) return;
    final delay = Duration(seconds: 1 << _retryCount);
    _retryCount++;
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      if (_uid == uid && FirebaseAuth.instance.currentUser?.uid == uid) {
        _listen();
      }
    });
  }
}
