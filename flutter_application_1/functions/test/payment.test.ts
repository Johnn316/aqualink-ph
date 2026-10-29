/** Trusted staff payment reconciliation against the Firestore emulator. */
import { initializeApp, getApps } from 'firebase-admin/app';
import { getFirestore, Timestamp } from 'firebase-admin/firestore';
import { describe, it, beforeEach } from 'mocha';
import * as assert from 'assert';
import { Actor } from '../src/archive';
import {
  collectPaymentCore, parseCollectPaymentRequest, CollectPaymentRequest,
} from '../src/payment';

if (!process.env.FIRESTORE_EMULATOR_HOST) {
  throw new Error('Run under the Firestore emulator.');
}
if (getApps().length === 0) initializeApp({ projectId: 'demo-aqualink' });
const db = getFirestore();

const actor: Actor = {
  uid: 'payment-staff', name: 'Cashier One', role: 'staff', staffRole: 'Cashier',
};

async function clear() {
  for (const name of ['orders', 'paymentRequests', 'auditLog', 'config']) {
    await db.recursiveDelete(db.collection(name));
  }
}

async function seedOrder(id: string, amount: number, minutes: number,
    extra: Record<string, unknown> = {}) {
  await db.doc(`orders/${id}`).set({
    customerId: 'payment-customer', customerName: 'Pat Customer',
    amount, amountPaid: 0, paymentStatus: 'Unpaid', paymentMethod: 'Cash',
    status: 'Delivered', isHistorical: false,
    createdAt: Timestamp.fromMillis(Date.now() + minutes * 60_000),
    ...extra,
  });
}

function req(over: Partial<CollectPaymentRequest> = {}): CollectPaymentRequest {
  return parseCollectPaymentRequest({
    orderIds: ['pay-1'], paymentMethod: 'Cash', amountReceived: 100,
    expectedOutstanding: 250, cashTendered: 100,
    requestId: `pay_${Math.random().toString(36).slice(2, 14)}`,
    ...over,
  });
}

async function expectError(p: Promise<unknown>, code: string, message?: RegExp) {
  try {
    await p;
  } catch (e) {
    const err = e as { code?: string; message?: string };
    assert.strictEqual(err.code, code, err.message);
    if (message) assert.match(err.message ?? '', message);
    return;
  }
  assert.fail(`expected ${code}`);
}

