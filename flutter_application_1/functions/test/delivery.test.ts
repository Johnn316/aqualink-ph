/** Trusted individual final-delivery transaction against the Firestore emulator. */
import { initializeApp, getApps } from 'firebase-admin/app';
import { FieldValue, getFirestore, Timestamp } from 'firebase-admin/firestore';
import { describe, it, beforeEach } from 'mocha';
import * as assert from 'assert';
import {
  FinalizeDeliveryRequest,
  finalizeDeliveryCore,
} from '../src/delivery';

if (!process.env.FIRESTORE_EMULATOR_HOST) throw new Error('Run under the Firestore emulator.');
if (getApps().length === 0) initializeApp({ projectId: 'demo-aqualink' });
const db = getFirestore();

const ORDER = 'delivery-order-abcdef';
const STAFF = 'delivery-staff';

async function clear() {
  for (const name of [
    'orders', 'gallons', 'gallonCodeRegistry', 'users', 'auditLog', 'inventory',
  ]) {
    await db.recursiveDelete(db.collection(name));
  }
}

async function seed(extraOrder: Record<string, unknown> = {}) {
  const now = Timestamp.now();
  await Promise.all([
    db.doc(`users/${STAFF}`).set({
      role: 'staff', staffRole: 'Staff (all)', active: true, name: 'Sam Staff',
      activeSessionId: 'staff-session',
    }),
    db.doc('users/delivery-rider').set({
      role: 'staff', staffRole: 'Rider', active: true, name: 'Ria Rider',
      activeSessionId: 'rider-session',
    }),
    db.doc('users/delivery-admin').set({
      role: 'admin', active: true, name: 'Ada Admin', activeSessionId: 'admin-session',
    }),
    db.doc('users/delivery-cashier').set({
      role: 'staff', staffRole: 'Cashier', active: true, name: 'Casey Cashier',
      activeSessionId: 'cashier-session',
    }),
    db.doc('users/delivery-refiller').set({
      role: 'staff', staffRole: 'Refiller', active: true, name: 'Rex Refiller',
      activeSessionId: 'refiller-session',
    }),
    db.doc('users/delivery-customer').set({
      role: 'customer', active: true, name: 'Customer', activeSessionId: 'customer-session',
    }),
    db.doc('gallons/delivery-g1').set({
      gallonCode: 'GAL-DEL001-01', qrCode: 'AQUALINK:GAL-DEL001-01:customer-1',
      customerId: 'customer-1', householdId: 'house-1', activeOrderId: ORDER,
      status: 'In Transit', condition: 'Good', location: 'Out for delivery', fillCount: 4,
    }),
    db.doc('gallons/delivery-g2').set({
      gallonCode: 'GAL-DEL001-02', qrCode: 'AQUALINK:GAL-DEL001-02:customer-2',
      customerId: 'customer-2', householdId: 'house-1', activeOrderId: ORDER,
      status: 'In Transit', condition: 'Good', location: 'Out for delivery', fillCount: 2,
    }),
    db.doc(`orders/${ORDER}`).set({
      customerId: 'customer-1', customerName: 'Delivery Customer', householdId: 'house-1',
      orderCategory: 'Refill', type: 'Delivery', status: 'In Transit',
      quantity: 2, gallonIds: ['delivery-g1', 'delivery-g2'],
      gallonCodes: ['GAL-DEL001-01', 'GAL-DEL001-02'],
      paymentStatus: 'Paid', paymentMethod: 'Cash', amount: 70, amountPaid: 0,
      isHistorical: false, createdAt: now, updatedAt: now,
      ...extraOrder,
    }),
    db.doc('inventory/inv-5gal').set({
      name: '5-Gallon Container', total: 20, available: 12, outInUse: 8,
    }),
  ]);
}

function request(
  overrides: Partial<FinalizeDeliveryRequest> = {},
): FinalizeDeliveryRequest {
  return {
    orderId: ORDER,
    requestId: 'delivery_request_0001',
    sessionId: 'staff-session',
    expectedStatus: 'In Transit',
    handoffConfirmed: true,
    paymentDecision: 'already-paid',
    expectedPaymentStatus: 'Paid',
    expectedAmountPaid: 0,
    expectedBalanceDue: 0,
    ...overrides,
  };
}

