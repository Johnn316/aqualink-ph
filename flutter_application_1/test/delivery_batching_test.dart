import 'dart:async';
import 'dart:io';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_application_1/core/models/staff_role.dart';
import 'package:flutter_application_1/core/services/delivery_finalization_service.dart';
import 'package:flutter_application_1/features/delivery/delivery_batching.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';
import 'package:flutter_test/flutter_test.dart';

OrderModel order(
  String id,
  String status, {
  String type = 'Delivery',
  String category = 'New Gallon',
  int quantity = 1,
  List<String>? gallonIds,
  bool gallonConflict = false,
  bool isHistorical = false,
  String paymentStatus = 'Unpaid',
  String paymentMethod = 'Cash',
  double amount = 35,
  double amountPaid = 0,
  bool overpaid = false,
  String? overpaymentStatus,
}) => OrderModel(
  id: id,
  customerId: 'customer-$id',
  customerName: 'Customer $id',
  customerContact: '+639123456789',
  address: 'Address $id',
  quantity: quantity,
  amount: amount,
  orderCategory: category,
  type: type,
  paymentMethod: paymentMethod,
  paymentStatus: paymentStatus,
  status: status,
  gallonIds:
      gallonIds ??
      (category == 'Refill'
          ? [for (var i = 0; i < quantity; i++) '$id-gallon-$i']
          : const []),
  gallonConflict: gallonConflict,
  isHistorical: isHistorical,
  amountPaid: amountPaid,
  overpaid: overpaid,
  overpaymentStatus: overpaymentStatus,
);

DeliveryPickupEvidence pickupState(
  OrderModel item, {
  int? verifiedCount,
  String state = 'draft',
  List<String>? expectedIds,
}) {
  final expected = (expectedIds ?? item.gallonIds).toList()..sort();
  final count = verifiedCount ?? expected.length;
  return DeliveryPickupEvidence(
    attemptId: 'attempt-${item.id}',
    state: state,
    expectedGallonIds: expected,
    verifiedGallonIds: expected.take(count).toSet(),
    entryCount: count,
  );
}

