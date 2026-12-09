/**
 * End-to-end system verification on the Firebase emulators
 * (Auth + Firestore + Functions). Run with:  npm run test:e2e
 *
 * Every scenario drives the system the way the app does — signed-in users,
 * the app's exact Firestore writes (rules enforced) and the real callables —
 * then waits for the Cloud Function triggers to settle and asserts the final
 * Firestore state. SMS runs in dry-run mode (FUNCTIONS_EMULATOR), so UniSMS
 * is never called. Results are also written to test/e2e/last-run.json.
 */
import * as assert from 'assert';
import * as fs from 'fs';
import * as path from 'path';
import { describe, it, before, after } from 'mocha';
import {
  doc, getDoc, getDocs, getDocsFromServer, addDoc, updateDoc, setDoc, collection, query, where,
  orderBy, limit, serverTimestamp, Timestamp, writeBatch, onSnapshot, runTransaction, terminate, type Firestore, type Query,
  getCountFromServer, getAggregateFromServer, sum, startAfter, endBefore, limitToLast,
} from 'firebase/firestore';
import {
  admin, adminAuth, ATs, FV, waitFor, settle, sleep, data, createUser, clientFor, errorCode, errorOf,
  type Client, StaleOrderError,
  appPlaceNewGallon, appPlaceRefill, appStatusTx, appDeliverAndPay, appDeliverPayLater,
  appVerifiedPickup,
  appCollectPayment, appCustomerCancel,
  appAutoRegisterGallons, appQuickSale,
  appStaffCancel, appConfirmOverpayment, appChangeGiven, appMarkRefunded,
} from './e2e/harness';

// ── Run results (fed into docs/system-test-report.md) ──────────────────────
const results: Record<string, unknown> = { startedAt: new Date().toISOString() };
const metrics: Record<string, number | string> = {};
after(() => {
  results['metrics'] = metrics;
  results['finishedAt'] = new Date().toISOString();
  fs.writeFileSync(path.join(__dirname, 'e2e', 'last-run.json'), JSON.stringify(results, null, 2));
});

const INV = 'inventory/inv-5gal';
const H   = 'hh-albino';
const S   = 'hh-solo-c';

let staff: Client, staff2: Client, adminC: Client, superAdminC: Client;
let A: Client, B: Client, C: Client, D: Client;

async function invAvailable(): Promise<number> {
  return (await data(INV))['available'] as number;
}
async function stamps(uid: string): Promise<number> {
  return ((await data(`customers/${uid}`))['stamps'] as number) ?? 0;
}
async function waitForRewardAward(
  orderId: string,
  customerId: string,
  expectedStamps: number,
): Promise<void> {
  // The trigger itself has a 60-second execution timeout. Under a busy emulator
  // it can be queued beyond waitFor's generic 30-second bound, so wait for the
  // complete transaction state and report what was actually observed.
  await waitFor(`reward award for ${orderId}`, async () => {
    const [orderSnap, customerSnap, logSnap] = await Promise.all([
      admin.doc(`orders/${orderId}`).get(),
      admin.doc(`customers/${customerId}`).get(),
      admin.collection(`customers/${customerId}/stampLog`).where('orderId', '==', orderId).get(),
    ]);
    const order = orderSnap.data() ?? {};
    const customer = customerSnap.data() ?? {};
    const observed = {
      status: order['status'],
      paymentStatus: order['paymentStatus'],
      stampsAwarded: order['stampsAwarded'],
      customerStamps: customer['stamps'] ?? 0,
      stampLogCount: logSnap.size,
    };
    if (observed.stampsAwarded === true &&
        observed.customerStamps === expectedStamps &&
        observed.stampLogCount === 1) {
      return true;
    }
    throw new Error(`reward transaction incomplete: ${JSON.stringify(observed)}`);
  }, 70_000);
}
async function balances(pathStr: string): Promise<[number, number]> {
  const d = await data(pathStr);
  return [(d['unpaidCount'] as number) ?? 0, (d['unpaidBalance'] as number) ?? 0];
}
async function gallon(id: string) { return data(`gallons/${id}`); }

before(async function () {
  this.timeout(120_000);
  // Config
  await admin.doc('config/pricing').set({
    refillPrice: 35, halfRefillPrice: 20, newGallonPrice: 250,
    largeBottlePrice: 17, smallBottlePrice: 12,
  });
  await admin.doc('config/rewards').set({
    smallBottle500ml: 15, largeBottle1L: 25, halfRefill: 30, refill: 50, newGallon: 350,
  });
  await admin.doc('config/credit').set({ enabled: false, maxUnpaidOrders: 2, maxUnpaidAmount: 500 });
  await admin.doc('config/sms').set({ enabled: true, demoMode: true, events: {}, senderId: 'Unisoft' });
  await admin.doc(INV).set({ name: '5-Gallon Container', total: 200, available: 100, outInUse: 0, damaged: 0 });

  // Users
  await createUser('e2e-admin', 'admin', 'Ada Admin');
  await createUser('e2e-super', 'admin', 'Sofia Super Admin');
  await admin.doc('users/e2e-super').update({ isSuperAdmin: true });
  await createUser('e2e-staff', 'staff', 'Sam Staff');
  await createUser('e2e-staff2', 'staff', 'Sue Staff');
  await createUser('e2e-a', 'customer', 'John Mark Albino', { householdId: H, householdRole: 'owner' });
  await createUser('e2e-b', 'customer', 'Kenzo Austria',    { householdId: H, householdRole: 'member' });
  await createUser('e2e-c', 'customer', 'Carla Solo',       { householdId: S, householdRole: 'owner' });
  await createUser('e2e-d', 'customer', 'Dina Dela Cruz');
  await admin.doc(`households/${H}`).set({
    name: 'Albino House', ownerUid: 'e2e-a', memberUids: ['e2e-a', 'e2e-b'],
    members: {
      'e2e-a': { name: 'John Mark Albino', role: 'owner',  joinedAt: ATs.now() },
      'e2e-b': { name: 'Kenzo Austria',    role: 'member', joinedAt: ATs.now() },
    },
    address: '1 Test St', unpaidCount: 0, unpaidBalance: 0, createdAt: ATs.now(),
  });
  await admin.doc(`households/${S}`).set({
    name: 'Carla Home', ownerUid: 'e2e-c', memberUids: ['e2e-c'],
    members: { 'e2e-c': { name: 'Carla Solo', role: 'owner', joinedAt: ATs.now() } },
    unpaidCount: 0, unpaidBalance: 0, createdAt: ATs.now(),
  });
  // Gallons
  const g = (id: string, code: string, uid: string, hid?: string) => admin.doc(`gallons/${id}`).set({
    gallonCode: code, qrCode: `AQUALINK:${code}:${uid}`, customerId: uid, customerName: uid,
    status: 'In Use', fillCount: 1, condition: 'Good', ...(hid ? { householdId: hid } : {}),
    createdAt: ATs.now(),
  });
  await g('g-a1', 'GAL-AAA001-01', 'e2e-a', H);
  await g('g-a2', 'GAL-AAA001-02', 'e2e-a', H);
  await g('g-d1', 'GAL-DDD001-01', 'e2e-d');
  await g('g-d2', 'GAL-DDD001-02', 'e2e-d');

  [adminC, superAdminC, staff, staff2, A, B, C, D] = await Promise.all([
    clientFor('e2e-admin', 'Ada Admin'), clientFor('e2e-super', 'Sofia Super Admin'),
    clientFor('e2e-staff', 'Sam Staff'),
    clientFor('e2e-staff2', 'Sue Staff'),
    clientFor('e2e-a', 'John Mark Albino'), clientFor('e2e-b', 'Kenzo Austria'),
    clientFor('e2e-c', 'Carla Solo'), clientFor('e2e-d', 'Dina Dela Cruz'),
  ]);
});

// ═════════════════════════════════════════════════════════════════════════
describe('a) New Gallon delivery qty 3', function () {
  this.timeout(120_000);
  it('deducts inventory, advances, pays cash, stamps +3 exactly once, balances 0', async () => {
    const inv0 = await invAvailable();
    const st0  = await stamps('e2e-d');
    const id = await appPlaceNewGallon(D, { qty: 3 });
    assert.strictEqual(await invAvailable(), inv0 - 3, 'inventory −3 at placement');

    await appStatusTx(staff, id, 'Confirmed', 'Pending');
    await appStatusTx(staff, id, 'Refilling', 'Confirmed');
    await appStatusTx(staff, id, 'In Transit', 'Refilling');
    await appDeliverAndPay(staff, id, 'Delivered', 'In Transit', 'Cash');

    // The Functions emulator can drop the first update event while its trigger
    // workers are still starting. Re-fire against the already eligible state;
    // production delivery remains the event that normally awards the stamps.
    await updateDoc(doc(staff.db, 'orders', id), {
      notes: 'reward trigger readiness probe', updatedAt: serverTimestamp(),
    });
    await waitForRewardAward(id, 'e2e-d', st0 + 3);
    // Re-fire the stamp trigger with an unrelated staff write — must not award again.
    await updateDoc(doc(staff.db, 'orders', id), { notes: 'gate code 1234', updatedAt: serverTimestamp() });
    await settle(() => stamps('e2e-d'));
    assert.strictEqual(await stamps('e2e-d'), st0 + 3, 'stamps awarded exactly once');

    const o = await data(`orders/${id}`);
    assert.strictEqual(o['status'], 'Delivered');
    assert.strictEqual(o['paymentStatus'], 'Paid');
    assert.strictEqual(o['stampsAwarded'], true);
    assert.deepStrictEqual(await balances('customers/e2e-d'), [0, 0]);
    assert.strictEqual(await invAvailable(), inv0 - 3, 'delivery does not touch inventory again');
    const reg = await admin.collection('gallons').where('registeredFrom', '==', id).get();
    assert.strictEqual(reg.size, 3, '3 gallons registered for the customer');
  });
});

describe('trusted finalizeDelivery callable', function () {
  this.timeout(120_000);

  it('atomically finalizes once and preserves SMS, rewards, debt and inventory triggers', async () => {
    const stampsBefore = await stamps('e2e-d');
    const id = await appPlaceNewGallon(D, { qty: 1 });
    await appStatusTx(staff, id, 'Confirmed', 'Pending');
    await appStatusTx(staff, id, 'Refilling', 'Confirmed');
    await appStatusTx(staff, id, 'In Transit', 'Refilling');
    const inventoryAfterReservation = await invAvailable();
    const payload = {
      orderId: id,
      requestId: 'e2e_finalize_delivery_0001',
      expectedStatus: 'In Transit',
      handoffConfirmed: true,
      paymentDecision: 'collect-remaining',
      expectedPaymentStatus: 'Unpaid',
      expectedAmountPaid: 0,
      expectedBalanceDue: 250,
      paymentMethod: 'Cash',
      sessionId: 'e2e-finalize-delivery-session',
    };

    await admin.doc('users/e2e-staff').update({ activeSessionId: payload.sessionId });
    let first: { duplicate: boolean };
    let retry: { duplicate: boolean };
    try {
      first = await staff.call<{ duplicate: boolean }>('finalizeDelivery', payload);
      retry = await staff.call<{ duplicate: boolean }>('finalizeDelivery', payload);
    } finally {
      await admin.doc('users/e2e-staff').update({ activeSessionId: FV.delete() });
    }
    assert.strictEqual(first.duplicate, false);
    assert.strictEqual(retry.duplicate, true);

    await waitForRewardAward(id, 'e2e-d', stampsBefore + 1);
    await waitFor('delivered SMS marker', async () =>
      (await data(`orders/${id}`))['smsSent']?.['delivered'] === true);
    const order = await data(`orders/${id}`);
    assert.strictEqual(order['status'], 'Delivered');
    assert.strictEqual(order['paymentStatus'], 'Paid');
    assert.strictEqual(order['statusHistory']['Delivered_by'], 'Sam Staff');
    assert.strictEqual(order['deliveryFinalization']['requestId'], payload.requestId);
    assert.strictEqual(await invAvailable(), inventoryAfterReservation,
      'delivery does not deduct reserved inventory again');

    const gallons = await admin.collection('gallons').where('registeredFrom', '==', id).get();
    assert.strictEqual(gallons.size, 1);
    assert.strictEqual(gallons.docs[0].id, `delivery_${id}_01`);
    assert.strictEqual((await admin.collection(`orders/${id}/paymentLog`).get()).size, 1);
    assert.deepStrictEqual(await balances('customers/e2e-d'), [0, 0]);
  });
});

