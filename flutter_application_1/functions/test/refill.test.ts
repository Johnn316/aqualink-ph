/**
 * placeRefillOrderCore against the Firestore emulator (Admin SDK).
 * Run: firebase emulators:exec --only firestore --project demo-aqualink \
 *   "node --import tsx node_modules/mocha/bin/mocha.js --timeout 20000 test/refill.test.ts"
 */
import { initializeApp, getApps } from 'firebase-admin/app';
import { getFirestore, Timestamp } from 'firebase-admin/firestore';
import { describe, it, beforeEach } from 'mocha';
import * as assert from 'assert';
import { parseRefillRequest, placeRefillOrderCore } from '../src/refill';

if (!process.env.FIRESTORE_EMULATOR_HOST) {
  throw new Error('Run under the Firestore emulator (FIRESTORE_EMULATOR_HOST unset).');
}
if (getApps().length === 0) initializeApp({ projectId: 'demo-aqualink' });
const db = getFirestore();

const UID    = 'refill-cust';
const MEMBER = 'refill-member';
const OTHER  = 'refill-other';
const HID    = 'refill-hh';

async function clear() {
  for (const c of ['orders', 'gallons', 'customers', 'households', 'orderRequests', 'config']) {
    const snap = await db.collection(c).get();
    await Promise.all(snap.docs.map((d) => d.ref.delete()));
  }
}

function req(over: Record<string, unknown> = {}) {
  return parseRefillRequest({
    gallonIds: ['gal-1'], orderType: 'Delivery', paymentMethod: 'Cash',
    address: '1 Test St', notes: '', gcashRefNumber: '', cashTendered: 100,
    clientRequestId: `crid-${Math.random().toString(36).slice(2, 12)}`,
    ...over,
  });
}

async function expectError(p: Promise<unknown>, code: string, re?: RegExp) {
  try {
    await p;
  } catch (e) {
    const err = e as { code?: string; message?: string };
    assert.strictEqual(err.code, code, `expected ${code}, got ${err.code}: ${err.message}`);
    if (re) assert.match(err.message ?? '', re);
    return;
  }
  assert.fail(`expected ${code} error`);
}

