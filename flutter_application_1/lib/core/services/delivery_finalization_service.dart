import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

String newDeliveryRequestId([Random? random]) {
  final source = random ?? Random.secure();
  const chars =
      'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
  return 'delivery_${List.generate(24, (_) => chars[source.nextInt(chars.length)]).join()}';
}

enum DeliveryPaymentDecision {
  alreadyPaid('already-paid'),
  collectRemaining('collect-remaining'),
  keepPending('keep-pending');

  const DeliveryPaymentDecision(this.value);
  final String value;
}

class DeliveryFinalizationAttempt {
  final String orderId;
  final String requestId;
  final String? sessionId;
  final DeliveryPaymentDecision paymentDecision;
  final String expectedPaymentStatus;
  final double expectedAmountPaid;
  final double expectedBalanceDue;
  final String? paymentMethod;
  final String? gcashRefNumber;
  final bool duplicateGcashAcknowledged;

  const DeliveryFinalizationAttempt({
    required this.orderId,
    required this.requestId,
    required this.sessionId,
    required this.paymentDecision,
    required this.expectedPaymentStatus,
    required this.expectedAmountPaid,
    required this.expectedBalanceDue,
    this.paymentMethod,
    this.gcashRefNumber,
    this.duplicateGcashAcknowledged = false,
  });

  factory DeliveryFinalizationAttempt.forOrder({
    required OrderModel order,
    required DeliveryPaymentDecision paymentDecision,
    required String requestId,
    required String? sessionId,
    String? paymentMethod,
    String? gcashRefNumber,
    bool duplicateGcashAcknowledged = false,
  }) {
    if (order.id == null || order.id!.isEmpty) {
      throw StateError('The order ID is missing.');
    }
    if (order.status != 'In Transit') {
      throw StateError('Order must be In Transit before delivery.');
    }
    if (order.type != 'Delivery' || order.isHistorical) {
      throw StateError('Only active Delivery orders can be completed.');
    }
    if (order.orderCategory != 'Refill' &&
        order.orderCategory != 'New Gallon') {
      throw StateError(
        'Only Refill and New Gallon delivery orders are supported.',
      );
    }
    return DeliveryFinalizationAttempt(
      orderId: order.id!,
      requestId: requestId,
      sessionId: sessionId,
      paymentDecision: paymentDecision,
      expectedPaymentStatus: order.paymentStatus,
      expectedAmountPaid: order.amountPaid,
      expectedBalanceDue: order.balanceDue,
      paymentMethod: paymentMethod,
      gcashRefNumber: gcashRefNumber,
      duplicateGcashAcknowledged: duplicateGcashAcknowledged,
    );
  }

  Map<String, dynamic> toMap() => {
    'orderId': orderId,
    'requestId': requestId,
    if (sessionId != null) 'sessionId': sessionId,
    'expectedStatus': 'In Transit',
    'handoffConfirmed': true,
    'paymentDecision': paymentDecision.value,
    'expectedPaymentStatus': expectedPaymentStatus,
    'expectedAmountPaid': expectedAmountPaid,
    'expectedBalanceDue': expectedBalanceDue,
    if (paymentMethod != null) 'paymentMethod': paymentMethod,
    if (gcashRefNumber != null) 'gcashRefNumber': gcashRefNumber,
    'duplicateGcashAcknowledged': duplicateGcashAcknowledged,
  };

  bool hasSamePayload(DeliveryFinalizationAttempt other) {
    final left = toMap()..remove('requestId');
    final right = other.toMap()..remove('requestId');
    return left.toString() == right.toString();
  }
}

class DeliveryFinalizationResult {
  final bool duplicate;
  final String orderId;
  final String status;
  final String paymentStatus;
  final double amountCollected;
  final double balanceDue;
  final List<String> finalizedGallonIds;

  const DeliveryFinalizationResult({
    required this.duplicate,
    required this.orderId,
    required this.status,
    required this.paymentStatus,
    required this.amountCollected,
    required this.balanceDue,
    required this.finalizedGallonIds,
  });

  factory DeliveryFinalizationResult.fromMap(Map<String, dynamic> data) =>
      DeliveryFinalizationResult(
        duplicate: data['duplicate'] as bool? ?? false,
        orderId: data['orderId'] as String? ?? '',
        status: data['status'] as String? ?? '',
        paymentStatus: data['paymentStatus'] as String? ?? '',
        amountCollected: (data['amountCollected'] as num? ?? 0).toDouble(),
        balanceDue: (data['balanceDue'] as num? ?? 0).toDouble(),
        finalizedGallonIds: List<String>.from(
          data['finalizedGallonIds'] as List? ?? const [],
        ),
      );
}

abstract interface class DeliveryFinalizationGateway {
  Future<DeliveryFinalizationResult> finalize(
    DeliveryFinalizationAttempt attempt,
  );
}