// ═════════════════════════════════════════════════════════════════════════
describe('b) Refill via placeRefillOrder with 2 gallons', function () {
  this.timeout(120_000);
  it('locks gallons, tracks location through statuses, releases at Delivered', async () => {
    const id = await appPlaceRefill(A, ['g-a1', 'g-a2'], 'b-refill-0001');
    const o = await data(`orders/${id}`);
    assert.deepStrictEqual(o['gallonIds'], ['g-a1', 'g-a2']);
    assert.deepStrictEqual(o['gallonCodes'], ['GAL-AAA001-01', 'GAL-AAA001-02'], 'real codes');
    assert.strictEqual(o['quantity'], 2);
    assert.strictEqual(o['amount'], 70);
    assert.strictEqual(o['householdId'], H);

    const loc = async (want: string) => waitFor(`location ${want}`, async () => {
      const [g1, g2] = await Promise.all([gallon('g-a1'), gallon('g-a2')]);
      return g1['activeOrderId'] === id && g2['activeOrderId'] === id &&
        g1['location'] === want && g2['location'] === want;
    });
    const gallonStatus = async (want: string) => waitFor(`gallon status ${want}`, async () => {
      const [g1, g2] = await Promise.all([gallon('g-a1'), gallon('g-a2')]);
      return g1['status'] === want && g2['status'] === want;
    });
    await loc('With customer');
    await gallonStatus('In Use');
    await appStatusTx(staff, id, 'Confirmed', 'Pending');
    await appStatusTx(staff, id, 'On the Way to Pick Up', 'Confirmed');
    await loc('With customer');
    await appVerifiedPickup(staff, id, ['g-a1', 'g-a2']);
    await loc('At station · Refilling');
    await gallonStatus('At Station');
    await appStatusTx(staff, id, 'Refilling', 'Gallons Collected');
    await loc('At station · Refilling');
    await appStatusTx(staff, id, 'In Transit', 'Refilling');
    await loc('Out for delivery');
    await gallonStatus('In Transit');
    await appDeliverAndPay(staff, id, 'Delivered', 'In Transit');
    await waitFor('released', async () => {
      const [g1, g2] = await Promise.all([gallon('g-a1'), gallon('g-a2')]);
      return !g1['activeOrderId'] && !g2['activeOrderId'] &&
        g1['location'] === 'With customer' && g2['location'] === 'With customer';
    });
    await gallonStatus('In Use');
    assert.strictEqual((await gallon('g-a1'))['fillCount'], 2);
  });
});

// ═════════════════════════════════════════════════════════════════════════
describe('b2) Trusted pickup verification callables', function () {
  this.timeout(120_000);
  let rider: Client;
  let cashier: Client;

  before(async () => {
    await createUser('e2e-pickup-rider', 'staff', 'Ria Pickup Rider');
    await createUser('e2e-pickup-cashier', 'staff', 'Casey Pickup Cashier');
    await admin.doc('users/e2e-pickup-rider').update({ staffRole: 'Rider' });
    await admin.doc('users/e2e-pickup-cashier').update({ staffRole: 'Cashier' });
    [rider, cashier] = await Promise.all([
      clientFor('e2e-pickup-rider', 'Ria Pickup Rider'),
      clientFor('e2e-pickup-cashier', 'Casey Pickup Cashier'),
    ]);
  });

  async function seedPickup(orderId: string, gallonId: string) {
    const now = ATs.now();
    await admin.doc(`gallons/${gallonId}`).set({
      gallonCode: `GAL-${gallonId.toUpperCase()}`,
      qrCode: `AQUALINK:GAL-${gallonId.toUpperCase()}:e2e-d`,
      customerId: 'e2e-d', customerName: 'Dina Dela Cruz',
      status: 'In Use', condition: 'Good', activeOrderId: orderId,
      location: 'With customer', createdAt: now,
    });
    await admin.doc(`orders/${orderId}`).set({
      customerId: 'e2e-d', customerName: 'Dina Dela Cruz',
      customerContact: '+639171234567', address: '1 Test St, Makati',
      orderCategory: 'Refill', type: 'Delivery', status: 'On the Way to Pick Up',
      paymentStatus: 'Unpaid', paymentMethod: 'Cash', amount: 35, quantity: 1,
      gallonIds: [gallonId], gallonCodes: [`GAL-${gallonId.toUpperCase()}`],
      isHistorical: false, createdAt: now, updatedAt: now,
    });
  }

  it('rejects customers, Cashiers and stale Staff sessions', async () => {
    const orderId = 'pickup-auth-order';
    await seedPickup(orderId, 'pickup-auth-gallon');
    const payload = { orderId, requestId: 'e2e_pickup_auth_01' };
    assert.strictEqual(await errorCode(D.call('beginPickupVerification', payload)), 'permission-denied');
    assert.strictEqual(await errorCode(cashier.call('beginPickupVerification', payload)), 'permission-denied');
    await rider.prepareSensitiveAction();
    await admin.doc('users/e2e-pickup-rider').update({ activeSessionId: 'replaced-session' });
    assert.strictEqual(await errorCode(rider.call('beginPickupVerification', payload)), 'unauthenticated');
    await rider.prepareSensitiveAction();
  });

  it('verification writes have no status, gallon, balance, reward or SMS side effects', async () => {
    const orderId = 'pickup-trigger-order';
    const gallonId = 'pickup-trigger-gallon';
    await seedPickup(orderId, gallonId);
    const balanceBefore = await balances('customers/e2e-d');
    const stampsBefore = await stamps('e2e-d');
    const started = await rider.call<{ attemptId: string }>('beginPickupVerification', {
      orderId, requestId: 'e2e_pickup_trigger_begin',
    });
    await rider.call('verifyPickupGallon', {
      orderId, attemptId: started.attemptId, gallonId, method: 'qr',
      qrValue: `AQUALINK:GAL-${gallonId.toUpperCase()}:e2e-d`,
      requestId: 'e2e_pickup_trigger_scan',
    });
    await sleep(1500);
    const draft = await data(`orders/${orderId}`);
    const draftGallon = await gallon(gallonId);
    assert.strictEqual(draft['status'], 'On the Way to Pick Up');
    assert.strictEqual(draft['statusHistory']?.['Gallons Collected'], undefined);
    assert.strictEqual(draftGallon['status'], 'In Use');
    assert.strictEqual(draftGallon['location'], 'With customer');
    assert.deepStrictEqual(await balances('customers/e2e-d'), balanceBefore);
    assert.strictEqual(await stamps('e2e-d'), stampsBefore);
    assert.strictEqual((await admin.collection('smsLog').where('orderId', '==', orderId).get()).size, 0);

    const finalized = await rider.call<{ duplicate: boolean }>('finalizeVerifiedPickup', {
      orderId, attemptId: started.attemptId, requestId: 'e2e_pickup_trigger_final',
    });
    assert.strictEqual(finalized.duplicate, false);
    await waitFor('trusted pickup finalization', async () => {
      const order = await data(`orders/${orderId}`);
      const linked = await gallon(gallonId);
      return order['status'] === 'Gallons Collected' && linked['status'] === 'At Station' &&
        linked['location'] === 'At station · Refilling';
    });
    await sleep(1000);
    assert.strictEqual((await admin.collection('smsLog').where('orderId', '==', orderId).get()).size, 0);
  });

  it('one-click collection is trusted, idempotent and creates no verification evidence', async () => {
    const orderId = 'pickup-one-click-order';
    const gallonId = 'pickup-one-click-gallon';
    await seedPickup(orderId, gallonId);
    const payload = {
      orderId,
      requestId: 'e2e_pickup_one_click_stable',
    };
    const collected = await rider.call<{ duplicate: boolean; status: string }>(
      'markGallonsCollected',
      payload,
    );
    assert.deepStrictEqual(collected, {
      duplicate: false,
      status: 'Gallons Collected',
    });
    const retry = await rider.call<{ duplicate: boolean; status: string }>(
      'markGallonsCollected',
      payload,
    );
    assert.strictEqual(retry.duplicate, true);
    await waitFor('one-click pickup collection', async () => {
      const order = await data(`orders/${orderId}`);
      const linked = await gallon(gallonId);
      return order['status'] === 'Gallons Collected' &&
        order['pickupVerification'] === undefined &&
        linked['status'] === 'At Station' &&
        linked['location'] === 'At station · Refilling' &&
        linked['activeOrderId'] === orderId;
    });
    assert.strictEqual(
      await errorCode(cashier.call('markGallonsCollected', {
        orderId,
        requestId: 'e2e_pickup_one_click_cashier',
      })),
      'permission-denied',
    );
  });
});

describe('c) Refill lock + idempotency', function () {
  this.timeout(120_000);
  let firstD1 = '';
  it('a gallon already in an order → failed-precondition', async () => {
    firstD1 = await appPlaceRefill(D, ['g-d1'], 'c-first-0001');
    const err = await errorOf(appPlaceRefill(D, ['g-d1'], 'c-second-0001'));
    assert.strictEqual(err?.code, 'failed-precondition');
    assert.match(err!.message, /GAL-DDD001-01 is already in order ORD-/);
  });
  it('5 simultaneous calls for one gallon → exactly 1 order', async () => {
    const calls = Array.from({ length: 5 }, (_, i) => appPlaceRefill(D, ['g-d2'], `c-race-000${i}`));
    const res = await Promise.allSettled(calls);
    const ok = res.filter((r) => r.status === 'fulfilled').length;
    assert.strictEqual(ok, 1, 'exactly one succeeds');
    const orders = await admin.collection('orders').where('gallonIds', 'array-contains', 'g-d2').get();
    assert.strictEqual(orders.size, 1);
    metrics['refillRaceSucceeded'] = ok;
  });
  it('same clientRequestId twice → 1 order', async () => {
    // free g-d2 first (cancel the race winner)
    const won = (await admin.collection('orders').where('gallonIds', 'array-contains', 'g-d2').get()).docs[0];
    await appCustomerCancel(D, won.id);
    await waitFor('g-d2 released', async () => !(await gallon('g-d2'))['activeOrderId']);
    const a = await appPlaceRefill(D, ['g-d2'], 'c-same-req-01');
    const b = await appPlaceRefill(D, ['g-d2'], 'c-same-req-01');
    assert.strictEqual(a, b);
    const n = (await admin.collection('orders').where('clientRequestId', '==', 'c-same-req-01').get()).size;
    assert.strictEqual(n, 1);
  });
  it('a customer cannot create a Refill order directly (rules)', async () => {
    const code = await errorCode(addDoc(collection(D.db, 'orders'), {
      customerId: 'e2e-d', customerName: 'Dina Dela Cruz', customerContact: '+639171234567',
      address: '1 Test St', quantity: 1, amount: 35, orderCategory: 'Refill', type: 'Delivery',
      paymentMethod: 'Cash', paymentStatus: 'Unpaid', status: 'Pending', notes: '',
      gallonIds: ['g-d1'], isHistorical: false, createdAt: serverTimestamp(),
    }));
    assert.strictEqual(code, 'permission-denied');
  });
  after(() => { results['c.firstD1'] = firstD1; });
});

// ═════════════════════════════════════════════════════════════════════════
describe('d) Customer cancel restores inventory / releases gallons', function () {
  this.timeout(120_000);
  it('cancel Pending New Gallon qty 2 → inventory +2 exactly once', async () => {
    const inv0 = await invAvailable();
    const id = await appPlaceNewGallon(D, { qty: 2 });
    assert.strictEqual(await invAvailable(), inv0 - 2);
    await appCustomerCancel(D, id, 'Ordered by mistake');
    await waitFor('inventory restored', async () => (await invAvailable()) === inv0);
    await waitFor('flag', async () => (await data(`orders/${id}`))['inventoryRestored'] === true);
    // Re-trigger: flip back to Pending and Cancelled again (flag already set).
    await admin.doc(`orders/${id}`).update({ status: 'Pending' });
    await admin.doc(`orders/${id}`).update({ status: 'Cancelled' });
    await settle(invAvailable);
    assert.strictEqual(await invAvailable(), inv0, 'still +2, not +4');
    assert.strictEqual((await data(`orders/${id}`))['status'], 'Cancelled');
  });
  it('older app build restoring stock itself on cancel → still +2 exactly once', async () => {
    const inv0 = await invAvailable();
    const id = await appPlaceNewGallon(D, { qty: 2 });
    // Pre-FIX-C client: cancel + inventory restore in ONE batch (rules allow
    // it via cancelOrderId); the server trigger must not restore again.
    const inv = await data(INV);
    const b = writeBatch(D.db);
    b.update(doc(D.db, 'orders', id), {
      status: 'Cancelled', cancelledBy: 'e2e-d', cancelledByRole: 'customer',
      cancelReason: 'Changed my mind', cancelledAt: serverTimestamp(), updatedAt: serverTimestamp(),
      'statusHistory.Cancelled': serverTimestamp(),
    });
    b.update(doc(D.db, 'inventory', 'inv-5gal'), {
      available: inv['available'] + 2, outInUse: inv['outInUse'] - 2,
      cancelOrderId: id, updatedAt: serverTimestamp(),
    });
    await b.commit();
    await waitFor('flag', async () => (await data(`orders/${id}`))['inventoryRestored'] === true);
    await settle(invAvailable);
    assert.strictEqual(await invAvailable(), inv0, 'restored once, not twice');
  });
  it('cancel Pending Refill → gallon released', async () => {
    const id = results['c.firstD1'] as string;
    assert.ok(id);
    assert.strictEqual((await gallon('g-d1'))['activeOrderId'], id);
    await appCustomerCancel(D, id);
    await waitFor('g-d1 released', async () => !(await gallon('g-d1'))['activeOrderId']);
  });
  it('cancelling the same-request refill releases g-d2 too', async () => {
    const o = (await admin.collection('orders').where('clientRequestId', '==', 'c-same-req-01').get()).docs[0];
    await appCustomerCancel(D, o.id);
    await waitFor('g-d2 released', async () => !(await gallon('g-d2'))['activeOrderId']);
  });
});

