import 'dart:async';
import 'dart:js_interop';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'new_order_service.dart' show NewOrderService;

@JS('playNewOrderBeep')
external void _jsBeep();

/// A message-arrived event fired to listeners in [MainLayout].
class InboxEvent {
  final String customerId;
  final String customerName;
  final String preview;
  const InboxEvent({
    required this.customerId,
    required this.customerName,
    required this.preview,
  });
}

/// Singleton that watches conversations with [unreadByStaff == true] (limit 50).
///
/// - [unseenCount]: live count of unread conversations (auto-decrements when
///   staff marks a conversation read in Firestore).
/// - [onNewMessage]: fires once per conversation that becomes newly unread
///   while the session is running.
/// - Call [markRead] when staff opens a conversation so the NEXT message from
///   that customer fires a new toast.
class NewInboxService {
  NewInboxService._();
  static final NewInboxService instance = NewInboxService._();

  final unseenCount = ValueNotifier<int>(0);

  final _ctrl = StreamController<InboxEvent>.broadcast();
  Stream<InboxEvent> get onNewMessage => _ctrl.stream;

  StreamSubscription<QuerySnapshot>? _sub;
  String? _uid;
  bool _firstSnap = true;
  // IDs currently tracked as unread this session.
  final Set<String> _seenIds = {};

  static final _db = FirebaseFirestore.instance;

  // ── Lifecycle ──────────────────────────────────────────────────────────────

  void init(String uid) {
    if (_uid == uid && _sub != null) return;
    dispose();
    _uid        = uid;
    _firstSnap  = true;
    _seenIds.clear();
    _sub = _db
        .collection('conversations')
        .where('unreadByStaff', isEqualTo: true)
        .limit(50)
        .snapshots()
        .listen(_onSnap);
  }

  void dispose() {
    _sub?.cancel();
    _sub        = null;
    _uid        = null;
    _firstSnap  = true;
    _seenIds.clear();
    unseenCount.value = 0;
  }

  // ── Public API ─────────────────────────────────────────────────────────────

  /// Call when staff opens a conversation (after Firestore mark-read) so the
  /// next message from that customer fires a fresh toast.
  void markRead(String customerId) => _seenIds.remove(customerId);

  // ── Internal ───────────────────────────────────────────────────────────────

  void _onSnap(QuerySnapshot snap) {
    unseenCount.value = snap.docs.length;

    if (_firstSnap) {
      for (final d in snap.docs) { _seenIds.add(d.id); }
      _firstSnap = false;
      return;
    }

    for (final d in snap.docs) {
      if (_seenIds.contains(d.id)) { continue; }
      _seenIds.add(d.id);
      final data = d.data() as Map<String, dynamic>;
      _ctrl.add(InboxEvent(
        customerId:   d.id,
        customerName: data['customerName'] as String? ?? 'Customer',
        preview:      data['lastMessage']  as String? ?? '',
      ));
      if (NewOrderService.instance.soundEnabled.value) {
        try { _jsBeep(); } catch (_) {}
      }
    }
  }
}
