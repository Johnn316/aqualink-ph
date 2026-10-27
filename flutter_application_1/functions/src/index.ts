import { initializeApp } from 'firebase-admin/app';
initializeApp();

import { onDocumentUpdated, onDocumentWritten } from 'firebase-functions/v2/firestore';
import { onCall, HttpsError }     from 'firebase-functions/v2/https';
import { onSchedule }             from 'firebase-functions/v2/scheduler';
import { logger }                 from 'firebase-functions/v2';
import { getFirestore, FieldValue, Timestamp } from 'firebase-admin/firestore';
import { getAuth }                from 'firebase-admin/auth';
import { uniSmsKey }              from './secrets';
import { sendSms }                from './sms';

// ── Stamp reward key mapping ──────────────────────────────────────────────────
const REWARD_STAMP_KEY: Record<string, string> = {
  'Small Bottle 500ml': 'smallBottle500ml',
  'Large Bottle 1L':    'largeBottle1L',
  'Half Refill':        'halfRefill',
  'Refill':             'refill',
  'New Gallon':         'newGallon',
};
const DEFAULT_STAMP_COSTS: Record<string, number> = {
  smallBottle500ml: 15,
  largeBottle1L:    25,
  halfRefill:       30,
  refill:           50,
  newGallon:        350,
};

// ── Auto trigger: SMS on order status change ──────────────────────────────────
export const onOrderStatusWrite = onDocumentUpdated(
  { document: 'orders/{orderId}', secrets: [uniSmsKey], region: 'asia-southeast1',
    maxInstances: 10, timeoutSeconds: 30 },
  async (event) => {
    const orderId = event.params['orderId'];
    const before  = event.data?.before.data() as Record<string, unknown> | undefined;
    const after   = event.data?.after.data()  as Record<string, unknown> | undefined;
    if (!before || !after) {
      logger.warn('onOrderStatusWrite: missing event data', { orderId });
      return;
    }

    const statusBefore = before['status'] as string | undefined;
    const statusAfter  = after['status']  as string | undefined;
    if (!statusAfter || statusBefore === statusAfter) return;

    logger.info('onOrderStatusWrite: status changed → calling sendSms', {
      orderId,
      from:          statusBefore ?? '(none)',
      to:            statusAfter,
      orderCategory: after['orderCategory'] ?? '(missing)',
      customerName:  after['customerName']  ?? '(missing)',
      manual:        false,
    });
    await sendSms(orderId, after, statusAfter, {
      manual: false,
      apiKey: uniSmsKey.value(),
    });
  },
);

// ── Auto trigger: award stamps on completed + paid order ──────────────────────
// 1 stamp per gallon for Refill and New Gallon orders only. Idempotent via
// stampsAwarded field. Reward redemption orders earn 0 stamps.
export const awardStampsForOrder = onDocumentUpdated(
  { document: 'orders/{orderId}', region: 'asia-southeast1',
    maxInstances: 10, timeoutSeconds: 60 },
  async (event) => {
    const orderId = event.params['orderId'];
    const after   = event.data?.after.data() as Record<string, unknown> | undefined;
    if (!after) return;

    if (after['stampsAwarded'] === true) return;
    if (after['isRewardRedemption'] === true) return;
    if (!['Delivered', 'Picked Up', 'Completed'].includes(after['status'] as string ?? '')) return;
    if (after['paymentStatus'] !== 'Paid') return;
    if (!['Refill', 'New Gallon'].includes(after['orderCategory'] as string ?? '')) return;

    const customerId = after['customerId'] as string | undefined;
    if (!customerId) return;

    const qty = (after['quantity'] as number | undefined) ?? 1;

    const db       = getFirestore();
    const orderRef = db.collection('orders').doc(orderId);
    const custRef  = db.collection('customers').doc(customerId);

    await db.runTransaction(async (tx) => {
      const [orderSnap, custSnap] = await Promise.all([
        tx.get(orderRef),
        tx.get(custRef),
      ]);
      if (!orderSnap.exists) return;
      if (orderSnap.data()?.['stampsAwarded'] === true) return;

      const current = (custSnap.data()?.['stamps'] as number | undefined) ?? 0;
      const newBal  = current + qty;

      tx.update(orderRef, { stampsAwarded: true });
      tx.update(custRef, { stamps: FieldValue.increment(qty), updatedAt: FieldValue.serverTimestamp() });
      tx.set(custRef.collection('stampLog').doc(), {
        type:    'earned',
        stamps:  qty,
        balance: newBal,
        orderId,
        at:      FieldValue.serverTimestamp(),
      });
    });

    logger.info('awardStampsForOrder: stamps awarded', { orderId, customerId, qty });
  },
);