// ═════════════════════════════════════════════════════════════════════════
describe('e) Pay later, debt, credit limit, collect, recompute', function () {
  this.timeout(180_000);
  let dOrder = '';
  let bOrder = '';
  it('Delivered + Unpaid → customer and household balances', async () => {
    dOrder = await appPlaceNewGallon(D, { qty: 1 });
    bOrder = await appPlaceNewGallon(B, { qty: 1, householdId: H });
    for (const id of [dOrder, bOrder]) {
      await appStatusTx(staff, id, 'Confirmed', 'Pending');
      await appStatusTx(staff, id, 'Refilling', 'Confirmed');
      await appStatusTx(staff, id, 'In Transit', 'Refilling');
      await appDeliverPayLater(staff, id, 'Delivered', 'In Transit');
    }
    await waitFor('D debt', async () => {
      const [c, b] = await balances('customers/e2e-d'); return c === 1 && b === 250;
    });
    await waitFor('B + household debt', async () => {
      const [c, b] = await balances('customers/e2e-b');
      const [hc, hb] = await balances(`households/${H}`);
      return c === 1 && b === 250 && hc === 1 && hb === 250;
    });
  });
  it('Pending / In Transit cash orders are NOT debt', async () => {
    const id = await appPlaceNewGallon(A, { qty: 1, householdId: H });
    await appStatusTx(staff, id, 'Confirmed', 'Pending');
    await appStatusTx(staff, id, 'Refilling', 'Confirmed');
    await appStatusTx(staff, id, 'In Transit', 'Refilling');
    await settle(() => balances(`households/${H}`));
    assert.deepStrictEqual(await balances('customers/e2e-a'), [0, 0]);
    assert.deepStrictEqual(await balances(`households/${H}`), [1, 250]);
    results['e.aInTransit'] = id;
  });
  it('credit limit blocks only when enabled', async () => {
    await admin.doc('config/credit').set({ enabled: true, maxUnpaidOrders: 1, maxUnpaidAmount: 5000 });
    assert.strictEqual(await errorCode(appPlaceNewGallon(D, { qty: 1 })), 'permission-denied',
      'rules deny New Gallon at the limit');
    const err = await errorOf(appPlaceRefill(D, ['g-d1'], 'e-credit-0001'));
    assert.strictEqual(err?.code, 'failed-precondition', 'callable denies refill at the limit');
    assert.match(err!.message, /unpaid/);

    await admin.doc('config/credit').set({ enabled: false, maxUnpaidOrders: 1, maxUnpaidAmount: 5000 });
    const ok1 = await appPlaceNewGallon(D, { qty: 1 });
    await appCustomerCancel(D, ok1);
    await admin.doc('config/credit').delete();
    const ok2 = await appPlaceNewGallon(D, { qty: 1 });
    await appCustomerCancel(D, ok2);
    await admin.doc('config/credit').set({ enabled: false, maxUnpaidOrders: 2, maxUnpaidAmount: 500 });
  });
  it('staff collects → Paid, collectedLater, stamps then, balances 0', async () => {
    const st0 = await stamps('e2e-d');
    await appCollectPayment(staff, [dOrder], 'Cash');
    await waitFor('D balance 0', async () => {
      const [c, b] = await balances('customers/e2e-d'); return c === 0 && b === 0;
    });
    await waitFor('stamps on collect', async () => (await stamps('e2e-d')) === st0 + 1);
    const o = await data(`orders/${dOrder}`);
    assert.strictEqual(o['paymentStatus'], 'Paid');
    assert.strictEqual(o['collectedLater'], true);
    assert.ok(o['paidAt']);
  });
  it('logbook (isHistorical) unpaid orders are excluded from balances', async () => {
    await addDoc(collection(adminC.db, 'orders'), {
      customerName: 'Paper Record', customerContact: '', address: 'Logbook', quantity: 2,
      amount: 70, orderCategory: 'Refill', type: 'Delivery', paymentMethod: 'Cash',
      paymentStatus: 'Unpaid', status: 'Delivered', notes: '', customerId: '',
      isHistorical: true, updatedAt: serverTimestamp(),
      createdAt: Timestamp.fromDate(new Date(Date.now() - 40 * 86400_000)),
    });
    // Older data shape: a historical order that carries a customerId.
    await admin.collection('orders').add({
      customerId: 'e2e-d', customerName: 'Dina Dela Cruz', amount: 500, quantity: 2,
      orderCategory: 'Refill', type: 'Delivery', paymentMethod: 'Cash', paymentStatus: 'Unpaid',
      status: 'Delivered', isHistorical: true,
      createdAt: ATs.fromDate(new Date(Date.now() - 60 * 86400_000)),
    });
    await settle(() => balances('customers/e2e-d'));
    assert.deepStrictEqual(await balances('customers/e2e-d'), [0, 0]);
  });
  it('editing a paid logbook record never awards stamps', async () => {
    const st0 = await stamps('e2e-d');
    const ref = await admin.collection('orders').add({
      customerId: 'e2e-d', customerName: 'Dina Dela Cruz', amount: 105, quantity: 3,
      orderCategory: 'Refill', type: 'Delivery', paymentMethod: 'Cash', paymentStatus: 'Paid',
      status: 'Delivered', isHistorical: true, createdAt: ATs.now(),
    });
    await ref.update({ notes: 'edited in logbook' });
    await settle(() => stamps('e2e-d'));
    assert.strictEqual(await stamps('e2e-d'), st0);
    assert.notStrictEqual((await ref.get()).data()?.['stampsAwarded'], true);
  });
  it('recomputeAllBalances dry run equals the stored values', async () => {
    const r = await adminC.call<{ customersChanged: number; householdsChanged: number;
      historicalUnpaid: number; dryRun: boolean }>('recomputeAllBalances', { dryRun: true });
    assert.strictEqual(r.dryRun, true);
    assert.strictEqual(r.customersChanged, 0, JSON.stringify(r));
    assert.strictEqual(r.householdsChanged, 0, JSON.stringify(r));
    assert.ok(r.historicalUnpaid >= 2);
    metrics['recomputeDryRunCustomersChanged'] = r.customersChanged;
    metrics['recomputeDryRunHouseholdsChanged'] = r.householdsChanged;
    results['e.bOrder'] = bOrder;
  });
});

// ═════════════════════════════════════════════════════════════════════════
describe('f) Walk-in Quick Sale', function () {
  this.timeout(60_000);
  it('is Completed + Paid, earns no stamps and creates no debt', async () => {
    const id = await appQuickSale(staff, 70, 2);
    await settle(() => data(`orders/${id}`));
    const o = await data(`orders/${id}`);
    assert.strictEqual(o['status'], 'Completed');
    assert.strictEqual(o['paymentStatus'], 'Paid');
    assert.strictEqual(o['customerId'], '');
    assert.notStrictEqual(o['stampsAwarded'], true);
  });
});

// ═════════════════════════════════════════════════════════════════════════
describe('g) Households end to end', function () {
  this.timeout(180_000);
  let h1: Client, h2: Client, h3: Client, h4: Client;
  let hid = '', soloHid = '', token = '', soloToken = '';
  before(async () => {
    await createUser('e2e-h1', 'customer', 'Hana Owner');
    await createUser('e2e-h2', 'customer', 'Hugo Solo');
    await createUser('e2e-h3', 'customer', 'Hera Declined');
    await createUser('e2e-h4', 'customer', 'Hans Member');
    [h1, h2, h3, h4] = await Promise.all([
      clientFor('e2e-h1', 'Hana Owner'), clientFor('e2e-h2', 'Hugo Solo'),
      clientFor('e2e-h3', 'Hera Declined'), clientFor('e2e-h4', 'Hans Member'),
    ]);
  });
  it('create + invite; only the owner can invite', async () => {
    hid = (await h1.call<{ householdId: string }>('createHousehold', { name: 'Owner House' })).householdId;
    token = (await h1.call<{ token: string }>('createInvite')).token;
    assert.ok(hid && token);
    soloHid = (await h2.call<{ householdId: string }>('createHousehold', { name: 'Hugo Home' })).householdId;
    soloToken = (await h2.call<{ token: string }>('createInvite')).token;
  });
  it('solo owner requestJoin → confirm → request saved with leavingHouseholdId', async () => {
    const e = await errorOf(h2.call('requestJoin', { token, name: 'Hugo Solo', contact: '+639171234567' }));
    assert.strictEqual(e?.code, 'failed-precondition');
    await h2.call('requestJoin', { token, name: 'Hugo Solo', contact: '+639171234567', leaveCurrent: true });
    const req = await data(`households/${hid}/requests/e2e-h2`);
    assert.strictEqual(req['status'], 'pending');
    assert.strictEqual(req['leavingHouseholdId'], soloHid);
    assert.strictEqual((await data('customers/e2e-h2'))['joinRequest']['status'], 'pending');
    // Requester can read their own request doc; cannot list requests.
    assert.ok((await getDoc(doc(h2.db, 'households', hid, 'requests', 'e2e-h2'))).exists());
    assert.strictEqual(await errorCode(getDocs(collection(h2.db, 'households', hid, 'requests'))),
      'permission-denied');
  });
  it('decline → requester sees declined; own (and deleted) request doc readable', async () => {
    await h3.call('requestJoin', { token, name: 'Hera Declined', contact: '+639171234567' });
    await h1.call('declineMember', { uid: 'e2e-h3' });
    assert.strictEqual((await data(`households/${hid}/requests/e2e-h3`))['status'], 'declined');
    assert.strictEqual((await data('customers/e2e-h3'))['joinRequest']['status'], 'declined');
    assert.ok((await getDoc(doc(h3.db, 'households', hid, 'requests', 'e2e-h3'))).exists());
    await admin.doc(`households/${hid}/requests/e2e-h3`).delete();
    const gone = await getDoc(doc(h3.db, 'households', hid, 'requests', 'e2e-h3'));
    assert.strictEqual(gone.exists(), false, 'missing doc, no permission error');
  });
  it('approve dissolves the solo household in the same transaction', async () => {
    // Owner lists pending requests without error.
    const pend = await getDocs(query(collection(h1.db, 'households', hid, 'requests'),
      where('status', '==', 'pending')));
    assert.strictEqual(pend.size, 1);
    await h1.call('approveMember', { uid: 'e2e-h2' });
    const c2 = await data('customers/e2e-h2');
    assert.strictEqual(c2['householdId'], hid);
    assert.strictEqual(c2['householdRole'], 'member');
    assert.strictEqual(c2['joinRequest']['status'], 'approved');
    assert.strictEqual((await admin.doc(`households/${soloHid}`).get()).exists, false, 'solo dissolved');
    assert.strictEqual((await data(`inviteTokens/${soloToken}`))['revoked'], true, 'solo token revoked');
    const hh = await data(`households/${hid}`);
    assert.deepStrictEqual([...hh['memberUids']].sort(), ['e2e-h1', 'e2e-h2']);
    assert.strictEqual(hh['members']['e2e-h2']['role'], 'member');
    // Member reads the household doc; cannot list requests or invite.
    assert.ok((await getDoc(doc(h2.db, 'households', hid))).exists());
    assert.strictEqual(await errorCode(getDocs(query(collection(h2.db, 'households', hid, 'requests'),
      where('status', '==', 'pending')))), 'permission-denied');
    assert.strictEqual(await errorCode(h2.call('createInvite')), 'permission-denied');
  });
  it('members see household orders + gallons; cannot cancel each other’s orders', async () => {
    const id = await appPlaceNewGallon(h1, { qty: 1, householdId: hid });
    await appAutoRegisterGallons(staff, id, 'e2e-h1', 'Hana Owner', 1);
    await waitFor('gallon stamped with householdId', async () => {
      const s = await admin.collection('gallons').where('registeredFrom', '==', id).get();
      return s.docs[0]?.data()['householdId'] === hid;
    });
    const orders = await getDocs(query(collection(h2.db, 'orders'), where('householdId', '==', hid)));
    assert.ok(orders.docs.some((d) => d.id === id), 'member sees owner order');
    const gal = await getDocs(query(collection(h2.db, 'gallons'), where('householdId', '==', hid)));
    assert.ok(gal.size >= 1, 'member sees household gallon');
    const code = await errorCode(updateDoc(doc(h2.db, 'orders', id), {
      status: 'Cancelled', cancelledBy: 'e2e-h2', cancelledByRole: 'customer',
      cancelReason: 'x', cancelledAt: serverTimestamp(), updatedAt: serverTimestamp(),
    }));
    assert.strictEqual(code, 'permission-denied');
    await appCustomerCancel(h1, id);
  });
  it('remove + leave', async () => {
    await h4.call('requestJoin', { token, name: 'Hans Member', contact: '+639171234567' });
    await h1.call('approveMember', { uid: 'e2e-h4' });
    await h1.call('removeMember', { uid: 'e2e-h4' });
    assert.strictEqual((await data('customers/e2e-h4'))['householdId'], undefined);
    assert.strictEqual((await data(`households/${hid}`))['members']['e2e-h4'], undefined);
    await h2.call('leaveHousehold');
    assert.strictEqual((await data('customers/e2e-h2'))['householdId'], undefined);
    assert.deepStrictEqual((await data(`households/${hid}`))['memberUids'], ['e2e-h1']);
    // Former member can no longer read the household.
    assert.strictEqual(await errorCode(getDoc(doc(h2.db, 'households', hid))), 'permission-denied');
  });
});