class DeliveryFinalizationService implements DeliveryFinalizationGateway {
  DeliveryFinalizationService._();
  static final instance = DeliveryFinalizationService._();

  static final _functions = FirebaseFunctions.instanceFor(
    region: 'asia-southeast1',
  );
  static final _orders = FirebaseFirestore.instance.collection('orders');

  Future<OrderModel?> loadOrder(String orderId) async {
    final snapshot = await _orders.doc(orderId).get();
    final data = snapshot.data();
    return snapshot.exists && data != null
        ? OrderModel.fromMap(snapshot.id, data)
        : null;
  }

  @override
  Future<DeliveryFinalizationResult> finalize(
    DeliveryFinalizationAttempt attempt,
  ) async {
    final response = await _functions
        .httpsCallable('finalizeDelivery')
        .call(attempt.toMap());
    return DeliveryFinalizationResult.fromMap(
      Map<String, dynamic>.from(response.data as Map),
    );
  }
}

bool isAmbiguousDeliveryFailure(Object error) {
  if (error is FirebaseFunctionsException) {
    return error.code == 'unavailable' ||
        error.code == 'deadline-exceeded' ||
        error.code == 'internal' ||
        error.code == 'unknown';
  }
  return false;
}

enum DeliveryFinalizationFailureKind {
  deterministicConflict,
  ambiguousNetworkOutcome,
}

DeliveryFinalizationFailureKind classifyDeliveryFinalizationFailure(
  Object error,
) =>
    isAmbiguousDeliveryFailure(error)
    ? DeliveryFinalizationFailureKind.ambiguousNetworkOutcome
    : DeliveryFinalizationFailureKind.deterministicConflict;

class DeliveryFinalizationSession {
  DeliveryFinalizationSession({
    DeliveryFinalizationGateway? gateway,
    String Function()? createRequestId,
    required String? Function() sessionId,
  }) : _gateway = gateway ?? DeliveryFinalizationService.instance,
       _createRequestId = createRequestId ?? newDeliveryRequestId,
       _sessionId = sessionId;

  final DeliveryFinalizationGateway _gateway;
  final String Function() _createRequestId;
  final String? Function() _sessionId;
  final Map<String, DeliveryFinalizationAttempt> _uncertain = {};
  final Set<String> _busy = {};

  bool isBusy(String orderId) => _busy.contains(orderId);
  DeliveryFinalizationAttempt? uncertainAttempt(String orderId) =>
      _uncertain[orderId];

  DeliveryFinalizationAttempt prepare({
    required OrderModel order,
    required bool handoffConfirmed,
    required DeliveryPaymentDecision paymentDecision,
    String? paymentMethod,
    String? gcashRefNumber,
    bool duplicateGcashAcknowledged = false,
  }) {
    if (!handoffConfirmed) {
      throw StateError('Confirm the physical customer handoff first.');
    }
    return DeliveryFinalizationAttempt.forOrder(
      order: order,
      paymentDecision: paymentDecision,
      requestId: _createRequestId(),
      sessionId: _sessionId(),
      paymentMethod: paymentMethod,
      gcashRefNumber: gcashRefNumber,
      duplicateGcashAcknowledged: duplicateGcashAcknowledged,
    );
  }

  Future<DeliveryFinalizationResult> submit({
    required OrderModel order,
    required DeliveryPaymentDecision paymentDecision,
    String? paymentMethod,
    String? gcashRefNumber,
    bool duplicateGcashAcknowledged = false,
  }) async {
    final candidate = prepare(
      order: order,
      handoffConfirmed: true,
      paymentDecision: paymentDecision,
      paymentMethod: paymentMethod,
      gcashRefNumber: gcashRefNumber,
      duplicateGcashAcknowledged: duplicateGcashAcknowledged,
    );
    return submitPrepared(candidate);
  }

  Future<DeliveryFinalizationResult> submitPrepared(
    DeliveryFinalizationAttempt candidate,
  ) async {
    final orderId = candidate.orderId;
    if (_busy.contains(orderId)) {
      throw StateError('Delivery completion is already in progress.');
    }
    final pending = _uncertain[orderId];
    if (pending != null && !pending.hasSamePayload(candidate)) {
      throw StateError(
        'The previous delivery result is uncertain. Retry with the same payment details.',
      );
    }
    final attempt = pending ?? candidate;
    _busy.add(orderId);
    try {
      final result = await _gateway.finalize(attempt);
      _uncertain.remove(orderId);
      return result;
    } catch (error) {
      if (isAmbiguousDeliveryFailure(error)) {
        _uncertain[orderId] = attempt;
      } else {
        _uncertain.remove(orderId);
      }
      rethrow;
    } finally {
      _busy.remove(orderId);
    }
  }

  void clear() {
    _uncertain.clear();
    _busy.clear();
  }
}