void main() {
  group('delivery batch actions and authorization', () {
    test('exposes only intermediate actions allowed for each role', () {
      expect(DeliveryBatchPolicy.actionsFor('customer', ''), isEmpty);
      expect(DeliveryBatchPolicy.actionsFor('staff', StaffRole.rider), [
        DeliveryBatchAction.headOutForPickup,
        DeliveryBatchAction.collectVerifiedPickup,
        DeliveryBatchAction.dispatch,
      ]);
      expect(DeliveryBatchPolicy.actionsFor('staff', StaffRole.cashier), [
        DeliveryBatchAction.confirm,
      ]);
      expect(
        DeliveryBatchPolicy.actionsFor('staff', StaffRole.all),
        DeliveryBatchAction.values.where((action) => action.isBatchExecutable),
      );
    });

    test(
      'keeps the seventh action policy-only until reviewed execution exists',
      () {
        expect(
          DeliveryBatchAction.values
              .map((action) => action.targetStatus)
              .toSet(),
          {
            'Confirmed',
            'On the Way to Pick Up',
            'Gallons Collected',
            'Refilling',
            'In Transit',
            'Delivered',
          },
        );
        expect(
          DeliveryBatchPolicy.actionsFor('admin', StaffRole.all),
          isNot(contains(DeliveryBatchAction.completeDelivery)),
        );
        expect(DeliveryBatchAction.completeDelivery.isBatchExecutable, isFalse);
      },
    );

    test('excludes pickup orders and enforces exact source status', () {
      expect(
        DeliveryBatchPolicy.isEligible(
          order('pickup', 'Refilling', type: 'Pick-up'),
          DeliveryBatchAction.dispatch,
          role: 'admin',
          staffRole: '',
        ),
        isFalse,
      );
      expect(
        DeliveryBatchPolicy.ineligibilityReason(
          order('stale', 'In Transit'),
          DeliveryBatchAction.dispatch,
          role: 'admin',
          staffRole: '',
        ),
        contains('Requires Refilling'),
      );
    });
  });

  group('mixed Refill and New Gallon eligibility', () {
    test('Collection requires valid linked Refill gallons, not scan evidence', () {
      final refill = order(
        'verified',
        'On the Way to Pick Up',
        category: 'Refill',
        quantity: 2,
      );
      expect(
        DeliveryBatchPolicy.isEligible(
          refill,
          DeliveryBatchAction.collectVerifiedPickup,
          role: 'staff',
          staffRole: StaffRole.rider,
          pickupState: pickupState(refill),
        ),
        isTrue,
      );
      expect(
        DeliveryBatchPolicy.isEligible(
          refill,
          DeliveryBatchAction.collectVerifiedPickup,
          role: 'staff',
          staffRole: StaffRole.rider,
          pickupState: pickupState(refill, verifiedCount: 1),
        ),
        isTrue,
      );
      expect(
        DeliveryBatchPolicy.isEligible(
          refill,
          DeliveryBatchAction.collectVerifiedPickup,
          role: 'staff',
          staffRole: StaffRole.rider,
          pickupState: pickupState(refill, expectedIds: const ['other']),
        ),
        isTrue,
      );
    });

    test('Verified collection is Refill Delivery and role restricted', () {
      final refill = order(
        'roles',
        'On the Way to Pick Up',
        category: 'Refill',
      );
      for (final role in [StaffRole.all, StaffRole.rider, StaffRole.refiller]) {
        expect(
          DeliveryBatchPolicy.isEligible(
            refill,
            DeliveryBatchAction.collectVerifiedPickup,
            role: 'staff',
            staffRole: role,
            pickupState: pickupState(refill),
          ),
          isTrue,
          reason: role,
        );
      }
      expect(
        DeliveryBatchPolicy.isEligible(
          refill,
          DeliveryBatchAction.collectVerifiedPickup,
          role: 'staff',
          staffRole: StaffRole.cashier,
          pickupState: pickupState(refill),
        ),
        isFalse,
      );
      expect(
        DeliveryBatchPolicy.isEligible(
          order('new', 'On the Way to Pick Up'),
          DeliveryBatchAction.collectVerifiedPickup,
          role: 'admin',
          staffRole: '',
        ),
        isFalse,
      );
    });

    test('Confirm accepts both supported categories', () {
      for (final item in [
        order('new', 'Pending'),
        order('refill', 'Pending', category: 'Refill'),
      ]) {
        expect(
          DeliveryBatchPolicy.isEligible(
            item,
            DeliveryBatchAction.confirm,
            role: 'admin',
            staffRole: '',
          ),
          isTrue,
        );
      }
    });

    test('Head Out for Pickup accepts confirmed linked Refills only', () {
      expect(
        DeliveryBatchPolicy.isEligible(
          order('refill', 'Confirmed', category: 'Refill'),
          DeliveryBatchAction.headOutForPickup,
          role: 'staff',
          staffRole: StaffRole.rider,
        ),
        isTrue,
      );
      expect(
        DeliveryBatchPolicy.isEligible(
          order('new', 'Confirmed'),
          DeliveryBatchAction.headOutForPickup,
          role: 'staff',
          staffRole: StaffRole.rider,
        ),
        isFalse,
      );
    });

    test('Start Preparing accepts only confirmed New Gallon orders', () {
      expect(
        DeliveryBatchPolicy.isEligible(
          order('new', 'Confirmed'),
          DeliveryBatchAction.startPreparing,
          role: 'staff',
          staffRole: StaffRole.all,
        ),
        isTrue,
      );
      expect(
        DeliveryBatchPolicy.isEligible(
          order('refill', 'Confirmed', category: 'Refill'),
          DeliveryBatchAction.startPreparing,
          role: 'staff',
          staffRole: StaffRole.all,
        ),
        isFalse,
      );
    });

    test('Start Refilling requires collected, valid linked gallons', () {
      expect(
        DeliveryBatchPolicy.isEligible(
          order('linked', 'Gallons Collected', category: 'Refill', quantity: 2),
          DeliveryBatchAction.startRefilling,
          role: 'staff',
          staffRole: StaffRole.refiller,
        ),
        isTrue,
      );
      expect(
        DeliveryBatchPolicy.ineligibilityReason(
          order(
            'missing',
            'Gallons Collected',
            category: 'Refill',
            gallonIds: const [],
          ),
          DeliveryBatchAction.startRefilling,
          role: 'staff',
          staffRole: StaffRole.refiller,
        ),
        contains('missing or do not match'),
      );
      expect(
        DeliveryBatchPolicy.ineligibilityReason(
          order(
            'conflict',
            'Gallons Collected',
            category: 'Refill',
            gallonConflict: true,
          ),
          DeliveryBatchAction.startRefilling,
          role: 'admin',
          staffRole: '',
        ),
        contains('lock conflict'),
      );
    });

    test('Dispatch accepts prepared New Gallons and linked Refills', () {
      expect(
        DeliveryBatchPolicy.isEligible(
          order('new', 'Refilling'),
          DeliveryBatchAction.dispatch,
          role: 'staff',
          staffRole: StaffRole.rider,
        ),
        isTrue,
      );
      expect(
        DeliveryBatchPolicy.isEligible(
          order('refill', 'Refilling', category: 'Refill'),
          DeliveryBatchAction.dispatch,
          role: 'staff',
          staffRole: StaffRole.rider,
        ),
        isTrue,
      );
    });
  });

  group('conditional Batch Delivered policy and review state', () {
    DeliveryBatchReview review(
      OrderModel item, {
      String role = 'staff',
      String staffRole = StaffRole.rider,
    }) => DeliveryBatchReview.forOrder(
      item,
      requestId: 'delivery-review-${item.id}',
      role: role,
      staffRole: staffRole,
    );

    DeliveryBatchReview prepare(
      OrderModel item,
      DeliveryPaymentDecision decision, {
      bool handoff = true,
      String role = 'staff',
      String staffRole = StaffRole.rider,
      String? method,
      String? gcashRef,
      bool duplicateAcknowledged = false,
    }) => review(item, role: role, staffRole: staffRole).prepare(
      order: item,
      role: role,
      staffRole: staffRole,
      sessionId: 'session-1',
      handoffConfirmed: handoff,
      paymentDecision: decision,
      paymentMethod: method,
      gcashRefNumber: gcashRef,
      duplicateGcashAcknowledged: duplicateAcknowledged,
    );

    test('uses exact In Transit role and category eligibility', () {
      expect(DeliveryBatchPolicy.canReviewDelivery('admin', ''), isTrue);
      expect(
        DeliveryBatchPolicy.canReviewDelivery('staff', StaffRole.all),
        isTrue,
      );
      expect(
        DeliveryBatchPolicy.canReviewDelivery('staff', StaffRole.rider),
        isTrue,
      );
      expect(
        DeliveryBatchPolicy.canReviewDelivery('staff', StaffRole.cashier),
        isFalse,
      );
      expect(
        DeliveryBatchPolicy.canReviewDelivery('staff', StaffRole.refiller),
        isFalse,
      );
      for (final category in ['Refill', 'New Gallon']) {
        final item = order('ready-$category', 'In Transit', category: category);
        for (final staffRole in [StaffRole.all, StaffRole.rider]) {
          expect(
            DeliveryBatchPolicy.isEligible(
              item,
              DeliveryBatchAction.completeDelivery,
              role: 'staff',
              staffRole: staffRole,
            ),
            isTrue,
            reason: '$staffRole $category',
          );
        }
        expect(
          DeliveryBatchPolicy.isEligible(
            item,
            DeliveryBatchAction.completeDelivery,
            role: 'admin',
            staffRole: StaffRole.cashier,
          ),
          isTrue,
        );
        for (final staffRole in [StaffRole.cashier, StaffRole.refiller]) {
          expect(
            DeliveryBatchPolicy.isEligible(
              item,
              DeliveryBatchAction.completeDelivery,
              role: 'staff',
              staffRole: staffRole,
            ),
            isFalse,
            reason: staffRole,
          );
        }
      }
      expect(
        DeliveryBatchPolicy.isEligible(
          order('wrong-status', 'Refilling'),
          DeliveryBatchAction.completeDelivery,
          role: 'admin',
          staffRole: StaffRole.all,
        ),
        isFalse,
      );
      expect(
        DeliveryBatchPolicy.isEligible(
          order('reward', 'In Transit', category: 'Reward'),
          DeliveryBatchAction.completeDelivery,
          role: 'admin',
          staffRole: StaffRole.all,
        ),
        isFalse,
      );
      expect(
        DeliveryBatchPolicy.isEligible(
          order('historical', 'In Transit', isHistorical: true),
          DeliveryBatchAction.completeDelivery,
          role: 'admin',
          staffRole: StaffRole.all,
        ),
        isFalse,
      );
    });

    test(
      'requires individual handoff before preparing an immutable attempt',
      () {
        final item = order(
          'handoff',
          'In Transit',
          paymentStatus: 'Paid',
          amountPaid: 35,
        );
        final missing = prepare(
          item,
          DeliveryPaymentDecision.alreadyPaid,
          handoff: false,
        );
        expect(missing.state, DeliveryReviewState.needsReview);
        expect(missing.attempt, isNull);

        final ready = prepare(item, DeliveryPaymentDecision.alreadyPaid);
        expect(ready.state, DeliveryReviewState.ready);
        expect(ready.handoffConfirmed, isTrue);
        expect(ready.attempt!.toMap()['handoffConfirmed'], isTrue);
        expect(ready.attempt!.requestId, 'delivery-review-handoff');

        final changed = ready.prepare(
          order: item,
          role: 'staff',
          staffRole: StaffRole.rider,
          sessionId: 'session-1',
          handoffConfirmed: true,
          paymentDecision: DeliveryPaymentDecision.keepPending,
        );
        expect(changed.attempt, same(ready.attempt));
        expect(changed.paymentDecision, DeliveryPaymentDecision.alreadyPaid);
        expect(changed.message, contains('immutable'));
      },
    );

    test('supports Paid, Cash, GCash, partial and keep-pending reviews', () {
      final paid = order(
        'paid',
        'In Transit',
        paymentStatus: 'Paid',
        amountPaid: 35,
      );
      expect(
        prepare(paid, DeliveryPaymentDecision.alreadyPaid).state,
        DeliveryReviewState.ready,
      );

      final cash = order('cash', 'In Transit', amount: 100, amountPaid: 40);
      final cashReady = prepare(
        cash,
        DeliveryPaymentDecision.collectRemaining,
        method: 'Cash',
      );
      expect(cashReady.state, DeliveryReviewState.ready);
      expect(cashReady.attempt!.expectedAmountPaid, 40);
      expect(cashReady.attempt!.expectedBalanceDue, 60);

      final gcash = order('gcash', 'In Transit', paymentMethod: 'GCash');
      expect(
        prepare(
          gcash,
          DeliveryPaymentDecision.collectRemaining,
          method: 'GCash',
          gcashRef: '1234567890',
          duplicateAcknowledged: true,
        ).state,
        DeliveryReviewState.ready,
      );
      expect(
        prepare(
          gcash,
          DeliveryPaymentDecision.collectRemaining,
          method: 'GCash',
          gcashRef: 'bad',
        ).state,
        DeliveryReviewState.needsReview,
      );
      expect(
        prepare(cash, DeliveryPaymentDecision.keepPending).state,
        DeliveryReviewState.ready,
      );
    });

    test('blocks unresolved overpayment and invalidates stale snapshots', () {
      final overpaid = order(
        'overpaid',
        'In Transit',
        overpaid: true,
        overpaymentStatus: 'Confirmed',
      );
      expect(
        prepare(overpaid, DeliveryPaymentDecision.keepPending).state,
        DeliveryReviewState.needsReview,
      );

      final original = order('stale-review', 'In Transit', amount: 100);
      final ready = prepare(original, DeliveryPaymentDecision.keepPending);
      final changed = order(
        'stale-review',
        'In Transit',
        amount: 100,
        amountPaid: 20,
      );
      final reconciled = ready.reconcile(
        order: changed,
        role: 'staff',
        staffRole: StaffRole.rider,
      );
      expect(reconciled.state, DeliveryReviewState.needsReview);
      expect(reconciled.attempt, isNull);
      expect(reconciled.outcome, DeliveryReviewOutcome.needsReview);
    });

    test('ambiguous state preserves immutable request and payload', () {
      final item = order('ambiguous', 'In Transit', paymentMethod: 'GCash');
      final ready = prepare(
        item,
        DeliveryPaymentDecision.collectRemaining,
        method: 'GCash',
        gcashRef: '1234567890',
      );
      final uncertain = ready.recordError(
        FirebaseFunctionsException(code: 'unavailable', message: 'timeout'),
      );
      final changedReview = uncertain.prepare(
        order: item,
        role: 'staff',
        staffRole: StaffRole.rider,
        sessionId: 'session-1',
        handoffConfirmed: true,
        paymentDecision: DeliveryPaymentDecision.collectRemaining,
        paymentMethod: 'GCash',
        gcashRefNumber: '9999999999',
      );
      expect(changedReview.state, DeliveryReviewState.ambiguous);
      expect(changedReview.attempt, same(uncertain.attempt));
      expect(changedReview.attempt!.gcashRefNumber, '1234567890');
      expect(
        changedReview.outcome,
        DeliveryReviewOutcome.ambiguousNetworkOutcome,
      );
    });

    test(
      'classifies completed, duplicate, deterministic and cleanup states',
      () {
        final item = order(
          'result',
          'In Transit',
          paymentStatus: 'Paid',
          amountPaid: 35,
        );
        final ready = prepare(item, DeliveryPaymentDecision.alreadyPaid);
        DeliveryFinalizationResult result(bool duplicate) =>
            DeliveryFinalizationResult(
              duplicate: duplicate,
              orderId: item.id!,
              status: 'Delivered',
              paymentStatus: 'Paid',
              amountCollected: 0,
              balanceDue: 0,
              finalizedGallonIds: const [],
            );
        expect(
          ready.recordResult(result(false)).outcome,
          DeliveryReviewOutcome.completed,
        );
        expect(
          ready.recordResult(result(true)).outcome,
          DeliveryReviewOutcome.duplicateSuccess,
        );
        expect(
          ready.recordError(StateError('stale')).outcome,
          DeliveryReviewOutcome.deterministicConflict,
        );

        final store = DeliveryBatchReviewStore()..save(ready);
        expect(store.reviews, isNotEmpty);
        store.clear();
        expect(store.reviews, isEmpty);
      },
    );

    test(
      'policy-only action cannot execute a direct Delivered transition',
      () async {
        var called = false;
        final result = await DeliveryBatchExecutor().run(
          action: DeliveryBatchAction.completeDelivery,
          orders: [order('guarded', 'In Transit')],
          role: 'admin',
          staffRole: StaffRole.all,
          transition: (_, _) async => called = true,
        );
        expect(called, isFalse);
        expect(result!.skipped['guarded'], contains('review is required'));
      },
    );

    test(
      'trusted delivery executor submits only Ready reviews sequentially',
      () async {
        final firstOrder = order(
          'delivery-one',
          'In Transit',
          paymentStatus: 'Paid',
          amountPaid: 35,
        );
        final secondOrder = order(
          'delivery-two',
          'In Transit',
          paymentStatus: 'Paid',
          amountPaid: 35,
        );
        final unreviewedOrder = order('not-reviewed', 'In Transit');
        final first = prepare(firstOrder, DeliveryPaymentDecision.alreadyPaid);
        final second = prepare(
          secondOrder,
          DeliveryPaymentDecision.alreadyPaid,
        );
        final unreviewed = review(unreviewedOrder);
        final calls = <String>[];
        final changed = <String, DeliveryBatchReview>{};

        final result = await DeliveryBatchFinalizationExecutor().run(
          reviews: [first, unreviewed, second],
          role: 'staff',
          staffRole: StaffRole.rider,
          currentSessionId: () => 'session-1',
          loadOrder: (id) async => id == firstOrder.id
              ? firstOrder
              : id == secondOrder.id
              ? secondOrder
              : unreviewedOrder,
          submitPrepared: (attempt) async {
            calls.add(attempt.orderId);
            if (attempt.orderId == secondOrder.id) {
              throw StateError('server conflict');
            }
            return DeliveryFinalizationResult(
              duplicate: false,
              orderId: attempt.orderId,
              status: 'Delivered',
              paymentStatus: 'Paid',
              amountCollected: 0,
              balanceDue: 0,
              finalizedGallonIds: const [],
            );
          },
          onReviewChanged: (value) => changed[value.orderId] = value,
        );

        expect(calls, ['delivery-one', 'delivery-two']);
        expect(result!.delivered, ['delivery-one']);
        expect(result.failed.keys, ['delivery-two']);
        expect(result.skipped['not-reviewed'], contains('review'));
        expect(changed['delivery-one']!.state, DeliveryReviewState.finalized);
        expect(changed['delivery-two']!.state, DeliveryReviewState.failed);

        calls.clear();
        final repeated = await DeliveryBatchFinalizationExecutor().run(
          reviews: [changed['delivery-one']!],
          role: 'staff',
          staffRole: StaffRole.rider,
          currentSessionId: () => 'session-1',
          loadOrder: (_) async => order('delivery-one', 'Delivered'),
          submitPrepared: (attempt) async {
            calls.add(attempt.orderId);
            throw StateError('must not repeat a success');
          },
          onReviewChanged: (_) {},
        );
        expect(calls, isEmpty);
        expect(repeated!.skipped['delivery-one'], 'Already delivered');
      },
    );

    test(
      'stale live payment state returns to Needs Review without submission',
      () async {
        final original = order('stale-execution', 'In Transit', amount: 100);
        final ready = prepare(original, DeliveryPaymentDecision.keepPending);
        final changedOrder = order(
          'stale-execution',
          'In Transit',
          amount: 100,
          amountPaid: 20,
        );
        var calls = 0;
        DeliveryBatchReview? saved;
        final result = await DeliveryBatchFinalizationExecutor().run(
          reviews: [ready],
          role: 'admin',
          staffRole: StaffRole.all,
          currentSessionId: () => 'session-1',
          loadOrder: (_) async => changedOrder,
          submitPrepared: (_) async {
            calls++;
            throw StateError('must not execute');
          },
          onReviewChanged: (value) => saved = value,
        );

        expect(calls, 0);
        expect(result!.needsReview.keys, ['stale-execution']);
        expect(saved!.state, DeliveryReviewState.needsReview);
        expect(saved!.attempt, isNull);
      },
    );

    test(
      'ambiguous retry keeps the exact attempt and accepts duplicate success',
      () async {
        final item = order(
          'uncertain-delivery',
          'In Transit',
          paymentStatus: 'Paid',
          amountPaid: 35,
        );
        final ready = prepare(item, DeliveryPaymentDecision.alreadyPaid);
        DeliveryBatchReview current = ready;
        final executor = DeliveryBatchFinalizationExecutor();
        final first = await executor.run(
          reviews: [current],
          role: 'admin',
          staffRole: StaffRole.all,
          currentSessionId: () => 'session-1',
          loadOrder: (_) async => item,
          submitPrepared: (_) async => throw FirebaseFunctionsException(
            code: 'deadline-exceeded',
            message: 'timeout',
          ),
          onReviewChanged: (value) => current = value,
        );
        expect(first!.ambiguous, ['uncertain-delivery']);
        final originalAttempt = current.attempt;

        DeliveryFinalizationAttempt? retried;
        final retry = await executor.run(
          reviews: [current],
          retryOnly: true,
          role: 'admin',
          staffRole: StaffRole.all,
          currentSessionId: () => 'session-1',
          loadOrder: (_) async => order('uncertain-delivery', 'Delivered'),
          submitPrepared: (attempt) async {
            retried = attempt;
            return DeliveryFinalizationResult(
              duplicate: true,
              orderId: attempt.orderId,
              status: 'Delivered',
              paymentStatus: 'Paid',
              amountCollected: 0,
              balanceDue: 0,
              finalizedGallonIds: const [],
            );
          },
          onReviewChanged: (value) => current = value,
        );

        expect(retried, same(originalAttempt));
        expect(retry!.delivered, ['uncertain-delivery']);
        expect(current.outcome, DeliveryReviewOutcome.duplicateSuccess);
        expect(current.state, DeliveryReviewState.finalized);
      },
    );

    test('execution is role-gated and rejects overlapping runs', () async {
      final item = order(
        'execution-lock',
        'In Transit',
        paymentStatus: 'Paid',
        amountPaid: 35,
      );
      final ready = prepare(item, DeliveryPaymentDecision.alreadyPaid);
      final denied = await DeliveryBatchFinalizationExecutor().run(
        reviews: [ready],
        role: 'staff',
        staffRole: StaffRole.cashier,
        currentSessionId: () => 'session-1',
        loadOrder: (_) async => item,
        submitPrepared: (_) async => throw StateError('must not execute'),
        onReviewChanged: (_) {},
      );
      expect(denied!.skipped['execution-lock'], contains('access'));

      final gate = Completer<void>();
      final executor = DeliveryBatchFinalizationExecutor();
      final first = executor.run(
        reviews: [ready],
        role: 'staff',
        staffRole: StaffRole.rider,
        currentSessionId: () => 'session-1',
        loadOrder: (_) async => item,
        submitPrepared: (attempt) async {
          await gate.future;
          return DeliveryFinalizationResult(
            duplicate: false,
            orderId: attempt.orderId,
            status: 'Delivered',
            paymentStatus: 'Paid',
            amountCollected: 0,
            balanceDue: 0,
            finalizedGallonIds: const [],
          );
        },
        onReviewChanged: (_) {},
      );
      await Future<void>.delayed(Duration.zero);
      final overlapping = await executor.run(
        reviews: [ready],
        role: 'staff',
        staffRole: StaffRole.rider,
        currentSessionId: () => 'session-1',
        loadOrder: (_) async => item,
        submitPrepared: (_) async => throw StateError('must not execute'),
        onReviewChanged: (_) {},
      );
      expect(overlapping, isNull);
      gate.complete();
      await first;
    });

    test(
      'session changes invalidate unsent reviews without submission',
      () async {
        final item = order(
          'session-changed',
          'In Transit',
          paymentStatus: 'Paid',
          amountPaid: 35,
        );
        final ready = prepare(item, DeliveryPaymentDecision.alreadyPaid);
        var calls = 0;
        DeliveryBatchReview? saved;
        final result = await DeliveryBatchFinalizationExecutor().run(
          reviews: [ready],
          role: 'staff',
          staffRole: StaffRole.rider,
          currentSessionId: () => 'new-session',
          loadOrder: (_) async => item,
          submitPrepared: (_) async {
            calls++;
            throw StateError('must not execute');
          },
          onReviewChanged: (value) => saved = value,
        );

        expect(calls, 0);
        expect(
          result!.needsReview['session-changed'],
          contains('Session changed'),
        );
        expect(saved!.state, DeliveryReviewState.needsReview);
        expect(saved!.attempt, same(ready.attempt));
      },
    );

    test(
      'review UI uses trusted submission and no generic Delivered transition',
      () {
        final widgetSource = File(
          'lib/features/delivery/widgets/batch_delivery_review_dialog.dart',
        ).readAsStringSync();
        final screenSource = File(
          'lib/features/delivery/screens/delivery_screen.dart',
        ).readAsStringSync();

        expect(widgetSource, contains('submitPrepared: widget.submitPrepared'));
        expect(widgetSource, isNot(contains('.finalize(')));
        expect(screenSource, contains('showBatchDeliveryReviewDialog('));
        expect(
          screenSource,
          contains('submitPrepared: _deliveryFinalization.submitPrepared'),
        );
        expect(screenSource, contains('AuthService.authStateChanges.listen'));
        expect(screenSource, contains('_deliveryReviewStore.clear()'));
        expect(DeliveryBatchAction.completeDelivery.isBatchExecutable, isFalse);
        expect(
          DeliveryBatchPolicy.actionsFor('staff', StaffRole.rider),
          isNot(contains(DeliveryBatchAction.completeDelivery)),
        );
      },
    );
  });

  group('temporary working membership', () {
    test('freshly selects an In Transit order after screen refresh', () {
      final refreshedSelection = DeliveryBatchSelection();
      final inTransit = order('in-transit', 'In Transit');

      expect(refreshedSelection.ids, isEmpty);
      expect(
        DeliveryBatchPolicy.canJoinWorkingBatch(
          inTransit,
          role: 'staff',
          staffRole: StaffRole.rider,
        ),
        isTrue,
      );
      expect(refreshedSelection.toggle(inTransit.id!, true), isTrue);
      expect(refreshedSelection.ids, {'in-transit'});
    });

    test(
      'all supported active statuses are selectable independent of action',
      () {
        for (final status in DeliveryBatchPolicy.selectableStatuses) {
          expect(
            DeliveryBatchPolicy.canJoinWorkingBatch(
              order('order-$status', status, category: 'Refill'),
              role: 'staff',
              staffRole: StaffRole.rider,
            ),
            isTrue,
            reason: '$status should be selectable',
          );
        }
      },
    );

    test(
      'excludes terminal, historical, non-delivery and unsupported orders',
      () {
        bool selectable(OrderModel item) =>
            DeliveryBatchPolicy.canJoinWorkingBatch(
              item,
              role: 'admin',
              staffRole: StaffRole.all,
            );

        expect(selectable(order('delivered', 'Delivered')), isFalse);
        expect(selectable(order('cancelled', 'Cancelled')), isFalse);
        expect(
          selectable(order('historical', 'Pending', isHistorical: true)),
          isFalse,
        );
        expect(
          selectable(order('pickup', 'Pending', type: 'Pick-up')),
          isFalse,
        );
        expect(
          selectable(order('reward', 'Pending', category: 'Reward')),
          isFalse,
        );
        expect(
          DeliveryBatchPolicy.canJoinWorkingBatch(
            order('customer', 'Pending'),
            role: 'customer',
            staffRole: '',
          ),
          isFalse,
        );
      },
    );

    test('persists through Confirm, preparation and dispatch statuses', () {
      final selection = DeliveryBatchSelection()
        ..toggle('refill', true)
        ..toggle('new', true);

      expect(
        selection.reconcileActive([
          order('refill', 'Confirmed', category: 'Refill'),
          order('new', 'Refilling'),
        ]),
        isEmpty,
      );
      expect(selection.ids, {'refill', 'new'});

      selection.reconcileActive([
        order('refill', 'Refilling', category: 'Refill'),
        order('new', 'In Transit'),
      ]);
      expect(selection.ids, {'refill', 'new'});
    });

    test('changing actions does not change membership', () {
      final selection = DeliveryBatchSelection()
        ..toggle('pending', true)
        ..toggle('in-transit', true);

      expect(
        DeliveryBatchPolicy.isEligible(
          order('pending', 'Pending'),
          DeliveryBatchAction.confirm,
          role: 'staff',
          staffRole: StaffRole.all,
        ),
        isTrue,
      );
      expect(
        DeliveryBatchPolicy.isEligible(
          order('in-transit', 'In Transit'),
          DeliveryBatchAction.confirm,
          role: 'staff',
          staffRole: StaffRole.all,
        ),
        isFalse,
      );
      expect(selection.ids, {'pending', 'in-transit'});

      expect(
        DeliveryBatchPolicy.isEligible(
          order('pending', 'Pending'),
          DeliveryBatchAction.dispatch,
          role: 'staff',
          staffRole: StaffRole.all,
        ),
        isFalse,
      );
      expect(selection.ids, {'pending', 'in-transit'});
    });

    test('removes only orders leaving active delivery', () {
      final selection = DeliveryBatchSelection()
        ..toggle('active', true)
        ..toggle('delivered', true)
        ..toggle('cancelled', true);

      final removed = selection.reconcileActive([
        order('active', 'In Transit'),
        order('delivered', 'Delivered'),
        order('cancelled', 'Cancelled'),
      ]);

      expect(removed, {'delivered', 'cancelled'});
      expect(selection.ids, {'active'});
    });

    test('filter/page subsets do not remove or silently add membership', () {
      final selection = DeliveryBatchSelection()
        ..toggle('page-one', true)
        ..toggle('page-two', true);

      selection.reconcileActive([
        order('page-one', 'Confirmed'),
        order('page-two', 'Confirmed'),
        order('new-arrival', 'Pending'),
      ]);

      expect(selection.ids, {'page-one', 'page-two'});
    });

    test(
      'Add All Eligible preserves prior members and enforces ten orders',
      () {
        final selection = DeliveryBatchSelection()..toggle('prior', true);
        selection.selectAll(
          [for (var i = 0; i < 12; i++) order('pending-$i', 'Pending')],
          DeliveryBatchAction.confirm,
          role: 'staff',
          staffRole: StaffRole.all,
        );

        expect(selection.count, DeliveryBatchPolicy.maxOrders);
        expect(selection.contains('prior'), isTrue);
        expect(selection.toggle('overflow', true), isFalse);
      },
    );

    test('Add All Eligible honors the current collection eligibility set', () {
      final complete = order(
        'complete-pickup',
        'On the Way to Pick Up',
        category: 'Refill',
      );
      final incomplete = order(
        'incomplete-pickup',
        'On the Way to Pick Up',
        category: 'Refill',
      );
      final selection = DeliveryBatchSelection();
      selection.selectAll(
        [complete, incomplete],
        DeliveryBatchAction.collectVerifiedPickup,
        role: 'staff',
        staffRole: StaffRole.rider,
        eligibilityOverride: (item) => item.id == complete.id,
      );
      expect(selection.ids, {complete.id});
    });
  });

  group('sequential execution, stale data and retries', () {
    test(
      'one-click collection processes valid orders regardless of old evidence',
      () async {
        final complete = order(
          'complete',
          'On the Way to Pick Up',
          category: 'Refill',
        );
        final incomplete = order(
          'incomplete',
          'On the Way to Pick Up',
          category: 'Refill',
          quantity: 2,
        );
        final states = {
          complete.id!: pickupState(complete),
          incomplete.id!: pickupState(incomplete, verifiedCount: 1),
        };
        final calls = <String>[];
        final result = await DeliveryBatchExecutor().run(
          action: DeliveryBatchAction.collectVerifiedPickup,
          orders: [complete, incomplete],
          role: 'staff',
          staffRole: StaffRole.rider,
          eligibilityOverride: (item, action) =>
              DeliveryBatchPolicy.ineligibilityReason(
                item,
                action,
                role: 'staff',
                staffRole: StaffRole.rider,
                pickupState: states[item.id],
              ),
          transition: (item, target) async => calls.add('${item.id}:$target'),
        );
        expect(calls, [
          'complete:Gallons Collected',
          'incomplete:Gallons Collected',
        ]);
        expect(result!.successes, ['complete', 'incomplete']);
        expect(result.skipped, isEmpty);
      },
    );

    test('pickup finalization request IDs are stable per failed order', () {
      var next = 0;
      final ids = DeliveryPickupRequestIds(create: () => 'request-${next++}');
      expect(ids.forOrder('a'), 'request-0');
      expect(ids.forOrder('a'), 'request-0');
      expect(ids.forOrder('b'), 'request-1');
      ids.remove('a');
      expect(ids.forOrder('a'), 'request-2');
      ids.clear();
      expect(ids.forOrder('b'), 'request-3');
    });

    test(
      'processes only the compatible subset of a mixed working group',
      () async {
        final calls = <String>[];
        final result = await DeliveryBatchExecutor().run(
          action: DeliveryBatchAction.startPreparing,
          orders: [
            order('new-one', 'Confirmed'),
            order('new-two', 'Confirmed'),
            order('refill', 'Gallons Collected', category: 'Refill'),
            order(
              'awaiting-pickup',
              'On the Way to Pick Up',
              category: 'Refill',
            ),
          ],
          role: 'staff',
          staffRole: StaffRole.all,
          transition: (item, target) async => calls.add('${item.id}:$target'),
        );

        expect(calls, ['new-one:Refilling', 'new-two:Refilling']);
        expect(result!.successes, ['new-one', 'new-two']);
        expect(result.skipped.keys, {'refill', 'awaiting-pickup'});
      },
    );

    test('runs writes sequentially', () async {
      var concurrent = 0;
      var maxConcurrent = 0;
      await DeliveryBatchExecutor().run(
        action: DeliveryBatchAction.confirm,
        orders: [order('a', 'Pending'), order('b', 'Pending')],
        role: 'admin',
        staffRole: '',
        transition: (_, _) async {
          concurrent++;
          if (concurrent > maxConcurrent) maxConcurrent = concurrent;
          await Future<void>.delayed(Duration.zero);
          concurrent--;
        },
      );
      expect(maxConcurrent, 1);
    });

    test('reports partial failure and retry does not repeat success', () async {
      final first = await DeliveryBatchExecutor().run(
        action: DeliveryBatchAction.confirm,
        orders: [order('ok', 'Pending'), order('failed', 'Pending')],
        role: 'admin',
        staffRole: '',
        transition: (item, _) async {
          if (item.id == 'failed') throw StateError('network');
        },
      );
      expect(first!.successes, ['ok']);
      expect(first.failures.keys, ['failed']);
      expect(first.fullySuccessful, isFalse);

      final retried = <String>[];
      final retry = await DeliveryBatchExecutor().run(
        action: DeliveryBatchAction.confirm,
        orders: [order('ok', 'Confirmed'), order('failed', 'Pending')],
        role: 'admin',
        staffRole: '',
        transition: (item, _) async => retried.add(item.id!),
      );
      expect(retried, ['failed']);
      expect(retry!.successes, ['failed']);
      expect(retry.skipped.keys, {'ok'});
    });

    test('a realtime stale status is skipped with its current state', () async {
      final result = await DeliveryBatchExecutor().run(
        action: DeliveryBatchAction.dispatch,
        orders: [order('stale', 'In Transit'), order('ready', 'Refilling')],
        role: 'staff',
        staffRole: StaffRole.rider,
        transition: (_, _) async {},
      );
      expect(result!.successes, ['ready']);
      expect(result.skipped['stale'], contains('currently In Transit'));
    });

    test('blocks a repeated click while the first batch is running', () async {
      final gate = Completer<void>();
      final executor = DeliveryBatchExecutor();
      final first = executor.run(
        action: DeliveryBatchAction.dispatch,
        orders: [order('a', 'Refilling')],
        role: 'staff',
        staffRole: StaffRole.rider,
        transition: (_, _) => gate.future,
      );
      await Future<void>.delayed(Duration.zero);

      final repeated = await executor.run(
        action: DeliveryBatchAction.dispatch,
        orders: [order('a', 'Refilling')],
        role: 'staff',
        staffRole: StaffRole.rider,
        transition: (_, _) async {},
      );

      expect(repeated, isNull);
      gate.complete();
      expect((await first)!.successes, ['a']);
    });
  });
}