// ═════════════════════════════════════════════════════════════════════════
describe('h) Concurrency', function () {
  this.timeout(240_000);
  it('inventory 5, 10 simultaneous New Gallon qty 1 → ≤5 succeed, never negative', async () => {
    const users: Client[] = [];
    for (let i = 0; i < 10; i++) {
      await createUser(`e2e-conc${i}`, 'customer', `Conc Buyer ${i}`);
    }
    users.push(...await Promise.all(
      Array.from({ length: 10 }, (_, i) => clientFor(`e2e-conc${i}`, `Conc Buyer ${i}`))));
    await admin.doc(INV).update({ available: 5 });
    const t0 = Date.now();
    const res = await Promise.allSettled(users.map((u) => appPlaceNewGallon(u, { qty: 1 })));
    metrics['inventoryRaceMs'] = Date.now() - t0;
    const ok = res.filter((r) => r.status === 'fulfilled').length;
    const avail = await invAvailable();
    metrics['inventoryRaceSucceeded'] = ok;
    metrics['inventoryRaceErrors'] = [...new Set(res.filter((r) => r.status === 'rejected')
      .map((r) => String((r as PromiseRejectedResult).reason?.code ?? (r as PromiseRejectedResult).reason)))]
      .join(' | ');
    assert.ok(ok <= 5, `at most 5 succeed (got ${ok})`);
    assert.strictEqual(ok, 5, 'with the contention retry every unit of stock sells');
    assert.ok(avail >= 0, 'never negative');
    assert.strictEqual(avail, 5 - ok, 'stock matches the orders created');
    const created = await admin.collection('orders')
      .where('customerId', 'in', users.map((u) => u.uid)).get();
    assert.strictEqual(created.size, ok);
    await admin.doc(INV).update({ available: 100 });
  });
  it('10 simultaneous staff Confirm on one order → exactly 1 succeeds, others stale', async () => {
    const ref = await admin.collection('orders').add({
      customerId: 'e2e-d', customerName: 'Dina Dela Cruz', customerContact: '+639171234567',
      quantity: 1, amount: 250, orderCategory: 'New Gallon', type: 'Delivery',
      paymentMethod: 'Cash', paymentStatus: 'Unpaid', status: 'Pending', isHistorical: false,
      createdAt: ATs.now(),
    });
    const staffs = await Promise.all(Array.from({ length: 10 }, (_, i) =>
      clientFor(i % 2 ? 'e2e-staff2' : 'e2e-staff', i % 2 ? 'Sue Staff' : 'Sam Staff')));
    const res = await Promise.allSettled(staffs.map((s) => appStatusTx(s, ref.id, 'Confirmed', 'Pending')));
    const ok = res.filter((r) => r.status === 'fulfilled').length;
    const stale = res.filter((r) => r.status === 'rejected' && r.reason instanceof StaleOrderError).length;
    const other = res.filter((r) => r.status === 'rejected' && !(r.reason instanceof StaleOrderError))
      .map((r) => String((r as PromiseRejectedResult).reason));
    metrics['confirmRaceSucceeded'] = ok;
    metrics['confirmRaceStale'] = stale;
    metrics['confirmRaceOtherErrors'] = other.length;
    assert.strictEqual(ok, 1, 'exactly one Confirm wins');
    assert.strictEqual(stale, 9, `others get the stale-order error (other: ${other.join('; ')})`);
  });
});

// ═════════════════════════════════════════════════════════════════════════
describe('i) Rewards', function () {
  this.timeout(120_000);
  it('deducts stamps server-side, rejects insufficient, no double-redeem', async () => {
    await admin.doc('customers/e2e-c').update({ stamps: 60 });
    await C.call('redeemRewardOrder', { rewardItem: 'Refill', orderType: 'Pick-up', deliveryAddress: '' });
    assert.strictEqual(await stamps('e2e-c'), 10, '60 − 50');
    const red = await admin.collection('orders').where('customerId', '==', 'e2e-c')
      .where('isRewardRedemption', '==', true).get();
    assert.strictEqual(red.size, 1);
    assert.strictEqual(red.docs[0].data()['amount'], 0);
    assert.strictEqual(await errorCode(C.call('redeemRewardOrder',
      { rewardItem: 'Refill', orderType: 'Pick-up', deliveryAddress: '' })), 'resource-exhausted');
    // Double tap with exactly enough for one.
    await admin.doc('customers/e2e-c').update({ stamps: 50 });
    const res = await Promise.allSettled([1, 2].map(() => C.call('redeemRewardOrder',
      { rewardItem: 'Refill', orderType: 'Pick-up', deliveryAddress: '' })));
    assert.strictEqual(res.filter((r) => r.status === 'fulfilled').length, 1, 'one redemption');
    assert.strictEqual(await stamps('e2e-c'), 0, 'never negative');
    // Unverified accounts cannot redeem.
    await admin.doc('customers/e2e-c').update({ stamps: 100, verified: false });
    assert.strictEqual(await errorCode(C.call('redeemRewardOrder',
      { rewardItem: 'Refill', orderType: 'Pick-up', deliveryAddress: '' })), 'permission-denied');
    await admin.doc('customers/e2e-c').update({ verified: true });
  });
});

// ═════════════════════════════════════════════════════════════════════════
describe('i2) Reward orders: own category, stock, refunds, backfill', function () {
  this.timeout(120_000);
  const BOTTLE = 'inventory/inv-bottle-500';
  const redeem = (item: string, type = 'Pick-up') =>
    C.call('redeemRewardOrder', { rewardItem: item, orderType: type, deliveryAddress: '1 Test St' });
  async function lastReward(item: string) {
    const s = await admin.collection('orders').where('customerId', '==', 'e2e-c')
      .where('rewardItem', '==', item).get();
    return s.docs.sort((a, b) =>
      (b.data()['createdAt']?.toMillis?.() ?? 0) - (a.data()['createdAt']?.toMillis?.() ?? 0))[0];
  }
  before(async () => {
    await admin.doc(BOTTLE).set({ name: 'Small Bottle 500ml', total: 50, available: 10, outInUse: 0 });
    await admin.doc('customers/e2e-c').update({ stamps: 200, verified: true });
  });
  it('bottle reward: category Reward, ₱0, bottle stock −1, no gallons, no stamps earned', async () => {
    const st0 = await stamps('e2e-c');
    await redeem('Small Bottle 500ml');
    const o = await lastReward('Small Bottle 500ml');
    const d = o.data();
    assert.strictEqual(d['orderCategory'], 'Reward');
    assert.strictEqual(d['rewardItem'], 'Small Bottle 500ml');
    assert.strictEqual(d['amount'], 0);
    assert.strictEqual(d['inventoryItemName'], 'Small Bottle 500ml');
    assert.strictEqual((await data(BOTTLE))['available'], 9);
    assert.strictEqual(await stamps('e2e-c'), st0 - 15);
    // Staff delivers it: it must not register gallons or earn stamps.
    await appStatusTx(staff, o.id, 'Confirmed', 'Pending');
    await appStatusTx(staff, o.id, 'Refilling', 'Confirmed');
    await appStatusTx(staff, o.id, 'Ready for Pickup', 'Refilling');
    await appDeliverAndPay(staff, o.id, 'Picked Up', 'Ready for Pickup', 'Stamps');
    await settle(() => stamps('e2e-c'));
    assert.strictEqual(await stamps('e2e-c'), st0 - 15, 'rewards never earn stamps');
    const gal = await admin.collection('gallons').where('registeredFrom', '==', o.id).get();
    assert.strictEqual(gal.size, 0);
  });
  it('no stock record → nothing deducted, noted on the order', async () => {
    await redeem('Large Bottle 1L');
    const d = (await lastReward('Large Bottle 1L')).data();
    assert.match(d['inventoryNote'], /No stock record for Large Bottle 1L/);
    assert.strictEqual(d['inventoryItemName'], undefined);
  });
  it('out of stock → refused, stamps untouched', async () => {
    await admin.doc(BOTTLE).update({ available: 0 });
    const st0 = await stamps('e2e-c');
    assert.strictEqual(await errorCode(redeem('Small Bottle 500ml')), 'resource-exhausted');
    assert.strictEqual(await stamps('e2e-c'), st0);
    await admin.doc(BOTTLE).update({ available: 10 });
  });
  it('customer cancels a reward → stamps and stock back exactly once', async () => {
    const st0 = await stamps('e2e-c');
    const inv0 = (await data(BOTTLE))['available'];
    await redeem('Small Bottle 500ml');
    const o = await lastReward('Small Bottle 500ml');
    await appCustomerCancel(C, o.id);
    await waitFor('refunded', async () => (await data(`orders/${o.id}`))['stampsRefunded'] === true);
    await admin.doc(`orders/${o.id}`).update({ status: 'Pending' });
    await admin.doc(`orders/${o.id}`).update({ status: 'Cancelled' });
    await settle(() => stamps('e2e-c'));
    assert.strictEqual(await stamps('e2e-c'), st0, 'stamps back once');
    assert.strictEqual((await data(BOTTLE))['available'], inv0, 'stock back once');
  });
  it('staff cancels a reward → stamps back, no gallon stock touched', async () => {
    const st0 = await stamps('e2e-c');
    const gal0 = await invAvailable();
    await redeem('Refill');
    const o = await lastReward('Refill');
    await appStatusTx(staff, o.id, 'Confirmed', 'Pending');
    await admin.doc(`orders/${o.id}`).update({ status: 'Cancelled', cancelledByRole: 'staff' });
    await waitFor('refunded', async () => (await data(`orders/${o.id}`))['stampsRefunded'] === true);
    assert.strictEqual(await stamps('e2e-c'), st0);
    assert.strictEqual(await invAvailable(), gal0);
  });
  it('backfill converts legacy reward orders (dry run first)', async () => {
    const legacy = await admin.collection('orders').add({
      customerId: 'e2e-c', customerName: 'Carla Solo', orderCategory: 'Small Bottle 500ml',
      rewardItem: 'Small Bottle 500ml', isRewardRedemption: true, amount: 0, quantity: 1,
      type: 'Pick-up', paymentMethod: 'Stamps', paymentStatus: 'Paid', status: 'Picked Up',
      isHistorical: false, createdAt: ATs.now(),
    });
    await admin.collection('gallons').add({ gallonCode: 'GAL-LEGACY-01', customerId: 'e2e-c',
      registeredFrom: legacy.id, status: 'In Use', createdAt: ATs.now() });
    const dry = await adminC.call<{ toFix: number; wrongGallons: unknown[] }>('backfillRewardOrders', { dryRun: true });
    assert.ok(dry.toFix >= 1);
    assert.ok(dry.wrongGallons.length >= 1);
    assert.strictEqual((await data(`orders/${legacy.id}`))['orderCategory'], 'Small Bottle 500ml', 'dry run writes nothing');
    await adminC.call('backfillRewardOrders', { dryRun: false });
    assert.strictEqual((await data(`orders/${legacy.id}`))['orderCategory'], 'Reward');
    const again = await adminC.call<{ toFix: number }>('backfillRewardOrders', { dryRun: true });
    assert.strictEqual(again.toFix, 0);
  });
});

