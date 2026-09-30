import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';

class FirestoreService {
  static final _db = FirebaseFirestore.instance;

  static CollectionReference get customers => _db.collection('customers');
  static CollectionReference get gallons   => _db.collection('gallons');
  static CollectionReference get orders    => _db.collection('orders');

  static Future<DocumentReference> addCustomer(Map<String, dynamic> data) =>
      customers.add({...data, 'createdAt': FieldValue.serverTimestamp()});

  static Future<DocumentReference> addGallon(Map<String, dynamic> data) =>
      gallons.add({...data, 'createdAt': FieldValue.serverTimestamp()});

  static Future<QuerySnapshot> getGallonByQr(String qrCode) =>
      gallons.where('qrCode', isEqualTo: qrCode).get();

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
      orders.add({...data, 'createdAt': FieldValue.serverTimestamp()});

  /// Writes a historical order record for logbook backfill.
  /// Never touches inventory, gallons, or delivery flows — that is enforced
  /// by the caller always setting status:'Delivered' and isHistorical:true.
  static Future<void> addHistoricalOrder(Map<String, dynamic> data) =>
      orders.add({
        ...data,
        'isHistorical': true,
        'updatedAt':    FieldValue.serverTimestamp(),
        // createdAt is provided by the caller as a Timestamp (the historical date)
      });

  // No orderBy here — sort client-side so any field update fires the stream.
  static Stream<QuerySnapshot> streamOrders() => orders.snapshots();

  /// Streams only historical (logbook) orders for the Digital Logbook screen.
  static Stream<QuerySnapshot> streamLogbookOrders() =>
      orders.where('isHistorical', isEqualTo: true).snapshots();

  /// Streams the payment audit trail for an order, most recent first.
  static Stream<QuerySnapshot> streamPaymentLog(String orderId) =>
      orders.doc(orderId).collection('paymentLog')
          .orderBy('at', descending: true)
          .snapshots();

  static Future<void> verifyCustomer(String id, {required bool verified}) =>
      customers.doc(id).update({'verified': verified});

