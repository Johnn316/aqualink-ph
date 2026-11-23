@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_application_1/core/models/staff_role.dart';
import 'package:flutter_application_1/core/services/delivery_finalization_service.dart';
import 'package:flutter_application_1/features/delivery/delivery_batching.dart';
import 'package:flutter_application_1/features/delivery/widgets/batch_delivery_review_dialog.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';
import 'package:flutter_test/flutter_test.dart';

OrderModel reviewOrder(
  String id, {
  String status = 'In Transit',
  String category = 'Refill',
  String paymentStatus = 'Unpaid',
  String paymentMethod = 'Cash',
  double amount = 100,
  double amountPaid = 0,
  bool overpaid = false,
  String? overpaymentStatus,
}) => OrderModel(
  id: id,
  customerId: 'customer-$id',
  customerName: 'Customer $id with a sufficiently descriptive name',
  customerContact: '+639171234567',
  address: 'Test address',
  quantity: 2,
  amount: amount,
  orderCategory: category,
  type: 'Delivery',
  paymentMethod: paymentMethod,
  paymentStatus: paymentStatus,
  status: status,
  gallonIds: category == 'Refill' ? ['$id-gallon-1', '$id-gallon-2'] : const [],
  amountPaid: amountPaid,
  overpaid: overpaid,
  overpaymentStatus: overpaymentStatus,
);

Widget reviewHarness({
  required List<OrderModel> orders,
  Map<String, DeliveryBatchReview> reviews = const {},
  String role = 'staff',
  String staffRole = StaffRole.rider,
  Future<OrderModel?> Function(String)? loadOrder,
  Future<String?> Function(String, String)? findDuplicate,
  Future<DeliveryFinalizationResult> Function(DeliveryFinalizationAttempt)?
  submitPrepared,
  void Function(DeliveryBatchReview)? onSaved,
  VoidCallback? onClose,
}) => MaterialApp(
  home: Scaffold(
    body: BatchDeliveryReviewDialog(
      orders: orders,
      reviews: reviews,
      role: role,
      staffRole: staffRole,
      currentSessionId: () => 'session-1',
      loadOrder:
          loadOrder ??
          (id) async => orders.where((order) => order.id == id).firstOrNull,
      submitPrepared:
          submitPrepared ??
          (attempt) async => DeliveryFinalizationResult(
            duplicate: false,
            orderId: attempt.orderId,
            status: 'Delivered',
            paymentStatus:
                attempt.paymentDecision == DeliveryPaymentDecision.keepPending
                ? 'Unpaid'
                : 'Paid',
            amountCollected: 0,
            balanceDue: 0,
            finalizedGallonIds: const [],
          ),
      findDuplicateGcashReference: findDuplicate ?? (_, _) async => null,
      createRequestId: () => 'delivery_review_test_request',
      onReviewSaved: onSaved ?? (_) {},
      onClose: onClose ?? () {},
    ),
  ),
);

Future<void> openReview(WidgetTester tester, String orderId) async {
  await tester.tap(find.byKey(Key('batch-review-button-$orderId')));
  await tester.pumpAndSettle();
}

Future<void> confirmHandoff(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('batch-review-handoff')));
  await tester.pump();
}

DeliveryBatchReview readyReview(OrderModel order) =>
    DeliveryBatchReview.forOrder(
      order,
      requestId: 'delivery_review_${order.id}',
      role: 'staff',
      staffRole: StaffRole.rider,
    ).prepare(
      order: order,
      role: 'staff',
      staffRole: StaffRole.rider,
      sessionId: 'session-1',
      handoffConfirmed: true,
      paymentDecision: order.paymentStatus == 'Paid'
          ? DeliveryPaymentDecision.alreadyPaid
          : DeliveryPaymentDecision.keepPending,
      paymentMethod: order.paymentMethod,
    );

