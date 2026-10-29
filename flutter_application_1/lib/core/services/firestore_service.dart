import 'dart:async';
import 'dart:math';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_application_1/core/models/credit_limit_model.dart';
import 'package:flutter_application_1/core/models/pricing_model.dart';
import 'package:flutter_application_1/core/models/stamp_costs_model.dart';
import 'package:flutter_application_1/core/services/audit_service.dart';
import 'package:flutter_application_1/core/services/session_service.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/core/utils/sort_utils.dart';

class FirestoreService {
  static final _db = FirebaseFirestore.instance;

  static CollectionReference get customers => _db.collection('customers');
  static CollectionReference get gallons   => _db.collection('gallons');
  static CollectionReference get orders    => _db.collection('orders');

  static Future<DocumentReference> addGallon(Map<String, dynamic> data) =>
      gallons.add({...data, 'createdAt': FieldValue.serverTimestamp()});

  static Future<DocumentSnapshot> getCustomer(String id) =>
      customers.doc(id).get();

  static Future<void> updateGallonStatus(String gallonId, String status) =>
      gallons.doc(gallonId).update({
        'status': status,
        'lastUpdated': FieldValue.serverTimestamp(),
      });

  static Stream<QuerySnapshot> streamGallons() => gallons.snapshots();

  static Stream<QuerySnapshot> streamCustomers() => customers.snapshots();

  static Future<DocumentReference> addOrder(Map<String, dynamic> data) =>
      orders.add({
        'sessionId': ?SessionService.currentId,
        ...data,
        'isHistorical': false,
        'createdAt': FieldValue.serverTimestamp(),
      });

  // ── Own + household docs (customer screens) ───────────────────────────────
  /// Live docs from [collection] where customerId == [uid], merged with
  /// householdId == [hid] when the customer is in a household. Orders and
  /// gallons created before the customer joined carry no householdId, so the
  /// household query alone misses them — never rely on it by itself.
  /// Deduped by doc id, newest first. [refine] adds the same extra filters
  /// (status, limit) to both queries. Safe to listen to more than once: late
  /// listeners get the latest merged list immediately.
  static Stream<List<QueryDocumentSnapshot>> streamOwnAndHousehold(
    String collection,
    String uid,
    String hid, {
    Query Function(Query q)? refine,
  }) {
    Query scoped(String field, String value) {
      final q = _db.collection(collection).where(field, isEqualTo: value);
      return refine == null ? q : refine(q);
    }

    final sources = [
      scoped('customerId', uid).snapshots(),
      if (hid.isNotEmpty) scoped('householdId', hid).snapshots(),
    ];
    final latest = List<QuerySnapshot?>.filled(sources.length, null);
    final subs   = <StreamSubscription<QuerySnapshot>>[];
    List<QueryDocumentSnapshot>? last;
    late final StreamController<List<QueryDocumentSnapshot>> hub;

    void emit() {
      if (latest.any((s) => s == null)) return;
      final byId = <String, QueryDocumentSnapshot>{};
      for (final s in latest) {
        for (final d in s!.docs) {
          byId[d.id] = d;
        }
      }
      final merged = byId.values.toList();
      sortNewestFirst<QueryDocumentSnapshot>(merged, (d) {
        final ts = (d.data() as Map<String, dynamic>?)?['createdAt'];
        return ts is Timestamp ? ts.toDate() : null;
      });
      last = merged;
      hub.add(merged);
    }

    hub = StreamController<List<QueryDocumentSnapshot>>.broadcast(
      onListen: () {
        for (var i = 0; i < sources.length; i++) {
          subs.add(sources[i].listen(
            (s) { latest[i] = s; emit(); },
            onError: hub.addError,
          ));
        }
      },
      onCancel: () async {
        for (final s in subs) {
          await s.cancel();
        }
        subs.clear();
        latest.fillRange(0, latest.length, null);
      },
    );

    return Stream<List<QueryDocumentSnapshot>>.multi((listener) {
      final cached = last;
      if (cached != null) listener.add(cached);
      final sub = hub.stream.listen(listener.add,
          onError: listener.addError, onDone: listener.close);
      listener.onCancel = sub.cancel;
    });
  }

  /// One-shot read of [streamOwnAndHousehold].
  static Future<List<QueryDocumentSnapshot>> getOwnAndHousehold(
    String collection,
    String uid,
    String hid, {
    Query Function(Query q)? refine,
  }) =>
      streamOwnAndHousehold(collection, uid, hid, refine: refine).first;

  /// Places a customer REFILL order server-side (placeRefillOrder): verifies
  /// gallon ownership, price, credit limit and gallon locks in one
  /// transaction. Reusing [clientRequestId] returns the same order.
  /// Returns the order id.
  static Future<String> placeRefillOrder({
    required List<String> gallonIds,
    required String orderType,
    required String paymentMethod,
    required String address,
    required String notes,
    required String gcashRefNumber,
    required String clientRequestId,
    int? cashTendered,
    int? amountSent,
    String? landmark,
    double? lat,
    double? lng,
    double? locationAccuracy,
  }) async {
    final res = await FirebaseFunctions.instanceFor(region: 'asia-southeast1')
        .httpsCallable('placeRefillOrder')
        .call(SessionService.stamp({
          'gallonIds':       gallonIds,
          'orderType':       orderType,
          'paymentMethod':   paymentMethod,
          'address':         address,
          'notes':           notes,
          'gcashRefNumber':  gcashRefNumber,
          'clientRequestId': clientRequestId,
          'cashTendered': ?cashTendered,
          'amountSent':   ?amountSent,
          if (landmark != null && landmark.isNotEmpty) 'landmark': landmark,
          if (lat != null) ...{
            'lat': lat, 'lng': lng, 'locationAccuracy': locationAccuracy,
          },
        }));
    return (res.data as Map<dynamic, dynamic>)['orderId'] as String;
  }

  /// Writes a historical order record for logbook backfill.
  /// Never touches inventory, gallons, or delivery flows — that is enforced
  /// by the caller always setting status:'Delivered' and isHistorical:true.
  static Future<void> addHistoricalOrder(Map<String, dynamic> data) =>
      orders.add({
        'sessionId': ?SessionService.currentId,
        ...data,
        'isHistorical': true,
        'updatedAt':    FieldValue.serverTimestamp(),
        // createdAt is provided by the caller as a Timestamp (the historical date)
      });

  // ── Shared cached orders stream ───────────────────────────────────────────
  // One underlying Firestore subscription shared by all listeners.
  // Created lazily on the first streamOrders() call (i.e. when a screen opens),
  // never at class load or on login, so customer accounts never subscribe.
  // Replays the latest snapshot immediately to every new listener.
  // Torn down on logout; next streamOrders() call recreates it after login.
  // Recovers from transient errors with capped exponential backoff (max 5 retries).
  // Permission-denied errors are not retried — they signal a role/rule mismatch.
  static StreamController<QuerySnapshot>? _ordersCtrl;
  static StreamSubscription<QuerySnapshot>? _ordersSub;
  static QuerySnapshot? _lastOrdersSnap;
  static bool _authListenerSetup = false;
  static int _ordersRetryCount = 0;
  static const int _ordersMaxRetries = 5;

  static void _ensureOrdersStream() {
    // Wire auth teardown exactly once (first call only).
    if (!_authListenerSetup) {
      _authListenerSetup = true;
      FirebaseAuth.instance.authStateChanges().listen((user) {
        if (user == null) {
          // Tear down on logout — clear everything so next login starts fresh.
          _ordersSub?.cancel();
          _ordersSub = null;
          _ordersCtrl?.close();
          _ordersCtrl = null;
          _lastOrdersSnap = null;
          _ordersRetryCount = 0;
        }
        // On login: do NOT call _ensureOrdersStream() here.
        // Customers must never create an all-orders subscription.
        // The stream is created lazily when a staff/admin screen opens.
      });
    }
    if (_ordersCtrl != null && !_ordersCtrl!.isClosed) return;
    _ordersCtrl = StreamController<QuerySnapshot>.broadcast();
    _ordersSub?.cancel();
    _ordersSub = orders.snapshots().listen(
      (snap) {
        _ordersRetryCount = 0; // successful read — reset backoff counter
        _lastOrdersSnap = snap;
        if (!_ordersCtrl!.isClosed) _ordersCtrl!.add(snap);
      },
      onError: (e) {
        final old = _ordersCtrl;
        _ordersCtrl = null;
        _ordersSub = null;
        old?.addError(e);
        old?.close();
        // Permission-denied = role/rule mismatch; retrying won't help.
        final isPermDenied =
            e is FirebaseException && e.code == 'permission-denied';
        if (!isPermDenied && _ordersRetryCount < _ordersMaxRetries) {
          _ordersRetryCount++;
          // Exponential backoff: 3 s, 6 s, 9 s, 12 s, 15 s
          Future.delayed(
            Duration(seconds: 3 * _ordersRetryCount),
            _ensureOrdersStream,
          );
        }
      },
      cancelOnError: true,
    );
  }

