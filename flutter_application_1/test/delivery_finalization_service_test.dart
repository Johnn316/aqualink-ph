import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_application_1/core/services/delivery_finalization_service.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';
import 'package:flutter_test/flutter_test.dart';

OrderModel deliveryOrder({
  String status = 'In Transit',
  String paymentStatus = 'Unpaid',
  String paymentMethod = 'Cash',
  String category = 'Refill',
  double amountPaid = 20,
}) => OrderModel(
  id: 'order-123456',
  customerId: 'customer-1',
  customerName: 'Test Customer',
  customerContact: '+639171234567',
  address: 'Test address',
  quantity: 2,
  amount: 100,
  orderCategory: category,
  type: 'Delivery',
  paymentMethod: paymentMethod,
  paymentStatus: paymentStatus,
  status: status,
  gallonIds: const ['gallon-1', 'gallon-2'],
  amountPaid: amountPaid,
);

class FakeDeliveryGateway implements DeliveryFinalizationGateway {
  int calls = 0;
  final attempts = <DeliveryFinalizationAttempt>[];
  final errors = <Object>[];
  Completer<void>? gate;
  bool duplicate = false;

  @override
  Future<DeliveryFinalizationResult> finalize(
    DeliveryFinalizationAttempt attempt,
  ) async {
    calls++;
    attempts.add(attempt);
    if (errors.isNotEmpty) throw errors.removeAt(0);
    await gate?.future;
    return DeliveryFinalizationResult(
      duplicate: duplicate,
      orderId: attempt.orderId,
      status: 'Delivered',
      paymentStatus:
          attempt.paymentDecision == DeliveryPaymentDecision.keepPending
          ? 'Unpaid'
          : 'Paid',
      amountCollected: attempt.expectedBalanceDue,
      balanceDue: attempt.paymentDecision == DeliveryPaymentDecision.keepPending
          ? attempt.expectedBalanceDue
          : 0,
      finalizedGallonIds: const ['gallon-1', 'gallon-2'],
    );
  }
}