void main() {
  testWidgets('only authorized roles receive per-customer review controls', (
    tester,
  ) async {
    final item = reviewOrder('role');
    await tester.pumpWidget(
      reviewHarness(orders: [item], staffRole: StaffRole.cashier),
    );
    expect(find.textContaining('access is required'), findsOneWidget);
    expect(find.byKey(const Key('batch-review-button-role')), findsNothing);
    expect(find.byKey(const Key('deliver-ready-orders')), findsNothing);

    await tester.pumpWidget(
      reviewHarness(orders: [item], staffRole: StaffRole.rider),
    );
    expect(find.byKey(const Key('batch-review-button-role')), findsOneWidget);
  });

  testWidgets('shows review states and keeps handoff initially unchecked', (
    tester,
  ) async {
    final refill = reviewOrder('refill');
    final newGallon = reviewOrder('new', category: 'New Gallon');
    final stale = reviewOrder('stale', status: 'Refilling');
    await tester.pumpWidget(reviewHarness(orders: [refill, newGallon, stale]));

    expect(find.text('Selected 3'), findsOneWidget);
    expect(find.text('Ready 0'), findsOneWidget);
    expect(find.text('Needs Review 2'), findsOneWidget);
    expect(find.text('Blocked 1'), findsOneWidget);
    await openReview(tester, 'refill');
    final checkbox = tester.widget<Checkbox>(
      find.descendant(
        of: find.byKey(const Key('batch-review-handoff')),
        matching: find.byType(Checkbox),
      ),
    );
    expect(checkbox.value, isFalse);
  });

  testWidgets('saves Paid, partial Cash and keep-pending reviews', (
    tester,
  ) async {
    for (final scenario
        in <
          ({OrderModel order, DeliveryPaymentDecision decision, Key? choiceKey})
        >[
          (
            order: reviewOrder('paid', paymentStatus: 'Paid', amountPaid: 100),
            decision: DeliveryPaymentDecision.alreadyPaid,
            choiceKey: null,
          ),
          (
            order: reviewOrder('partial', amountPaid: 40),
            decision: DeliveryPaymentDecision.collectRemaining,
            choiceKey: const Key('batch-review-collect-payment'),
          ),
          (
            order: reviewOrder('pending'),
            decision: DeliveryPaymentDecision.keepPending,
            choiceKey: const Key('batch-review-keep-pending'),
          ),
        ]) {
      DeliveryBatchReview? saved;
      await tester.pumpWidget(
        reviewHarness(
          orders: [scenario.order],
          onSaved: (value) => saved = value,
        ),
      );
      await openReview(tester, scenario.order.id!);
      await confirmHandoff(tester);
      if (scenario.choiceKey != null) {
        await tester.tap(find.byKey(scenario.choiceKey!));
        await tester.pump();
      }
      await tester.tap(find.byKey(const Key('batch-review-save')));
      await tester.pumpAndSettle();

      expect(saved?.state, DeliveryReviewState.ready);
      expect(saved?.paymentDecision, scenario.decision);
      expect(saved?.attempt?.requestId, 'delivery_review_test_request');
    }
  });

  testWidgets('requires duplicate GCash acknowledgment before saving', (
    tester,
  ) async {
    final item = reviewOrder('gcash', paymentMethod: 'GCash');
    DeliveryBatchReview? saved;
    await tester.pumpWidget(
      reviewHarness(
        orders: [item],
        findDuplicate: (_, _) async => 'ORDER-OTHER',
        onSaved: (value) => saved = value,
      ),
    );
    await openReview(tester, 'gcash');
    await confirmHandoff(tester);
    await tester.tap(find.byKey(const Key('batch-review-collect-payment')));
    await tester.enterText(
      find.byKey(const Key('batch-review-gcash-reference')),
      '1234567890',
    );
    await tester.tap(find.byKey(const Key('batch-review-save')));
    await tester.pumpAndSettle();
    expect(saved, isNull);
    expect(find.byKey(const Key('batch-review-duplicate-ack')), findsOneWidget);

    await tester.tap(find.byKey(const Key('batch-review-duplicate-ack')));
    await tester.tap(find.byKey(const Key('batch-review-save')));
    await tester.pumpAndSettle();
    expect(saved?.state, DeliveryReviewState.ready);
    expect(saved?.duplicateGcashAcknowledged, isTrue);
    expect(saved?.gcashRefNumber, '1234567890');
  });

  testWidgets('blocks unresolved overpayment and stale live snapshots', (
    tester,
  ) async {
    final overpaid = reviewOrder(
      'overpaid',
      overpaid: true,
      overpaymentStatus: 'Confirmed',
    );
    await tester.pumpWidget(reviewHarness(orders: [overpaid]));
    await openReview(tester, 'overpaid');
    expect(find.textContaining('confirm change given'), findsOneWidget);
    final save = tester.widget<ElevatedButton>(
      find.byKey(const Key('batch-review-save')),
    );
    expect(save.onPressed, isNull);

    final original = reviewOrder('stale-live');
    final changed = reviewOrder('stale-live', status: 'Delivered');
    DeliveryBatchReview? saved;
    await tester.pumpWidget(
      reviewHarness(
        orders: [original],
        loadOrder: (_) async => changed,
        onSaved: (value) => saved = value,
      ),
    );
    await openReview(tester, 'stale-live');
    await confirmHandoff(tester);
    await tester.tap(find.byKey(const Key('batch-review-keep-pending')));
    await tester.tap(find.byKey(const Key('batch-review-save')));
    await tester.pumpAndSettle();
    expect(saved, isNull);
    expect(find.byKey(const Key('batch-review-error')), findsOneWidget);
  });

  testWidgets('preserves saved review when dialog is rebuilt', (tester) async {
    final item = reviewOrder(
      'persisted',
      paymentStatus: 'Paid',
      amountPaid: 100,
    );
    DeliveryBatchReview? saved;
    await tester.pumpWidget(
      reviewHarness(orders: [item], onSaved: (value) => saved = value),
    );
    await openReview(tester, 'persisted');
    await confirmHandoff(tester);
    await tester.tap(find.byKey(const Key('batch-review-save')));
    await tester.pumpAndSettle();
    expect(saved, isNotNull);

    await tester.pumpWidget(
      reviewHarness(orders: [item], reviews: {'persisted': saved!}),
    );
    expect(find.text('Ready 1'), findsOneWidget);
    expect(find.text('Start New Review'), findsOneWidget);
  });

  testWidgets('delivers only Ready reviews and reports partial results', (
    tester,
  ) async {
    final first = reviewOrder(
      'execute-one',
      paymentStatus: 'Paid',
      amountPaid: 100,
    );
    final second = reviewOrder(
      'execute-two',
      paymentStatus: 'Paid',
      amountPaid: 100,
    );
    final unreviewed = reviewOrder('execute-unreviewed');
    final submitted = <String>[];
    final saved = <String, DeliveryBatchReview>{};
    await tester.pumpWidget(
      reviewHarness(
        orders: [first, second, unreviewed],
        reviews: {
          first.id!: readyReview(first),
          second.id!: readyReview(second),
        },
        submitPrepared: (attempt) async {
          submitted.add(attempt.orderId);
          if (attempt.orderId == second.id) {
            throw StateError('conflict');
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
        onSaved: (review) => saved[review.orderId] = review,
      ),
    );

    expect(find.text('Ready 2'), findsOneWidget);
    await tester.tap(find.byKey(const Key('deliver-ready-orders')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deliver Orders'));
    await tester.pumpAndSettle();

    expect(submitted, ['execute-one', 'execute-two']);
    expect(saved['execute-one']!.state, DeliveryReviewState.finalized);
    expect(saved['execute-two']!.state, DeliveryReviewState.failed);
    expect(find.textContaining('1 delivered'), findsOneWidget);
    expect(find.textContaining('1 failed'), findsOneWidget);
    expect(find.byKey(const Key('retry-batch-delivery')), findsOneWidget);
  });

  testWidgets(
    'duplicate success is retained after retrying an ambiguous attempt',
    (tester) async {
      final item = reviewOrder(
        'retry-ambiguous',
        paymentStatus: 'Paid',
        amountPaid: 100,
      );
      final original = readyReview(item);
      final ambiguous = original.recordError(
        FirebaseFunctionsException(code: 'unavailable', message: 'timeout'),
      );
      DeliveryBatchReview? saved;
      DeliveryFinalizationAttempt? submitted;
      await tester.pumpWidget(
        reviewHarness(
          orders: [item],
          reviews: {item.id!: ambiguous},
          submitPrepared: (attempt) async {
            submitted = attempt;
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
          onSaved: (review) => saved = review,
        ),
      );

      await tester.tap(find.byKey(const Key('retry-batch-delivery')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retry Requests'));
      await tester.pumpAndSettle();

      expect(submitted, same(original.attempt));
      expect(saved!.state, DeliveryReviewState.finalized);
      expect(saved!.outcome, DeliveryReviewOutcome.duplicateSuccess);
    },
  );

  testWidgets('ten-order list remains scrollable at phone and desktop sizes', (
    tester,
  ) async {
    for (final size in [const Size(390, 700), const Size(1366, 900)]) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        reviewHarness(
          orders: [for (var i = 0; i < 10; i++) reviewOrder('scroll-$i')],
        ),
      );
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const Key('batch-delivery-review-scroll')),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.byKey(const Key('batch-review-order-scroll-9')),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.byKey(const Key('batch-review-order-scroll-9')),
        findsOneWidget,
      );
    }
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  });
}