  // No orderBy here — sort client-side so any field update fires the stream.
  // Each call returns a per-listener stream: replays the latest cached snapshot
  // immediately (no spinner on re-open), then forwards future broadcast events.
  static Stream<QuerySnapshot> streamOrders() {
    _ensureOrdersStream();
    return Stream.multi((controller) {
      final snap = _lastOrdersSnap;
      if (snap != null) controller.add(snap);
      final sub = _ordersCtrl!.stream.listen(
        controller.add,
        onError: controller.addError,
        onDone: controller.close,
        cancelOnError: false,
      );
      controller.onCancel = sub.cancel;
    });
  }

  /// Streams only live (non-historical) orders.
  /// Requires the isHistorical:false backfill to have been run first — new orders
  /// set the field explicitly via addOrder(), but older docs may be missing it.
  static Stream<QuerySnapshot> streamLiveOrders() =>
      orders.where('isHistorical', isEqualTo: false).snapshots();

  static const _activeStatusList = [
    'Pending', 'Confirmed', 'On the Way to Pick Up',
    'Gallons Collected', 'Refilling', 'In Transit', 'Ready for Pickup',
  ];
  static const _finishedStatusList = [
    'Delivered', 'Picked Up', 'Completed', 'Cancelled',
  ];

  /// Streams only in-progress (non-finished) live orders.
  /// Requires composite index: [isHistorical ASC, status ASC].
  static Stream<QuerySnapshot> streamActiveOrders() =>
      orders
          .where('isHistorical', isEqualTo: false)
          .where('status', whereIn: _activeStatusList)
          .snapshots();

