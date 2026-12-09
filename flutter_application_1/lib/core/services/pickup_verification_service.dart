import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_application_1/core/services/session_service.dart';

String newPickupRequestId([Random? random]) {
  final source = random ?? Random.secure();
  const chars =
      'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
  return 'pickup_${List.generate(24, (_) => chars[source.nextInt(chars.length)]).join()}';
}

class PickupVerificationEntry {
  final String gallonId;
  final String method;
  final String verifiedByName;
  final String? manualReason;

  const PickupVerificationEntry({
    required this.gallonId,
    required this.method,
    required this.verifiedByName,
    this.manualReason,
  });

  factory PickupVerificationEntry.fromMap(Map<String, dynamic> data) =>
      PickupVerificationEntry(
        gallonId: data['gallonId'] as String? ?? '',
        method: data['method'] as String? ?? '',
        verifiedByName: data['verifiedByName'] as String? ?? 'Staff',
        manualReason: data['manualReason'] as String?,
      );
}

class PickupOrderState {
  final String orderId;
  final String customerName;
  final String status;
  final int quantity;
  final List<String> gallonIds;
  final List<String> gallonCodes;
  final String? attemptId;
  final String verificationState;
  final List<String> expectedGallonIds;
  final List<PickupVerificationEntry> entries;

  const PickupOrderState({
    required this.orderId,
    required this.customerName,
    required this.status,
    required this.quantity,
    required this.gallonIds,
    required this.gallonCodes,
    required this.attemptId,
    required this.verificationState,
    required this.expectedGallonIds,
    required this.entries,
  });

  factory PickupOrderState.fromMap(String id, Map<String, dynamic> data) {
    final rawVerification = data['pickupVerification'];
    final verification = rawVerification is Map
        ? Map<String, dynamic>.from(rawVerification)
        : <String, dynamic>{};
    return PickupOrderState(
      orderId: id,
      customerName: data['customerName'] as String? ?? 'Customer',
      status: data['status'] as String? ?? '',
      quantity: (data['quantity'] as num?)?.toInt() ?? 0,
      gallonIds: List<String>.from(data['gallonIds'] as List? ?? const []),
      gallonCodes: List<String>.from(data['gallonCodes'] as List? ?? const []),
      attemptId: verification['attemptId'] as String?,
      verificationState: verification['state'] as String? ?? '',
      expectedGallonIds: List<String>.from(
        verification['expectedGallonIds'] as List? ?? const [],
      ),
      entries: [
        for (final raw in verification['entries'] as List? ?? const [])
          if (raw is Map)
            PickupVerificationEntry.fromMap(Map<String, dynamic>.from(raw)),
      ],
    );
  }

  bool get isDraft {
    if (verificationState != 'draft' || attemptId == null) return false;
    final current = gallonIds.map((id) => id.trim()).toList()..sort();
    final expected = expectedGallonIds.map((id) => id.trim()).toList()..sort();
    return current.length == quantity &&
        current.length == expected.length &&
        current.asMap().entries.every(
          (entry) =>
              entry.value.isNotEmpty && expected[entry.key] == entry.value,
        );
  }

  bool get isFinalized =>
      status == 'Gallons Collected' || verificationState == 'finalized';
  Set<String> get verifiedIds => entries.map((entry) => entry.gallonId).toSet();

  String labelFor(String gallonId) {
    final index = gallonIds.indexOf(gallonId);
    if (index >= 0 &&
        index < gallonCodes.length &&
        gallonCodes[index].isNotEmpty) {
      return gallonCodes[index];
    }
    return gallonId;
  }
}

class PickupBeginResult {
  final String attemptId;
  final bool duplicate;
  final List<String> expectedGallonIds;

  const PickupBeginResult({
    required this.attemptId,
    required this.duplicate,
    required this.expectedGallonIds,
  });
}

