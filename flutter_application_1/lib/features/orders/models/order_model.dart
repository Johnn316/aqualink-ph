import 'package:cloud_firestore/cloud_firestore.dart';

/// One money movement on an order (orders/{id}.payments[]), dated so the
/// ledger counts it on the day it happened:
///  • kind 'payment' — money received (full or partial, Cash or GCash)
///  • kind 'change'  — change handed back for a GCash overpayment (negative)
///  • kind 'refund'  — money returned for a cancelled paid order (negative)
class OrderPayment {
  final double amount;   // signed: change / refund are negative
  final String method;   // 'Cash' | 'GCash'
  final String kind;     // 'payment' | 'change' | 'refund'
  final DateTime? at;
  final String byName;

  const OrderPayment({
    required this.amount, required this.method, required this.kind,
    this.at, this.byName = '',
  });

  factory OrderPayment.fromMap(Map<String, dynamic> d) => OrderPayment(
    amount: (d['amount'] as num? ?? 0).toDouble(),
    method: d['method'] as String? ?? 'Cash',
    kind:   d['kind']   as String? ?? 'payment',
    at:     (d['at'] as Timestamp?)?.toDate(),
    byName: d['byName'] as String? ?? '',
  );
}

class OrderModel {
  final String? id;
  final String customerId;
  final String customerName;
  final String customerContact;
  final String address;
  final int quantity;
  final double amount;
  final String orderCategory;    // 'New Gallon' | 'Refill' | 'Reward'
  final String type;             // 'Walk-in' | 'Delivery' | 'Pick-up'
  final String paymentMethod;    // 'Cash' | 'GCash' | 'COD'
  final String paymentStatus;    // 'Paid' | 'Unpaid'
  final String status;           // 'Pending' | 'Confirmed' | 'In Transit' | 'Delivered' | 'Ready for Pickup' | 'Picked Up' | 'Completed' | 'Cancelled'
  final List<String> gallonIds;  // Firestore doc IDs of gallons being refilled (Refill orders only)
  final List<String> gallonCodes; // matching gallonCode per id (set by placeRefillOrder)
  final String? notes;
  final DateTime? createdAt;
  final double? cashTendered;
  final double? change;
  final String? gcashRefNumber;
  final bool isHistorical;
  final String? inventoryItemName;
  final bool isRewardRedemption;
  final String? rewardItem;
  final int? pointsCost;
  final String? cancelledByRole;  // 'customer' | 'staff' | null
  final String? cancelReason;
  final String? cancelledBy;      // uid of who cancelled
  final String? cancelledByName;
  final DateTime? cancelledAt;
  final bool refundDue;
  // Written when paymentStatus is set to 'Paid' — read-only for display.
  final String? paidBy;
  final String? paidByName;
  final DateTime? paidAt;
  // True when payment was collected after delivery (utang/credit flow).
  final bool collectedLater;
  // Written by Cloud Functions only — never included in toMap().
  final int smsTotal;
  // Assigned by assignQueueNumber CF trigger on order creation.
  final int? queueNumber;
  // Set by the customer (or auto after 24 h) once they confirm receipt.
  final DateTime? customerConfirmedAt;
  // Per-step timestamps written alongside each status change.
  // Keys: status string + optional '_by' suffix for the actor name.
  final Map<String, dynamic> statusHistory;
  // Written on every staff status transition for concurrency attribution.
  final String handledBy;      // uid of the last staff member to act
  final String handledByName;  // display name for UI chips
  // Customer feedback after delivery — {rating: int, comment: string, createdAt: Timestamp}
  final Map<String, dynamic>? feedback;
  final bool feedbackSkipped;
  // Set when the ordering customer belongs to a household.
  final String householdId;
  // Set by syncGallonLocations CF when a refill order includes gallons that
  // are already in another active order.
  final bool gallonConflict;
  final List<String> conflictGallons; // gallon doc IDs with conflicts
  final List<String> conflictWith;    // order IDs that hold those gallons
  // ── Rewards ──
  final int? stampCost;
  final String? inventoryNote;   // set when a reward had no stock record
  // ── Money (partial payments, GCash overpayment, refunds) ──
  final double amountPaid;            // sum of 'payment' entries so far
  final List<OrderPayment> payments;  // dated money movements
  final double? amountSent;           // GCash: what the customer says they sent
  final double changeDue;             // GCash overpayment to hand back
  final bool overpaid;
  final String? overpaymentStatus;    // 'Unverified' | 'Confirmed' | 'Change given'
  final String? changeGivenByName;
  final DateTime? changeGivenAt;
  final String? refundStatus;         // 'Pending' | 'Refunded'
  final double? refundAmount;
  final String? refundMethod;
  final String? refundRef;
  final String? refundedByName;
  final DateTime? refundedAt;
  // Legacy delivery coordinates remain readable for historical orders only.
  final double? lat;
  final double? lng;
  final double? locationAccuracy;
  final String landmark;
  final bool isTestData;

