import 'dart:async';

import 'package:flutter_application_1/core/models/staff_role.dart';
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
}) => OrderModel(
  id: id,
  customerId: 'customer-$id',
  customerName: 'Customer $id',
  customerContact: '+639123456789',
  address: 'Address $id',
  quantity: quantity,
  amount: 35,
  orderCategory: category,
  type: type,
  paymentMethod: 'Cash',
  paymentStatus: 'Unpaid',
  status: status,
  gallonIds:
      gallonIds ??
      (category == 'Refill'
          ? [for (var i = 0; i < quantity; i++) '$id-gallon-$i']
          : const []),
  gallonConflict: gallonConflict,
  isHistorical: isHistorical,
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
        DeliveryBatchAction.values,
      );
    });

    test(
      'adds verified collection but no delivery, cancellation or payment action',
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
          },
        );
        expect(
          DeliveryBatchAction.values.map((action) => action.targetStatus),
          isNot(contains('Delivered')),
        );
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
    test('Verified collection requires complete current Refill evidence', () {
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
        DeliveryBatchPolicy.ineligibilityReason(
          refill,
          DeliveryBatchAction.collectVerifiedPickup,
          role: 'staff',
          staffRole: StaffRole.rider,
          pickupState: pickupState(refill, verifiedCount: 1),
        ),
        contains('1/2 verified'),
      );
      expect(
        DeliveryBatchPolicy.ineligibilityReason(
          refill,
          DeliveryBatchAction.collectVerifiedPickup,
          role: 'staff',
          staffRole: StaffRole.rider,
          pickupState: pickupState(refill, expectedIds: const ['other']),
        ),
        contains('no longer matches'),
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

    test('Add All Eligible can use live pickup verification evidence', () {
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
      'verified collection processes complete orders and skips incomplete',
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
        expect(calls, ['complete:Gallons Collected']);
        expect(result!.successes, ['complete']);
        expect(result.skipped['incomplete'], contains('1/2 verified'));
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