  /// Streams finished orders created on or after [since].
  /// Requires composite index: [isHistorical ASC, status ASC, createdAt DESC].
  static Stream<QuerySnapshot> streamRecentFinishedOrders({
    required DateTime since,
  }) =>
      orders
          .where('isHistorical', isEqualTo: false)
          .where('status', whereIn: _finishedStatusList)
          .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(since))
          .orderBy('createdAt', descending: true)
          .snapshots();

  /// One-shot fetch of finished orders older than [before], newest-first.
  /// Requires same index as streamRecentFinishedOrders.
  /// Pass [startAfter] for cursor-based paging.
  static Future<QuerySnapshot> fetchOlderFinishedOrders({
    required DateTime before,
    DocumentSnapshot? startAfter,
    int limit = 25,
  }) {
    Query<Map<String, dynamic>> q = (orders as CollectionReference<Map<String, dynamic>>)
        .where('isHistorical', isEqualTo: false)
        .where('status', whereIn: _finishedStatusList)
        .where('createdAt', isLessThan: Timestamp.fromDate(before))
        .orderBy('createdAt', descending: true)
        .limit(limit);
    if (startAfter != null) q = q.startAfterDocument(startAfter);
    return q.get();
  }

  /// All non-historical orders with createdAt in [from, to).
  /// Requires composite index: [isHistorical ASC, createdAt DESC].
  static Future<QuerySnapshot> fetchOrdersInDateRange({
    required DateTime from,
    required DateTime to,
  }) =>
      (orders as CollectionReference<Map<String, dynamic>>)
          .where('isHistorical', isEqualTo: false)
          .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(from))
          .where('createdAt', isLessThan: Timestamp.fromDate(to))
          .orderBy('createdAt', descending: true)
          .get();

  /// Live orders that are debt: Unpaid + Delivered/Picked Up/Completed,
  /// excluding logbook (isHistorical) records. See core/orders/order_debt.dart.
  /// Index: [isHistorical ASC, paymentStatus ASC, status ASC].
  static Query _debtQuery() => orders
      .where('isHistorical', isEqualTo: false)
      .where('paymentStatus', isEqualTo: 'Unpaid')
      .where('status', whereIn: _unpaidCompletedStatuses);

  /// All-time debt orders for the Orders screen Unpaid filter.
  static Stream<QuerySnapshot> streamDebtOrders() => _debtQuery().snapshots();

  /// Aggregate counts for the Orders KPI row.
  /// Each count() costs 1 read per 1000 matching docs — cheap at any scale.
  /// Returns [total, pending, inTransit, delivered, unpaid].
  /// Index needed: [isHistorical ASC, paymentStatus ASC] (see firestore.indexes.json).
  static Future<List<int>> fetchOrderKpis() async {
    final snaps = await Future.wait([
      orders.where('isHistorical', isEqualTo: false).count().get(),
      orders.where('isHistorical', isEqualTo: false)
          .where('status', isEqualTo: 'Pending').count().get(),
      orders.where('isHistorical', isEqualTo: false)
          .where('status', isEqualTo: 'In Transit').count().get(),
      orders.where('isHistorical', isEqualTo: false)
          .where('status', whereIn: ['Delivered', 'Picked Up', 'Completed']).count().get(),
      // Debt only — same definition as the Unpaid filter and the balances.
      _debtQuery().count().get(),
    ]);
    return snaps.map((s) => s.count ?? 0).toList();
  }

  /// Streams historical orders for a single calendar month, sorted newest first.
  /// Filters by date range only (no composite index needed); caller filters
  /// isHistorical client-side on the small per-month result set.
  static Stream<QuerySnapshot> streamLogbookOrdersByMonth(DateTime month) {
    final start = Timestamp.fromDate(DateTime(month.year, month.month, 1));
    final end   = Timestamp.fromDate(DateTime(month.year, month.month + 1, 1));
    return orders
        .where('createdAt', isGreaterThanOrEqualTo: start)
        .where('createdAt', isLessThan: end)
        .orderBy('createdAt', descending: true)
        .snapshots();
  }

  /// Streams the payment audit trail for an order, most recent first.
  static Stream<QuerySnapshot> streamPaymentLog(String orderId) =>
      orders.doc(orderId).collection('paymentLog')
          .orderBy('at', descending: true)
          .snapshots();

  static Future<void> verifyCustomer(String id, {required bool verified}) =>
      customers.doc(id).update({'verified': verified});

  static Future<void> blockCustomer(String id) =>
      customers.doc(id).update({'blocked': true});

  static Future<void> unblockCustomer(String id) =>
      customers.doc(id).update({'blocked': false});

  /// Auto-registers gallons when an order is marked Delivered.
  /// Creates one gallon record per quantity ordered, linked to the customer.
  /// householdId is server-managed (rules deny it on client creates); the
  /// stampGallonHousehold Cloud Function copies it from the customer.
  static Future<void> autoRegisterGallons({
    required String orderId,
    required String customerId,
    required String customerName,
    required int quantity,
  }) async {
    // Reward redemptions: only a "New Gallon" reward hands over a container.
    final od = (await orders.doc(orderId).get()).data() as Map<String, dynamic>? ?? {};
    if (od['isRewardRedemption'] == true || od['orderCategory'] == 'Reward') {
      final item = od['rewardItem'] as String? ?? od['orderCategory'] as String? ?? '';
      if (item != 'New Gallon') return;
      quantity = 1;
    }
    final prefix = orderId.length >= 6
        ? orderId.substring(0, 6).toUpperCase()
        : orderId.toUpperCase();
    final batch = _db.batch();
    for (int i = 0; i < quantity; i++) {
      final ref = gallons.doc();
      final gallonCode = 'GAL-$prefix-${(i + 1).toString().padLeft(2, '0')}';
      batch.set(ref, {
        'gallonCode':  gallonCode,
        'qrCode':      'AQUALINK:$gallonCode:$customerId',
        'customerId':  customerId,
        'customerName': customerName,
        'status':      'In Use',
        'fillCount':   1,
        'condition':   'Good',
        'registeredFrom': orderId,
        'createdAt':   FieldValue.serverTimestamp(),
        'lastUpdated': FieldValue.serverTimestamp(),
      });
    }
    await batch.commit();
  }

  /// Increments fillCount and marks each gallon as 'In Use' when a Refill
  /// order is completed.
  static Future<void> refillGallons(List<String> gallonDocIds) async {
    if (gallonDocIds.isEmpty) return;
    final batch = _db.batch();
    for (final id in gallonDocIds) {
      batch.update(gallons.doc(id), {
        'fillCount':   FieldValue.increment(1),
        'status':      'In Use',
        'lastUpdated': FieldValue.serverTimestamp(),
        'lastFilledAt': FieldValue.serverTimestamp(),
      });
    }
    await batch.commit();
  }

  static Stream<QuerySnapshot> streamCustomerGallons(String customerId) =>
      gallons.where('customerId', isEqualTo: customerId).snapshots();

  static Future<void> markGallonsPrinted(List<String> ids) async {
    if (ids.isEmpty) return;
    final batch = _db.batch();
    for (final id in ids) {
      batch.update(gallons.doc(id), {
        'printed':     true,
        'printedAt':   FieldValue.serverTimestamp(),
        'lastUpdated': FieldValue.serverTimestamp(),
      });
    }
    await batch.commit();
  }

  /// householdId is stamped server-side — see [autoRegisterGallons].
  static Future<void> addGallonsForCustomer({
    required String customerId,
    required String customerName,
    required int quantity,
  }) async {
    final batch = _db.batch();
    for (int i = 0; i < quantity; i++) {
      final ref = gallons.doc();
      final prefix = ref.id.substring(0, 6).toUpperCase();
      final gallonCode = 'GAL-$prefix-01';
      batch.set(ref, {
        'gallonCode':   gallonCode,
        'qrCode':       'AQUALINK:$gallonCode:$customerId',
        'customerId':   customerId,
        'customerName': customerName,
        'status':       'In Use',
        'fillCount':    0,
        'condition':    'Good',
        'createdAt':    FieldValue.serverTimestamp(),
        'lastUpdated':  FieldValue.serverTimestamp(),
      });
    }
    await batch.commit();
  }

  static Future<void> updateGallonsAtStation(
      List<String> gallonDocIds) async {
    if (gallonDocIds.isEmpty) return;
    final batch = _db.batch();
    for (final id in gallonDocIds) {
      batch.update(gallons.doc(id), {
        'status': 'At Station',
        'lastUpdated': FieldValue.serverTimestamp(),
      });
    }
    await batch.commit();
  }

  /// Transactional status update with optimistic concurrency check.
  ///
  /// Re-reads the order inside the transaction; if its current status no longer
  /// matches [expectedStatus], throws [StaleOrderException] so the caller can
  /// show "Already updated to X by Y" instead of overwriting a concurrent write.
  /// Writes [handledBy] / [handledByName] atomically with the status change.
  static Future<void> updateOrderStatusTx(
    String id,
    String newStatus, {
    required String expectedStatus,
    required String byUid,
    required String byName,
  }) async {
    final orderRef = orders.doc(id);
    String? staleStatus;
    String? staleHandledByName;

    await _db.runTransaction((tx) async {
      final snap = await tx.get(orderRef);
      if (!snap.exists) return;
      final d = snap.data() as Map<String, dynamic>;
      final current = d['status'] as String? ?? '';
      if (current != expectedStatus) {
        staleStatus        = current;
        staleHandledByName = d['handledByName'] as String? ?? 'someone';
        throw Exception('stale');
      }
      tx.update(orderRef, {
        'sessionId': ?SessionService.currentId,
        'status':        newStatus,
        'handledBy':     byUid,
        'handledByName': byName,
        'updatedAt':     FieldValue.serverTimestamp(),
      });
    }).catchError((e) {
      if (staleStatus != null) {
        throw StaleOrderException(staleStatus!, staleHandledByName!);
      }
      throw e;
    });

    // Write statusHistory with FieldPath outside the transaction
    // (WriteBatch/Transaction.update doesn't support FieldPath keys in Dart SDK).
    // Not awaited: the status itself is committed; waiting for this second
    // server round trip only delayed the button (Delivery lag).
    _writeStatusHistory(orderRef, newStatus, byName);
    // Stamps for Paid + Delivered orders are awarded server-side
    // (awardStampsForOrder trigger).
  }

  /// statusHistory.{status} / {status}_by — fire-and-forget after the status
  /// transaction (FieldPath keys are not supported inside transactions).
  static void _writeStatusHistory(DocumentReference ref, String status, String byName) {
    ref.update(<Object, Object?>{
      'sessionId': ?SessionService.currentId,
      FieldPath(['statusHistory', status]):          FieldValue.serverTimestamp(),
      FieldPath(['statusHistory', '${status}_by']): byName,
    }).catchError((Object e) {
      debugPrint('statusHistory write failed for ${ref.id}: $e');
    });
  }

  /// Called by the customer to confirm they received their order.
  /// Sets [customerConfirmedAt] which removes the order from the Track
  /// "awaiting confirmation" view.
  static Future<void> confirmOrderReceived(String orderId) =>
      orders.doc(orderId).update({
        'sessionId': ?SessionService.currentId,
        'customerConfirmedAt': FieldValue.serverTimestamp(),
        'updatedAt':           FieldValue.serverTimestamp(),
      });

  static Future<void> updateOrderPayment(
      String id, String paymentStatus, {
      String byUid = '', String byName = '',
      String? gcashRefNumber,
      String? paymentMethod,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    final uid  = byUid.isNotEmpty  ? byUid  : (user?.uid  ?? '');
    String name = byName;
    if (name.isEmpty && user != null) {
      final snap    = await _db.collection('users').doc(user.uid).get();
      final rawName = snap.data()?['name'] as String?;
      name = (rawName != null && rawName.isNotEmpty) ? rawName : (user.email ?? '');
    }
    // A partly-paid order: record the remainder as its own payment so the
    // ledger counts only today's money (rules require amountPaid == amount).
    final cur = (await orders.doc(id).get()).data() as Map<String, dynamic>? ?? {};
    if (paymentStatus == 'Paid' && cur['overpaid'] == true && cur['overpaymentStatus'] == null) {
      throw Exception('This GCash order was overpaid — use "Confirm overpayment".');
    }
    final paidSoFar = (cur['amountPaid'] as num? ?? 0).toDouble();
    final amount    = (cur['amount'] as num? ?? 0).toDouble();
    final entriesNet = (cur['payments'] as List? ?? const [])
        .whereType<Map>()
        .fold(0.0, (t, m) => t + (m['amount'] as num? ?? 0).toDouble());
    final batch = _db.batch();
    final orderUpdate = <String, dynamic>{
      'sessionId': ?SessionService.currentId,
      'paymentStatus': paymentStatus,
      'updatedAt':     FieldValue.serverTimestamp(),
      // Undoing a payment: reverse what the entries recorded so the ledger
      // nets to zero, and clear amountPaid so the balance is owed again.
      if (paymentStatus == 'Unpaid' && entriesNet != 0) ...{
        'amountPaid': 0,
        'payments': FieldValue.arrayUnion([{
          'amount': -entriesNet,
          'method': cur['paymentMethod'] ?? 'Cash',
          'kind': 'payment', 'note': 'Payment undone',
          'at': Timestamp.now(), 'by': uid, 'byName': name,
        }]),
      } else if (paymentStatus == 'Unpaid' && paidSoFar > 0) 'amountPaid': 0,
      // Partly paid, or entries exist (e.g. an undone payment): record the
      // rest as its own entry — the ledger then counts entries only.
      if (paymentStatus == 'Paid' && paidSoFar < amount &&
          (paidSoFar > 0 || (cur['payments'] as List? ?? const []).isNotEmpty)) ...{
        'amountPaid': amount,
        'payments': FieldValue.arrayUnion([{
          'amount': amount - paidSoFar,
          'method': paymentMethod ?? cur['paymentMethod'] ?? 'Cash',
          'kind': 'payment', 'at': Timestamp.now(), 'by': uid, 'byName': name,
        }]),
      },
    };
    if (gcashRefNumber != null && gcashRefNumber.isNotEmpty) {
      orderUpdate['gcashRefNumber'] = gcashRefNumber;
    }
    if (paymentMethod != null && paymentMethod.isNotEmpty) {
      orderUpdate['paymentMethod'] = paymentMethod;
    }
    if (paymentStatus == 'Paid') {
      orderUpdate['paidBy']     = uid;
      orderUpdate['paidByName'] = name;
      orderUpdate['paidAt']     = FieldValue.serverTimestamp();
    }
    batch.update(orders.doc(id), orderUpdate);
    batch.set(orders.doc(id).collection('paymentLog').doc(), {
      'status': paymentStatus,
      'by':     uid,
      'byName': name,
      'at':     FieldValue.serverTimestamp(),
    });
    AuditService.addTo(batch, AuditService.entry(
      action: 'payment_edit', targetType: 'order', targetId: id, targetLabel: _ord(id),
      summary: 'Marked ${_ord(id)} $paymentStatus'
          '${paymentMethod != null ? ' ($paymentMethod)' : ''}',
      before: 'paymentStatus: ${cur['paymentStatus'] ?? '—'}', after: 'paymentStatus: $paymentStatus',
    ));
    await batch.commit();
  }

  static String _ord(String id) =>
      'ORD-${id.substring(0, id.length < 6 ? id.length : 6).toUpperCase()}';

  /// Marks an order as [status] (Delivered/Picked Up) AND paid in one transaction,
  /// then awards loyalty points.
  /// If [expectedStatus] is supplied and the order's current status no longer
  /// matches, throws [StaleOrderException] — same guard as updateOrderStatusTx.
  static Future<void> completeDeliveryAndPay(
      String id, String status, {
      required String byUid, required String byName,
      String? gcashRefNumber,
      String? paymentMethod,
      String expectedStatus = '',
  }) async {
    final orderRef = orders.doc(id);
    String? staleStatus;
    String? staleHandledByName;

    await _db.runTransaction((tx) async {
      final snap = await tx.get(orderRef);
      if (!snap.exists) return;
      if (expectedStatus.isNotEmpty) {
        final d = snap.data() as Map<String, dynamic>;
        final current = d['status'] as String? ?? '';
        if (current != expectedStatus) {
          staleStatus        = current;
          staleHandledByName = d['handledByName'] as String? ?? 'someone';
          throw Exception('stale');
        }
      }
      final d0 = snap.data() as Map<String, dynamic>;
      final paidSoFar = (d0['amountPaid'] as num? ?? 0).toDouble();
      final amount0   = (d0['amount']     as num? ?? 0).toDouble();
      if (d0['overpaid'] == true) {
        final ops = d0['overpaymentStatus'] as String?;
        final due = (d0['changeDue'] as num? ?? 0).toInt();
        if (ops == null) {
          throw Exception('Verify the GCash reference and tap "Confirm overpayment" first.');
        }
        if (ops != 'Change given') {
          throw Exception('Give the ₱$due change first (tap "Change given").');
        }
      }
      final orderUpdate = <String, Object?>{
        'sessionId': ?SessionService.currentId,
        // A partly-paid order: record the remainder as its own payment so
        // the ledger counts only what was received today.
        if (paidSoFar < amount0 &&
            (paidSoFar > 0 || (d0['payments'] as List? ?? const []).isNotEmpty)) ...{
          'amountPaid': amount0,
          'payments': FieldValue.arrayUnion([{
            'amount': amount0 - paidSoFar,
            'method': paymentMethod ?? d0['paymentMethod'] ?? 'Cash',
            'kind': 'payment', 'at': Timestamp.now(),
            'by': byUid, 'byName': byName,
          }]),
        },
        'status':        status,
        'handledBy':     byUid,
        'handledByName': byName,
        'paymentStatus': 'Paid',
        'paidBy':        byUid,
        'paidByName':    byName,
        'paidAt':        FieldValue.serverTimestamp(),
        'updatedAt':     FieldValue.serverTimestamp(),
      };
      if (gcashRefNumber != null && gcashRefNumber.isNotEmpty) {
        orderUpdate['gcashRefNumber'] = gcashRefNumber;
      }
      if (paymentMethod != null && paymentMethod.isNotEmpty) {
        orderUpdate['paymentMethod'] = paymentMethod;
      }
      tx.update(orderRef, orderUpdate);
      tx.set(orders.doc(id).collection('paymentLog').doc(), {
        'status': 'Paid',
        'by':     byUid,
        'byName': byName,
        'at':     FieldValue.serverTimestamp(),
      });
    }).catchError((e) {
      if (staleStatus != null) {
        throw StaleOrderException(staleStatus!, staleHandledByName!);
      }
      throw e;
    });

    // FieldPath keys not supported in tx.update — write statusHistory separately.
    _writeStatusHistory(orders.doc(id), status, byName);
  }

  /// Marks an order as [status] and logs payment-still-pending in one transaction.
  /// If [expectedStatus] is supplied and the order's current status no longer
  /// matches, throws [StaleOrderException].
  static Future<void> completeDeliveryPaymentPending(
      String id, String status, {
      required String byUid, required String byName,
      String expectedStatus = '',
  }) async {
    final orderRef = orders.doc(id);
    String? staleStatus;
    String? staleHandledByName;

    await _db.runTransaction((tx) async {
      final snap = await tx.get(orderRef);
      if (!snap.exists) return;
      if (expectedStatus.isNotEmpty) {
        final d = snap.data() as Map<String, dynamic>;
        final current = d['status'] as String? ?? '';
        if (current != expectedStatus) {
          staleStatus        = current;
          staleHandledByName = d['handledByName'] as String? ?? 'someone';
          throw Exception('stale');
        }
      }
      tx.update(orderRef, {
        'sessionId': ?SessionService.currentId,
        'status':        status,
        'handledBy':     byUid,
        'handledByName': byName,
        'updatedAt':     FieldValue.serverTimestamp(),
      });
      tx.set(orders.doc(id).collection('paymentLog').doc(), {
        'status': 'PendingAcknowledged',
        'by':     byUid,
        'byName': byName,
        'at':     FieldValue.serverTimestamp(),
      });
    }).catchError((e) {
      if (staleStatus != null) {
        throw StaleOrderException(staleStatus!, staleHandledByName!);
      }
      throw e;
    });

    // FieldPath keys not supported in tx.update — write statusHistory separately.
    _writeStatusHistory(orders.doc(id), status, byName);
  }

  /// Redeems a stamp reward via the redeemRewardOrder Cloud Function.
  /// The CF reads the stamp cost server-side from config/rewards.
  static Future<void> redeemRewardOrder({
    required String rewardItem,
    required String orderType,
    required String deliveryAddress,
    String notes = '',
  }) async {
    final callable = FirebaseFunctions.instanceFor(region: 'asia-southeast1')
        .httpsCallable('redeemRewardOrder');
    await callable.call(SessionService.stamp(<String, dynamic>{
      'rewardItem':      rewardItem,
      'orderType':       orderType,
      'deliveryAddress': deliveryAddress,
      'notes':           notes,
    }));
  }

  /// Stores a 1–5 star rating and optional comment on the order.
  /// Only the order's own customer may call this; the Firestore rule enforces
  /// that the field must not already exist (one submission per order).
  static Future<void> submitOrderFeedback(
      String orderId, int rating, String comment) =>
      orders.doc(orderId).update({
        'sessionId': ?SessionService.currentId,
        'feedback': {
          'rating':    rating,
          'comment':   comment.trim(),
          'createdAt': FieldValue.serverTimestamp(),
        },
        'updatedAt': FieldValue.serverTimestamp(),
      });

  /// Marks feedback as permanently skipped so the prompt never shows again.
  static Future<void> skipOrderFeedback(String orderId) =>
      orders.doc(orderId).update({
        'sessionId': ?SessionService.currentId,
        'feedbackSkipped': true,
        'updatedAt':       FieldValue.serverTimestamp(),
      });

  /// Cancels a customer's own order when it is still Pending, atomically.
  ///
  /// The transaction reads the order first (all reads before writes — the web
  /// SDK rejects a read after a write) and fails with a friendly message if
  /// staff already moved it on. The customer writes ONLY their own order:
  /// status, cancel fields, statusHistory.Cancelled and updatedAt. Side
  /// effects run server-side — restoreInventoryOnCustomerCancel puts New
  /// Gallon stock back, syncGallonLocations releases locked Refill gallons.
  static Future<void> cancelOrderByCustomer(
    String orderId,
    String cancelReason,
  ) async {
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final orderRef = orders.doc(orderId);
    await _db.runTransaction((tx) async {
      final orderSnap = await tx.get(orderRef);
      final data      = orderSnap.data() as Map<String, dynamic>? ?? {};
      if ((data['customerId'] as String? ?? '') != uid) {
        throw Exception(
            'Only the person who placed this order can cancel it.');
      }
      if ((data['status'] as String? ?? '') != 'Pending') {
        throw Exception(
            'This order was just confirmed by the station — '
            'message them to change it.');
      }
      tx.update(orderRef, {
        'sessionId': ?SessionService.currentId,
        'status':                  'Cancelled',
        'cancelledBy':             uid,
        'cancelledByRole':         'customer',
        'cancelReason':            cancelReason,
        'cancelledAt':             FieldValue.serverTimestamp(),
        'updatedAt':               FieldValue.serverTimestamp(),
        'statusHistory.Cancelled': FieldValue.serverTimestamp(),
      });
    });
  }

  /// Cancels an order with full metadata and atomically restores inventory,
  /// voids any gallon docs, or restores gallons to "In Use" in one transaction.
  ///
  /// All reads precede all writes so the Firestore web SDK does not reject
  /// the transaction with a read-after-write error.
  static Future<void> cancelOrderAndRestoreInventory(
    String orderId, {
    required String cancelledByUid,
    required String cancelledByRole,
    required String cancelledByName,
    required String cancelReason,
    String? inventoryItemName,
    int qty = 1,
    bool refundDue = false,
    List<String> gallonIdsToVoid    = const [],
    List<String> gallonIdsToRestore = const [],
  }) async {
    // Pre-fetch inventory reference OUTSIDE the transaction (query, not a
    // transactional read) so we know which doc to read inside.
    DocumentSnapshot? invDocSnap;
    if (inventoryItemName != null) {
      final invSnap = await inventory
          .where('name', isEqualTo: inventoryItemName)
          .limit(1)
          .get();
      if (invSnap.docs.isNotEmpty) invDocSnap = invSnap.docs.first;
    }

    await _db.runTransaction((tx) async {
      // ── READ PHASE (all reads before any writes) ────────────────────────
      final orderRef  = orders.doc(orderId);
      final orderSnap = await tx.get(orderRef);
      final invSnap   = invDocSnap != null ? await tx.get(invDocSnap.reference) : null;

      final currentStatus =
          (orderSnap.data() as Map<String, dynamic>?)?['status'] as String? ?? '';
      const terminal = {'Cancelled', 'Delivered', 'Picked Up', 'Completed'};
      if (terminal.contains(currentStatus)) {
        throw Exception('Order is already $currentStatus and cannot be cancelled.');
      }

      // ── WRITE PHASE ─────────────────────────────────────────────────────
      tx.update(orderRef, {
        'sessionId': ?SessionService.currentId,
        'status':          'Cancelled',
        'cancelledBy':     cancelledByUid,
        'cancelledByRole': cancelledByRole,
        'cancelledByName': cancelledByName,
        'cancelReason':    cancelReason,
        'cancelledAt':     FieldValue.serverTimestamp(),
        'updatedAt':       FieldValue.serverTimestamp(),
        if (refundDue) 'refundDue': true,
        if (refundDue) 'refundStatus': 'Pending',
      });

      if (invSnap != null && invSnap.exists) {
        final data      = invSnap.data() as Map<String, dynamic>? ?? {};
        final available = (data['available'] as int? ?? 0) + qty;
        final outInUse  =
            ((data['outInUse'] as int? ?? 0) - qty).clamp(0, 99999);
        tx.update(invDocSnap!.reference, {
          'available': available,
          'outInUse':  outInUse,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }

      for (final id in gallonIdsToVoid) {
        tx.update(gallons.doc(id),
            {'status': 'Voided', 'lastUpdated': FieldValue.serverTimestamp()});
      }
      for (final id in gallonIdsToRestore) {
        tx.update(gallons.doc(id),
            {'status': 'In Use', 'lastUpdated': FieldValue.serverTimestamp()});
      }
    });
    // Transaction.update doesn't support FieldPath — write statusHistory after.
    await orders.doc(orderId).update(<Object, Object?>{
      'sessionId': ?SessionService.currentId,
      FieldPath(['statusHistory', 'Cancelled']): FieldValue.serverTimestamp(),
      FieldPath(['statusHistory', 'Cancelled_by']): cancelledByName,
    });
  }

  // ── Inventory ─────────────────────────────────────────────────────────────
  static CollectionReference get inventory => _db.collection('inventory');

  static Stream<QuerySnapshot> streamInventory() =>
      inventory.orderBy('category').snapshots();

  static Future<DocumentReference> addInventoryItem(Map<String, dynamic> data) =>
      inventory.add({...data, 'createdAt': FieldValue.serverTimestamp(),
                              'updatedAt': FieldValue.serverTimestamp()});

  static Future<void> updateInventoryItem(String id, Map<String, dynamic> data) =>
      inventory.doc(id).update({...data, 'updatedAt': FieldValue.serverTimestamp()});

  static Future<void> restockItem(String id, int addAmount) =>
      _db.runTransaction((tx) async {
        final ref = inventory.doc(id);
        final snap = await tx.get(ref);
        final current = snap.data() as Map<String, dynamic>;
        final newAvailable = (current['available'] as int? ?? 0) + addAmount;
        final newTotal     = (current['total']     as int? ?? 0) + addAmount;
        tx.update(ref, {
          'available': newAvailable,
          'total':     newTotal,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      });

  static Future<void> reportDamaged(String id, int damageAmount) =>
      _db.runTransaction((tx) async {
        final ref = inventory.doc(id);
        final snap = await tx.get(ref);
        final current = snap.data() as Map<String, dynamic>;
        final available = (current['available'] as int? ?? 0);
        final damaged   = (current['damaged']   as int? ?? 0);
        final deduct    = damageAmount.clamp(0, available);
        tx.update(ref, {
          'available': available - deduct,
          'damaged':   damaged   + deduct,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      });

  static Future<void> deleteInventoryItem(String id) => inventory.doc(id).delete();

  // ── Gallon damage & replacement ────────────────────────────────────────────

  /// Marks a gallon as Damaged (with reason) and bumps the Gallon inventory
  /// damaged counter by 1 (available → damaged).
  static Future<void> markGallonDamaged({
    required String gallonId,
    required String gallonCode,
    required String reason,
  }) async {
    final batch = _db.batch();

    // 1. Update gallon doc.
    batch.update(gallons.doc(gallonId), {
      'condition':     'Damaged',
      'damagedReason': reason,
      'damagedAt':     FieldValue.serverTimestamp(),
    });

    // 2. Audit entry.
    AuditService.addTo(batch, AuditService.entry(
      action: 'mark_damaged', targetType: 'gallon', targetId: gallonId,
      targetLabel: gallonCode,
      summary: 'Marked damaged. Reason: $reason',
    ));

    await batch.commit();

    // 3. Bump inventory damaged counter (best-effort — separate transaction).
    try {
      final snap = await inventory
          .where('name', isEqualTo: '5-Gallon Container')
          .limit(1)
          .get();
      if (snap.docs.isNotEmpty) {
        final ref = inventory.doc(snap.docs.first.id);
        await _db.runTransaction((tx) async {
          final doc       = await tx.get(ref);
          final cur       = doc.data() as Map<String, dynamic>;
          final available = (cur['available'] as int? ?? 0);
          final damaged   = (cur['damaged']   as int? ?? 0);
          final deduct    = 1.clamp(0, available);
          tx.update(ref, {
            'available': available - deduct,
            'damaged':   damaged   + deduct,
            'updatedAt': FieldValue.serverTimestamp(),
          });
        });
      }
    } catch (_) {}
  }

  /// Replaces a damaged gallon with a new one (same owner, new code).
  /// Original gallon is marked 'Replaced'. Returns the new gallon id.
  static Future<String> replaceGallon({
    required String originalGallonId,
    required String originalGallonCode,
    required String customerId,
    required String customerName,
    String householdId = '',
  }) async {
    final newRef   = gallons.doc();
    final prefix   = newRef.id.substring(0, 6).toUpperCase();
    final newCode  = 'GAL-$prefix-01';
    final newQr    = 'AQUALINK:$newCode:$customerId';

    final batch = _db.batch();

    // 1. Create replacement gallon.
    batch.set(newRef, {
      'gallonCode':    newCode,
      'qrCode':        newQr,
      'customerId':    customerId,
      'customerName':  customerName,
      'status':        'In Use',
      'fillCount':     0,
      'condition':     'Good',
      'printed':       false,
      'location':      'With customer',
      if (householdId.isNotEmpty) 'householdId': householdId,
      'replacedFrom':  originalGallonId,
      'createdAt':     FieldValue.serverTimestamp(),
    });

    // 2. Mark original as Replaced.
    batch.update(gallons.doc(originalGallonId), {
      'condition':  'Replaced',
      'replacedBy': newRef.id,
    });

    // 3. Audit entries.
    AuditService.addTo(batch, AuditService.entry(
      action: 'replace_gallon', targetType: 'gallon', targetId: originalGallonId,
      targetLabel: originalGallonCode,
      summary: 'Replaced damaged gallon $originalGallonCode → new $newCode',
      after: 'replacedBy: ${newRef.id}',
    ));

    await batch.commit();

    // 4. Bump inventory — add 1 available for the new gallon (best-effort).
    try {
      final snap = await inventory
          .where('name', isEqualTo: '5-Gallon Container')
          .limit(1)
          .get();
      if (snap.docs.isNotEmpty) {
        final ref = inventory.doc(snap.docs.first.id);
        await _db.runTransaction((tx) async {
          final doc   = await tx.get(ref);
          final cur   = doc.data() as Map<String, dynamic>;
          final total = (cur['total']     as int? ?? 0);
          final avail = (cur['available'] as int? ?? 0);
          tx.update(ref, {
            'total':     total + 1,
            'available': avail + 1,
            'updatedAt': FieldValue.serverTimestamp(),
          });
        });
      }
    } catch (_) {}

    return newRef.id;
  }

  /// Deducts [quantity] from a specific inventory item matched by its [name] field.
  /// Moves stock from [available] to [outInUse] (for containers given to customers).
  /// Throws if there is not enough available stock.
  /// Retries an inventory transaction that lost a race. When two buyers
  /// commit at once, the loser's write is checked against the stock the
  /// winner just reduced, so the inventory rule rejects it with
  /// permission-denied (found by the e2e concurrency test) and the SDK does
  /// not retry that code. Re-running re-reads the current stock: it then
  /// either succeeds or fails with the real "Not enough … in stock" message.
  static Future<T> _retryInventoryRace<T>(Future<T> Function() run) async {
    for (var attempt = 1; ; attempt++) {
      try {
        return await run();
      } catch (e) {
        final err = unwrapError(e);
        final contention = err is FirebaseException && err.code == 'permission-denied';
        if (!contention || attempt >= 5) rethrow;
        await Future<void>.delayed(Duration(
            milliseconds: 100 * attempt + Random().nextInt(150)));
      }
    }
  }

  static Future<void> deductInventoryByName(String name, int quantity) async {
    final snap = await inventory
        .where('name', isEqualTo: name)
        .limit(1)
        .get();
    if (snap.docs.isEmpty) return; // item not seeded yet — skip

    final ref = inventory.doc(snap.docs.first.id);
    await _retryInventoryRace(() => _db.runTransaction((tx) async {
      final doc       = await tx.get(ref);
      final data      = doc.data() as Map<String, dynamic>;
      final available = (data['available'] as int? ?? 0);
      final outInUse  = (data['outInUse']  as int? ?? 0);
      if (available < quantity) {
        throw Exception(
            'Not enough "$name" in stock. Available: $available, Requested: $quantity.');
      }
      tx.update(ref, {
        'available': available - quantity,
        'outInUse':  outInUse  + quantity,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    }));
  }

  /// Atomically deducts [quantity] from inventory AND creates an order in a
  /// single transaction so both succeed or neither does.
  /// Replaces the old two-step pattern that leaked inventory on order-write failure.
  /// Returns the newly created [DocumentReference].
  static Future<DocumentReference> deductInventoryAndAddOrder({
    required String inventoryItemName,
    required int quantity,
    required Map<String, dynamic> orderData,
  }) async {
    final snap = await inventory
        .where('name', isEqualTo: inventoryItemName)
        .limit(1)
        .get();
    if (snap.docs.isEmpty) {
      // Item not seeded yet — fall back to order-only write (no deduction needed).
      return addOrder(orderData);
    }
    final inventoryRef = inventory.doc(snap.docs.first.id);
    final orderRef     = orders.doc(); // pre-generate ID so we can use tx.set
    await _retryInventoryRace(() => _db.runTransaction((tx) async {
      final invDoc  = await tx.get(inventoryRef);
      final invData = invDoc.data() as Map<String, dynamic>;
      final available = invData['available'] as int? ?? 0;
      final outInUse  = invData['outInUse']  as int? ?? 0;
      if (available < quantity) {
        throw Exception(
            'Not enough "$inventoryItemName" in stock. '
            'Available: $available, Requested: $quantity.');
      }
      tx.update(inventoryRef, {
        'available': available - quantity,
        'outInUse':  outInUse  + quantity,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      tx.set(orderRef, {
        'sessionId': ?SessionService.currentId,
        ...orderData,
        'isHistorical': false,
        'createdAt':    FieldValue.serverTimestamp(),
      });
    }));
    return orderRef;
  }

  // ── Config ─────────────────────────────────────────────────────────────────

  /// One-shot read of config/app — holds station-level settings such as
  /// gcashAccountName and gcashAccountNumber.
  static Future<DocumentSnapshot> getAppConfig() =>
      _db.doc('config/app').get();

  /// One-shot read of config/gcashQr — holds {image (base64 dataUrl), updatedAt, updatedBy}.
  static Future<DocumentSnapshot> getGcashQr() =>
      _db.doc('config/gcashQr').get();

  /// Saves GCash account name + number (and optional station contact) to
  /// config/app (merge so other fields survive).
  static Future<void> saveGcashAccount({
    required String name,
    required String number,
    required String updatedBy,
    String stationContactNumber = '',
  }) =>
      setConfigAudited('config/app', {
        'gcashAccountName':      name,
        'gcashAccountNumber':    number,
        'stationContactNumber':  stationContactNumber,
        'updatedAt':             FieldValue.serverTimestamp(),
        'updatedBy':             updatedBy,
      }, action: 'settings_change', what: 'GCash account', merge: true);

  /// Stores the QR base64 data URL in config/gcashQr (separate doc keeps config/app small).
  static Future<void> saveGcashQr(String dataUrl, String updatedBy) =>
      setConfigAudited('config/gcashQr', {
        'image':     dataUrl,
        'updatedAt': FieldValue.serverTimestamp(),
        'updatedBy': updatedBy,
      }, action: 'settings_change', what: 'GCash QR image', ignore: const {'image'});

  /// Removes the QR image from config/gcashQr.
  static Future<void> removeGcashQr() async {
    final batch = _db.batch();
    batch.delete(_db.doc('config/gcashQr'));
    AuditService.addTo(batch, AuditService.entry(action: 'settings_change',
        targetType: 'config', targetId: 'gcashQr', summary: 'Removed the GCash QR image'));
    await batch.commit();
  }

  /// Writes a config doc and, in the same batch, an audit entry with the
  /// fields that changed (before → after). [ignore] keeps big values (images)
  /// out of the summary.
  static Future<void> setConfigAudited(String path, Map<String, dynamic> data, {
    required String action, required String what, bool merge = false,
    Set<String> ignore = const {},
  }) async {
    final ref = _db.doc(path);
    final before = (await ref.get()).data() ?? {};
    Map<String, dynamic> plain(Map<String, dynamic> m) => {
      for (final e in m.entries)
        if (e.value is! FieldValue && !ignore.contains(e.key)) e.key: e.value,
    };
    final after = merge ? {...before, ...data} : data;
    final (b, a) = AuditService.diff(plain(before), plain(after));
    final batch = _db.batch();
    batch.set(ref, data, SetOptions(merge: merge));
    AuditService.addTo(batch, AuditService.entry(
      action: action, targetType: 'config', targetId: path.split('/').last,
      summary: a.isEmpty && ignore.isEmpty ? '$what saved (no changes)' : 'Changed $what',
      before: b, after: a,
    ));
    await batch.commit();
  }

  /// Checks whether [ref] has already been used on another order.
  /// Returns the display ID ('ORD-XXXXXX') of the conflicting order,
  /// or null if no duplicate exists.
  ///
  /// Pass [customerId] when calling as a customer — Firestore rules require
  /// `customerId == uid` on the query; without it the read is denied.
  /// Pass [excludeOrderId] to ignore the order being edited/created.
  static Future<String?> findOrderByGcashRef(
      String ref, {String excludeOrderId = '', String customerId = ''}) async {
    if (ref.isEmpty) return null;
    var q = orders.where('gcashRefNumber', isEqualTo: ref);
    if (customerId.isNotEmpty) {
      q = q.where('customerId', isEqualTo: customerId);
    }
    final snap = await q.limit(2).get();
    for (final d in snap.docs) {
      if (d.id != excludeOrderId) {
        return 'ORD-${d.id.substring(0, 6).toUpperCase()}';
      }
    }
    return null;
  }

  // ── FAQ ────────────────────────────────────────────────────────────────────

  /// Live stream of the config/faq document.
  static Stream<DocumentSnapshot> streamFaq() =>
      _db.doc('config/faq').snapshots();

  /// Saves FAQ items (admin only). Each item: {q: string, a: string}.
  static Future<void> saveFaq(List<Map<String, String>> items) =>
      setConfigAudited('config/faq', {'items': items},
          action: 'update', what: 'FAQ');

  // ── Trust / Water Quality & Permits ────────────────────────────────────────

  /// Live stream of the config/trust document.
  static Stream<DocumentSnapshot> streamTrust() =>
      _db.doc('config/trust').snapshots();

  // ── Busy times ───────────────────────────────────────────────────────────

  /// App-wide hourly order counts from stats/busyTimes (h0..h23).
  static final ValueNotifier<Map<String, int>> busyTimesNotifier =
      ValueNotifier(const {});
  static StreamSubscription<DocumentSnapshot>? _busyTimesSub;

  /// Starts the single shared busy-times listener. Repeated calls are no-ops.
  static void initBusyTimes() {
    if (_busyTimesSub != null) return;
    _busyTimesSub = _db.doc('stats/busyTimes').snapshots().listen((snap) {
      final data = snap.data() ?? {};
      busyTimesNotifier.value = {
        for (final entry in data.entries)
          if (entry.key.startsWith('h') && entry.value is num)
            entry.key: (entry.value as num).toInt(),
      };
    }, onError: (_) {});
  }

  /// Saves water quality / permit fields (admin only).
  static Future<void> saveTrust(Map<String, String> fields) =>
      setConfigAudited('config/trust', fields,
          action: 'update', what: 'Water Quality & Permits');

  // ── SMS ────────────────────────────────────────────────────────────────────

  /// Live stream of the config/sms document — used to gate SMS UI everywhere.
  /// Emits null-data snapshots when the doc doesn't exist (treated as disabled).
  static Stream<DocumentSnapshot> streamSmsConfig() =>
      _db.doc('config/sms').snapshots();

  // ── Messaging ──────────────────────────────────────────────────────────────

  static CollectionReference get _conversations =>
      _db.collection('conversations');

  /// All conversations, newest activity first.
  static Stream<QuerySnapshot> streamConversations() =>
      // Bounded live listener (the inbox pages these 10 at a time).
      _conversations.orderBy('lastMessageAt', descending: true).limit(200).snapshots();

  /// Messages for one conversation in chronological order.
  static Stream<QuerySnapshot> streamMessages(String customerId) =>
      _conversations
          .doc(customerId)
          .collection('messages')
          .orderBy('at')
          .snapshots();

  /// Sends a message and upserts the conversation header.
  /// [senderRole] is 'customer' or 'staff'.
  static Future<void> sendMessage({
    required String customerId,
    required String customerName,
    required String text,
    required String senderRole,
    required String senderName,
  }) async {
    final convoRef = _conversations.doc(customerId);
    final msgRef   = convoRef.collection('messages').doc();
    final batch    = _db.batch();

    batch.set(msgRef, {
      'text':       text,
      'senderId':   FirebaseAuth.instance.currentUser?.uid ?? '',
      'senderRole': senderRole,
      'senderName': senderName,
      'at':         FieldValue.serverTimestamp(),
      'read':       false,
    });

    batch.set(convoRef, {
      'customerId':    customerId,
      'customerName':  customerName,
      'lastMessage':   text,
      'lastMessageAt': FieldValue.serverTimestamp(),
      if (senderRole == 'customer') 'unreadByStaff':    true,
      if (senderRole != 'customer') 'unreadByCustomer': true,
    }, SetOptions(merge: true));

    await batch.commit();
  }

  /// Clears the unread flag for [readerRole] ('staff' or 'customer').
  static Future<void> markConversationRead(
      String customerId, String readerRole) async {
    final field =
        readerRole == 'staff' ? 'unreadByStaff' : 'unreadByCustomer';
    try {
      await _conversations.doc(customerId).update({field: false});
    } catch (_) {} // doc may not exist on first open
  }

  /// Live stream of up to 10 smsLog entries for a given order, newest first.
  static Stream<QuerySnapshot> streamSmsLogByOrder(String orderId) =>
      _db
          .collection('smsLog')
          .where('orderId', isEqualTo: orderId)
          .orderBy('sentAt', descending: true)
          .limit(10)
          .snapshots();

  /// Calls the notifyCustomerSms Cloud Function (manual staff trigger).
  /// Returns the callable result map — includes `smsSent` and `reason` fields.
  /// Throws [FirebaseFunctionsException] on error — callers should handle it.
  static Future<Map<String, dynamic>> notifyCustomerSms(String orderId) async {
    final callable = FirebaseFunctions
        .instanceFor(region: 'asia-southeast1')
        .httpsCallable('notifyCustomerSms');
    final result = await callable.call(SessionService.stamp({'orderId': orderId}));
    return Map<String, dynamic>.from(result.data as Map);
  }

  /// Calls the setTemporaryPassword Cloud Function (admin only).
  /// Returns `{ 'tempPassword': String }`.
  /// Throws [FirebaseFunctionsException] on error — callers should handle it.
  static Future<Map<String, dynamic>> setTemporaryPassword(
    String uid, {
    required bool verifiedPhone,
    required bool verifiedAddress,
    required bool verifiedOrder,
  }) async {
    final callable = FirebaseFunctions
        .instanceFor(region: 'asia-southeast1')
        .httpsCallable('setTemporaryPassword');
    final result = await callable.call(SessionService.stamp({
      'uid': uid,
      'verificationChecks': {
        'phone':   verifiedPhone,
        'address': verifiedAddress,
        'order':   verifiedOrder,
      },
    }));
    return Map<String, dynamic>.from(result.data as Map);
  }

  static Stream<QuerySnapshot> streamPasswordResetLog() {
    final cutoff = Timestamp.fromDate(
        DateTime.now().subtract(const Duration(days: 90)));
    return _db.collection('passwordResetLog')
        .where('createdAt', isGreaterThanOrEqualTo: cutoff)
        .orderBy('createdAt', descending: true)
        .limit(200)
        .snapshots();
  }

  // ── Expenses ───────────────────────────────────────────────────────────────
  static CollectionReference get expenses => _db.collection('expenses');

  static Stream<QuerySnapshot> streamExpenses() =>
      expenses.orderBy('date', descending: true).snapshots();

  static Future<DocumentReference> addExpense(Map<String, dynamic> data) =>
      expenses.add({...data, 'createdAt': FieldValue.serverTimestamp()});

  static Future<void> deleteExpense(String id) => expenses.doc(id).delete();

  static Stream<QuerySnapshot> streamExpensesByMonth(DateTime month) {
    final start = Timestamp.fromDate(DateTime(month.year, month.month, 1));
    final end   = Timestamp.fromDate(DateTime(month.year, month.month + 1, 1));
    return expenses
        .where('date', isGreaterThanOrEqualTo: start)
        .where('date', isLessThan: end)
        .orderBy('date', descending: true)
        .snapshots();
  }

  static Future<void> updateExpense(String id, Map<String, dynamic> data) =>
      expenses.doc(id).update(data);

  // ── Pricing ────────────────────────────────────────────────────────────────

  /// Live current pricing; initialized to defaults, updated by initPricing().
  static final ValueNotifier<PricingModel> pricingNotifier =
      ValueNotifier(PricingModel.defaults());
  static StreamSubscription<DocumentSnapshot>? _pricingSub;

  /// Starts a live stream of config/pricing. Call once after Firebase.initializeApp().
  /// Falls back silently to default constants if the doc is missing or unreadable.
  static void initPricing() {
    _pricingSub?.cancel();
    _pricingSub = _db.doc('config/pricing').snapshots().listen((snap) {
      final data = snap.data();
      if (data != null) pricingNotifier.value = PricingModel.fromMap(data);
    }, onError: (_) {});
  }

  static Future<void> savePricing(
      PricingModel pricing, String uid, String? byName) =>
      setConfigAudited('config/pricing', action: 'price_change', what: 'prices', {
        'refillPrice':      pricing.refillPrice,
        'halfRefillPrice':  pricing.halfRefillPrice,
        'newGallonPrice':   pricing.newGallonPrice,
        'largeBottlePrice': pricing.largeBottlePrice,
        'smallBottlePrice': pricing.smallBottlePrice,
        'changeCap1': pricing.changeCap1,
        'changeCap2': pricing.changeCap2,
        'changeCap3': pricing.changeCap3,
        'updatedAt':        FieldValue.serverTimestamp(),
        'updatedBy':        uid,
        'updatedByName':    byName ?? 'Admin',
      });

  // ── Stamp costs ────────────────────────────────────────────────────────────

  /// Live stamp costs; initialized to defaults, updated by initStamps().
  static final ValueNotifier<StampCosts> stampsNotifier =
      ValueNotifier(StampCosts.defaults());
  static StreamSubscription<DocumentSnapshot>? _stampsSub;

  /// Starts a live stream of config/rewards. Call once after Firebase.initializeApp().
  static void initStamps() {
    _stampsSub?.cancel();
    _stampsSub = _db.doc('config/rewards').snapshots().listen((snap) {
      final data = snap.data();
      if (data != null) stampsNotifier.value = StampCosts.fromMap(data);
    }, onError: (_) {});
  }

  static Future<void> saveStampCosts(StampCosts costs, String uid) =>
      setConfigAudited('config/rewards', {
        ...costs.toMap(),
        'updatedAt': FieldValue.serverTimestamp(),
        'updatedBy': uid,
      }, action: 'settings_change', what: 'reward stamp costs');

  // ── Credit limit ────────────────────────────────────────────────────────────

  /// Live credit limit config; initialized to defaults, updated by initCredit().
  static final ValueNotifier<CreditLimitModel> creditNotifier =
      ValueNotifier(CreditLimitModel.defaults());
  static StreamSubscription<DocumentSnapshot>? _creditSub;

  /// Starts a live stream of config/credit. Call once after Firebase.initializeApp().
  static void initCredit() {
    _creditSub?.cancel();
    _creditSub = _db.doc('config/credit').snapshots().listen((snap) {
      final data = snap.data();
      // Missing doc = no limit.
      creditNotifier.value = data != null
          ? CreditLimitModel.fromMap(data)
          : CreditLimitModel.defaults();
    }, onError: (_) {});
  }

  static Future<void> saveCreditLimit(
      CreditLimitModel limit, String uid, String? byName) =>
      setConfigAudited('config/credit', {
        ...limit.toMap(),
        'updatedAt':    FieldValue.serverTimestamp(),
        'updatedBy':    uid,
        'updatedByName': byName ?? 'Admin',
      }, action: 'settings_change', what: 'credit limit');

  // ── Unpaid orders ────────────────────────────────────────────────────────────

  static const _unpaidCompletedStatuses = ['Delivered', 'Picked Up', 'Completed'];

  /// Streams a customer's unpaid completed orders (utang list).
  /// Same debt definition as the stored balance (logbook records excluded).
  static Stream<QuerySnapshot> streamUnpaidOrders(String customerId) =>
      orders
          .where('customerId',    isEqualTo: customerId)
          .where('isHistorical',  isEqualTo: false)
          .where('paymentStatus', isEqualTo: 'Unpaid')
          .where('status',        whereIn: _unpaidCompletedStatuses)
          .snapshots();

  /// Marks the given orders as paid (collected later). Runs a transaction to
  /// re-verify each order is still unpaid before committing. Awards loyalty
  /// points for each order afterward.
  static Future<void> collectPayment({
    required List<String> orderIds,
    required String paymentMethod,
    required String byUid,
    required String byName,
    String? gcashRefNumber,
    /// Partial payment: the amount received, applied oldest order first.
    /// null = pay every selected order in full.
    double? amountReceived,
  }) async {
    await _db.runTransaction((tx) async {
      final refs  = orderIds.map((id) => orders.doc(id)).toList();
      final snaps = await Future.wait(refs.map((r) => tx.get(r)));
      final idx = List.generate(orderIds.length, (i) => i)
        ..sort((a, b) {
          final da = (snaps[a].data() as Map<String, dynamic>?)?['createdAt'] as Timestamp?;
          final db = (snaps[b].data() as Map<String, dynamic>?)?['createdAt'] as Timestamp?;
          return (da?.millisecondsSinceEpoch ?? 0).compareTo(db?.millisecondsSinceEpoch ?? 0);
        });
      var budget = amountReceived ?? double.infinity;
      for (final i in idx) {
        final data = snaps[i].data() as Map<String, dynamic>? ?? {};
        if ((data['paymentStatus'] as String? ?? '') != 'Unpaid') {
          throw Exception(
              'Order ${orderIds[i]} was already paid — refresh and try again.');
        }
        if (budget <= 0) break;
        final amount    = (data['amount']     as num? ?? 0).toDouble();
        final paidSoFar = (data['amountPaid'] as num? ?? 0).toDouble();
        final remaining = (amount - paidSoFar).clamp(0.0, double.infinity);
        final pay       = budget >= remaining ? remaining : budget;
        budget -= pay;
        final full = pay >= remaining;
        final update = <String, dynamic>{
          'sessionId':     ?SessionService.currentId,
          'amountPaid':    paidSoFar + pay,
          'payments':      FieldValue.arrayUnion([{
            'amount': pay, 'method': paymentMethod, 'kind': 'payment',
            'at': Timestamp.now(), 'by': byUid, 'byName': byName,
          }]),
          'updatedAt':     FieldValue.serverTimestamp(),
          if (full) ...{
            'paymentStatus':  'Paid',
            'paidBy':         byUid,
            'paidByName':     byName,
            'paidAt':         FieldValue.serverTimestamp(),
            'paymentMethod':  paymentMethod,
            'collectedLater': true,
          },
        };
        if (gcashRefNumber != null && gcashRefNumber.isNotEmpty) {
          update['gcashRefNumber'] = gcashRefNumber;
        }
        tx.update(refs[i], update);
        tx.set(refs[i].collection('paymentLog').doc(), {
          'status': full ? 'Paid' : 'Partial',
          'amount': pay,
          'by':     byUid,
          'byName': byName,
          'note':   full ? 'Collected later' : 'Partial payment',
          'at':     FieldValue.serverTimestamp(),
        });
        AuditService.addToTx(tx, AuditService.entry(
          action: 'payment_edit', targetType: 'order', targetId: orderIds[i],
          targetLabel: _ord(orderIds[i]),
          summary: '${full ? 'Collected' : 'Partial payment'} ₱${pay.toStringAsFixed(0)} '
              '$paymentMethod on ${_ord(orderIds[i])}',
          before: 'amountPaid: ${paidSoFar.toStringAsFixed(0)}',
          after: 'amountPaid: ${(paidSoFar + pay).toStringAsFixed(0)}'
              '${full ? ', paymentStatus: Paid' : ''}',
        ));
      }
    });
    // Stamps are awarded server-side once each order is Paid + delivered.
  }

  // ── GCash adjustments (overpayments + refunds) ─────────────────────────

  /// Orders with a GCash overpayment or a refund, for the adjustments list.
  static Stream<QuerySnapshot> streamOverpaidOrders() =>
      orders.where('overpaid', isEqualTo: true).limit(200).snapshots();
  static Stream<QuerySnapshot> streamRefundOrders() =>
      orders.where('refundStatus', whereIn: ['Pending', 'Refunded']).limit(200).snapshots();

  static Map<String, dynamic> _entry(double amount, String method, String kind,
      String byUid, String byName) => {
    'amount': amount, 'method': method, 'kind': kind,
    'at': Timestamp.now(), 'by': byUid, 'byName': byName,
  };

  /// Staff verified the GCash ref of an overpaid order: the full amount sent
  /// is received (GCash) and the order is Paid; the change is still owed.
  static Future<void> confirmGcashOverpayment(String id,
      {required String byUid, required String byName}) async {
    final ref = orders.doc(id);
    await _db.runTransaction((tx) async {
      final d = (await tx.get(ref)).data() as Map<String, dynamic>? ?? {};
      if (d['overpaid'] != true) throw Exception('This order is not overpaid.');
      if (d['overpaymentStatus'] != null) {
        throw Exception('Overpayment was already confirmed — refresh and try again.');
      }
      if (d['status'] == 'Cancelled') throw Exception('This order was cancelled.');
      final amount = (d['amount'] as num? ?? 0).toDouble();
      final sent   = (d['amountSent'] as num? ?? amount).toDouble();
      tx.update(ref, {
        'sessionId': ?SessionService.currentId,
        'overpaymentStatus': 'Confirmed',
        'paymentStatus':     'Paid',
        'paidBy':            byUid,
        'paidByName':        byName,
        'paidAt':            FieldValue.serverTimestamp(),
        'amountPaid':        amount,
        'payments':          FieldValue.arrayUnion([_entry(sent, 'GCash', 'payment', byUid, byName)]),
        'updatedAt':         FieldValue.serverTimestamp(),
      });
      tx.set(ref.collection('paymentLog').doc(), {
        'status': 'Paid', 'amount': sent, 'by': byUid, 'byName': byName,
        'note': 'GCash overpayment confirmed', 'at': FieldValue.serverTimestamp(),
      });
      AuditService.addToTx(tx, AuditService.entry(
        action: 'overpayment', targetType: 'order', targetId: id, targetLabel: _ord(id),
        summary: 'Confirmed GCash overpayment on ${_ord(id)}: sent ₱${sent.toStringAsFixed(0)} '
            'for ₱${amount.toStringAsFixed(0)}'));
    });
  }

  /// The change for a confirmed GCash overpayment was handed over in cash.
  static Future<void> markGcashChangeGiven(String id,
      {required String byUid, required String byName}) async {
    final ref = orders.doc(id);
    await _db.runTransaction((tx) async {
      final d = (await tx.get(ref)).data() as Map<String, dynamic>? ?? {};
      if (d['overpaymentStatus'] != 'Confirmed') {
        throw Exception(d['overpaymentStatus'] == 'Change given'
            ? 'Change was already given — refresh and try again.'
            : 'Confirm the overpayment first.');
      }
      final due = (d['changeDue'] as num? ?? 0).toDouble();
      tx.update(ref, {
        'sessionId': ?SessionService.currentId,
        'overpaymentStatus': 'Change given',
        'changeGiven': {
          'amount': d['changeDue'], 'by': byUid, 'byName': byName, 'at': Timestamp.now(),
        },
        'payments':  FieldValue.arrayUnion([_entry(-due, 'Cash', 'change', byUid, byName)]),
        'updatedAt': FieldValue.serverTimestamp(),
      });
      AuditService.addToTx(tx, AuditService.entry(
        action: 'overpayment', targetType: 'order', targetId: id, targetLabel: _ord(id),
        summary: 'Gave ₱${due.toStringAsFixed(0)} change on ${_ord(id)}'));
    });
  }

  /// Records the refund of a cancelled paid order (refundStatus Pending).
  static Future<void> markRefunded(String id, {
    required double amount, required String method, String? gcashRef,
    required String byUid, required String byName,
  }) async {
    final ref = orders.doc(id);
    await _db.runTransaction((tx) async {
      final d = (await tx.get(ref)).data() as Map<String, dynamic>? ?? {};
      if (d['refundStatus'] != 'Pending') {
        throw Exception(d['refundStatus'] == 'Refunded'
            ? 'This refund was already recorded — refresh and try again.'
            : 'No refund is due on this order.');
      }
      tx.update(ref, {
        'sessionId': ?SessionService.currentId,
        'refundStatus': 'Refunded',
        'refund': {
          'amount': amount, 'method': method,
          if (method == 'GCash' && gcashRef != null) 'ref': gcashRef,
          'by': byUid, 'byName': byName, 'at': Timestamp.now(),
        },
        'payments':  FieldValue.arrayUnion([_entry(-amount, method, 'refund', byUid, byName)]),
        'updatedAt': FieldValue.serverTimestamp(),
      });
      tx.set(ref.collection('paymentLog').doc(), {
        'status': 'Refunded', 'amount': amount, 'method': method,
        'by': byUid, 'byName': byName, 'at': FieldValue.serverTimestamp(),
      });
      AuditService.addToTx(tx, AuditService.entry(
        action: 'refund', targetType: 'order', targetId: id, targetLabel: _ord(id),
        summary: 'Refunded ₱${amount.toStringAsFixed(0)} via $method on ${_ord(id)}'
            '${gcashRef != null && method == 'GCash' ? ' (ref $gcashRef)' : ''}',
        before: 'refundStatus: Pending', after: 'refundStatus: Refunded'));
    });
  }

}