  const OrderModel({
    this.id,
    required this.customerId,
    required this.customerName,
    required this.customerContact,
    required this.address,
    required this.quantity,
    required this.amount,
    this.orderCategory = 'New Gallon',
    required this.type,
    required this.paymentMethod,
    required this.paymentStatus,
    required this.status,
    this.gallonIds = const [],
    this.gallonCodes = const [],
    this.notes,
    this.createdAt,
    this.cashTendered,
    this.change,
    this.gcashRefNumber,
    this.isHistorical = false,
    this.inventoryItemName,
    this.isRewardRedemption = false,
    this.rewardItem,
    this.pointsCost,
    this.cancelledByRole,
    this.cancelReason,
    this.cancelledBy,
    this.cancelledByName,
    this.cancelledAt,
    this.refundDue = false,
    this.paidBy,
    this.paidByName,
    this.paidAt,
    this.collectedLater = false,
    this.smsTotal = 0,
    this.queueNumber,
    this.customerConfirmedAt,
    this.statusHistory = const {},
    this.handledBy = '',
    this.handledByName = '',
    this.feedback,
    this.feedbackSkipped = false,
    this.householdId = '',
    this.gallonConflict = false,
    this.conflictGallons = const [],
    this.conflictWith    = const [],
    this.stampCost,
    this.inventoryNote,
    this.amountPaid = 0,
    this.payments = const [],
    this.amountSent,
    this.changeDue = 0,
    this.overpaid = false,
    this.overpaymentStatus,
    this.changeGivenByName,
    this.changeGivenAt,
    this.refundStatus,
    this.refundAmount,
    this.refundMethod,
    this.refundRef,
    this.refundedByName,
    this.refundedAt,
    this.lat,
    this.lng,
    this.locationAccuracy,
    this.landmark = '',
    this.isTestData = false,
  });

  factory OrderModel.fromMap(String id, Map<String, dynamic> d) => OrderModel(
    id: id,
    customerId:      d['customerId']      as String? ?? '',
    customerName:    d['customerName']    as String? ?? '',
    customerContact: d['customerContact'] as String? ?? '',
    address:         d['address']         as String? ?? '',
    quantity:        d['quantity']        as int?    ?? 1,
    amount:          (d['amount'] as num? ?? 0).toDouble(),
    orderCategory:   d['orderCategory']   as String? ?? 'New Gallon',
    type:            d['type']            as String? ?? 'Walk-in',
    paymentMethod:   d['paymentMethod']   as String? ?? 'Cash',
    paymentStatus:   d['paymentStatus']   as String? ?? 'Unpaid',
    status:          d['status']          as String? ?? 'Pending',
    gallonIds:       (d['gallonIds'] as List<dynamic>? ?? []).cast<String>(),
    gallonCodes:     (d['gallonCodes'] as List<dynamic>? ?? []).cast<String>(),
    notes:           d['notes']           as String?,
    createdAt:       (d['createdAt'] as Timestamp?)?.toDate(),
    cashTendered:    (d['cashTendered'] as num?)?.toDouble(),
    change:          (d['change']       as num?)?.toDouble(),
    gcashRefNumber:  d['gcashRefNumber'] as String?,
    isHistorical:        d['isHistorical']        as bool?   ?? false,
    inventoryItemName:   d['inventoryItemName']   as String?,
    isRewardRedemption:  d['isRewardRedemption']  as bool?   ?? false,
    rewardItem:          d['rewardItem']           as String?,
    pointsCost:          d['pointsCost']           as int?,
    cancelledByRole:     d['cancelledByRole']     as String?,
    cancelReason:        d['cancelReason']        as String?,
    cancelledBy:         d['cancelledBy']         as String?,
    cancelledByName:     d['cancelledByName']     as String?,
    cancelledAt:         (d['cancelledAt'] as Timestamp?)?.toDate(),
    refundDue:           d['refundDue']           as bool?   ?? false,
    paidBy:              d['paidBy']              as String?,
    paidByName:          d['paidByName']          as String?,
    paidAt:              (d['paidAt'] as Timestamp?)?.toDate(),
    collectedLater:      d['collectedLater']      as bool?   ?? false,
    smsTotal:            d['smsTotal']            as int?    ?? 0,
    queueNumber:         d['queueNumber']         as int?,
    customerConfirmedAt: (d['customerConfirmedAt'] as Timestamp?)?.toDate(),
    statusHistory:       Map<String, dynamic>.from(
                           d['statusHistory'] as Map? ?? {}),
    handledBy:           d['handledBy']     as String? ?? '',
    handledByName:       d['handledByName'] as String? ?? '',
    feedback:            d['feedback'] != null
                           ? Map<String, dynamic>.from(d['feedback'] as Map)
                           : null,
    feedbackSkipped:     d['feedbackSkipped'] as bool? ?? false,
    householdId:         d['householdId']     as String? ?? '',
    gallonConflict:      d['gallonConflict']  as bool?   ?? false,
    conflictGallons:     (d['conflictGallons'] as List<dynamic>? ?? []).cast<String>(),
    conflictWith:        (d['conflictWith']    as List<dynamic>? ?? []).cast<String>(),
    stampCost:           (d['stampCost'] as num?)?.toInt(),
    inventoryNote:       d['inventoryNote'] as String?,
    amountPaid:          (d['amountPaid'] as num? ?? 0).toDouble(),
    payments:            [
      for (final p in (d['payments'] as List<dynamic>? ?? []))
        if (p is Map) OrderPayment.fromMap(Map<String, dynamic>.from(p)),
    ],
    amountSent:          (d['amountSent'] as num?)?.toDouble(),
    changeDue:           (d['changeDue'] as num? ?? 0).toDouble(),
    overpaid:            d['overpaid'] as bool? ?? false,
    overpaymentStatus:   d['overpaymentStatus'] as String?,
    changeGivenByName:   (d['changeGiven'] as Map?)?['byName'] as String?,
    changeGivenAt:       ((d['changeGiven'] as Map?)?['at'] as Timestamp?)?.toDate(),
    refundStatus:        d['refundStatus'] as String?,
    refundAmount:        ((d['refund'] as Map?)?['amount'] as num?)?.toDouble(),
    refundMethod:        (d['refund'] as Map?)?['method'] as String?,
    refundRef:           (d['refund'] as Map?)?['ref'] as String?,
    refundedByName:      (d['refund'] as Map?)?['byName'] as String?,
    refundedAt:          ((d['refund'] as Map?)?['at'] as Timestamp?)?.toDate(),
    lat:                 (d['lat'] as num?)?.toDouble(),
    lng:                 (d['lng'] as num?)?.toDouble(),
    locationAccuracy:    (d['locationAccuracy'] as num?)?.toDouble(),
    landmark:            d['landmark'] as String? ?? '',
    isTestData:          d['isTestData'] as bool? ?? d['isTest'] as bool? ?? false,
  );