void main() {
  test('builds the exact partial Cash collection contract', () {
    final attempt = DeliveryFinalizationAttempt.forOrder(
      order: deliveryOrder(),
      paymentDecision: DeliveryPaymentDecision.collectRemaining,
      requestId: 'delivery_request_123',
      sessionId: 'session-1',
      paymentMethod: 'Cash',
    );

    expect(attempt.toMap(), {
      'orderId': 'order-123456',
      'requestId': 'delivery_request_123',
      'sessionId': 'session-1',
      'expectedStatus': 'In Transit',
      'handoffConfirmed': true,
      'paymentDecision': 'collect-remaining',
      'expectedPaymentStatus': 'Unpaid',
      'expectedAmountPaid': 20.0,
      'expectedBalanceDue': 80.0,
      'paymentMethod': 'Cash',
      'duplicateGcashAcknowledged': false,
    });
  });

  test(
    'passes GCash duplicate acknowledgment only after explicit override',
    () {
      final attempt = DeliveryFinalizationAttempt.forOrder(
        order: deliveryOrder(paymentMethod: 'GCash'),
        paymentDecision: DeliveryPaymentDecision.collectRemaining,
        requestId: 'delivery_request_123',
        sessionId: 'session-1',
        paymentMethod: 'GCash',
        gcashRefNumber: '1234567890',
        duplicateGcashAcknowledged: true,
      );
      expect(attempt.toMap()['gcashRefNumber'], '1234567890');
      expect(attempt.toMap()['duplicateGcashAcknowledged'], isTrue);
    },
  );

  test('ambiguous retry reuses request ID and unchanged payload', () async {
    final gateway = FakeDeliveryGateway()
      ..errors.add(
        FirebaseFunctionsException(
          code: 'unavailable',
          message: 'Network interrupted',
        ),
      )
      ..duplicate = true;
    var requestNumber = 0;
    final session = DeliveryFinalizationSession(
      gateway: gateway,
      createRequestId: () => 'delivery_request_${++requestNumber}',
      sessionId: () => 'session-1',
    );
    final order = deliveryOrder();

    await expectLater(
      session.submit(
        order: order,
        paymentDecision: DeliveryPaymentDecision.keepPending,
      ),
      throwsA(isA<FirebaseFunctionsException>()),
    );
    final result = await session.submit(
      order: order,
      paymentDecision: DeliveryPaymentDecision.keepPending,
    );

    expect(result.duplicate, isTrue);
    expect(gateway.calls, 2);
    expect(gateway.attempts[1].requestId, gateway.attempts[0].requestId);
    expect(gateway.attempts[1].toMap(), gateway.attempts[0].toMap());
  });

  test('prepares an attested immutable attempt before submission', () async {
    final gateway = FakeDeliveryGateway();
    final session = DeliveryFinalizationSession(
      gateway: gateway,
      createRequestId: () => 'delivery_prepared_001',
      sessionId: () => 'session-1',
    );
    expect(
      () => session.prepare(
        order: deliveryOrder(),
        handoffConfirmed: false,
        paymentDecision: DeliveryPaymentDecision.keepPending,
      ),
      throwsA(isA<StateError>()),
    );

    final attempt = session.prepare(
      order: deliveryOrder(),
      handoffConfirmed: true,
      paymentDecision: DeliveryPaymentDecision.keepPending,
    );
    expect(attempt.requestId, 'delivery_prepared_001');
    expect(attempt.toMap()['handoffConfirmed'], isTrue);

    await session.submitPrepared(attempt);
    expect(gateway.attempts.single, same(attempt));
  });

  test('prepared ambiguous retry keeps the identical attempt', () async {
    final gateway = FakeDeliveryGateway()
      ..errors.add(
        FirebaseFunctionsException(code: 'deadline-exceeded', message: 'late'),
      )
      ..duplicate = true;
    final session = DeliveryFinalizationSession(
      gateway: gateway,
      createRequestId: () => 'delivery_prepared_ambiguous',
      sessionId: () => 'session-1',
    );
    final attempt = session.prepare(
      order: deliveryOrder(),
      handoffConfirmed: true,
      paymentDecision: DeliveryPaymentDecision.keepPending,
    );

    await expectLater(
      session.submitPrepared(attempt),
      throwsA(isA<FirebaseFunctionsException>()),
    );
    final result = await session.submitPrepared(attempt);
    expect(result.duplicate, isTrue);
    expect(gateway.attempts[1], same(gateway.attempts[0]));
    expect(
      classifyDeliveryFinalizationFailure(
        FirebaseFunctionsException(code: 'unavailable', message: 'offline'),
      ),
      DeliveryFinalizationFailureKind.ambiguousNetworkOutcome,
    );
    expect(
      classifyDeliveryFinalizationFailure(StateError('stale')),
      DeliveryFinalizationFailureKind.deterministicConflict,
    );
  });

  test('an ambiguous attempt rejects changed payment details', () async {
    final gateway = FakeDeliveryGateway()
      ..errors.add(
        FirebaseFunctionsException(code: 'unavailable', message: 'timeout'),
      );
    final session = DeliveryFinalizationSession(
      gateway: gateway,
      createRequestId: () => 'delivery_request_123',
      sessionId: () => 'session-1',
    );
    final order = deliveryOrder(paymentMethod: 'GCash');
    await expectLater(
      session.submit(
        order: order,
        paymentDecision: DeliveryPaymentDecision.collectRemaining,
        paymentMethod: 'GCash',
        gcashRefNumber: '1234567890',
      ),
      throwsA(isA<FirebaseFunctionsException>()),
    );
    await expectLater(
      session.submit(
        order: order,
        paymentDecision: DeliveryPaymentDecision.collectRemaining,
        paymentMethod: 'GCash',
        gcashRefNumber: '9999999999',
      ),
      throwsA(isA<StateError>()),
    );
    expect(gateway.calls, 1);
  });

  test(
    'double submission is rejected while the first call is running',
    () async {
      final gateway = FakeDeliveryGateway()..gate = Completer<void>();
      final session = DeliveryFinalizationSession(
        gateway: gateway,
        createRequestId: () => 'delivery_request_123',
        sessionId: () => 'session-1',
      );
      final first = session.submit(
        order: deliveryOrder(paymentStatus: 'Paid', amountPaid: 100),
        paymentDecision: DeliveryPaymentDecision.alreadyPaid,
      );
      await Future<void>.delayed(Duration.zero);
      await expectLater(
        session.submit(
          order: deliveryOrder(paymentStatus: 'Paid', amountPaid: 100),
          paymentDecision: DeliveryPaymentDecision.alreadyPaid,
        ),
        throwsA(isA<StateError>()),
      );
      gateway.gate!.complete();
      await first;
      expect(gateway.calls, 1);
    },
  );

  test('unsupported reward and stale orders never reach the gateway', () async {
    final gateway = FakeDeliveryGateway();
    final session = DeliveryFinalizationSession(
      gateway: gateway,
      sessionId: () => 'session-1',
    );
    for (final order in [
      deliveryOrder(status: 'Delivered'),
      deliveryOrder(category: 'Reward'),
    ]) {
      await expectLater(
        session.submit(
          order: order,
          paymentDecision: DeliveryPaymentDecision.keepPending,
        ),
        throwsA(isA<StateError>()),
      );
    }
    expect(gateway.calls, 0);
  });
}
