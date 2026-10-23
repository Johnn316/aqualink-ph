import 'dart:async';
import 'dart:js_interop';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:web/web.dart' as web;
import '../../features/orders/models/order_model.dart';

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

  final unseenCount  = ValueNotifier<int>(0);
  final soundEnabled = ValueNotifier<bool>(true);

  final _ctrl = StreamController<OrderModel>.broadcast();
  Stream<OrderModel> get onNewOrder => _ctrl.stream;

  StreamSubscription<QuerySnapshot>? _sub;
  String? _uid;
  DateTime? _lastSeenAt;
  final Set<String> _knownIds = {};
  bool _firstSnap = true;

  static final _db = FirebaseFirestore.instance;

  // ── Lifecycle ─────────────────────────────────────────────────────────────

  void init(String uid) {
    if (_uid == uid && _sub != null) return;
    dispose();
    _uid = uid;
    _firstSnap = true;
    _knownIds.clear();
    _loadPrefs();
    _sub = _db
        .collection('orders')
        .where('isHistorical', isEqualTo: false)
        .where('status', isEqualTo: 'Pending')
        .orderBy('createdAt', descending: true)
        .limit(50)
        .snapshots()
        .listen(_onSnap);
  }

  void dispose() {
    _sub?.cancel();
    _sub = null;
    _uid = null;
    _firstSnap = true;
    _knownIds.clear();
    unseenCount.value = 0;
  }

  // ── Public API ────────────────────────────────────────────────────────────

  void markSeen() {
    _lastSeenAt = DateTime.now();
    try {
      web.window.localStorage.setItem(
          'aq_lseen_$_uid', _lastSeenAt!.toIso8601String());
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
    // Query guarantees isHistorical==false and status=='Pending' — no client filter needed.
    final actives = snap.docs
        .map((d) => OrderModel.fromMap(d.id, d.data() as Map<String, dynamic>))
        .toList();

    if (_firstSnap) {
      for (final o in actives) {
        if (o.id != null) _knownIds.add(o.id!);
      }
      _firstSnap = false;
    } else {
      for (final o in actives) {
        final id = o.id;
        if (id != null && !_knownIds.contains(id)) {
          _knownIds.add(id);
          _ctrl.add(o);
          if (soundEnabled.value) {
            try { _jsPlayBeep(); } catch (_) {}
          }
        }
      }
    }

    final lsa = _lastSeenAt;
    if (lsa != null) {
      unseenCount.value = actives
          .where((o) => o.createdAt != null && o.createdAt!.isAfter(lsa))
          .length;
    }
  }
}