  Map<String, dynamic> toMap() => {
    'customerId':      customerId,
    'customerName':    customerName,
    'customerContact': customerContact,
    'address':         address,
    'quantity':        quantity,
    'amount':          amount,
    'orderCategory':   orderCategory,
    'type':            type,
    'paymentMethod':   paymentMethod,
    'paymentStatus':   paymentStatus,
    'status':          status,
    if (gallonIds.isNotEmpty) 'gallonIds': gallonIds,
    'notes':           notes ?? '',
    if (cashTendered != null) 'cashTendered': cashTendered,
    if (change       != null) 'change':       change,
    if (gcashRefNumber != null && gcashRefNumber!.isNotEmpty)
      'gcashRefNumber': gcashRefNumber,
    if (isHistorical)        'isHistorical':       true,
    if (inventoryItemName != null) 'inventoryItemName': inventoryItemName,
    if (isRewardRedemption) 'isRewardRedemption': true,
    if (rewardItem      != null) 'rewardItem':      rewardItem,
    if (pointsCost      != null) 'pointsCost':      pointsCost,
    if (cancelledByRole  != null) 'cancelledByRole':  cancelledByRole,
    if (cancelReason     != null) 'cancelReason':     cancelReason,
    if (cancelledBy      != null) 'cancelledBy':      cancelledBy,
    if (cancelledByName  != null) 'cancelledByName':  cancelledByName,
    if (refundDue)                'refundDue':         true,
    if (householdId.isNotEmpty)   'householdId':       householdId,
  };

  bool get isRefill => orderCategory == 'Refill';

  /// Stamp reward redemption (new orders: orderCategory 'Reward'; older
  /// ones stored the reward name as the category).
  bool get isReward => isRewardRedemption || orderCategory == 'Reward';

  /// "Reward · Small Bottle 500ml", "Refill", "New Gallon".
  String get categoryLabel => isReward
      ? 'Reward · ${rewardItem ?? (orderCategory == 'Reward' ? 'item' : orderCategory)}'
      : orderCategory;

  /// What is still owed (partial payments reduce it). 0 once Paid.
  double get balanceDue => paymentStatus == 'Paid'
      ? 0
      : (amount - amountPaid).clamp(0, double.infinity).toDouble();

  String get displayId => id != null
      ? 'ORD-${id!.substring(0, 6).toUpperCase()}'
      : 'ORD-NEW';
}