describe('placeRefillOrderCore', () => {
  beforeEach(async () => {
    await clear();
    await db.doc('config/pricing').set({ refillPrice: 35, newGallonPrice: 250 });
    await db.doc(`customers/${UID}`).set({
      fullName: 'John Mark Albino', contact: '+639170000001',
      householdId: HID, householdRole: 'owner' });
    await db.doc(`customers/${MEMBER}`).set({
      fullName: 'Kenzo Austria', contact: '+639170000002',
      householdId: HID, householdRole: 'member' });
    await db.doc(`customers/${OTHER}`).set({ fullName: 'Other', contact: '+639170000003' });
    await db.doc(`households/${HID}`).set({
      name: 'Albino House', ownerUid: UID, memberUids: [UID, MEMBER] });
    await db.doc('gallons/gal-1').set({
      gallonCode: 'GAL-ABC123-01', customerId: UID, householdId: HID, status: 'In Use' });
    await db.doc('gallons/gal-other').set({
      gallonCode: 'GAL-ZZZ999-01', customerId: OTHER, status: 'In Use' });
  });

  it('stores the real gallon id + code, quantity, price, householdId and locks the gallon', async () => {
    const { orderId } = await placeRefillOrderCore(db, UID, req());
    const o = (await db.doc(`orders/${orderId}`).get()).data()!;
    assert.deepStrictEqual(o['gallonIds'], ['gal-1']);
    assert.deepStrictEqual(o['gallonCodes'], ['GAL-ABC123-01']);
    assert.strictEqual(o['quantity'], 1);
    assert.strictEqual(o['amount'], 35);
    assert.strictEqual(o['householdId'], HID);
    assert.strictEqual(o['status'], 'Pending');
    assert.strictEqual(o['orderCategory'], 'Refill');
    const g = (await db.doc('gallons/gal-1').get()).data()!;
    assert.strictEqual(g['activeOrderId'], orderId);
    assert.strictEqual(g['location'], 'With customer');
  });

  it('same clientRequestId twice → exactly one order', async () => {
    const r = req({ clientRequestId: 'same-request-001' });
    const a = await placeRefillOrderCore(db, UID, r);
    const b = await placeRefillOrderCore(db, UID, r);
    assert.strictEqual(b.orderId, a.orderId);
    assert.strictEqual(b.duplicate, true);
    const all = await db.collection('orders').get();
    assert.strictEqual(all.size, 1);
  });

  it('same clientRequestId fired concurrently (double tap) → one order', async () => {
    const r = req({ clientRequestId: 'double-tap-0001' });
    const results = await Promise.allSettled([
      placeRefillOrderCore(db, UID, r), placeRefillOrderCore(db, UID, r),
    ]);
    const ok = results.filter((x) => x.status === 'fulfilled') as
      PromiseFulfilledResult<{ orderId: string }>[];
    assert.ok(ok.length >= 1);
    assert.ok(ok.every((x) => x.value.orderId === ok[0].value.orderId));
    assert.strictEqual((await db.collection('orders').get()).size, 1);
  });

  it('two simultaneous orders for the same gallon → exactly one succeeds', async () => {
    const results = await Promise.allSettled([
      placeRefillOrderCore(db, UID, req()),
      placeRefillOrderCore(db, MEMBER, req()),
    ]);
    const ok   = results.filter((x) => x.status === 'fulfilled');
    const fail = results.filter((x) => x.status === 'rejected') as PromiseRejectedResult[];
    assert.strictEqual(ok.length, 1, 'exactly one order must be created');
    assert.strictEqual(fail.length, 1);
    assert.strictEqual((fail[0].reason as { code?: string }).code, 'failed-precondition');
    assert.strictEqual((await db.collection('orders').get()).size, 1);
  });

  it('gallon held by an in-progress order → "GAL-… is already in order ORD-…"', async () => {
    const { orderId } = await placeRefillOrderCore(db, UID, req());
    for (const status of ['Confirmed', 'Refilling', 'In Transit']) {
      await db.doc(`orders/${orderId}`).update({ status });
      await expectError(placeRefillOrderCore(db, UID, req()), 'failed-precondition',
        new RegExp(`GAL-ABC123-01 is already in order ORD-${orderId.slice(0, 6).toUpperCase()}`));
    }
  });

  it('stale lock (order Delivered or deleted) does not block a new order', async () => {
    const { orderId } = await placeRefillOrderCore(db, UID, req());
    await db.doc(`orders/${orderId}`).update({ status: 'Delivered' });
    const second = await placeRefillOrderCore(db, UID, req());
    await db.doc(`orders/${second.orderId}`).delete();
    await placeRefillOrderCore(db, UID, req());
    assert.strictEqual((await db.collection('orders').get()).size, 2);
  });

  it('household member may order a household gallon; outsiders may not', async () => {
    await placeRefillOrderCore(db, MEMBER, req());
    await expectError(placeRefillOrderCore(db, UID, req({ gallonIds: ['gal-other'] })),
      'permission-denied', /GAL-ZZZ999-01 is not one of your gallons/);
  });

  it('credit limit: blocks only when enabled and at the limit', async () => {
    await db.doc(`households/${HID}`).update({ unpaidCount: 2, unpaidBalance: 70 });
    await db.doc('config/credit').set({ enabled: false, maxUnpaidOrders: 2 });
    const a = await placeRefillOrderCore(db, UID, req());
    await db.doc(`orders/${a.orderId}`).update({ status: 'Delivered' });
    await db.doc('config/credit').set({ enabled: true, maxUnpaidOrders: 2, maxUnpaidAmount: 500 });
    await expectError(placeRefillOrderCore(db, UID, req()), 'failed-precondition', /unpaid/);
  });

  it('rejects bad payloads (count, duplicates, address, directions, GCash ref)', () => {
    assert.throws(() => req({ gallonIds: [] }));
    assert.throws(() => req({ gallonIds: ['a', 'a'] }));
    assert.throws(() => req({ gallonIds: Array.from({ length: 11 }, (_, i) => `g${i}`) }));
    assert.throws(() => req({ paymentMethod: 'GCash', gcashRefNumber: '12' }));
    assert.throws(() => req({ clientRequestId: 'x' }));
    assert.throws(() => req({ address: '' }), /delivery address/);
    assert.throws(() => req({ landmark: 'x'.repeat(101) }), /100 characters/);
    assert.doesNotThrow(() => req({ landmark: 'x'.repeat(100) }));
  });

  it('price comes from config/pricing × gallon count', async () => {
    await db.doc('config/pricing').set({ refillPrice: 40 });
    await db.doc('gallons/gal-2').set({ gallonCode: 'GAL-ABC123-02', customerId: UID });
    const { orderId } = await placeRefillOrderCore(db, UID, req({ gallonIds: ['gal-1', 'gal-2'] }));
    const o = (await db.doc(`orders/${orderId}`).get()).data()!;
    assert.strictEqual(o['quantity'], 2);
    assert.strictEqual(o['amount'], 80);
    assert.ok(o['createdAt'] instanceof Timestamp);
  });

  it('Cash + Delivery requires "How much will you pay with"; Pick-up / GCash do not', () => {
    assert.throws(() => req({ cashTendered: undefined }), /how much you will pay/);
    assert.doesNotThrow(() => req({ cashTendered: undefined, orderType: 'Pick-up' }));
    assert.doesNotThrow(() => req({ cashTendered: undefined, paymentMethod: 'GCash', gcashRefNumber: '1234567890', amountSent: 35 }));
  });

  it('cash tendered must be ≥ total and ≤ total + change cap', async () => {
    // ₱35 order → changeCap1 default ₱100 → max tender ₱135
    await expectError(placeRefillOrderCore(db, UID, req({ cashTendered: 20 })),
      'invalid-argument', /less than the total/);
    await expectError(placeRefillOrderCore(db, UID, req({ cashTendered: 136 })),
      'invalid-argument', /too large/);
    const { orderId } = await placeRefillOrderCore(db, UID, req({ cashTendered: 35 }));
    const o = (await db.doc(`orders/${orderId}`).get()).data()!;
    assert.strictEqual(o['cashTendered'], 35);
    assert.strictEqual(o['change'], 0);
  });

  it('GCash requires "Amount sent"; overpayment flagged with changeDue', async () => {
    const g = (over: Record<string, unknown>) =>
      req({ paymentMethod: 'GCash', gcashRefNumber: '1234567890', cashTendered: undefined, ...over });
    assert.throws(() => g({}), /amount you sent/);
    await expectError(placeRefillOrderCore(db, UID, g({ amountSent: 30 })), 'invalid-argument', /less than the total/);
    await expectError(placeRefillOrderCore(db, UID, g({ amountSent: 136 })), 'invalid-argument', /more than we can give back/);
    const { orderId: exact } = await placeRefillOrderCore(db, UID, g({ amountSent: 35 }));
    const e = (await db.doc(`orders/${exact}`).get()).data()!;
    assert.strictEqual(e['amountSent'], 35);
    assert.strictEqual(e['overpaid'], undefined);
    assert.strictEqual(e['cashTendered'], undefined);
    await db.doc(`orders/${exact}`).update({ status: 'Cancelled' });
    const { orderId: over } = await placeRefillOrderCore(db, UID, g({ amountSent: 50 }));
    const o = (await db.doc(`orders/${over}`).get()).data()!;
    assert.strictEqual(o['overpaid'], true);
    assert.strictEqual(o['changeDue'], 15);
  });
});