async function expectError(promise: Promise<unknown>, code: string, message?: RegExp) {
  try {
    await promise;
  } catch (error) {
    const value = error as { code?: string; message?: string };
    assert.strictEqual(value.code, code, value.message);
    if (message) assert.match(value.message ?? '', message);
    return;
  }
  assert.fail(`Expected ${code}`);
}

describe('trusted final delivery core', () => {
  beforeEach(async () => {
    await clear();
    await seed();
  });

  it('atomically finalizes a paid Refill and exact replay changes nothing', async () => {
    const first = await finalizeDeliveryCore(db, STAFF, request());
    const retry = await finalizeDeliveryCore(db, STAFF, request());
    assert.strictEqual(first.duplicate, false);
    assert.strictEqual(retry.duplicate, true);
    assert.deepStrictEqual(retry.finalizedGallonIds, ['delivery-g1', 'delivery-g2']);

    const order = (await db.doc(`orders/${ORDER}`).get()).data() ?? {};
    assert.strictEqual(order['status'], 'Delivered');
    assert.strictEqual(order['statusHistory']['Delivered_by'], 'Sam Staff');
    assert.strictEqual(order['deliveryFinalization']['requestId'], 'delivery_request_0001');
    const [g1, g2] = await Promise.all([
      db.doc('gallons/delivery-g1').get(), db.doc('gallons/delivery-g2').get(),
    ]);
    assert.strictEqual(g1.data()?.['fillCount'], 5);
    assert.strictEqual(g2.data()?.['fillCount'], 3);
    assert.strictEqual(g1.data()?.['activeOrderId'], undefined);
    assert.strictEqual(g2.data()?.['location'], 'With customer');
    assert.strictEqual((await db.collection(`orders/${ORDER}/paymentLog`).get()).size, 0);
    assert.strictEqual((await db.collection('auditLog').get()).size, 1);
  });

  it('rejects request-ID replay with changed payment details', async () => {
    await finalizeDeliveryCore(db, STAFF, request());
    await expectError(finalizeDeliveryCore(db, STAFF, request({
      duplicateGcashAcknowledged: true,
    })), 'already-exists', /different delivery details/i);
  });

  it('allows Admin, Staff All and Rider but rejects other roles and inactive users', async () => {
    await finalizeDeliveryCore(db, 'delivery-admin', request({
      requestId: 'delivery_admin_0001', sessionId: 'admin-session',
    }));
    await clear(); await seed();
    await finalizeDeliveryCore(db, 'delivery-rider', request({
      requestId: 'delivery_rider_0001', sessionId: 'rider-session',
    }));
    for (const [uid, sessionId] of [
      ['delivery-cashier', 'cashier-session'],
      ['delivery-refiller', 'refiller-session'],
      ['delivery-customer', 'customer-session'],
    ]) {
      await clear(); await seed();
      await expectError(finalizeDeliveryCore(db, uid, request({ sessionId })), 'permission-denied');
    }
    await db.doc(`users/${STAFF}`).update({ active: false });
    await expectError(finalizeDeliveryCore(db, STAFF, request()), 'permission-denied');
  });

  it('validates the current active session inside the transaction', async () => {
    await db.doc(`users/${STAFF}`).update({ activeSessionId: FieldValue.delete() });
    await expectError(finalizeDeliveryCore(db, STAFF, request()), 'unauthenticated');
    await db.doc(`users/${STAFF}`).update({ activeSessionId: 'current-session' });
    await expectError(finalizeDeliveryCore(db, STAFF, request({ sessionId: 'stale-session' })),
      'unauthenticated');
    await finalizeDeliveryCore(db, STAFF, request({ sessionId: 'current-session' }));
  });

  it('requires explicit handoff, exact source status and active Delivery records', async () => {
    await expectError(finalizeDeliveryCore(db, STAFF, {
      ...request(), handoffConfirmed: false,
    }), 'failed-precondition', /handoff/i);
    await db.doc(`orders/${ORDER}`).update({ status: 'Refilling' });
    await expectError(finalizeDeliveryCore(db, STAFF, request()),
      'failed-precondition', /must be In Transit/i);
    await db.doc(`orders/${ORDER}`).update({ status: 'In Transit', isHistorical: true });
    await expectError(finalizeDeliveryCore(db, STAFF, request()),
      'failed-precondition', /active Delivery/i);
  });

  it('collects a fresh Cash balance without inventing a payments movement', async () => {
    await db.doc(`orders/${ORDER}`).update({ paymentStatus: 'Unpaid', amountPaid: 0 });
    const result = await finalizeDeliveryCore(db, STAFF, request({
      paymentDecision: 'collect-remaining', expectedPaymentStatus: 'Unpaid',
      expectedAmountPaid: 0, expectedBalanceDue: 70, paymentMethod: 'Cash',
    }));
    assert.strictEqual(result.amountCollected, 70);
    const order = (await db.doc(`orders/${ORDER}`).get()).data() ?? {};
    assert.strictEqual(order['paymentStatus'], 'Paid');
    assert.strictEqual(order['amountPaid'], 70);
    assert.strictEqual(order['payments'], undefined);
    const logs = await db.collection(`orders/${ORDER}/paymentLog`).get();
    assert.strictEqual(logs.size, 1);
    assert.strictEqual(logs.docs[0].data()['amount'], 70);
  });

  it('collects only the remaining balance after a partial payment', async () => {
    await db.doc(`orders/${ORDER}`).update({
      paymentStatus: 'Unpaid', amountPaid: 20,
      payments: [{ amount: 20, method: 'Cash', kind: 'payment', at: Timestamp.now() }],
    });
    const result = await finalizeDeliveryCore(db, STAFF, request({
      paymentDecision: 'collect-remaining', expectedPaymentStatus: 'Unpaid',
      expectedAmountPaid: 20, expectedBalanceDue: 50, paymentMethod: 'Cash',
    }));
    assert.strictEqual(result.amountCollected, 50);
    const payments = ((await db.doc(`orders/${ORDER}`).get()).data()?.['payments'] ?? []) as
      Array<Record<string, unknown>>;
    assert.deepStrictEqual(payments.map((p) => p['amount']), [20, 50]);
  });

  it('keeps an unpaid or partially paid balance without changing existing debt evidence', async () => {
    const prior = [{ amount: 20, method: 'Cash', kind: 'payment', at: Timestamp.now() }];
    await db.doc(`orders/${ORDER}`).update({
      paymentStatus: 'Unpaid', amountPaid: 20, payments: prior,
    });
    const result = await finalizeDeliveryCore(db, STAFF, request({
      paymentDecision: 'keep-pending', expectedPaymentStatus: 'Unpaid',
      expectedAmountPaid: 20, expectedBalanceDue: 50,
    }));
    assert.strictEqual(result.balanceDue, 50);
    const order = (await db.doc(`orders/${ORDER}`).get()).data() ?? {};
    assert.strictEqual(order['paymentStatus'], 'Unpaid');
    assert.strictEqual(order['amountPaid'], 20);
    assert.strictEqual(order['payments'].length, 1);
    const log = (await db.collection(`orders/${ORDER}/paymentLog`).get()).docs[0].data();
    assert.strictEqual(log['status'], 'PendingAcknowledged');
  });

  it('preserves the current keep-pending behavior when credit configuration is enabled', async () => {
    await db.doc('config/credit').set({
      enabled: true, maxUnpaidOrders: 0, maxUnpaidAmount: 0,
    });
    await db.doc(`orders/${ORDER}`).update({ paymentStatus: 'Unpaid', amountPaid: 0 });
    const result = await finalizeDeliveryCore(db, STAFF, request({
      paymentDecision: 'keep-pending', expectedPaymentStatus: 'Unpaid',
      expectedAmountPaid: 0, expectedBalanceDue: 70,
    }));
    assert.strictEqual(result.balanceDue, 70);
  });

  it('revalidates the reviewed payment snapshot', async () => {
    await db.doc(`orders/${ORDER}`).update({ paymentStatus: 'Unpaid', amountPaid: 25 });
    await expectError(finalizeDeliveryCore(db, STAFF, request({
      paymentDecision: 'keep-pending', expectedPaymentStatus: 'Unpaid',
      expectedAmountPaid: 0, expectedBalanceDue: 70,
    })), 'failed-precondition', /Payment changed/i);
    assert.strictEqual((await db.doc(`orders/${ORDER}`).get()).data()?.['status'], 'In Transit');
  });

  it('applies the existing GCash duplicate-reference acknowledgement policy', async () => {
    await db.doc(`orders/${ORDER}`).update({
      paymentStatus: 'Unpaid', amountPaid: 0, paymentMethod: 'GCash',
    });
    await db.doc('orders/other-gcash-order').set({ gcashRefNumber: '1234567890' });
    const gcash = request({
      paymentDecision: 'collect-remaining', expectedPaymentStatus: 'Unpaid',
      expectedAmountPaid: 0, expectedBalanceDue: 70,
      paymentMethod: 'GCash', gcashRefNumber: '1234567890',
    });
    await expectError(finalizeDeliveryCore(db, STAFF, gcash), 'already-exists', /already used/i);
    await finalizeDeliveryCore(db, STAFF, {
      ...gcash, duplicateGcashAcknowledged: true, requestId: 'delivery_gcash_override',
    });
  });

  it('requires GCash overpayment confirmation and change handoff', async () => {
    await db.doc(`orders/${ORDER}`).update({
      paymentMethod: 'GCash', paymentStatus: 'Paid', amountPaid: 70,
      overpaid: true, changeDue: 30, overpaymentStatus: 'Confirmed',
    });
    await expectError(finalizeDeliveryCore(db, STAFF, request({
      expectedAmountPaid: 70,
    })), 'failed-precondition', /give the change/i);
    await db.doc(`orders/${ORDER}`).update({ overpaymentStatus: 'Change given' });
    await finalizeDeliveryCore(db, STAFF, request({ expectedAmountPaid: 70 }));
  });

  it('rejects missing, wrong-owner, conflicting, damaged and unlocked Refill gallons', async () => {
    const cases: Array<[string, Record<string, unknown>, RegExp]> = [
      ['missing', {}, /no longer exists/i],
      ['wrong-owner', { customerId: 'stranger', householdId: 'other' }, /does not belong/i],
      ['damaged', { condition: 'Damaged' }, /damaged or voided/i],
      ['unlocked', { activeOrderId: 'another-order' }, /not locked/i],
    ];
    for (const [label, patch, message] of cases) {
      await clear(); await seed();
      if (label === 'missing') await db.doc('gallons/delivery-g1').delete();
      else await db.doc('gallons/delivery-g1').update(patch);
      await expectError(finalizeDeliveryCore(db, STAFF, request()),
        label === 'missing' ? 'not-found' : 'failed-precondition', message);
      assert.strictEqual((await db.doc(`orders/${ORDER}`).get()).data()?.['status'], 'In Transit');
    }
    await clear(); await seed({ gallonConflict: true });
    await expectError(finalizeDeliveryCore(db, STAFF, request()),
      'failed-precondition', /conflict/i);
  });

  it('rejects malformed and duplicated Refill gallon linkage', async () => {
    await db.doc(`orders/${ORDER}`).update({ gallonIds: ['delivery-g1', 'delivery-g1'] });
    await expectError(finalizeDeliveryCore(db, STAFF, request()),
      'failed-precondition', /invalid or duplicated/i);
    await db.doc(`orders/${ORDER}`).update({ quantity: 3, gallonIds: ['delivery-g1'] });
    await expectError(finalizeDeliveryCore(db, STAFF, request()),
      'failed-precondition', /do not match/i);
  });

  it('registers deterministic New Gallons exactly once without changing inventory', async () => {
    await db.doc(`orders/${ORDER}`).update({
      orderCategory: 'New Gallon', gallonIds: [], gallonCodes: [], quantity: 2,
    });
    const before = (await db.doc('inventory/inv-5gal').get()).data();
    const result = await finalizeDeliveryCore(db, STAFF, request());
    const retry = await finalizeDeliveryCore(db, STAFF, request());
    assert.strictEqual(retry.duplicate, true);
    assert.deepStrictEqual(result.finalizedGallonIds, [
      `delivery_${ORDER}_01`, `delivery_${ORDER}_02`,
    ]);
    const gallons = await db.collection('gallons').where('registeredFrom', '==', ORDER).get();
    assert.strictEqual(gallons.size, 2);
    assert.deepStrictEqual(gallons.docs.map((d) => d.data()['gallonCode']).sort(),
      ['GAL-DELIVE-01', 'GAL-DELIVE-02']);
    assert.deepStrictEqual((await db.doc('inventory/inv-5gal').get()).data(), before);
  });

  it('rejects deterministic ID or visible gallon-code collisions without overwriting', async () => {
    await db.doc(`orders/${ORDER}`).update({
      orderCategory: 'New Gallon', gallonIds: [], quantity: 1,
    });
    await db.doc('gallons/existing-code').set({
      gallonCode: 'GAL-DELIVE-01', customerId: 'another-customer',
    });
    await expectError(finalizeDeliveryCore(db, STAFF, request()),
      'already-exists', /code is already registered/i);
    assert.strictEqual((await db.doc('gallons/existing-code').get()).data()?.['customerId'],
      'another-customer');
  });

  it('serializes visible-code reservations across different concurrent orders', async () => {
    const otherOrder = 'delivery-order-other';
    const firstOrder = (await db.doc(`orders/${ORDER}`).get()).data() ?? {};
    await Promise.all([
      db.doc(`orders/${ORDER}`).update({
        orderCategory: 'New Gallon', gallonIds: [], gallonCodes: [], quantity: 1,
      }),
      db.doc(`orders/${otherOrder}`).set({
        ...firstOrder,
        orderCategory: 'New Gallon', gallonIds: [], gallonCodes: [], quantity: 1,
      }),
    ]);

    const results = await Promise.allSettled([
      finalizeDeliveryCore(db, STAFF, request({
        orderId: ORDER, requestId: 'delivery_code_race_one',
      })),
      finalizeDeliveryCore(db, STAFF, request({
        orderId: otherOrder, requestId: 'delivery_code_race_two',
      })),
    ]);

    assert.strictEqual(results.filter((result) => result.status === 'fulfilled').length, 1);
    assert.strictEqual(results.filter((result) => result.status === 'rejected').length, 1);
    const codeGallons = await db.collection('gallons')
      .where('gallonCode', '==', 'GAL-DELIVE-01').get();
    assert.strictEqual(codeGallons.size, 1);
    const reservation = await db.doc('gallonCodeRegistry/GAL-DELIVE-01').get();
    assert.strictEqual(reservation.exists, true);
    assert.strictEqual(reservation.data()?.['gallonId'], codeGallons.docs[0].id);
  });

  it('allows only one of two concurrent Staff completion requests', async () => {
    const results = await Promise.allSettled([
      finalizeDeliveryCore(db, STAFF, request({ requestId: 'delivery_concurrent_one' })),
      finalizeDeliveryCore(db, 'delivery-rider', request({
        requestId: 'delivery_concurrent_two', sessionId: 'rider-session',
      })),
    ]);
    assert.strictEqual(results.filter((r) => r.status === 'fulfilled').length, 1);
    assert.strictEqual(results.filter((r) => r.status === 'rejected').length, 1);
    assert.strictEqual((await db.doc('gallons/delivery-g1').get()).data()?.['fillCount'], 5);
    assert.strictEqual((await db.collection('auditLog').get()).size, 1);
  });

});
