/** Trusted Refill pickup verification against the Firestore emulator. */
import { initializeApp, getApps } from 'firebase-admin/app';
import { getFirestore, Timestamp } from 'firebase-admin/firestore';
import { describe, it, beforeEach } from 'mocha';
import * as assert from 'assert';
import {
  beginPickupVerificationCore,
  finalizeVerifiedPickupCore,
  markGallonsCollectedCore,
  verifyPickupGallonCore,
} from '../src/pickup';
import { requireSession } from '../src/session';

if (!process.env.FIRESTORE_EMULATOR_HOST) throw new Error('Run under the Firestore emulator.');
if (getApps().length === 0) initializeApp({ projectId: 'demo-aqualink' });
const db = getFirestore();

const ORDER = 'pickup-order';
const STAFF = 'pickup-staff';

async function clear() {
  for (const name of ['orders', 'gallons', 'users', 'pickupCollectionRequests']) {
    await db.recursiveDelete(db.collection(name));
  }
}

async function seed(extraOrder: Record<string, unknown> = {}) {
  const now = Timestamp.now();
  await Promise.all([
    db.doc(`users/${STAFF}`).set({
      role: 'staff', staffRole: 'Staff (all)', active: true, name: 'Sam Staff',
    }),
    db.doc('users/pickup-rider').set({
      role: 'staff', staffRole: 'Rider', active: true, name: 'Ria Rider',
    }),
    db.doc('users/pickup-refiller').set({
      role: 'staff', staffRole: 'Refiller', active: true, name: 'Rex Refiller',
    }),
    db.doc('users/pickup-cashier').set({
      role: 'staff', staffRole: 'Cashier', active: true, name: 'Casey Cashier',
    }),
    db.doc('users/pickup-customer').set({
      role: 'customer', active: true, name: 'Customer',
    }),
    db.doc('users/pickup-admin').set({
      role: 'admin', active: true, name: 'Ada Admin',
    }),
    db.doc('gallons/pickup-g1').set({
      gallonCode: 'GAL-PICKUP-01', qrCode: 'AQUALINK:GAL-PICKUP-01:customer-1',
      customerId: 'customer-1', householdId: 'house-1', activeOrderId: ORDER,
      status: 'In Use', condition: 'Good', location: 'With customer',
    }),
    db.doc('gallons/pickup-g2').set({
      gallonCode: 'GAL-PICKUP-02', qrCode: 'AQUALINK:GAL-PICKUP-02:customer-2',
      customerId: 'customer-2', householdId: 'house-1', activeOrderId: ORDER,
      status: 'In Use', condition: 'Good', location: 'With customer',
    }),
    db.doc(`orders/${ORDER}`).set({
      customerId: 'customer-1', customerName: 'Pickup Customer', householdId: 'house-1',
      orderCategory: 'Refill', type: 'Delivery', status: 'On the Way to Pick Up',
      quantity: 2, gallonIds: ['pickup-g1', 'pickup-g2'], gallonCodes: ['GAL-PICKUP-01', 'GAL-PICKUP-02'],
      paymentStatus: 'Unpaid', paymentMethod: 'Cash', amount: 70,
      isHistorical: false, createdAt: now, updatedAt: now,
      ...extraOrder,
    }),
  ]);
}

function requestId(label: string) {
  return `pickup_${label}_request`;
}

async function begin(uid = STAFF, id = requestId('begin'), sessionId?: string) {
  return beginPickupVerificationCore(db, uid, { orderId: ORDER, requestId: id, sessionId });
}

async function scan(attemptId: string, gallonId: string, index: number, uid = STAFF) {
  const gallon = (await db.doc(`gallons/${gallonId}`).get()).data() ?? {};
  return verifyPickupGallonCore(db, uid, {
    orderId: ORDER,
    attemptId,
    gallonId,
    method: 'qr',
    qrValue: String(gallon['qrCode'] ?? ''),
    requestId: requestId(`scan_${index}`),
  });
}