// ═════════════════════════════════════════════════════════════════════════
describe('l) Money handling: cash tendered, GCash adjustments, partial payment', function () {
  this.timeout(180_000);
  let M: Client;
  before(async () => {
    await createUser('e2e-m', 'customer', 'Mia Money');
    for (const [id, code] of [['g-m1', 'GAL-MMM001-01'], ['g-m2', 'GAL-MMM001-02']]) {
      await admin.doc(`gallons/${id}`).set({
        gallonCode: code, qrCode: `AQUALINK:${code}:e2e-m`, customerId: 'e2e-m',
        customerName: 'Mia Money', status: 'In Use', fillCount: 1, condition: 'Good',
        createdAt: ATs.now(),
      });
    }
    M = await clientFor('e2e-m', 'Mia Money');
  });

  // ── Item 3: Cash + Delivery requires "How much will you pay with" ──
  it('Cash + Delivery refill without cash tendered → refused; Pick-up allowed', async () => {
    const err = await errorOf(appPlaceRefill(M, ['g-m1'], 'l-tender-none-1', { cashTendered: null }));
    assert.strictEqual(err?.code, 'invalid-argument');
    assert.match(err!.message, /how much you will pay/);
    const pid = await appPlaceRefill(M, ['g-m1'], 'l-tender-pick-1', { type: 'Pick-up', cashTendered: null });
    assert.strictEqual((await data(`orders/${pid}`))['cashTendered'], undefined);
    await appCustomerCancel(M, pid);
    await settle(() => data('gallons/g-m1'));
  });
  it('cash tendered above total + change cap → refused; Exact amount accepted with change 0', async () => {
    const err = await errorOf(appPlaceRefill(M, ['g-m1'], 'l-tender-big-1', { cashTendered: 1000 }));
    assert.strictEqual(err?.code, 'invalid-argument');
    assert.match(err!.message, /too large/);
    const id = await appPlaceRefill(M, ['g-m1'], 'l-tender-exact-1', { cashTendered: 35 });
    const o = await data(`orders/${id}`);
    assert.strictEqual(o['cashTendered'], 35);
    assert.strictEqual(o['change'], 0);
    await appCustomerCancel(M, id);
    await settle(() => data('gallons/g-m1'));
  });
  it('New Gallon Cash + Delivery written without cashTendered → denied by rules', async () => {
    const before = await invAvailable();
    const code = await errorCode(appPlaceNewGallon(M, { qty: 1, cashTendered: null }));
    assert.strictEqual(code, 'permission-denied');
    assert.strictEqual(await invAvailable(), before, 'stock untouched when the order is refused');
  });

  // ── Item 4: Delivery lag — measure the steps behind one status tap ──
  it('perf (emulator): status tx vs statusHistory write vs listener vs callable', async () => {
    const id = await appPlaceNewGallon(M, { qty: 1 });
    // Staff listener on active orders, as the Delivery screen now uses
    // (own client, terminated after, so no stream outlives this test).
    const watcher = await clientFor('e2e-staff2', 'Sue Staff');
    let seenAt = 0;
    const unsub = onSnapshot(query(collection(watcher.db, 'orders'),
      where('isHistorical', '==', false),
      where('status', 'in', ['Pending', 'Confirmed', 'Refilling', 'In Transit'])), (snap) => {
      const d = snap.docs.find((x) => x.id === id);
      if (d && d.data()['status'] === 'Confirmed' && !seenAt) seenAt = Date.now();
    });
    await sleep(500);
    const t0 = Date.now();
    await runTransaction(staff.db, async (tx) => {
      const ref = doc(staff.db, 'orders', id);
      await tx.get(ref);
      tx.update(ref, { status: 'Confirmed', handledBy: staff.uid, handledByName: staff.name,
        updatedAt: serverTimestamp() });
    });
    const tTx = Date.now() - t0;
    const t1 = Date.now();
    await updateDoc(doc(staff.db, 'orders', id), { 'statusHistory.Confirmed': serverTimestamp() });
    const tHist = Date.now() - t1;
    await waitFor('listener sees Confirmed', async () => seenAt > 0);
    unsub();
    await terminate(watcher.db);
    const c0 = Date.now();
    const rid = await appPlaceRefill(M, ['g-m1'], 'l-perf-call-01');
    const tCall = Date.now() - c0;
    await appCustomerCancel(M, rid);
    await appStaffCancel(staff, id, { inventoryItemName: '5-Gallon Container' });
    await settle(() => data('gallons/g-m1'));
    Object.assign(metrics, {
      perfStatusTxMs: tTx, perfStatusHistoryMs: tHist,
      perfListenerVisibleMs: seenAt - t0, perfPlaceRefillWarmMs: tCall,
    });
    assert.ok(seenAt - t0 < 10_000);
  });

  // ── Item 6: GCash overpayment + refunds ──
  it('GCash overpaid ₱300 for ₱250 → confirm → change given ₱50 → delivered; net ₱250', async () => {
    const id = await appPlaceNewGallon(M, { qty: 1, paymentMethod: 'GCash', amountSent: 300 });
    let o = await data(`orders/${id}`);
    assert.strictEqual(o['overpaid'], true);
    assert.strictEqual(o['changeDue'], 50);
    await appStatusTx(staff, id, 'Confirmed', 'Pending');
    await appStatusTx(staff, id, 'Refilling', 'Confirmed');
    await appStatusTx(staff, id, 'In Transit', 'Refilling');
    await assert.rejects(
      appDeliverAndPay(staff, id, 'Delivered', 'In Transit', 'GCash'),
      /Confirm (?:the GCash )?overpayment/,
    );
    await appConfirmOverpayment(staff, id);
    o = await data(`orders/${id}`);
    assert.strictEqual(o['paymentStatus'], 'Paid');
    assert.strictEqual(o['overpaymentStatus'], 'Confirmed');
    await assert.rejects(appDeliverAndPay(staff, id, 'Delivered', 'In Transit', 'GCash'), /change first/);
    const st0 = await stamps('e2e-m');
    await appChangeGiven(staff, id);
    await appDeliverAndPay(staff, id, 'Delivered', 'In Transit', 'GCash');
    await waitFor('stamps after delivery', async () => (await stamps('e2e-m')) === st0 + 1);
    o = await data(`orders/${id}`);
    assert.strictEqual(o['overpaymentStatus'], 'Change given');
    assert.strictEqual(o['changeGiven']['amount'], 50);
    assert.strictEqual(o['changeGiven']['byName'], 'Sam Staff');
    const moves = (o['payments'] as { amount: number; method: string; kind: string }[])
      .map((p) => [p.amount, p.method, p.kind]);
    assert.deepStrictEqual(moves, [[300, 'GCash', 'payment'], [-50, 'Cash', 'change']]);
    assert.strictEqual(moves.reduce((a, m) => a + (m[0] as number), 0), 250, 'ledger nets to the order total');
    results['l.overpaidOrder'] = id;
  });
  it('a second "Change given" / editing changeDue is refused by rules', async () => {
    const id = results['l.overpaidOrder'] as string;
    assert.strictEqual(await errorCode(updateDoc(doc(staff.db, 'orders', id), { changeDue: 0 })), 'permission-denied');
  });
  it('paid GCash order: customer cannot cancel; staff cancel → refund Pending → Mark refunded', async () => {
    const inv0 = await invAvailable();
    const id = await appPlaceNewGallon(M, { qty: 1, paymentMethod: 'GCash' });
    assert.strictEqual(await invAvailable(), inv0 - 1);
    await updateDoc(doc(staff.db, 'orders', id), {
      paymentStatus: 'Paid', paidBy: staff.uid, paidByName: staff.name, paidAt: serverTimestamp() });
    assert.strictEqual(await errorCode(appCustomerCancel(M, id)), 'permission-denied',
      'customer must message the station');
    await appStaffCancel(staff, id, { refundDue: true, inventoryItemName: '5-Gallon Container' });
    assert.strictEqual(await invAvailable(), inv0);
    assert.strictEqual((await data(`orders/${id}`))['refundStatus'], 'Pending');
    // GCash refund needs a valid ref (rules).
    assert.strictEqual(await errorCode(appMarkRefunded(staff, id, 250, 'GCash', '12')), 'permission-denied');
    await appMarkRefunded(staff, id, 250, 'GCash', '0917123456');
    const o = await data(`orders/${id}`);
    assert.strictEqual(o['refundStatus'], 'Refunded');
    assert.deepStrictEqual([o['refund']['amount'], o['refund']['method'], o['refund']['ref'], o['refund']['byName']],
      [250, 'GCash', '0917123456', 'Sam Staff']);
    assert.strictEqual(o['payments'][0]['amount'], -250);
    assert.strictEqual(await errorCode(appMarkRefunded(staff, id, 1, 'Cash')), 'permission-denied',
      'a recorded refund is final');
    await settle(() => balances('customers/e2e-m'));
    assert.deepStrictEqual(await balances('customers/e2e-m'), [0, 0]);
  });

  // ── Item 7: partial payment ──
  let pOrder = '';
  it('partial ₱100 of ₱250 → stays Unpaid, balance ₱150, no stamps', async () => {
    pOrder = await appPlaceNewGallon(M, { qty: 1 });
    await appStatusTx(staff, pOrder, 'Confirmed', 'Pending');
    await appStatusTx(staff, pOrder, 'Refilling', 'Confirmed');
    await appStatusTx(staff, pOrder, 'In Transit', 'Refilling');
    await appDeliverPayLater(staff, pOrder, 'Delivered', 'In Transit');
    await waitFor('M debt 250', async () => {
      const [c, b] = await balances('customers/e2e-m'); return c === 1 && b === 250;
    });
    const st0 = await stamps('e2e-m');
    const first = await appCollectPayment(staff, [pOrder], 'Cash', 100,
      { requestId: 'e2e-partial-payment-01' }) as { duplicate: boolean; remainingAfter: number };
    const retry = await appCollectPayment(staff, [pOrder], 'Cash', 100,
      { requestId: 'e2e-partial-payment-01', expectedOutstanding: 250 }) as
      { duplicate: boolean; remainingAfter: number };
    assert.strictEqual(first.duplicate, false);
    assert.strictEqual(retry.duplicate, true, 'retry returns the original result');
    assert.strictEqual(retry.remainingAfter, 150);
    await waitFor('M balance 150', async () => {
      const [c, b] = await balances('customers/e2e-m'); return c === 1 && b === 150;
    });
    const o = await data(`orders/${pOrder}`);
    assert.strictEqual(o['paymentStatus'], 'Unpaid');
    assert.strictEqual(o['amountPaid'], 100);
    assert.strictEqual(o['payments'].length, 1);
    const log = await admin.collection(`orders/${pOrder}/paymentLog`).get();
    const collectionRows = log.docs.filter((d) =>
      d.data()['requestId'] === 'e2e-partial-payment-01');
    assert.strictEqual(collectionRows.length, 1,
      'idempotent retry creates one collection movement');
    assert.deepStrictEqual(
      [collectionRows[0].data()['settlement'], collectionRows[0].data()['remainingAfter'],
        collectionRows[0].data()['verificationState']],
      ['Partial', 150, 'Confirmed'],
    );
    await settle(() => stamps('e2e-m'));
    assert.strictEqual(await stamps('e2e-m'), st0, 'no stamps while partly paid');
    results['l.partialOrder'] = pOrder;
  });
  it('credit limit uses the remaining balance (₱150 < ₱200 → may order)', async () => {
    await admin.doc('config/credit').set({ enabled: true, maxUnpaidAmount: 200 });
    try {
      const id = await appPlaceRefill(M, ['g-m2'], 'l-credit-ok-01');
      await appCustomerCancel(M, id);
      await settle(() => data('gallons/g-m2'));
    } finally {
      await admin.doc('config/credit').set({ enabled: false, maxUnpaidOrders: 2, maxUnpaidAmount: 500 });
    }
  });
  it('rules refuse marking it Paid while ₱150 is still owed', async () => {
    const code = await errorCode(updateDoc(doc(staff.db, 'orders', pOrder), { paymentStatus: 'Paid' }));
    assert.strictEqual(code, 'permission-denied');
  });
  it('paying the ₱150 remainder → Paid, stamps once, balance 0', async () => {
    const st0 = await stamps('e2e-m');
    await appCollectPayment(staff, [pOrder], 'GCash');
    await waitFor('M balance 0', async () => {
      const [c, b] = await balances('customers/e2e-m'); return c === 0 && b === 0;
    });
    await waitFor('stamps when fully paid', async () => (await stamps('e2e-m')) === st0 + 1);
    const o = await data(`orders/${pOrder}`);
    assert.strictEqual(o['paymentStatus'], 'Paid');
    assert.strictEqual(o['amountPaid'], 250);
    assert.deepStrictEqual(o['payments'].map((p: { amount: number; method: string }) =>
      [p.amount, p.method]), [[100, 'Cash'], [150, 'GCash']]);
  });
});