// ── Manual callable: send SMS ─────────────────────────────────────────────────
export const notifyCustomerSms = onCall(
  { secrets: [uniSmsKey], region: 'asia-southeast1', maxInstances: 5, timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError('unauthenticated', 'Authentication required.');
    }

    const orderId = request.data?.['orderId'] as string | undefined;
    if (!orderId) {
      throw new HttpsError('invalid-argument', 'orderId is required.');
    }

    const db       = getFirestore();
    const userSnap = await db.collection('users').doc(request.auth.uid).get();
    const userData = userSnap.data();
    const role     = userData?.['role'] as string | undefined;
    if (role !== 'admin' && role !== 'staff') {
      throw new HttpsError('permission-denied', 'Only admin or staff can send SMS.');
    }

    const today           = new Date().toISOString().split('T')[0];
    const staffLimitRef   = db.doc(`smsManualLimit/${request.auth.uid}_${today}`);
    const staffLimitSnap  = await staffLimitRef.get();
    const staffSentToday  = (staffLimitSnap.data()?.['count'] as number) ?? 0;
    if (staffSentToday >= 30) {
      throw new HttpsError(
        'resource-exhausted',
        'Daily manual SMS limit (30) reached. Try again tomorrow.',
      );
    }

    const orderSnap = await db.collection('orders').doc(orderId).get();
    if (!orderSnap.exists) {
      throw new HttpsError('not-found', 'Order not found.');
    }
    const orderData = orderSnap.data() as Record<string, unknown>;
    const status    = orderData['status'] as string;

    const result = await sendSms(orderId, orderData, status, {
      manual:   true,
      staffUid: request.auth.uid,
      apiKey:   uniSmsKey.value(),
    });

    if (result.sent) {
      await staffLimitRef.set({ count: staffSentToday + 1, date: today }, { merge: true });
    }

    return { success: true, smsSent: result.sent, reason: result.reason };
  },
);

// ── Admin: set temporary password ─────────────────────────────────────────────
export const setTemporaryPassword = onCall(
  { region: 'asia-southeast1', maxInstances: 5, timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError('unauthenticated', 'Authentication required.');
    }

    const db         = getFirestore();
    const callerSnap = await db.collection('users').doc(request.auth.uid).get();
    const callerData = callerSnap.data();
    if (!callerData || callerData['role'] !== 'admin' || callerData['active'] === false) {
      throw new HttpsError('permission-denied', 'Only active admins can set temporary passwords.');
    }

    const targetUid = request.data?.['uid'] as string | undefined;
    if (!targetUid) {
      throw new HttpsError('invalid-argument', 'uid is required.');
    }

    const targetUserSnap = await db.collection('users').doc(targetUid).get();
    if (!targetUserSnap.exists) {
      throw new HttpsError('not-found', 'User not found.');
    }
    const targetData = targetUserSnap.data();
    if (targetData?.['role'] !== 'customer') {
      throw new HttpsError('invalid-argument', 'Temporary password can only be set for customer accounts.');
    }

    const since24h = new Date(Date.now() - 24 * 60 * 60 * 1000);

    const customerResetSnap = await db.collection('passwordResetLog')
      .where('targetUid', '==', targetUid)
      .where('createdAt', '>=', since24h)
      .get();
    if (customerResetSnap.size >= 3) {
      throw new HttpsError(
        'resource-exhausted',
        'This customer has already had 3 password resets in the last 24 hours. Try again later.',
      );
    }

    const adminResetSnap = await db.collection('passwordResetLog')
      .where('resetBy', '==', request.auth.uid)
      .where('createdAt', '>=', since24h)
      .get();
    if (adminResetSnap.size >= 10) {
      throw new HttpsError(
        'resource-exhausted',
        'You have reached the daily limit of 10 password resets. Try again tomorrow.',
      );
    }

    const rawChecks = request.data?.['verificationChecks'] as Record<string, unknown> | undefined;
    const verificationChecks = {
      phone:   rawChecks?.['phone']   === true,
      address: rawChecks?.['address'] === true,
      order:   rawChecks?.['order']   === true,
    };

    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789';
    let tempPassword = '';
    for (let i = 0; i < 8; i++) {
      tempPassword += chars[Math.floor(Math.random() * chars.length)];
    }

    await getAuth().updateUser(targetUid, { password: tempPassword });

    await db.collection('customers').doc(targetUid).update({
      mustChangePassword: true,
      updatedAt: FieldValue.serverTimestamp(),
    });

    await db.collection('passwordResetLog').add({
      resetBy:           request.auth.uid,
      resetByName:       callerData['name'] ?? '',
      resetByRole:       callerData['role'] ?? 'admin',
      targetUid,
      targetName:        targetData?.['name'] ?? '',
      type:              'admin_temp_password',
      verificationChecks,
      createdAt:         FieldValue.serverTimestamp(),
    });

    logger.info('setTemporaryPassword: temp password set', {
      resetBy:   request.auth.uid,
      targetUid,
    });

    return { tempPassword };
  },
);