class PickupVerifyResult {
  final bool duplicate;
  final List<String> verifiedGallonIds;
  final bool complete;

  const PickupVerifyResult({
    required this.duplicate,
    required this.verifiedGallonIds,
    required this.complete,
  });
}

abstract interface class PickupVerificationGateway {
  Stream<PickupOrderState?> watchOrder(String orderId);

  Future<PickupBeginResult> begin({
    required String orderId,
    required String requestId,
  });

  Future<PickupVerifyResult> verify({
    required String orderId,
    required String attemptId,
    required String gallonId,
    required String method,
    required String requestId,
    String? qrValue,
    String? manualReason,
  });

  Future<bool> finalize({
    required String orderId,
    required String attemptId,
    required String requestId,
  });
}

class PickupVerificationService implements PickupVerificationGateway {
  PickupVerificationService._();
  static final instance = PickupVerificationService._();

  static final _functions = FirebaseFunctions.instanceFor(
    region: 'asia-southeast1',
  );
  static final _orders = FirebaseFirestore.instance.collection('orders');

  @override
  Stream<PickupOrderState?> watchOrder(String orderId) =>
      _orders.doc(orderId).snapshots().map((snapshot) {
        if (!snapshot.exists) return null;
        return PickupOrderState.fromMap(
          snapshot.id,
          snapshot.data() ?? <String, dynamic>{},
        );
      });

  /// Atomically marks a linked Refill delivery as collected without creating
  /// QR or manual-verification evidence. Reuse [requestId] after an ambiguous
  /// network failure so the backend can return its saved result.
  Future<bool> markCollected({
    required String orderId,
    required String requestId,
  }) async {
    final response = await _functions
        .httpsCallable('markGallonsCollected')
        .call(
          SessionService.stamp({'orderId': orderId, 'requestId': requestId}),
        );
    final data = Map<String, dynamic>.from(response.data as Map);
    return data['duplicate'] as bool? ?? false;
  }

  @override
  Future<PickupBeginResult> begin({
    required String orderId,
    required String requestId,
  }) async {
    final response = await _functions
        .httpsCallable('beginPickupVerification')
        .call(
          SessionService.stamp({'orderId': orderId, 'requestId': requestId}),
        );
    final data = Map<String, dynamic>.from(response.data as Map);
    return PickupBeginResult(
      attemptId: data['attemptId'] as String,
      duplicate: data['duplicate'] as bool? ?? false,
      expectedGallonIds: List<String>.from(
        data['expectedGallonIds'] as List? ?? const [],
      ),
    );
  }

  @override
  Future<PickupVerifyResult> verify({
    required String orderId,
    required String attemptId,
    required String gallonId,
    required String method,
    required String requestId,
    String? qrValue,
    String? manualReason,
  }) async {
    final response = await _functions
        .httpsCallable('verifyPickupGallon')
        .call(
          SessionService.stamp({
            'orderId': orderId,
            'attemptId': attemptId,
            'gallonId': gallonId,
            'method': method,
            'requestId': requestId,
            'qrValue': ?qrValue,
            'manualReason': ?manualReason,
          }),
        );
    final data = Map<String, dynamic>.from(response.data as Map);
    return PickupVerifyResult(
      duplicate: data['duplicate'] as bool? ?? false,
      verifiedGallonIds: List<String>.from(
        data['verifiedGallonIds'] as List? ?? const [],
      ),
      complete: data['complete'] as bool? ?? false,
    );
  }

  @override
  Future<bool> finalize({
    required String orderId,
    required String attemptId,
    required String requestId,
  }) async {
    final response = await _functions
        .httpsCallable('finalizeVerifiedPickup')
        .call(
          SessionService.stamp({
            'orderId': orderId,
            'attemptId': attemptId,
            'requestId': requestId,
          }),
        );
    final data = Map<String, dynamic>.from(response.data as Map);
    return data['duplicate'] as bool? ?? false;
  }
}