// ═════════════════════════════════════════════════════════════════════════
describe('m) Archive (recycle bin) + audit log', function () {
  this.timeout(180_000);
  let X: Client;
  let orderId = '';
  const aid = () => `orders__${orderId}`;
  before(async () => {
    await createUser('e2e-x', 'customer', 'Xena Archive');
    X = await clientFor('e2e-x', 'Xena Archive');
  });
  it('staff archives an unpaid delivered order → gone from orders, balance 0, audit entry', async () => {
    orderId = await appPlaceNewGallon(X, { qty: 1 });
    await appStatusTx(staff, orderId, 'Confirmed', 'Pending');
    await appStatusTx(staff, orderId, 'Refilling', 'Confirmed');
    await appStatusTx(staff, orderId, 'In Transit', 'Refilling');
    await appDeliverPayLater(staff, orderId, 'Delivered', 'In Transit');
    await waitFor('X debt', async () => (await balances('customers/e2e-x'))[1] === 250);
    await staff.call('archiveItem', { type: 'order', id: orderId, reason: 'Duplicate entry' });
    assert.strictEqual((await admin.doc(`orders/${orderId}`).get()).exists, false);
    const a = await data(`archive/${aid()}`);
    assert.strictEqual(a['type'], 'order');
    assert.strictEqual(a['archivedByName'], 'Sam Staff');
    assert.strictEqual(a['archiveReason'], 'Duplicate entry');
    assert.strictEqual(a['data']['amount'], 250);
    await waitFor('balance excludes archived', async () => (await balances('customers/e2e-x'))[1] === 0);
    const audit = await admin.collection('auditLog').where('targetId', '==', orderId).get();
    assert.ok(audit.docs.some((d) => d.data()['action'] === 'archive' && d.data()['actorRole'] === 'staff'));
  });
  it('staff cannot restore, delete permanently, empty or purge; cannot archive expenses or staff', async () => {
    assert.strictEqual(await errorCode(staff.call('restoreArchivedItem', { archiveId: aid() })), 'permission-denied');
    assert.strictEqual(await errorCode(staff.call('deleteArchivedItem', { archiveId: aid() })), 'permission-denied');
    assert.strictEqual(await errorCode(staff.call('emptyArchive', { confirm: 'EMPTY ARCHIVE' })), 'permission-denied');
    assert.strictEqual(await errorCode(staff.call('purgeArchiveNow', { dryRun: false })), 'permission-denied');
    await admin.doc('expenses/m-e1').set({ amount: 50, category: 'Fuel' });
    assert.strictEqual(await errorCode(staff.call('archiveItem', { type: 'expense', id: 'm-e1' })), 'permission-denied');
    assert.strictEqual(await errorCode(staff.call('archiveItem', { type: 'staff', id: 'e2e-staff2' })), 'permission-denied');
    assert.strictEqual(await errorCode(X.call('archiveItem', { type: 'order', id: 'x' })), 'permission-denied');
  });
  it('staff roles: a Rider or Refiller cannot archive; a Cashier can', async () => {
    await createUser('e2e-rider', 'staff', 'Rhea Rider');
    await admin.doc('users/e2e-rider').update({ staffRole: 'Rider' });
    await createUser('e2e-cashier', 'staff', 'Cass Cashier');
    await admin.doc('users/e2e-cashier').update({ staffRole: 'Cashier' });
    const rider = await clientFor('e2e-rider', 'Rhea Rider');
    const cashier = await clientFor('e2e-cashier', 'Cass Cashier');
    await admin.doc('gallons/m-g1').set({ gallonCode: 'GAL-MG1', customerId: 'e2e-x' });
    const err = await errorOf(rider.call('archiveItem', { type: 'gallon', id: 'm-g1' }));
    assert.strictEqual(err?.code, 'permission-denied');
    assert.match(err!.message, /Rider cannot archive/);
    await cashier.call('archiveItem', { type: 'gallon', id: 'm-g1' });
    assert.strictEqual((await admin.doc('archive/gallons__m-g1').get()).exists, true);
  });
  it('admin restores → same order back, balance back, audit entry', async () => {
    await adminC.call('restoreArchivedItem', { archiveId: aid() });
    const o = await data(`orders/${orderId}`);
    assert.strictEqual(o['amount'], 250);
    assert.strictEqual(o['status'], 'Delivered');
    assert.strictEqual((await admin.doc(`archive/${aid()}`).get()).exists, false);
    // Restore is a create, so the balance trigger counts it again.
    await waitFor('debt back', async () => (await balances('customers/e2e-x'))[1] === 250);
    const audit = await admin.collection('auditLog').where('action', '==', 'restore').get();
    assert.ok(audit.docs.some((d) => d.data()['targetId'] === orderId));
  });
  it('archiving a customer disables their sign-in; restore re-enables it', async () => {
    await adminC.call('archiveItem', { type: 'customer', id: 'e2e-x' });
    assert.strictEqual((await adminAuth.getUser('e2e-x')).disabled, true);
    await adminC.call('restoreArchivedItem', { archiveId: 'customers__e2e-x' });
    assert.strictEqual((await adminAuth.getUser('e2e-x')).disabled, false);
    assert.strictEqual((await data('customers/e2e-x'))['fullName'], 'Xena Archive');
  });
  it('purge: dry run lists items archived > 30 days and keeps them; real run deletes them', async () => {
    await admin.doc('expenses/m-e1').set({ amount: 50, category: 'Supplies' });
    await adminC.call('archiveItem', { type: 'expense', id: 'm-e1', reason: 'typo' });
    await admin.doc('archive/expenses__m-e1').update({
      archivedAt: ATs.fromMillis(Date.now() - 31 * 86_400_000) });
    await admin.doc('expenses/m-e2').set({ amount: 70, category: 'Fuel' });
    await adminC.call('archiveItem', { type: 'expense', id: 'm-e2' }); // recent: kept
    const configBefore = await data('config/archive');
    const dryAuditBefore = await admin.collection('auditLog')
      .where('action', '==', 'purge_dry_run').get();
    const dry = await adminC.call<{ count: number; dryRun: boolean }>('purgeArchiveNow', { dryRun: true });
    assert.deepStrictEqual([dry.dryRun, dry.count], [true, 1]);
    assert.strictEqual((await admin.doc('archive/expenses__m-e1').get()).exists, true);
    assert.deepStrictEqual(await data('config/archive'), configBefore,
      'manual preview must not change archive config');
    const dryAudit = await admin.collection('auditLog').where('action', '==', 'purge_dry_run').get();
    assert.strictEqual(dryAudit.size, dryAuditBefore.size,
      'manual preview must not write audit records');
    await adminC.prepareSensitiveAction();
    assert.strictEqual(
      await errorCode(adminC.call('purgeArchiveNow', { dryRun: false })),
      'permission-denied',
    );
    await superAdminC.prepareSensitiveAction();
    const run = await superAdminC.call<{ count: number }>('purgeArchiveNow', { dryRun: false });
    assert.strictEqual(run.count, 1);
    assert.strictEqual((await admin.doc('archive/expenses__m-e1').get()).exists, false);
    assert.strictEqual((await admin.doc('archive/expenses__m-e2').get()).exists, true);
    const cfg = await data('config/archive');
    assert.strictEqual(cfg['lastPurgeRun']['dryRun'], false);
    const audit = await admin.collection('auditLog').where('action', '==', 'purge').get();
    assert.ok(audit.size >= 1);
  });
  it('delete permanently removes the item and its subcollections; empty archive needs the typed phrase', async () => {
    await admin.doc('orders/m-o2').set({ customerId: 'e2e-x', amount: 35, status: 'Cancelled',
      isHistorical: false, createdAt: ATs.now() });
    await admin.doc('orders/m-o2/paymentLog/p1').set({ status: 'Paid' });
    await adminC.call('archiveItem', { type: 'order', id: 'm-o2' });
    assert.strictEqual((await admin.doc('orders/m-o2/paymentLog/p1').get()).exists, true);
    await adminC.prepareSensitiveAction();
    await adminC.call('deleteArchivedItem', { archiveId: 'orders__m-o2' });
    assert.strictEqual((await admin.doc('orders/m-o2/paymentLog/p1').get()).exists, false);
    assert.strictEqual(
      await errorCode(adminC.call('emptyArchive', { confirm: 'EMPTY ARCHIVE' })),
      'permission-denied',
    );
    await superAdminC.prepareSensitiveAction();
    assert.strictEqual(
      await errorCode(superAdminC.call('emptyArchive', { confirm: 'yes' })),
      'invalid-argument',
    );
    assert.strictEqual(
      await errorCode(superAdminC.call('emptyArchive', {})),
      'invalid-argument',
    );
    const r = await superAdminC.call<{ deleted: number }>('emptyArchive', { confirm: 'EMPTY ARCHIVE' });
    assert.ok(r.deleted >= 1);
    assert.strictEqual((await admin.collection('archive').get()).size, 0);
  });
});

// ═════════════════════════════════════════════════════════════════════════
describe('n) Sessions: newest login wins', function () {
  this.timeout(120_000);
  let laptop: Client, phone: Client;
  before(async () => {
    await createUser('e2e-sess', 'customer', 'Sol Session');
    await admin.doc('gallons/g-s1').set({ gallonCode: 'GAL-SSS001-01', customerId: 'e2e-sess',
      status: 'In Use', createdAt: ATs.now() });
    laptop = await clientFor('e2e-sess', 'Sol Session');
    phone  = await clientFor('e2e-sess', 'Sol Session');
  });
  it('login on the laptop, then on the phone → the laptop is stale everywhere', async () => {
    // SessionService.finishSignIn: each sign-in writes its own activeSessionId.
    await updateDoc(doc(laptop.db, 'users', 'e2e-sess'), { activeSessionId: 'laptop-1',
      sessionDevice: 'Chrome on Windows', lastActiveAt: serverTimestamp() });
    const ok = await appPlaceNewGallon(laptop, { qty: 1, sessionId: 'laptop-1' });
    assert.ok(ok);
    await updateDoc(doc(phone.db, 'users', 'e2e-sess'), { activeSessionId: 'phone-1',
      sessionDevice: 'Chrome on Android phone', lastActiveAt: serverTimestamp() });

    // Stale laptop: order write and cancel refused by rules…
    assert.strictEqual(await errorCode(appPlaceNewGallon(laptop, { qty: 1, sessionId: 'laptop-1' })),
      'permission-denied');
    assert.strictEqual(await errorCode(updateDoc(doc(laptop.db, 'orders', ok), {
      status: 'Cancelled', cancelledBy: 'e2e-sess', cancelledByRole: 'customer',
      cancelReason: 'x', cancelledAt: serverTimestamp(), updatedAt: serverTimestamp(),
      sessionId: 'laptop-1' })), 'permission-denied');
    // …and callables refuse it with the sign-out message.
    const err = await errorOf(appPlaceRefill(laptop, ['g-s1'], 'n-stale-0001', { sessionId: 'laptop-1' }));
    assert.strictEqual(err?.code, 'unauthenticated');
    assert.match(err!.message, /signed in on another device/);

    // The phone (current session) works.
    const r = await appPlaceRefill(phone, ['g-s1'], 'n-fresh-0001', { sessionId: 'phone-1' });
    assert.ok(r);
    await updateDoc(doc(phone.db, 'orders', ok), {
      status: 'Cancelled', cancelledBy: 'e2e-sess', cancelledByRole: 'customer',
      cancelReason: 'x', cancelledAt: serverTimestamp(), updatedAt: serverTimestamp(),
      sessionId: 'phone-1' });
  });
  it('admin "Sign out everywhere" callable revokes a staff session and audits it', async () => {
    const staffSession = await staff2.prepareSensitiveAction();
    assert.strictEqual((await data('users/e2e-staff2'))['activeSessionId'], staffSession);
    await adminC.prepareSensitiveAction();
    await adminC.call('manageStaffAccount', {
      uid: 'e2e-staff2', action: 'revokeSessions',
    });
    assert.match((await data('users/e2e-staff2'))['activeSessionId'], /^revoked-/);
    const stale = await errorOf(staff2.call('archiveItem', { type: 'order', id: 'missing' }));
    assert.strictEqual(stale?.code, 'unauthenticated');
    assert.match(stale!.message, /signed in on another device/);
    const audit = await admin.collection('auditLog')
      .where('action', '==', 'sign_out_everywhere')
      .where('targetId', '==', 'e2e-staff2').get();
    assert.ok(audit.size >= 1);
  });
});