// ── Reward redemption (stamp-based) ───────────────────────────────────────────
// Reads stamp cost SERVER-SIDE from config/rewards — ignores any client-sent cost.
// Deducts from stamps (not points). Writes to stampLog (not pointsLog).
export const redeemRewardOrder = onCall(
  { region: 'asia-southeast1', maxInstances: 5, timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError('unauthenticated', 'Authentication required.');
    }

    const db  = getFirestore();
    const uid = request.auth.uid;

    const userSnap = await db.collection('users').doc(uid).get();
    const userData = userSnap.data();
    if (!userData || userData['role'] !== 'customer') {
      throw new HttpsError('permission-denied', 'Only customers can redeem rewards.');
    }

    const rewardItem      = (request.data?.['rewardItem']      as string | undefined)?.trim();
    const orderType       = (request.data?.['orderType']       as string | undefined)?.trim();
    const deliveryAddress = (request.data?.['deliveryAddress'] as string | undefined)?.trim() ?? '';
    const notes           = (request.data?.['notes']           as string | undefined)?.trim() ?? '';

    if (!rewardItem || !orderType) {
      throw new HttpsError('invalid-argument', 'rewardItem and orderType are required.');
    }
    if (!['Delivery', 'Pick-up'].includes(orderType)) {
      throw new HttpsError('invalid-argument', 'orderType must be "Delivery" or "Pick-up".');
    }
    if (orderType === 'Delivery' && !deliveryAddress) {
      throw new HttpsError('invalid-argument', 'deliveryAddress is required for Delivery orders.');
    }

    // Read stamp cost server-side — client-sent cost is ignored.
    const rewardsSnap = await db.doc('config/rewards').get();
    const rewardsData = rewardsSnap.exists ? (rewardsSnap.data() ?? {}) : {};
    const stampKey    = REWARD_STAMP_KEY[rewardItem];
    if (!stampKey) {
      throw new HttpsError('invalid-argument', `Unknown reward item: ${rewardItem}`);
    }
    const stampCost = (rewardsData[stampKey] as number | undefined) ?? DEFAULT_STAMP_COSTS[stampKey] ?? 0;
    if (stampCost <= 0) {
      throw new HttpsError('internal', 'Invalid stamp cost for this reward.');
    }

    const orderRef = db.collection('orders').doc();

    await db.runTransaction(async (tx) => {
      const customerRef  = db.collection('customers').doc(uid);
      const customerSnap = await tx.get(customerRef);
      if (!customerSnap.exists) {
        throw new HttpsError('not-found', 'Customer record not found.');
      }
      const customerData = customerSnap.data()!;

      if (customerData['verified'] !== true) {
        throw new HttpsError(
          'permission-denied',
          'Account must be verified to redeem rewards. Visit the station or contact staff.',
        );
      }

      const currentStamps = (customerData['stamps'] as number | undefined) ?? 0;
      if (currentStamps < stampCost) {
        throw new HttpsError(
          'resource-exhausted',
          `Not enough stamps. You have ${currentStamps} stamps but need ${stampCost} stamps.`,
        );
      }

      const newBalance      = currentStamps - stampCost;
      const customerName    = (customerData['fullName'] as string) ?? '';
      const customerContact = (customerData['contact']  as string) ?? '';

      tx.update(customerRef, { stamps: FieldValue.increment(-stampCost), updatedAt: FieldValue.serverTimestamp() });

      tx.set(
        db.collection('customers').doc(uid).collection('stampLog').doc(),
        {
          type:       'redeemed',
          stamps:     -stampCost,
          balance:    newBalance,
          rewardItem,
          orderId:    orderRef.id,
          at:         FieldValue.serverTimestamp(),
          by:         uid,
        },
      );

      tx.set(orderRef, {
        customerId:         uid,
        customerName,
        customerContact,
        address:            orderType === 'Delivery' ? deliveryAddress : 'Pick-up at station',
        orderCategory:      rewardItem,
        type:               orderType,
        quantity:           1,
        amount:             0,
        paymentMethod:      'Stamps',
        paymentStatus:      'Paid',
        status:             'Pending',
        isHistorical:       false,
        isRewardRedemption: true,
        rewardItem,
        stampCost,
        notes,
        stampsAwarded:      true, // reward orders earn 0 stamps
        createdAt:          FieldValue.serverTimestamp(),
        updatedAt:          FieldValue.serverTimestamp(),
      });
    });

    logger.info('redeemRewardOrder: reward redeemed', { uid, rewardItem, stampCost });
    return { success: true };
  },
);