async function manual(attemptId: string, gallonId: string, index: number, uid = STAFF) {
  return verifyPickupGallonCore(db, uid, {
    orderId: ORDER,
    attemptId,
    gallonId,
    method: 'manual',
    manualReason: 'QR label is unreadable',
    requestId: requestId(`manual_${index}`),
  });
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

describe('trusted pickup verification core', () => {
  beforeEach(async () => {
    await clear();
    await seed();
  });

  it('persists QR evidence and atomically finalizes order, history and gallons once', async () => {
    const started = await begin();
    await scan(started.attemptId, 'pickup-g1', 1);
    const complete = await scan(started.attemptId, 'pickup-g2', 2);
    assert.strictEqual(complete.complete, true);

    const result = await finalizeVerifiedPickupCore(db, STAFF, {
      orderId: ORDER, attemptId: started.attemptId, requestId: requestId('finalize'),
    });
    assert.deepStrictEqual(result, { duplicate: false, status: 'Gallons Collected' });
    const retry = await finalizeVerifiedPickupCore(db, STAFF, {
      orderId: ORDER, attemptId: started.attemptId, requestId: requestId('finalize'),
    });
    assert.strictEqual(retry.duplicate, true);

    const order = (await db.doc(`orders/${ORDER}`).get()).data() ?? {};
    assert.strictEqual(order['status'], 'Gallons Collected');
    assert.strictEqual(order['handledBy'], STAFF);
    assert.strictEqual(order['statusHistory']['Gallons Collected_by'], 'Sam Staff');
    assert.strictEqual(order['pickupVerification']['state'], 'finalized');
    assert.strictEqual(order['pickupVerification']['entries'].length, 2);
    for (const id of ['pickup-g1', 'pickup-g2']) {
      const gallon = (await db.doc(`gallons/${id}`).get()).data() ?? {};
      assert.strictEqual(gallon['status'], 'At Station');
      assert.strictEqual(gallon['location'], 'At station · Refilling');
      assert.strictEqual(gallon['activeOrderId'], ORDER);
    }
  });

  it('marks linked gallons collected atomically without fabricating verification evidence', async () => {
    const result = await markGallonsCollectedCore(db, STAFF, {
      orderId: ORDER,
      requestId: requestId('one_click'),
    });
    assert.deepStrictEqual(result, { duplicate: false, status: 'Gallons Collected' });

    const order = (await db.doc(`orders/${ORDER}`).get()).data() ?? {};
    assert.strictEqual(order['status'], 'Gallons Collected');
    assert.strictEqual(order['handledBy'], STAFF);
    assert.strictEqual(order['statusHistory']['Gallons Collected_by'], 'Sam Staff');
    assert.strictEqual('pickupVerification' in order, false);
    for (const id of ['pickup-g1', 'pickup-g2']) {
      const gallon = (await db.doc(`gallons/${id}`).get()).data() ?? {};
      assert.strictEqual(gallon['status'], 'At Station');
      assert.strictEqual(gallon['location'], 'At station · Refilling');
      assert.strictEqual(gallon['activeOrderId'], ORDER);
    }
    const saved = (await db.doc(`pickupCollectionRequests/${ORDER}`).get()).data() ?? {};
    assert.strictEqual(saved['requestId'], requestId('one_click'));
    assert.deepStrictEqual(saved['gallonIds'], ['pickup-g1', 'pickup-g2']);
  });

  it('returns saved success only for the same actor and stable request ID', async () => {
    const request = {
      orderId: ORDER,
      requestId: requestId('stable_retry'),
    };
    await markGallonsCollectedCore(db, STAFF, request);
    assert.deepStrictEqual(
      await markGallonsCollectedCore(db, STAFF, request),
      { duplicate: true, status: 'Gallons Collected' },
    );
    await expectError(markGallonsCollectedCore(db, STAFF, {
      orderId: ORDER,
      requestId: requestId('different_retry'),
    }), 'already-exists');
    await expectError(markGallonsCollectedCore(db, 'pickup-rider', request), 'already-exists');
  });

  it('serializes concurrent one-click collection from different staff accounts', async () => {
    const attempts = await Promise.allSettled([
      markGallonsCollectedCore(db, STAFF, {
        orderId: ORDER, requestId: requestId('concurrent_one'),
      }),
      markGallonsCollectedCore(db, 'pickup-rider', {
        orderId: ORDER, requestId: requestId('concurrent_two'),
      }),
    ]);
    assert.strictEqual(attempts.filter((value) => value.status === 'fulfilled').length, 1);
    assert.strictEqual(attempts.filter((value) => value.status === 'rejected').length, 1);
    const requests = await db.collection('pickupCollectionRequests').get();
    assert.strictEqual(requests.size, 1);
    const order = (await db.doc(`orders/${ORDER}`).get()).data() ?? {};
    assert.strictEqual(order['status'], 'Gallons Collected');
  });

  it('applies one-click role, session, order and gallon validation without partial writes', async () => {
    await expectError(markGallonsCollectedCore(db, 'pickup-cashier', {
      orderId: ORDER, requestId: requestId('cashier'),
    }), 'permission-denied');
    await db.doc(`users/${STAFF}`).update({ activeSessionId: 'current-session' });
    await expectError(markGallonsCollectedCore(db, STAFF, {
      orderId: ORDER, requestId: requestId('stale'), sessionId: 'stale-session',
    }), 'unauthenticated');
    await db.doc(`users/${STAFF}`).update({ activeSessionId: 'current-session' });
    await db.doc('gallons/pickup-g2').update({ condition: 'Damaged' });
    await expectError(markGallonsCollectedCore(db, STAFF, {
      orderId: ORDER, requestId: requestId('damaged'), sessionId: 'current-session',
    }), 'failed-precondition');
    const order = (await db.doc(`orders/${ORDER}`).get()).data() ?? {};
    const first = (await db.doc('gallons/pickup-g1').get()).data() ?? {};
    assert.strictEqual(order['status'], 'On the Way to Pick Up');
    assert.strictEqual(first['status'], 'In Use');
    assert.strictEqual((await db.collection('pickupCollectionRequests').get()).size, 0);
  });

  it('supports authorized manual and mixed evidence without storing raw QR values', async () => {
    const started = await begin('pickup-rider');
    await manual(started.attemptId, 'pickup-g1', 1, 'pickup-rider');
    await scan(started.attemptId, 'pickup-g2', 2, 'pickup-refiller');
    const order = (await db.doc(`orders/${ORDER}`).get()).data() ?? {};
    const evidence = order['pickupVerification'];
    assert.strictEqual(evidence['overallMethod'], 'mixed');
    assert.strictEqual(evidence['entries'][0]['manualReason'], 'QR label is unreadable');
    assert.strictEqual('qrValue' in evidence['entries'][1], false);
  });

  it('requires a bounded manual reason and exact stored QR value', async () => {
    const started = await begin();
    await expectError(verifyPickupGallonCore(db, STAFF, {
      orderId: ORDER, attemptId: started.attemptId, gallonId: 'pickup-g1',
      method: 'manual', manualReason: 'no', requestId: requestId('short_reason'),
    }), 'invalid-argument', /reason/);
    await expectError(verifyPickupGallonCore(db, STAFF, {
      orderId: ORDER, attemptId: started.attemptId, gallonId: 'pickup-g1',
      method: 'qr', qrValue: 'AQUALINK:WRONG', requestId: requestId('wrong_qr'),
    }), 'failed-precondition', /does not match/);
  });

  it('makes ambiguous duplicate scans fail but accepts an exact request retry', async () => {
    const started = await begin();
    const first = await scan(started.attemptId, 'pickup-g1', 1);
    assert.strictEqual(first.duplicate, false);
    const same = await scan(started.attemptId, 'pickup-g1', 1);
    assert.strictEqual(same.duplicate, true);
    await expectError(scan(started.attemptId, 'pickup-g1', 9), 'already-exists');
  });

  it('rejects wrong-order and unknown linked gallons', async () => {
    const started = await begin();
    await db.doc('gallons/other-gallon').set({
      gallonCode: 'GAL-OTHER', qrCode: 'AQUALINK:GAL-OTHER:x', customerId: 'x',
      activeOrderId: 'other-order', status: 'In Use', condition: 'Good',
    });
    await expectError(verifyPickupGallonCore(db, STAFF, {
      orderId: ORDER, attemptId: started.attemptId, gallonId: 'other-gallon',
      method: 'qr', qrValue: 'AQUALINK:GAL-OTHER:x', requestId: requestId('wrong_order'),
    }), 'failed-precondition', /not linked/);
    await db.doc('gallons/pickup-g2').delete();
    await expectError(verifyPickupGallonCore(db, STAFF, {
      orderId: ORDER, attemptId: started.attemptId, gallonId: 'pickup-g2',
      method: 'qr', qrValue: 'AQUALINK:GAL-PICKUP-02:customer-2',
      requestId: requestId('missing_gallon'),
    }), 'not-found');
  });

  it('rejects missing, duplicated and quantity-mismatched gallon IDs', async () => {
    await db.doc(`orders/${ORDER}`).update({ gallonIds: [], quantity: 2 });
    await expectError(begin(), 'failed-precondition');
    await db.doc(`orders/${ORDER}`).update({ gallonIds: ['pickup-g1', 'pickup-g1'], quantity: 2 });
    await expectError(begin(), 'failed-precondition');
    await db.doc(`orders/${ORDER}`).update({ gallonIds: ['pickup-g1'], quantity: 2 });
    await expectError(begin(), 'failed-precondition');
  });

  it('accepts household ownership and rejects unrelated ownership or lock mismatches', async () => {
    const household = await begin();
    assert.strictEqual(household.expectedGallonIds.length, 2);
    await db.doc('gallons/pickup-g2').update({ householdId: 'other-house' });
    await expectError(begin(STAFF, requestId('ownership')), 'failed-precondition', /belong/);
    await db.doc('gallons/pickup-g2').update({ householdId: 'house-1', activeOrderId: 'other-order' });
    await expectError(begin(STAFF, requestId('lock')), 'failed-precondition', /not locked/);
    await db.doc('gallons/pickup-g2').update({ activeOrderId: null });
    await expectError(begin(STAFF, requestId('missing_lock')), 'failed-precondition', /not locked/);
  });

  it('rejects damaged, voided and order-conflicted gallons', async () => {
    await db.doc('gallons/pickup-g1').update({ status: 'Damaged' });
    await expectError(begin(), 'failed-precondition', /damaged or voided/);
    await db.doc('gallons/pickup-g1').update({ status: 'In Use', condition: 'Voided' });
    await expectError(begin(STAFF, requestId('voided')), 'failed-precondition', /damaged or voided/);
    await db.doc('gallons/pickup-g1').update({ condition: 'Good' });
    await db.doc(`orders/${ORDER}`).update({ gallonConflict: true });
    await expectError(begin(STAFF, requestId('conflict')), 'failed-precondition', /conflict/);
  });

  it('enforces active roles and current sessions', async () => {
    await expectError(begin('pickup-cashier'), 'permission-denied');
    await expectError(begin('pickup-customer'), 'permission-denied');
    await db.doc('users/pickup-rider').update({ active: false });
    await expectError(begin('pickup-rider'), 'permission-denied');
    const adminAttempt = await begin('pickup-admin', requestId('admin'));
    assert.ok(adminAttempt.attemptId);
    await db.doc(`orders/${ORDER}`).update({ pickupVerification: null });
    await db.doc(`users/${STAFF}`).update({ activeSessionId: 'current-session' });
    await expectError(requireSession(db, STAFF, { sessionId: 'stale-session' }), 'unauthenticated');
    await requireSession(db, STAFF, { sessionId: 'current-session' });
    await expectError(begin(STAFF, requestId('stale_core'), 'stale-session'), 'unauthenticated');
    const currentAttempt = await begin(STAFF, requestId('current_core'), 'current-session');
    assert.ok(currentAttempt.attemptId);
    await db.doc(`users/${STAFF}`).update({ activeSessionId: 'replacement-session' });
    await expectError(verifyPickupGallonCore(db, STAFF, {
      orderId: ORDER, attemptId: currentAttempt.attemptId, gallonId: 'pickup-g1',
      method: 'qr', qrValue: 'AQUALINK:GAL-PICKUP-01:customer-1',
      requestId: requestId('stale_verify'), sessionId: 'current-session',
    }), 'unauthenticated');
  });

  it('scopes retry IDs to the actor, order and attempt', async () => {
    const beginId = requestId('actor_begin');
    const started = await begin(STAFF, beginId);
    assert.strictEqual((await begin(STAFF, beginId)).duplicate, true);
    await expectError(begin('pickup-rider', beginId), 'already-exists');

    const scanId = requestId('actor_scan');
    const gallon = (await db.doc('gallons/pickup-g1').get()).data() ?? {};
    await verifyPickupGallonCore(db, STAFF, {
      orderId: ORDER, attemptId: started.attemptId, gallonId: 'pickup-g1',
      method: 'qr', qrValue: String(gallon['qrCode']), requestId: scanId,
    });
    await expectError(verifyPickupGallonCore(db, 'pickup-rider', {
      orderId: ORDER, attemptId: started.attemptId, gallonId: 'pickup-g1',
      method: 'qr', qrValue: String(gallon['qrCode']), requestId: scanId,
    }), 'already-exists');
    await expectError(verifyPickupGallonCore(db, STAFF, {
      orderId: ORDER, attemptId: started.attemptId, gallonId: 'pickup-g2',
      method: 'qr', qrValue: 'AQUALINK:GAL-PICKUP-02:customer-2', requestId: scanId,
    }), 'already-exists');

    await scan(started.attemptId, 'pickup-g2', 2, 'pickup-rider');
    const finalId = requestId('actor_final');
    await db.doc(`users/${STAFF}`).update({ activeSessionId: 'final-session' });
    await expectError(finalizeVerifiedPickupCore(db, STAFF, {
      orderId: ORDER, attemptId: started.attemptId, requestId: finalId,
      sessionId: 'stale-session',
    }), 'unauthenticated');
    await finalizeVerifiedPickupCore(db, STAFF, {
      orderId: ORDER, attemptId: started.attemptId, requestId: finalId,
      sessionId: 'final-session',
    });
    assert.strictEqual((await finalizeVerifiedPickupCore(db, STAFF, {
      orderId: ORDER, attemptId: started.attemptId, requestId: finalId,
      sessionId: 'final-session',
    })).duplicate, true);
    await expectError(finalizeVerifiedPickupCore(db, 'pickup-rider', {
      orderId: ORDER, attemptId: started.attemptId, requestId: finalId,
    }), 'failed-precondition', /already finalized/);
  });

  it('serializes concurrent begin and verify calls from different staff accounts', async () => {
    const begins = await Promise.allSettled([
      begin(STAFF, requestId('concurrent_begin_staff')),
      begin('pickup-rider', requestId('concurrent_begin_rider')),
    ]);
    const started = begins.find((result) => result.status === 'fulfilled');
    assert.ok(started && started.status === 'fulfilled');
    assert.strictEqual(begins.filter((result) => result.status === 'fulfilled').length, 1);
    assert.strictEqual(begins.filter((result) => result.status === 'rejected').length, 1);

    const gallon = (await db.doc('gallons/pickup-g1').get()).data() ?? {};
    const scans = await Promise.allSettled([
      verifyPickupGallonCore(db, STAFF, {
        orderId: ORDER, attemptId: started.value.attemptId, gallonId: 'pickup-g1',
        method: 'qr', qrValue: String(gallon['qrCode']),
        requestId: requestId('concurrent_scan_staff'),
      }),
      verifyPickupGallonCore(db, 'pickup-rider', {
        orderId: ORDER, attemptId: started.value.attemptId, gallonId: 'pickup-g1',
        method: 'qr', qrValue: String(gallon['qrCode']),
        requestId: requestId('concurrent_scan_rider'),
      }),
    ]);
    assert.strictEqual(scans.filter((result) => result.status === 'fulfilled').length, 1);
    assert.strictEqual(scans.filter((result) => result.status === 'rejected').length, 1);
    const order = (await db.doc(`orders/${ORDER}`).get()).data() ?? {};
    assert.strictEqual(order['pickupVerification']['entries'].length, 1);
  });

  it('invalidates evidence when the order or a gallon changes', async () => {
    const orderChanged = await begin();
    await scan(orderChanged.attemptId, 'pickup-g1', 1);
    await db.doc(`orders/${ORDER}`).update({ updatedAt: Timestamp.now(), notes: 'changed' });
    await expectError(scan(orderChanged.attemptId, 'pickup-g2', 2), 'failed-precondition', /changed/);
    const restarted = await begin();
    assert.notStrictEqual(restarted.attemptId, orderChanged.attemptId);
    assert.strictEqual(restarted.duplicate, false);

    await db.doc(`orders/${ORDER}`).update({ pickupVerification: null });
    const gallonChanged = await begin(STAFF, requestId('gallon_change'));
    await scan(gallonChanged.attemptId, 'pickup-g1', 3);
    await scan(gallonChanged.attemptId, 'pickup-g2', 4);
    await db.doc('gallons/pickup-g2').update({ activeOrderId: 'other-order' });
    await expectError(finalizeVerifiedPickupCore(db, STAFF, {
      orderId: ORDER, attemptId: gallonChanged.attemptId, requestId: requestId('stale_final'),
    }), 'failed-precondition', /not locked/);
  });

  it('has no partial writes when final validation fails', async () => {
    const started = await begin();
    await scan(started.attemptId, 'pickup-g1', 1);
    await scan(started.attemptId, 'pickup-g2', 2);
    await db.doc('gallons/pickup-g2').update({ condition: 'Damaged' });
    await expectError(finalizeVerifiedPickupCore(db, STAFF, {
      orderId: ORDER, attemptId: started.attemptId, requestId: requestId('no_partial'),
    }), 'failed-precondition');
    const order = (await db.doc(`orders/${ORDER}`).get()).data() ?? {};
    const first = (await db.doc('gallons/pickup-g1').get()).data() ?? {};
    assert.strictEqual(order['status'], 'On the Way to Pick Up');
    assert.strictEqual(order['pickupVerification']['state'], 'draft');
    assert.strictEqual(first['status'], 'In Use');
    assert.strictEqual(first['location'], 'With customer');
  });

  it('serializes concurrent finalization and never repeats successful effects', async () => {
    const started = await begin();
    await scan(started.attemptId, 'pickup-g1', 1);
    await scan(started.attemptId, 'pickup-g2', 2);
    const [first, second] = await Promise.allSettled([
      finalizeVerifiedPickupCore(db, STAFF, {
        orderId: ORDER, attemptId: started.attemptId, requestId: requestId('concurrent_a'),
      }),
      finalizeVerifiedPickupCore(db, 'pickup-rider', {
        orderId: ORDER, attemptId: started.attemptId, requestId: requestId('concurrent_b'),
      }),
    ]);
    const fulfilled = [first, second].filter((result) => result.status === 'fulfilled');
    const rejected = [first, second].filter((result) => result.status === 'rejected');
    assert.strictEqual(fulfilled.length, 1);
    assert.strictEqual(rejected.length, 1);
    const order = (await db.doc(`orders/${ORDER}`).get()).data() ?? {};
    assert.strictEqual(order['status'], 'Gallons Collected');
    assert.strictEqual(Object.keys(order['statusHistory']).filter((key) => key === 'Gallons Collected').length, 1);
  });
});