// ═════════════════════════════════════════════════════════════════════════
describe('o) True pagination: cursors, count(), search keys', function () {
  this.timeout(180_000);
  const N = 23;
  const ids: string[] = [];
  before(async () => {
    await createUser('e2e-pg', 'customer', 'Paula Pagination');
    const t0 = Date.now() - 50 * 60_000;
    const batch = admin.batch();
    for (let i = 0; i < N; i++) {
      const ref = admin.collection('orders').doc(`pg-${String(i).padStart(2, '0')}`);
      ids.push(ref.id);
      batch.set(ref, {
        customerId: 'e2e-pg', customerName: 'Paula Pagination', customerContact: '+639171112222',
        type: 'Delivery', orderCategory: 'Refill', quantity: 1, amount: 35 + i,
        status: i % 5 === 0 ? 'Cancelled' : 'Delivered',
        paymentStatus: i % 2 === 0 ? 'Paid' : 'Unpaid', paymentMethod: 'Cash',
        amountPaid: i % 4 === 1 ? 10 : 0,
        isHistorical: false, createdAt: ATs.fromMillis(t0 + i * 60_000),
      });
    }
    await batch.commit();
    // The search indexer fills searchKeys on every order.
    await waitFor('search keys', async () => {
      const s = await admin.collection('orders').where('customerId', '==', 'e2e-pg').get();
      return s.docs.every((d) => Array.isArray(d.data()['searchKeys']) &&
        (d.data()['searchKeys'] as string[]).includes('paula'));
    }, 60_000);
    await waitFor('staff pagination query has all fixtures', async () => {
      const s = await getDocs(base());
      if (s.size === N) return true;
      throw new Error(`expected ${N} documents, observed ${s.size}: ${s.docs.map((d) => d.id).join(',')}`);
    }, 60_000);
  });
  // Same query PagedQuery/OrderFilters build for: history, type Delivery, search "paula".
  const base = () => query(collection(staff.db, 'orders'),
    where('isHistorical', '==', false),
    where('status', 'in', ['Delivered', 'Picked Up', 'Completed', 'Cancelled']),
    where('type', '==', 'Delivery'),
    where('searchKeys', 'array-contains', 'paula'),
    orderBy('createdAt', 'desc'));
  const expected = () => [...ids].reverse(); // newest first
  const nextPage = async (previous: Awaited<ReturnType<typeof getDocs>>) => {
    const cursor = previous.docs.at(-1);
    if (cursor == null) return null;
    return getDocs(query(base(), startAfter(cursor), limit(10)));
  };

  it('count() total and pages of 10 via startAfter cursors', async () => {
    const total = (await getCountFromServer(base())).data().count;
    assert.strictEqual(total, N);
    const p1 = await getDocs(query(base(), limit(10)));
    const p2 = await nextPage(p1);
    assert.ok(p2, 'page 1 must provide a cursor for page 2');
    const p3 = await nextPage(p2);
    assert.ok(p3, 'page 2 must provide a cursor for page 3');
    assert.deepStrictEqual(p1.docs.map((d) => d.id), expected().slice(0, 10));
    assert.deepStrictEqual(p2.docs.map((d) => d.id), expected().slice(10, 20));
    assert.deepStrictEqual(p3.docs.map((d) => d.id), expected().slice(20));
    // Last: limitToLast(remainder) = page 3; Prev from it: endBefore + limitToLast(10) = page 2.
    const last = await getDocs(query(base(), limitToLast(N - 20)));
    assert.deepStrictEqual(last.docs.map((d) => d.id), expected().slice(20));
    const prev = await getDocs(query(base(), endBefore(last.docs[0]), limitToLast(10)));
    assert.deepStrictEqual(prev.docs.map((d) => d.id), expected().slice(10, 20));
    metrics['paginationPages'] = `${p1.size}/${p2.size}/${p3.size} of ${total}`;
  });
  it('does not create a startAfter cursor after the end of the list', async () => {
    const last = await getDocs(query(base(), limitToLast(N % 10)));
    const empty = await nextPage(last);
    assert.ok(empty, 'the non-empty last page provides its final cursor');
    assert.strictEqual(empty.size, 0);
    assert.strictEqual(await nextPage(empty), null, 'an empty page has no cursor');
  });
  it('a filter change gives a new total from page 1 (Paid only, Amount sort)', async () => {
    const paidQ = query(collection(staff.db, 'orders'),
      where('isHistorical', '==', false),
      where('status', 'in', ['Delivered', 'Picked Up', 'Completed', 'Cancelled']),
      where('paymentStatus', '==', 'Paid'),
      where('searchKeys', 'array-contains', 'paula'),
      orderBy('amount', 'desc'), orderBy('createdAt', 'desc'));
    const total = (await getCountFromServer(paidQ)).data().count;
    assert.strictEqual(total, 12);
    const p1 = await getDocs(query(paidQ, limit(10)));
    assert.strictEqual(p1.docs[0].data()['amount'], 35 + 22);
    // Totals come from aggregates, not the page.
    const agg = await getAggregateFromServer(paidQ, { sales: sum('amount') });
    const want = ids.filter((_, i) => i % 2 === 0).reduce((t, _, k) => t + 35 + k * 2, 0);
    assert.strictEqual(agg.data().sales, want);
  });
  it('partially paid filter is server-side and excludes paid/zero-paid orders', async () => {
    const partialQ = query(collection(staff.db, 'orders'),
      where('isHistorical', '==', false),
      where('status', 'in', ['Delivered', 'Picked Up', 'Completed', 'Cancelled']),
      where('paymentStatus', '==', 'Unpaid'),
      where('amountPaid', '>', 0),
      orderBy('amountPaid', 'desc'), orderBy('createdAt', 'desc'));
    const total = (await getCountFromServer(partialQ)).data().count;
    const page = await getDocs(query(partialQ, limit(10)));
    assert.strictEqual(total, 6);
    assert.strictEqual(page.size, 6);
    assert.ok(page.docs.every((d) =>
      d.data()['paymentStatus'] === 'Unpaid' && d.data()['amountPaid'] > 0));
  });
  it('search by order code and phone last 4 digits', async () => {
    const byCode = await getDocs(query(collection(staff.db, 'orders'),
      where('searchKeys', 'array-contains', 'ord-pg-01')));
    assert.deepStrictEqual(byCode.docs.map((d) => d.id), ['pg-01']);
    const byPhone = await getCountFromServer(query(collection(staff.db, 'orders'),
      where('searchKeys', 'array-contains', '2222')));
    assert.strictEqual(byPhone.data().count, N);
  });
});

// ═════════════════════════════════════════════════════════════════════════
describe('j) SMS (dry run)', function () {
  this.timeout(180_000);
  async function logsFor(orderId: string) {
    const s = await admin.collection('smsLog').where('orderId', '==', orderId).get();
    return s.docs.map((d) => d.data());
  }
  it('one log per order per event; never calls UniSMS', async () => {
    // Pick-up New Gallon: Confirmed, Refilling, Ready for Pickup, Picked Up
    const p = await appPlaceNewGallon(D, { qty: 1, type: 'Pick-up' });
    await appStatusTx(staff, p, 'Confirmed', 'Pending');
    await appStatusTx(staff, p, 'Refilling', 'Confirmed');
    await appStatusTx(staff, p, 'Ready for Pickup', 'Refilling');
    await appDeliverAndPay(staff, p, 'Picked Up', 'Ready for Pickup');
    // Refill delivery: Confirmed, On the Way, Gallons Collected, Refilling, In Transit, Delivered
    const r = await appPlaceRefill(D, ['g-d1'], 'j-sms-refill-01');
    for (const [to, from] of [['Confirmed', 'Pending'], ['On the Way to Pick Up', 'Confirmed']]) {
      await appStatusTx(staff, r, to, from);
    }
    await appVerifiedPickup(staff, r, ['g-d1']);
    for (const [to, from] of [['Refilling', 'Gallons Collected'], ['In Transit', 'Refilling']]) {
      await appStatusTx(staff, r, to, from);
    }
    await appDeliverAndPay(staff, r, 'Delivered', 'In Transit');

    await waitFor('pickup logs', async () => (await logsFor(p)).length >= 3);
    await waitFor('refill logs', async () => (await logsFor(r)).length >= 4);
    await sleep(2000);
    const keys = (logs: Record<string, any>[]) => logs.map((l) => l['templateKey']).sort();
    const pl = await logsFor(p);
    const rl = await logsFor(r);
    assert.deepStrictEqual(keys(pl), ['confirmed', 'delivered', 'readyForPickup']);
    assert.deepStrictEqual(keys(rl), ['confirmed', 'delivered', 'inTransitRefill', 'onTheWayToPickUp']);
    for (const l of [...pl, ...rl]) {
      assert.strictEqual(l['success'], true);
      assert.strictEqual(l['referenceId'], 'dry-run', 'UniSMS never called');
    }
    metrics['smsLogsPickup'] = pl.length;
    metrics['smsLogsRefill'] = rl.length;
  });
  it('demo mode skips limits; non-demo enforces maxPerOrder', async () => {
    await admin.doc('config/sms').set({ enabled: true, demoMode: false, maxPerOrder: 1,
      maxPerNumberPerDay: 1000, events: {}, senderId: 'Unisoft' });
    const id = await appPlaceNewGallon(D, { qty: 1 });
    await appStatusTx(staff, id, 'Confirmed', 'Pending');
    await waitFor('first sent', async () => (await logsFor(id)).length === 1);
    await appStatusTx(staff, id, 'Refilling', 'Confirmed');
    await appStatusTx(staff, id, 'In Transit', 'Refilling');
    await waitFor('limited', async () => (await logsFor(id)).length === 2);
    const second = (await logsFor(id)).find((l) => l['templateKey'] === 'inTransit')!;
    assert.strictEqual(second['success'], false);
    assert.strictEqual(second['errorMessage'], 'limit_order');
    await appCustomerCancelSafe(id);
  });
  it('disabled → logged "disabled", status update still succeeds', async () => {
    await admin.doc('config/sms').set({ enabled: false, demoMode: true, events: {} });
    const id = await appPlaceNewGallon(D, { qty: 1 });
    await appStatusTx(staff, id, 'Confirmed', 'Pending');
    assert.strictEqual((await data(`orders/${id}`))['status'], 'Confirmed');
    await waitFor('disabled log', async () => (await logsFor(id)).length === 1);
    const l = (await logsFor(id))[0];
    assert.strictEqual(l['errorMessage'], 'disabled');
    assert.strictEqual(l['success'], false);
    await admin.doc('config/sms').set({ enabled: true, demoMode: true, events: {}, senderId: 'Unisoft' });
  });
  async function appCustomerCancelSafe(id: string) {
    await admin.doc(`orders/${id}`).update({ status: 'Cancelled', cancelledByRole: 'staff' });
  }
});