// ── Stamp migration helpers ───────────────────────────────────────────────────

type MigrationRow = {
  uid:      string;
  name:     string;
  earned:   number;
  deducted: number;
  final:    number;
  orderIds: string[];
};

async function computeMigrationPlan(
  db: ReturnType<typeof getFirestore>,
): Promise<MigrationRow[]> {
  const rewardsSnap = await db.doc('config/rewards').get();
  const rewardsData = rewardsSnap.exists ? (rewardsSnap.data() ?? {}) : {};
  const costs: Record<string, number> = {};
  for (const [item, key] of Object.entries(REWARD_STAMP_KEY)) {
    costs[item] = (rewardsData[key] as number | undefined) ?? DEFAULT_STAMP_COSTS[key] ?? 0;
  }

  const custSnap = await db.collection('customers').get();
  const plan: MigrationRow[] = [];

  for (const custDoc of custSnap.docs) {
    const uid      = custDoc.id;
    const custData = custDoc.data();

    const ordSnap = await db.collection('orders')
      .where('customerId', '==', uid)
      .where('paymentStatus', '==', 'Paid')
      .get();

    let earned = 0;
    const orderIds: string[] = [];
    for (const ord of ordSnap.docs) {
      const o = ord.data();
      if (o['stampsAwarded'] === true) continue;
      if (o['isRewardRedemption'] === true) continue;
      if (!['Delivered', 'Picked Up', 'Completed'].includes(o['status'] as string ?? '')) continue;
      if (!['Refill', 'New Gallon'].includes(o['orderCategory'] as string ?? '')) continue;
      earned += (o['quantity'] as number | undefined) ?? 1;
      orderIds.push(ord.id);
    }

    const logSnap = await db.collection('customers').doc(uid)
      .collection('pointsLog')
      .where('type', '==', 'redeemed')
      .get();

    let deducted = 0;
    for (const entry of logSnap.docs) {
      const item = entry.data()['rewardItem'] as string | undefined;
      if (item && costs[item] !== undefined) {
        deducted += costs[item];
      }
    }

    const final = Math.max(0, earned - deducted);

    if (earned > 0 || deducted > 0) {
      plan.push({
        uid,
        name: (custData['fullName'] as string) ?? uid,
        earned,
        deducted,
        final,
        orderIds,
      });
    }
  }

  return plan;
}