describe('collectPaymentCore', () => {
  beforeEach(async () => {
    await clear();
    await db.doc('config/pricing').set({ changeCap1: 100, changeCap2: 500, changeCap3: 1000 });
    await seedOrder('pay-1', 250, 0);
  });

  it('rejects zero, negative, invalid and duplicate-order payloads', () => {
    assert.throws(() => parseCollectPaymentRequest({
      orderIds: ['pay-1'], paymentMethod: 'Cash', amountReceived: 0,
      expectedOutstanding: 250, requestId: 'valid-id-01',
    }), /between/);
    assert.throws(() => parseCollectPaymentRequest({
      orderIds: ['pay-1'], paymentMethod: 'Cash', amountReceived: -1,
      expectedOutstanding: 250, requestId: 'valid-id-02',
    }), /between/);
    assert.throws(() => parseCollectPaymentRequest({
      orderIds: ['pay-1', 'pay-1'], paymentMethod: 'Cash', amountReceived: 1,
      expectedOutstanding: 250, requestId: 'valid-id-03',
    }), /different orders/);
  });

  it('records a full payment and immutable audit evidence', async () => {
    const result = await collectPaymentCore(db, actor, req({ amountReceived: 250, cashTendered: 250 }));
    assert.strictEqual(result.remainingAfter, 0);
    const order = (await db.doc('orders/pay-1').get()).data()!;
    assert.strictEqual(order['amountPaid'], 250);
    assert.strictEqual(order['paymentStatus'], 'Paid');
    assert.strictEqual(order['payments'].length, 1);
    const logs = await db.collection('orders/pay-1/paymentLog').get();
    assert.strictEqual(logs.size, 1);
    assert.deepStrictEqual(
      [logs.docs[0].data()['settlement'], logs.docs[0].data()['remainingAfter']],
      ['Full', 0],
    );
    assert.strictEqual((await db.collection('auditLog').get()).size, 1);
  });

  it('persists a partial payment and reopens from the authoritative remainder', async () => {
    const first = await collectPaymentCore(db, actor, req());
    assert.strictEqual(first.remainingAfter, 150);
    let order = (await db.doc('orders/pay-1').get()).data()!;
    assert.deepStrictEqual([order['amountPaid'], order['paymentStatus']], [100, 'Unpaid']);
    const reopenedOutstanding = order['amount'] - order['amountPaid'];
    const second = await collectPaymentCore(db, actor, req({
      amountReceived: 150, expectedOutstanding: reopenedOutstanding,
      cashTendered: 150, requestId: 'reopen-payment-01',
    }));
    assert.strictEqual(second.remainingAfter, 0);
    order = (await db.doc('orders/pay-1').get()).data()!;
    assert.deepStrictEqual([order['amountPaid'], order['paymentStatus']], [250, 'Paid']);
  });

  it('allocates multiple orders oldest-first without over-crediting', async () => {
    await db.doc('orders/pay-1').update({ amount: 35 });
    await seedOrder('pay-2', 4350, 1);
    const result = await collectPaymentCore(db, actor, req({
      orderIds: ['pay-2', 'pay-1'], amountReceived: 2000,
      expectedOutstanding: 4385, cashTendered: 2000,
    }));
    assert.deepStrictEqual(result.allocations.map((a) =>
      [a.orderId, a.amount, a.remainingAfter]), [
      ['pay-1', 35, 0], ['pay-2', 1965, 2385],
    ]);
    assert.strictEqual(result.remainingAfter, 2385);
  });

  it('rejects overpayment and stale displayed balances without writing', async () => {
    await expectError(collectPaymentCore(db, actor, req({ amountReceived: 251, cashTendered: 251 })),
      'failed-precondition', /exceeds/);
    await db.doc('orders/pay-1').update({ amountPaid: 50 });
    await expectError(collectPaymentCore(db, actor, req()),
      'failed-precondition', /changed to ₱200.00/);
    assert.strictEqual((await db.doc('orders/pay-1').get()).data()?.['amountPaid'], 50);
  });

  it('same request retry is idempotent and creates one movement', async () => {
    const request = req({ requestId: 'same-payment-01' });
    const first = await collectPaymentCore(db, actor, request);
    const retry = await collectPaymentCore(db, actor, request);
    assert.strictEqual(first.duplicate, false);
    assert.strictEqual(retry.duplicate, true);
    const order = (await db.doc('orders/pay-1').get()).data()!;
    assert.strictEqual(order['amountPaid'], 100);
    assert.strictEqual(order['payments'].length, 1);
    assert.strictEqual((await db.collection('orders/pay-1/paymentLog').get()).size, 1);
  });

  it('concurrent settlement attempts credit only one payment', async () => {
    const results = await Promise.allSettled([
      collectPaymentCore(db, actor, req({ requestId: 'concurrent-pay-1' })),
      collectPaymentCore(db, actor, req({ requestId: 'concurrent-pay-2' })),
    ]);
    assert.strictEqual(results.filter((r) => r.status === 'fulfilled').length, 1);
    assert.strictEqual((await db.doc('orders/pay-1').get()).data()?.['amountPaid'], 100);
  });

  it('separates cash tendered/change from the amount credited', async () => {
    const result = await collectPaymentCore(db, actor, req({ cashTendered: 150 }));
    assert.strictEqual(result.amountReceived, 100);
    const log = (await db.collection('orders/pay-1/paymentLog').get()).docs[0].data();
    assert.deepStrictEqual([log['amount'], log['tenderedTotal'], log['changeGiven']], [100, 150, 50]);
    assert.strictEqual((await db.doc('orders/pay-1').get()).data()?.['amountPaid'], 100);
  });

  it('records staff-confirmed GCash method, reference and verification state', async () => {
    await collectPaymentCore(db, actor, req({
      paymentMethod: 'GCash', gcashRefNumber: '1234567890', cashTendered: undefined,
    }));
    const log = (await db.collection('orders/pay-1/paymentLog').get()).docs[0].data();
    assert.deepStrictEqual(
      [log['method'], log['referenceId'], log['verificationState']],
      ['GCash', '1234567890', 'Confirmed'],
    );
  });

  it('enforces the staff payment role', async () => {
    await expectError(collectPaymentCore(db, {
      uid: 'refiller', name: 'Refiller', role: 'staff', staffRole: 'Refiller',
    }, req()), 'permission-denied');
  });
});
