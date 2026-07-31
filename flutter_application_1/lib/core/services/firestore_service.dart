import 'package:cloud_firestore/cloud_firestore.dart';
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

  static Future<void> updateOrderStatus(String id, String status) =>
      orders.doc(id).update({
        'status': status,
        'updatedAt': FieldValue.serverTimestamp(),
      });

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

  /// Deducts [quantity] gallons from the first Gallon-category inventory item.
  /// Moves stock from [available] to [outInUse].
  /// Throws an Exception if there is not enough stock.
  static Future<void> deductInventoryGallons(int quantity) async {
    final snap = await inventory
        .where('category', isEqualTo: 'Gallon')
        .limit(1)
        .get();
    if (snap.docs.isEmpty) return; // no inventory seeded yet — skip

    final ref = inventory.doc(snap.docs.first.id);
    await _db.runTransaction((tx) async {
      final doc  = await tx.get(ref);
      final data = doc.data() as Map<String, dynamic>;
      final available = (data['available'] as int? ?? 0);
      final outInUse  = (data['outInUse']  as int? ?? 0);
      if (available < quantity) {
        throw Exception(
            'Not enough gallons in stock. Available: $available, Requested: $quantity.');
      }
      tx.update(ref, {
        'available': available - quantity,
        'outInUse':  outInUse  + quantity,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
  }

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

  /// Legacy restore — kept for any code still referencing it.
  static Future<void> restoreInventoryGallons(int quantity) =>
      restoreInventoryByName('5-Gallon Container', quantity);

  /// Stream of orders for a specific customer — sort client-side.
  static Stream<QuerySnapshot> streamCustomerOrders(String uid) =>
      orders.where('customerId', isEqualTo: uid).snapshots();

  // ── Expenses ───────────────────────────────────────────────────────────────
  static CollectionReference get expenses => _db.collection('expenses');

  static Stream<QuerySnapshot> streamExpenses() =>
      expenses.orderBy('date', descending: true).snapshots();

  static Future<DocumentReference> addExpense(Map<String, dynamic> data) =>
      expenses.add({...data, 'createdAt': FieldValue.serverTimestamp()});

  static Future<void> deleteExpense(String id) => expenses.doc(id).delete();
}