  /// Auto-registers gallons when an order is marked Delivered.
  /// Creates one gallon record per quantity ordered, linked to the customer.
  static Future<void> autoRegisterGallons({
    required String orderId,
    required String customerId,
    required String customerName,
    required int quantity,
  }) async {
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
      });
    }
    await batch.commit();
  }

  static Future<void> updateOrderStatus(String id, String status) async {
    await orders.doc(id).update({
      'status': status,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    // If this status transition could complete the Paid+Delivered combination,
    // attempt the award. awardPointsForOrder is idempotent (pointsAwarded guard).
    if (status == 'Delivered' || status == 'Picked Up') {
      final snap = await orders.doc(id).get();
      final data = snap.data() as Map<String, dynamic>? ?? {};
      if ((data['paymentStatus'] as String? ?? '') == 'Paid') {
        await awardPointsForOrder(id);
      }
    }
  }

  static Future<void> updateOrderPayment(String id, String paymentStatus) async {
    final user = FirebaseAuth.instance.currentUser;
    String byName = '';
    if (user != null) {
      final snap = await _db.collection('users').doc(user.uid).get();
      final rawName = snap.data()?['name'] as String?;
      byName = (rawName != null && rawName.isNotEmpty)
          ? rawName
          : (user.email ?? '');
    }
    final batch = _db.batch();
    batch.update(orders.doc(id), {
      'paymentStatus': paymentStatus,
      'updatedAt':     FieldValue.serverTimestamp(),
    });
    batch.set(orders.doc(id).collection('paymentLog').doc(), {
      'status': paymentStatus,
      'by':     user?.uid ?? '',
      'byName': byName,
      'at':     FieldValue.serverTimestamp(),
    });
    await batch.commit();
    // If this payment marks the order Paid, check whether delivery is already
    // done. awardPointsForOrder is idempotent (pointsAwarded guard).
    if (paymentStatus == 'Paid') {
      final snap = await orders.doc(id).get();
      final data = snap.data() as Map<String, dynamic>? ?? {};
      final orderStatus = data['status'] as String? ?? '';
      if (orderStatus == 'Delivered' || orderStatus == 'Picked Up') {
        await awardPointsForOrder(id);
      }
    }
  }

  // Welcome bonus granted on first paid+completed order (not on signup).
  static const int _kWelcomeBonus = 50;

  /// Awards loyalty points for [orderId] atomically.
  ///
  /// Safe to call speculatively from both updateOrderStatus and updateOrderPayment —
  /// the [pointsAwarded] flag on the order is checked first inside the transaction,
  /// so points are granted exactly once regardless of which path fires last.
  /// Returns immediately without writing if the order doesn't qualify
  /// (not yet Paid+Delivered/PickedUp/Completed, or customerId is absent for walk-ins).
  static Future<void> awardPointsForOrder(String orderId) async {
    await _db.runTransaction((tx) async {
      final orderRef  = orders.doc(orderId);
      final orderSnap = await tx.get(orderRef);
      if (!orderSnap.exists) return;
      final orderData = orderSnap.data() as Map<String, dynamic>;

      // Idempotency guard — already awarded.
      if (orderData['pointsAwarded'] as bool? ?? false) return;

      // Must be Paid + a terminal delivery status.
      final payStatus   = orderData['paymentStatus'] as String? ?? '';
      final orderStatus = orderData['status']        as String? ?? '';
      const qualifying  = {'Delivered', 'Picked Up', 'Completed'};
      if (payStatus != 'Paid' || !qualifying.contains(orderStatus)) return;

      // Walk-in Quick Sale has no customer account — skip.
      final customerId = orderData['customerId'] as String? ?? '';
      if (customerId.isEmpty) return;

      final amount = (orderData['amount'] as num? ?? 0).toDouble();
      final earned = amount.floor();

      final customerRef  = customers.doc(customerId);
      final customerSnap = await tx.get(customerRef);
      if (!customerSnap.exists) return;
      final customerData  = customerSnap.data() as Map<String, dynamic>;

      final currentPoints  = customerData['points']              as int?  ?? 0;
      final welcomeGranted = customerData['welcomeBonusGranted'] as bool? ?? false;
      final bonus          = welcomeGranted ? 0 : _kWelcomeBonus;
      final newBalance     = currentPoints + earned + bonus;

      // Update customer balance and optionally set the welcome-bonus flag.
      final customerUpdates = <String, dynamic>{
        'points':    newBalance,
        'updatedAt': FieldValue.serverTimestamp(),
      };
      if (!welcomeGranted) customerUpdates['welcomeBonusGranted'] = true;
      tx.update(customerRef, customerUpdates);

      // Append earned-points log entry.
      tx.set(
        customers.doc(customerId).collection('pointsLog').doc(),
        {
          'type':    'earned',
          'points':  earned,
          'orderId': orderId,
          'amount':  amount,
          'balance': currentPoints + earned,
          'at':      FieldValue.serverTimestamp(),
          'by':      'system',
        },
      );

      // Append welcome-bonus entry if this is the first paid order.
      if (!welcomeGranted) {
        tx.set(
          customers.doc(customerId).collection('pointsLog').doc(),
          {
            'type':    'welcome_bonus',
            'points':  bonus,
            'orderId': orderId,
            'balance': newBalance,
            'at':      FieldValue.serverTimestamp(),
            'by':      'system',
          },
        );
      }

      // Mark order — prevents any future double-award.
      tx.update(orderRef, {
        'pointsAwarded': true,
        'updatedAt':     FieldValue.serverTimestamp(),
      });
    });
  }

  /// Redeems loyalty points for [rewardItem] atomically.
  ///
  /// Single transaction: verifies account, guards balance, deducts points,
  /// logs the redemption, and creates a ₱0 reward order. Either all succeed
  /// or nothing is written — no partial state is possible.
  static Future<void> redeemReward({
    required String customerId,
    required String rewardItem,
    required int    pointsCost,
    required String orderType,
    required String deliveryAddress,
    required String customerName,
    required String customerContact,
    String notes = '',
  }) async {
    // Generate the order ref before the transaction so we can set it atomically.
    final orderRef = orders.doc();

    await _db.runTransaction((tx) async {
      final customerRef  = customers.doc(customerId);
      final customerSnap = await tx.get(customerRef);
      if (!customerSnap.exists) throw Exception('Customer record not found.');
      final customerData = customerSnap.data() as Map<String, dynamic>;

      // Verified gate — unverified accounts cannot redeem.
      final verified = customerData['verified'] as bool? ?? false;
      if (!verified) {
        throw Exception(
            'Account must be verified to redeem rewards. '
            'Visit the station or contact staff.');
      }

      // Balance guard — atomic read prevents going negative.
      final currentPoints = customerData['points'] as int? ?? 0;
      if (currentPoints < pointsCost) {
        throw Exception(
            'Not enough points. You have $currentPoints pts but need $pointsCost pts.');
      }

      final newBalance = currentPoints - pointsCost;

      // Deduct points (decrease-only — Firestore rule enforces direction).
      tx.update(customerRef, {
        'points':    newBalance,
        'updatedAt': FieldValue.serverTimestamp(),
      });

      // Append redemption log entry.
      tx.set(
        customers.doc(customerId).collection('pointsLog').doc(),
        {
          'type':       'redeemed',
          'points':     -pointsCost,
          'balance':    newBalance,
          'rewardItem': rewardItem,
          'at':         FieldValue.serverTimestamp(),
          'by':         customerId,
        },
      );

      // Create the ₱0 reward order atomically.
      // pointsAwarded:true prevents awardPointsForOrder from ever running on it.
      tx.set(orderRef, {
        'customerId':         customerId,
        'customerName':       customerName,
        'customerContact':    customerContact,
        'address':            deliveryAddress,
        'orderCategory':      rewardItem,
        'type':               orderType,
        'quantity':           1,
        'amount':             0.0,
        'paymentMethod':      'Points',
        'paymentStatus':      'Paid',
        'status':             'Pending',
        'isRewardRedemption': true,
        'rewardItem':         rewardItem,
        'pointsCost':         pointsCost,
        'notes':              notes,
        'pointsAwarded':      true,
        'createdAt':          FieldValue.serverTimestamp(),
        'updatedAt':          FieldValue.serverTimestamp(),
      });
    });
  }

  static Future<void> cancelOrder(String id) =>
      orders.doc(id).update({
        'status': 'Cancelled',
        'updatedAt': FieldValue.serverTimestamp(),
      });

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

  /// Deducts [quantity] from a specific inventory item matched by its [name] field.
  /// Moves stock from [available] to [outInUse] (for containers given to customers).
  /// Throws if there is not enough available stock.
  static Future<void> deductInventoryByName(String name, int quantity) async {
    final snap = await inventory
        .where('name', isEqualTo: name)
        .limit(1)
        .get();
    if (snap.docs.isEmpty) return; // item not seeded yet — skip

    final ref = inventory.doc(snap.docs.first.id);
    await _db.runTransaction((tx) async {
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
    });
  }

  /// Restores [quantity] of a specific inventory item back to [available].
  /// Called on order cancellation or rollback.
  static Future<void> restoreInventoryByName(String name, int quantity) async {
    final snap = await inventory
        .where('name', isEqualTo: name)
        .limit(1)
        .get();
    if (snap.docs.isEmpty) return;

    final ref = inventory.doc(snap.docs.first.id);
    await _db.runTransaction((tx) async {
      final doc  = await tx.get(ref);
      final data = doc.data() as Map<String, dynamic>;
      final available = (data['available'] as int? ?? 0) + quantity;
      final outInUse  = ((data['outInUse']  as int? ?? 0) - quantity).clamp(0, 99999);
      tx.update(ref, {
        'available': available,
        'outInUse':  outInUse,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
  }

  /// Stream of orders for a specific customer — sort client-side.
  static Stream<QuerySnapshot> streamCustomerOrders(String uid) =>
      orders.where('customerId', isEqualTo: uid).snapshots();

  // ── SMS ────────────────────────────────────────────────────────────────────

  /// Live stream of the config/sms document — used to gate SMS UI everywhere.
  /// Emits null-data snapshots when the doc doesn't exist (treated as disabled).
  static Stream<DocumentSnapshot> streamSmsConfig() =>
      _db.doc('config/sms').snapshots();

  /// Calls the notifyCustomerSms Cloud Function (manual staff trigger).
  /// Throws [FirebaseFunctionsException] on error — callers should handle it.
  static Future<void> notifyCustomerSms(String orderId) async {
    final callable = FirebaseFunctions.instance
        .httpsCallable('notifyCustomerSms');
    await callable.call({'orderId': orderId});
  }

  // ── Expenses ───────────────────────────────────────────────────────────────
  static CollectionReference get expenses => _db.collection('expenses');

  static Stream<QuerySnapshot> streamExpenses() =>
      expenses.orderBy('date', descending: true).snapshots();

  static Future<DocumentReference> addExpense(Map<String, dynamic> data) =>
      expenses.add({...data, 'createdAt': FieldValue.serverTimestamp()});

  static Future<void> deleteExpense(String id) => expenses.doc(id).delete();
}
