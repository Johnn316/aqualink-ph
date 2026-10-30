import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:web/web.dart' as web;
import 'package:flutter_application_1/features/customers/models/customer_model.dart';

// Tracks new unverified customers for the sidebar/nav badge.
// Uses a bounded query (last 3 days, limit 50) so it never streams the
// full customers collection — only the handful of recent docs that matter.
class NewCustomerService {
  NewCustomerService._();
  static final instance = NewCustomerService._();

  final unseenCount = ValueNotifier<int>(0);

  static final _db = FirebaseFirestore.instance;

  StreamSubscription<QuerySnapshot>? _sub;
  String? _uid;
  DateTime? _lastSeenAt;

  DateTime? get lastSeenAt => _lastSeenAt;

  void init(String uid) {
    if (_uid == uid && _sub != null) return;
    _cancel();
    _uid = uid;
    _loadPrefs();
    final cutoff = DateTime.now().subtract(const Duration(days: 3));
    _sub = _db
        .collection('customers')
        .where('createdAt',
            isGreaterThanOrEqualTo: Timestamp.fromDate(cutoff))
        .orderBy('createdAt', descending: true)
        .limit(50)
        .snapshots()
        .listen(_onSnap);
  }

  void _cancel() {
    _sub?.cancel();
    _sub = null;
    _uid = null;
    unseenCount.value = 0;
  }

  void dispose() => _cancel();

  void markSeen() {
    _lastSeenAt = DateTime.now();
    try {
      web.window.localStorage.setItem(
          'aq_cust_seen_$_uid', _lastSeenAt!.toIso8601String());
    } catch (_) {}
    unseenCount.value = 0;
  }

  void _loadPrefs() {
    try {
      final ts = web.window.localStorage.getItem('aq_cust_seen_$_uid');
      _lastSeenAt = ts != null ? DateTime.tryParse(ts) : null;
    } catch (_) {}
  }

  void _onSnap(QuerySnapshot snap) {
    // Firestore already filtered to createdAt >= now-3d (at query init).
    // Apply "unseen" client-side: if lastSeenAt is within the 3-day window,
    // only count customers registered after lastSeenAt; otherwise count all.
    final now = DateTime.now();
    final threeDaysAgo = now.subtract(const Duration(days: 3));
    unseenCount.value = snap.docs
        .map((d) =>
            CustomerModel.fromMap(d.id, d.data() as Map<String, dynamic>))
        .where((c) =>
            !c.verified &&
            c.createdAt != null &&
            (_lastSeenAt == null ||
             _lastSeenAt!.isBefore(threeDaysAgo) ||
             c.createdAt!.isAfter(_lastSeenAt!)))
        .length;
  }
}