// ── Admin callable: dry-run stamp migration ───────────────────────────────────
// Returns per-customer report without writing anything.
export const stampMigrationDryRun = onCall(
  { region: 'asia-southeast1', maxInstances: 1, timeoutSeconds: 540 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Auth required.');
    const db = getFirestore();
    const callerSnap = await db.collection('users').doc(request.auth.uid).get();
    if (callerSnap.data()?.['role'] !== 'admin') {
      throw new HttpsError('permission-denied', 'Admin only.');
    }

    const plan = await computeMigrationPlan(db);
    return {
      dryRun: true,
      count:  plan.length,
      report: plan.map(({ uid, name, earned, deducted, final }) =>
        ({ uid, name, earned, deducted, final })),
    };
  },
);

// ── Admin callable: run stamp migration ──────────────────────────────────────
// Applies the plan: sets stamps, marks orders stampsAwarded, writes stampLog.
// Idempotent — orders already marked stampsAwarded are skipped.
export const stampMigrationRun = onCall(
  { region: 'asia-southeast1', maxInstances: 1, timeoutSeconds: 540 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Auth required.');
    const db = getFirestore();
    const callerSnap = await db.collection('users').doc(request.auth.uid).get();
    if (callerSnap.data()?.['role'] !== 'admin') {
      throw new HttpsError('permission-denied', 'Admin only.');
    }

    const plan = await computeMigrationPlan(db);

    const BATCH_SIZE = 400;
    let batch = db.batch();
    let ops   = 0;

    const flushIfNeeded = async () => {
      if (ops >= BATCH_SIZE) {
        await batch.commit();
        batch = db.batch();
        ops   = 0;
      }
    };

    for (const { uid, earned, deducted, final, orderIds } of plan) {
      const custRef = db.collection('customers').doc(uid);

      batch.update(custRef, { stamps: FieldValue.increment(final), updatedAt: FieldValue.serverTimestamp() });
      ops++;
      await flushIfNeeded();

      batch.set(custRef.collection('stampLog').doc(), {
        type:    'migration',
        stamps:  final,
        balance: final,
        note:    `Migration: ${earned} earned, ${deducted} deducted`,
        at:      FieldValue.serverTimestamp(),
      });
      ops++;
      await flushIfNeeded();

      for (const ordId of orderIds) {
        batch.update(db.collection('orders').doc(ordId), { stampsAwarded: true });
        ops++;
        await flushIfNeeded();
      }
    }
    if (ops > 0) await batch.commit();

    logger.info('stampMigrationRun: complete', { customersUpdated: plan.length });
    return {
      success:          true,
      customersUpdated: plan.length,
      report: plan.map(({ uid, name, earned, deducted, final }) =>
        ({ uid, name, earned, deducted, final })),
    };
  },
);

// ── Admin callable: reconcile stamp balances ─────────────────────────────────
// Recomputes each customer's correct balance from their stampLog and optionally
// writes it back. Idempotent — a second dry run shows no differences.

type ReconcileRow = {
  uid:     string;
  name:    string;
  current: number;
  correct: number;
  diff:    number;
};

export const reconcileStampBalances = onCall(
  { region: 'asia-southeast1', maxInstances: 1, timeoutSeconds: 540 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Auth required.');
    const db = getFirestore();
    const callerSnap = await db.collection('users').doc(request.auth.uid).get();
    if (callerSnap.data()?.['role'] !== 'admin') {
      throw new HttpsError('permission-denied', 'Admin only.');
    }

    const dryRun = request.data?.['dryRun'] === true;

    const custSnap = await db.collection('customers').get();
    const rows: ReconcileRow[] = [];

    for (const custDoc of custSnap.docs) {
      const uid     = custDoc.id;
      const name    = (custDoc.data()['fullName'] as string | undefined) ?? uid;
      const current = (custDoc.data()['stamps'] as number | undefined) ?? 0;

      const logSnap = await db.collection('customers').doc(uid)
        .collection('stampLog').get();

      let sum = 0;
      for (const entry of logSnap.docs) {
        sum += (entry.data()['stamps'] as number | undefined) ?? 0;
      }
      const correct = Math.max(0, sum);
      const diff    = correct - current;

      if (diff !== 0) {
        rows.push({ uid, name, current, correct, diff });
      }
    }

    if (dryRun) {
      return {
        dryRun: true,
        count:  rows.length,
        report: rows.map(({ uid, name, current, correct, diff }) =>
          ({ uid, name, current, correct, diff })),
      };
    }

    // Apply: set each customer's stamps to the log-derived correct value.
    // Runs transactions in parallel, 50 at a time, to stay within timeout.
    const CHUNK = 50;
    for (let i = 0; i < rows.length; i += CHUNK) {
      await Promise.all(rows.slice(i, i + CHUNK).map(async ({ uid, correct }) => {
        const custRef = db.collection('customers').doc(uid);
        await db.runTransaction(async (tx) => {
          await tx.get(custRef);
          tx.set(custRef, { stamps: correct, updatedAt: FieldValue.serverTimestamp() }, { merge: true });
        });
      }));
    }

    logger.info('reconcileStampBalances: complete', { customersFixed: rows.length });
    return {
      success:        true,
      customersFixed: rows.length,
      report:         rows.map(({ uid, name, current, correct, diff }) =>
        ({ uid, name, current, correct, diff })),
    };
  },
);

