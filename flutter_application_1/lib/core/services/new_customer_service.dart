import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:web/web.dart' as web;
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/features/customers/models/customer_model.dart';

class NewCustomerService {
  NewCustomerService._();
  static final instance = NewCustomerService._();

  final unseenCount = ValueNotifier<int>(0);

  StreamSubscription<QuerySnapshot>? _sub;
  String? _uid;
  DateTime? _lastSeenAt;

  DateTime? get lastSeenAt => _lastSeenAt;

  void init(String uid) {
    if (_uid == uid && _sub != null) return;
    _cancel();
    _uid = uid;
    _loadPrefs();
    _sub = FirestoreService.streamCustomers().listen(_onSnap);
  }

  void _cancel() {
    _sub?.cancel();
    _sub = null;
    _uid = null;
    unseenCount.value = 0;
  }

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
    final now = DateTime.now();
    final threeDaysAgo = now.subtract(const Duration(days: 3));
    final threshold =
        _lastSeenAt != null && _lastSeenAt!.isBefore(threeDaysAgo)
            ? _lastSeenAt!
            : threeDaysAgo;
    unseenCount.value = snap.docs
        .map((d) =>
            CustomerModel.fromMap(d.id, d.data() as Map<String, dynamic>))
        .where((c) =>
            !c.verified &&
            c.createdAt != null &&
            c.createdAt!.isAfter(threshold))
        .length;
  }
}