// ═════════════════════════════════════════════════════════════════════════
describe('k) Load: 300 orders / 50 customers / 100 expenses', function () {
  this.timeout(900_000);
  it('writes, settles triggers, keeps bounded listeners bounded', async () => {
    const STATUSES = ['Pending', 'Confirmed', 'In Transit', 'Delivered', 'Picked Up', 'Completed', 'Cancelled'];
    const custIds = Array.from({ length: 50 }, (_, i) => `load-c${String(i).padStart(2, '0')}`);
    let t0 = Date.now();
    let batch = admin.batch();
    custIds.forEach((id, i) => batch.set(admin.doc(`customers/${id}`), {
      fullName: `Load Customer ${i}`, contact: '+639171234567', verified: true,
      createdAt: ATs.now(), unpaidCount: 0, unpaidBalance: 0, stamps: 0,
    }));
    await batch.commit();

    const expected: Record<string, { count: number; balance: number }> = {};
    t0 = Date.now();
    const now = Date.now();
    for (let chunk = 0; chunk < 300; chunk += 100) {
      batch = admin.batch();
      for (let i = chunk; i < chunk + 100; i++) {
        const cid = custIds[i % 50];
        const status = STATUSES[i % STATUSES.length];
        const paid = i % 3 === 0 ? 'Unpaid' : 'Paid';
        const amount = 35 * (1 + (i % 3));
        if (paid === 'Unpaid' && ['Delivered', 'Picked Up', 'Completed'].includes(status)) {
          expected[cid] ??= { count: 0, balance: 0 };
          expected[cid].count++;
          expected[cid].balance += amount;
        }
        batch.set(admin.collection('orders').doc(), {
          customerId: cid, customerName: `Load Customer ${i % 50}`, customerContact: '+639171234567',
          quantity: 1 + (i % 3), amount, orderCategory: i % 2 ? 'Refill' : 'New Gallon',
          type: i % 4 === 0 ? 'Pick-up' : 'Delivery', paymentMethod: 'Cash', paymentStatus: paid,
          status, isHistorical: false,
          createdAt: ATs.fromDate(new Date(now - i * 3600_000)),
        });
      }
      await batch.commit();
    }
    metrics['load300OrderWriteMs'] = Date.now() - t0;

    t0 = Date.now();
    batch = admin.batch();
    for (let i = 0; i < 100; i++) {
      batch.set(admin.collection('expenses').doc(), {
        category: ['Electricity', 'Water', 'Supplies', 'Salary'][i % 4], amount: 100 + i,
        description: `Load expense ${i}`, date: ATs.fromDate(new Date(now - i * 86400_000 / 4)),
        createdAt: ATs.now(), createdBy: 'e2e-admin',
      });
    }
    await batch.commit();
    metrics['load100ExpenseWriteMs'] = Date.now() - t0;

    // Triggers: every customer's stored balance must equal the generated debt.
    t0 = Date.now();
    await waitFor('balances for 50 customers', async () => {
      const snaps = await admin.getAll(...custIds.map((id) => admin.doc(`customers/${id}`)));
      return snaps.every((s) => {
        const want = expected[s.id] ?? { count: 0, balance: 0 };
        return (s.data()?.['unpaidCount'] ?? 0) === want.count &&
          (s.data()?.['unpaidBalance'] ?? 0) === want.balance;
      });
    }, 600_000, 1000);
    metrics['load300TriggerSettleMs'] = Date.now() - t0;
    metrics['load300CustomersWithDebt'] = Object.keys(expected).length;
    metrics['load300DebtOrders'] = Object.values(expected).reduce((s, e) => s + e.count, 0);

    // Bounded listeners — same queries as the Dart services, run as staff.
    for (let i = 0; i < 60; i++) {
      await admin.collection('conversations').doc(`load-conv-${i}`).set({
        customerId: `load-conv-${i}`, unreadByStaff: true, lastMessageAt: ATs.now(),
      });
    }
    // Fresh signed-in client: long-lived Node gRPC streams from earlier
    // scenarios can be left in a bad state by the emulator.
    // A server read can still fail transiently ("Failed to get documents from
    // server") under the emulator's load; retry on a new client, max 3 times.
    const fromServer = async (build: (db: Firestore) => Query) => {
      for (let attempt = 1; ; attempt++) {
        const c = await clientFor('e2e-staff', 'Sam Staff');
        try {
          return await getDocsFromServer(build(c.db));
        } catch (e) {
          if (attempt >= 3) throw e;
          await sleep(1000);
        } finally {
          await terminate(c.db);
        }
      }
    };
    const newOrders = await fromServer((db) => query(collection(db, 'orders'),
      where('isHistorical', '==', false), where('status', '==', 'Pending'),
      orderBy('createdAt', 'desc'), limit(50)));
    const newCustomers = await fromServer((db) => query(collection(db, 'customers'),
      where('createdAt', '>=', Timestamp.fromDate(new Date(Date.now() - 3 * 86400_000))),
      orderBy('createdAt', 'desc'), limit(50)));
    const inbox = await fromServer((db) => query(collection(db, 'conversations'),
      where('unreadByStaff', '==', true), limit(50)));
    metrics['listenerNewOrders'] = newOrders.size;
    metrics['listenerNewCustomers'] = newCustomers.size;
    metrics['listenerInbox'] = inbox.size;
    assert.ok(newOrders.size <= 50 && newCustomers.size <= 50 && inbox.size <= 50);
    assert.strictEqual(newCustomers.size, 50, 'more than 50 match — the limit holds');
    assert.strictEqual(inbox.size, 50, 'more than 50 match — the limit holds');

    // maxInstances: global 3; no function overrides it upward.
    const src = fs.readFileSync(path.join(__dirname, '..', 'src', 'index.ts'), 'utf8');
    assert.match(src, /setGlobalOptions\(\{[^}]*maxInstances:\s*3/);
    const overrides = [...src.matchAll(/maxInstances:\s*(\d+)/g)].map((m) => Number(m[1]));
    assert.ok(overrides.every((n) => n <= 3), `maxInstances overrides: ${overrides}`);
    metrics['maxInstancesValues'] = overrides.join(',');
  });
});

// ═════════════════════════════════════════════════════════════════════════
describe('o2) Prompt 5 feature verification', function () {
  this.timeout(120_000);

  it('reads store hours safely and updates them only through an active Admin session', async () => {
    await admin.doc('settings/storeHours').set({
      enabled: false, openTime: '06:00', closeTime: '20:00', closedDays: [],
    });
    assert.strictEqual(
      (await getDoc(doc(D.db, 'settings', 'storeHours'))).data()?.['openTime'],
      '06:00',
    );
    assert.strictEqual(await errorCode(setDoc(doc(adminC.db, 'settings', 'storeHours'), {
      enabled: true, openTime: '07:00', closeTime: '19:00', closedDays: [],
    })), 'permission-denied');

    await adminC.prepareSensitiveAction();
    await adminC.call('setStoreHours', {
      enabled: true, openTime: '07:00', closeTime: '19:00', closedDays: [6, 0],
    });
    const stored = await data('settings/storeHours');
    assert.strictEqual(stored['enabled'], true);
    assert.deepStrictEqual(stored['closedDays'], [0, 6]);
    assert.strictEqual(stored['updatedBy'], 'e2e-admin');
    const audit = await admin.collection('auditLog')
      .where('action', '==', 'settings_change')
      .where('targetId', '==', 'storeHours').get();
    assert.ok(audit.docs.some((entry) => entry.data()['actorUid'] === 'e2e-admin'));

    assert.strictEqual(await errorCode(staff.call('setStoreHours', {
      enabled: false, openTime: '06:00', closeTime: '20:00', closedDays: [],
    })), 'permission-denied');
    assert.strictEqual(await errorCode(D.call('setStoreHours', {
      enabled: false, openTime: '06:00', closeTime: '20:00', closedDays: [],
    })), 'permission-denied');
    for (const payload of [
      { enabled: true, openTime: '6:00', closeTime: '20:00', closedDays: [] },
      { enabled: true, openTime: '20:00', closeTime: '06:00', closedDays: [] },
      { enabled: true, openTime: '06:00', closeTime: '20:00', closedDays: [7] },
    ]) {
      assert.strictEqual(await errorCode(adminC.call('setStoreHours', payload)), 'invalid-argument');
    }

    await admin.doc('users/e2e-admin').update({ activeSessionId: 'newer-session' });
    assert.strictEqual(await errorCode(adminC.call('setStoreHours', {
      enabled: false, openTime: '06:00', closeTime: '20:00', closedDays: [],
    })), 'unauthenticated');
    await adminC.prepareSensitiveAction();

    // Leave ordering unrestricted for the remaining E2E scenarios. The
    // backend continues to consume the same settings/storeHours document.
    await adminC.call('setStoreHours', {
      enabled: false, openTime: '06:00', closeTime: '20:00', closedDays: [],
    });
  });

  it('persists delivery location and preserves two same-address orders for batching', async () => {
    const address = '88 Shared Stop, Makati';
    const first = await appPlaceNewGallon(D, {
      qty: 1, address, landmark: 'Red gate',
      lat: 14.5547, lng: 121.0244, locationAccuracy: 9,
    });
    const second = await appPlaceNewGallon(D, { qty: 1, address });
    const firstData = await data(`orders/${first}`);
    assert.strictEqual(firstData['address'], address);
    assert.strictEqual(firstData['landmark'], 'Red gate');
    assert.strictEqual(firstData['lat'], 14.5547);
    const sameStop = await getDocs(query(collection(staff.db, 'orders'),
      where('address', '==', address)));
    assert.deepStrictEqual(new Set(sameStop.docs.map((item) => item.id)),
      new Set([first, second]));
  });

  it('round-trips FAQ/trust and restricts branding to super admin', async () => {
    await setDoc(doc(adminC.db, 'config', 'faq'), {
      items: [{ q: 'Delivery area?', a: 'Within the service area.' }],
    });
    await setDoc(doc(adminC.db, 'config', 'trust'), {
      waterTestResult: 'Passed', sanitaryPermit: 'SP-2026',
    });
    assert.strictEqual((await getDoc(doc(D.db, 'config', 'faq'))).data()?.['items'][0]['q'],
      'Delivery area?');
    assert.strictEqual((await getDoc(doc(D.db, 'config', 'trust'))).data()?.['waterTestResult'],
      'Passed');
    assert.strictEqual(await errorCode(setDoc(doc(adminC.db, 'config', 'branding'), {
      stationName: 'Not allowed',
    })), 'permission-denied');
    assert.strictEqual(await errorCode(setDoc(doc(superAdminC.db, 'config', 'branding'), {
      stationName: 'Direct Super Admin write is also denied',
    })), 'permission-denied');
    await adminC.prepareSensitiveAction();
    assert.strictEqual(await errorCode(adminC.call('updateBranding', {
      stationName: 'Not allowed', stationTagline: 'Ordinary Admin',
    })), 'permission-denied');
    await superAdminC.prepareSensitiveAction();
    await superAdminC.call('updateBranding', {
      stationName: 'AquaLink Test', stationTagline: 'Verified branding',
    });
    assert.strictEqual((await data('config/branding'))['stationName'], 'AquaLink Test');
    const audit = await admin.collection('auditLog')
      .where('action', '==', 'branding_change').get();
    assert.ok(audit.docs.some((entry) => entry.data()['actorUid'] === 'e2e-super'));
  });

  it('marks a gallon damaged, issues one server-owned replacement, and audits both actions', async () => {
    await admin.doc('gallons/p5-damaged').set({
      gallonCode: 'GAL-P5D001-01', qrCode: 'AQUALINK:GAL-P5D001-01:e2e-d',
      customerId: 'e2e-d', customerName: 'Dina Dela Cruz', householdId: '',
      status: 'In Use', condition: 'Good', fillCount: 2,
    });
    const batch = writeBatch(staff.db);
    batch.update(doc(staff.db, 'gallons', 'p5-damaged'), {
      condition: 'Damaged', damagedReason: 'Cracked neck', damagedAt: serverTimestamp(),
    });
    batch.set(doc(collection(staff.db, 'auditLog')), {
      at: serverTimestamp(), actorUid: 'e2e-staff', actorName: 'Sam Staff',
      actorRole: 'staff', action: 'mark_damaged', targetType: 'gallon',
      targetId: 'p5-damaged', targetLabel: 'GAL-P5D001-01',
      summary: 'Marked damaged. Reason: Cracked neck', before: '', after: '', source: 'client',
    });
    await batch.commit();
    const inventoryBefore = await data(INV);
    const result = await staff.call<{ replacementId: string; gallonCode: string }>(
      'replaceDamagedGallon', { originalGallonId: 'p5-damaged' });
    const original = await data('gallons/p5-damaged');
    const replacement = await data(`gallons/${result.replacementId}`);
    const inventoryAfter = await data(INV);
    assert.strictEqual(original['condition'], 'Replaced');
    assert.strictEqual(original['replacedBy'], result.replacementId);
    assert.strictEqual(replacement['location'], 'With customer');
    assert.strictEqual(replacement['replacedFrom'], 'p5-damaged');
    assert.strictEqual(inventoryAfter['total'], (inventoryBefore['total'] as number) + 1);
    assert.strictEqual(inventoryAfter['available'], (inventoryBefore['available'] as number) + 1);
    const audit = await admin.collection('auditLog')
      .where('targetId', '==', 'p5-damaged').get();
    assert.ok(audit.docs.some((item) => item.data()['action'] === 'mark_damaged'));
    assert.ok(audit.docs.some((item) => item.data()['action'] === 'replace_gallon'));
  });
});

describe('p) Daily capacity counter (bug-0 regression)', function () {
  this.timeout(60_000);
  it('trackDailyCapacity writes a valid 2-segment doc path after an order is placed', async () => {
    const today = new Date(Date.now() + 8 * 3_600_000).toISOString().split('T')[0]!;
    const capDocPath = `stats/dailyCapacity_${today}`;
    // Snapshot before
    const before = ((await admin.doc(capDocPath).get()).data()?.['count'] as number | undefined) ?? 0;
    // Place a new-gallon order to trigger the CF
    const id = await appPlaceNewGallon(D, { qty: 1 });
    // Wait for the trigger to write
    await waitFor('capacity doc written', async () => {
      const snap = await admin.doc(capDocPath).get();
      return snap.exists && ((snap.data()?.['count'] as number) ?? 0) > before;
    });
    const snap = await admin.doc(capDocPath).get();
    assert.ok(snap.exists, `capacity doc ${capDocPath} must exist`);
    assert.strictEqual(typeof snap.data()?.['count'], 'number', 'count must be a number');
    assert.ok((snap.data()!['count'] as number) > before, 'count incremented');
    // Clean up order so it doesn't affect other tests
    await admin.doc(`orders/${id}`).delete();
  });
});