// ── Recompute customer unpaid balance on every order write ────────────────────
// Idempotent: queries all unpaid completed orders for the customer and writes
// the correct counts. Triggers on write (create/update/delete) so cancellations
// and late payments are handled automatically.
const UNPAID_COMPLETED = ['Delivered', 'Picked Up', 'Completed'];

export const recomputeUnpaidBalance = onDocumentWritten(
  { document: 'orders/{orderId}', region: 'asia-southeast1',
    maxInstances: 20, timeoutSeconds: 30 },
  async (event) => {
    const after  = event.data?.after?.data()  as Record<string, unknown> | undefined;
    const before = event.data?.before?.data() as Record<string, unknown> | undefined;

    const customerId = (after?.['customerId'] ?? before?.['customerId']) as string | undefined;
    if (!customerId) return;

    // Only recompute when payment or status changed — reduces fan-out on SMS-only updates.
    const statusChanged  = before?.['status']        !== after?.['status'];
    const paymentChanged = before?.['paymentStatus'] !== after?.['paymentStatus'];
    const isDelete       = !after;
    if (!statusChanged && !paymentChanged && !isDelete) return;

    const db   = getFirestore();
    const snap = await db.collection('orders')
      .where('customerId',    '==',    customerId)
      .where('paymentStatus', '==',    'Unpaid')
      .where('status',        'in',    UNPAID_COMPLETED)
      .get();

    const unpaidCount   = snap.size;
    const unpaidBalance = snap.docs.reduce(
      (sum, d) => sum + ((d.data()['amount'] as number | undefined) ?? 0),
      0,
    );

    try {
      await db.collection('customers').doc(customerId).update({
        unpaidCount,
        unpaidBalance,
        updatedAt: FieldValue.serverTimestamp(),
      });
    } catch (e: unknown) {
      // Customer doc may not exist for walk-in orders (customerId == '').
      logger.warn('recomputeUnpaidBalance: customer update skipped', { customerId, error: String(e) });
    }

    logger.info('recomputeUnpaidBalance: updated', { customerId, unpaidCount, unpaidBalance });
  },
);

// ── Auto-confirm order received after 24 h ────────────────────────────────────
export const autoConfirmOrderReceived = onSchedule(
  { schedule: 'every 60 minutes', region: 'asia-southeast1', timeoutSeconds: 120 },
  async () => {
    const db        = getFirestore();
    const cutoff    = new Date(Date.now() - 24 * 60 * 60 * 1000);

    const snap = await db.collection('orders')
      .where('status', 'in', ['Delivered', 'Picked Up'])
      .get();

    const batch = db.batch();
    let   count = 0;
    for (const doc of snap.docs) {
      const data = doc.data();
      if (data['customerConfirmedAt'] != null) continue;
      const deliveryTs =
        (data['statusHistory']?.['Delivered'] ?? data['statusHistory']?.['Picked Up'])
          ?.toDate?.() ??
        (data['updatedAt'] as Timestamp | undefined)?.toDate();
      if (!deliveryTs || deliveryTs > cutoff) continue;
      batch.update(doc.ref, { customerConfirmedAt: FieldValue.serverTimestamp() });
      count++;
    }
    if (count > 0) await batch.commit();
    logger.info('autoConfirmOrderReceived: auto-confirmed', { count });
  },
);
