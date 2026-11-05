import 'dart:async';

import 'package:flutter_application_1/core/models/staff_role.dart';
import 'package:flutter_application_1/core/orders/order_flow.dart';
import 'package:flutter_application_1/features/delivery/delivery_batching.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';
import 'package:flutter_test/flutter_test.dart';

OrderModel order(
  String id,
  String status, {
  String type = 'Delivery',
  String category = 'New Gallon',
}) => OrderModel(
  id: id,
  customerId: 'customer-$id',
  customerName: 'Customer $id',
  customerContact: '+639123456789',
  address: 'Address $id',
  quantity: 1,
  amount: 35,
  orderCategory: category,
  type: type,
  paymentMethod: 'Cash',
  paymentStatus: 'Unpaid',
  status: status,
);

void main() {
  group('delivery batch availability and eligibility', () {
    test(
      'is unavailable to customers and respects staff status permissions',
      () {
        expect(DeliveryBatchPolicy.actionsFor('customer', ''), isEmpty);
        expect(DeliveryBatchPolicy.actionsFor('staff', StaffRole.rider), [
          DeliveryBatchAction.dispatch,
        ]);
        expect(
          DeliveryBatchPolicy.actionsFor('staff', StaffRole.all),
          DeliveryBatchAction.values,
        );
      },
    );

    test('filters by delivery type, exact source status and role', () {
      expect(
        DeliveryBatchPolicy.isEligible(
          order('ready', 'Refilling'),
          DeliveryBatchAction.dispatch,
          role: 'staff',
          staffRole: StaffRole.rider,
        ),
        isTrue,
      );
      expect(
        DeliveryBatchPolicy.isEligible(
          order('pickup', 'Refilling', type: 'Pick-up'),
          DeliveryBatchAction.dispatch,
          role: 'staff',
          staffRole: StaffRole.rider,
        ),
        isFalse,
      );
      expect(
        DeliveryBatchPolicy.isEligible(
          order('pending', 'Pending'),
          DeliveryBatchAction.confirm,
          role: 'staff',
          staffRole: StaffRole.rider,
        ),
        isFalse,
      );
      expect(
        DeliveryBatchPolicy.isEligible(
          order('transit', 'In Transit'),
          DeliveryBatchAction.dispatch,
          role: 'admin',
          staffRole: '',
        ),
        isFalse,
      );
    });
  });

  group('delivery batch selection', () {
    test('Select All chooses only eligible orders and enforces the bound', () {
      final selection = DeliveryBatchSelection();
      final orders = [
        for (var i = 0; i < 12; i++) order('ready-$i', 'Refilling'),
        order('wrong-status', 'Pending'),
        order('pickup', 'Refilling', type: 'Pick-up'),
      ];

      selection.selectAll(
        orders,
        DeliveryBatchAction.dispatch,
        role: 'staff',
        staffRole: StaffRole.rider,
      );

      expect(selection.count, DeliveryBatchPolicy.maxOrders);
      expect(selection.contains('wrong-status'), isFalse);
      expect(selection.contains('pickup'), isFalse);
      selection.clear();
      expect(selection.count, 0);
    });

    test('reconcile removes orders made stale by realtime updates', () {
      final selection = DeliveryBatchSelection();
      selection.toggle('a', true);
      selection.toggle('b', true);

      selection.reconcile(
        [order('a', 'In Transit'), order('b', 'Refilling')],
        DeliveryBatchAction.dispatch,
        role: 'staff',
        staffRole: StaffRole.rider,
      );

      expect(selection.ids, {'b'});
    });
  });

  group('delivery batch execution', () {
    test(
      'runs valid transitions sequentially and skips mixed selections',
      () async {
        final calls = <String>[];
        var concurrent = 0;
        var maxConcurrent = 0;
        final result = await DeliveryBatchExecutor().run(
          action: DeliveryBatchAction.dispatch,
          orders: [
            order('a', 'Refilling'),
            order('ineligible', 'Pending'),
            order('pickup', 'Refilling', type: 'Pick-up'),
            order('b', 'Refilling'),
          ],
          role: 'staff',
          staffRole: StaffRole.rider,
          transition: (item, target) async {
            concurrent++;
            if (concurrent > maxConcurrent) maxConcurrent = concurrent;
            calls.add('${item.id}:$target');
            await Future<void>.delayed(Duration.zero);
            concurrent--;
          },
        );

        expect(result!.successes, ['a', 'b']);
        expect(result.skipped.keys, {'ineligible', 'pickup'});
        expect(result.failures, isEmpty);
        expect(calls, ['a:In Transit', 'b:In Transit']);
        expect(maxConcurrent, 1);
      },
    );

    test(
      'reports partial success without claiming the whole batch succeeded',
      () async {
        final result = await DeliveryBatchExecutor().run(
          action: DeliveryBatchAction.confirm,
          orders: [order('ok', 'Pending'), order('failed', 'Pending')],
          role: 'admin',
          staffRole: '',
          transition: (item, _) async {
            if (item.id == 'failed') throw StateError('stale');
          },
        );

        expect(result!.successes, ['ok']);
        expect(result.failures.keys, ['failed']);
        expect(result.fullySuccessful, isFalse);
      },
    );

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

    test('does not batch final handoff or payment/inventory transitions', () {
      final inTransit = order('delivery', 'In Transit');

      expect(OrderFlow.nextStatus(inTransit), 'Delivered');
      expect(
        DeliveryBatchPolicy.isEligible(
          inTransit,
          DeliveryBatchAction.dispatch,
          role: 'admin',
          staffRole: '',
        ),
        isFalse,
      );
      expect(DeliveryBatchAction.values.map((action) => action.targetStatus), {
        'Confirmed',
        'In Transit',
      });
    });
  });
}
