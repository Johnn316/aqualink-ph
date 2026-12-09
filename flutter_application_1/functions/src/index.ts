import { initializeApp } from 'firebase-admin/app';
initializeApp();

import { randomBytes }            from 'crypto';
import { onDocumentCreated, onDocumentUpdated, onDocumentWritten } from 'firebase-functions/v2/firestore';
import { onCall, HttpsError }     from 'firebase-functions/v2/https';
import { onSchedule }             from 'firebase-functions/v2/scheduler';
import { logger, setGlobalOptions } from 'firebase-functions/v2';

setGlobalOptions({ region: 'asia-southeast1', maxInstances: 3, memory: '256MiB', cpu: 'gcf_gen1' });
import {
  getFirestore, FieldValue, Timestamp, DocumentReference, QueryDocumentSnapshot, DocumentData,
} from 'firebase-admin/firestore';
import { getAuth }                from 'firebase-admin/auth';
import { uniSmsKey }              from './secrets';
import { sendSms }                from './sms';
import { parseRefillRequest, placeRefillOrderCore, orderCode } from './refill';
import {
  actorFor, archiveItemCore, restoreItemCore, deleteArchivedCore, emptyArchiveCore,
  purgeArchiveCore, requireAdmin, requireSuperAdmin, writeAudit,
} from './archive';
import { requireSession } from './session';
import {
  manageStaffAccountCore, requireRecentAuth, setTemporaryPasswordCore, updateBrandingCore,
} from './admin_security';
import { collectPaymentCore, parseCollectPaymentRequest } from './payment';
import {
  beginPickupVerificationCore,
  finalizeVerifiedPickupCore,
  markGallonsCollectedCore,
  verifyPickupGallonCore,
} from './pickup';
import { finalizeDeliveryCore } from './delivery';
import { setStoreHoursCore } from './store_hours';
import {
  orderSearchKeys, customerSearchKeys, gallonSearchKeys, sameKeys, backfillSearchKeysCore,
  customerListFields, gallonListFields,
} from './search';

// ── Stamp reward key mapping ──────────────────────────────────────────────────
const REWARD_STAMP_KEY: Record<string, string> = {
  'Small Bottle 500ml': 'smallBottle500ml',
  'Large Bottle 1L':    'largeBottle1L',
  'Half Refill':        'halfRefill',
  'Refill':             'refill',
  'New Gallon':         'newGallon',
};
// Reward item → inventory record it consumes. Refill / Half Refill use the
// customer's own gallon, so they deduct nothing.
export const REWARD_INVENTORY: Record<string, string> = {
  'Small Bottle 500ml': 'Small Bottle 500ml',
  'Large Bottle 1L':    'Large Bottle 1L',
  'New Gallon':         '5-Gallon Container',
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
  { document: 'orders/{orderId}', secrets: [uniSmsKey], timeoutSeconds: 30 },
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

// ── Auto trigger: welcome message on new customer ────────────────────────────
export const onCustomerCreated = onDocumentCreated(
  { document: 'customers/{customerId}', timeoutSeconds: 30 },
  async (event) => {
    const customerId = event.params['customerId'];
    const data = event.data?.data() as Record<string, unknown> | undefined;
    if (!data) return;
    const name      = ((data['fullName'] as string | undefined) ?? '').trim();
    const firstName = name.split(' ')[0] || 'there';
    const db        = getFirestore();
    const convoRef  = db.collection('conversations').doc(customerId);
    const msgRef    = convoRef.collection('messages').doc();
    const text = `Hi ${firstName}! 👋 Welcome to AquaLink PH. Place your first refill order and we'll deliver fresh water right to your door. Have questions? Just message us here anytime!`;
    const batch = db.batch();
    batch.set(msgRef, {
      text,
      senderId:   'system',
      senderRole: 'staff',
      senderName: 'AquaLink PH',
      at:         FieldValue.serverTimestamp(),
      read:       false,
    });
    batch.set(convoRef, {
      customerId,
      customerName:     name || 'Customer',
      lastMessage:      text,
      lastMessageAt:    FieldValue.serverTimestamp(),
      unreadByCustomer: true,
    }, { merge: true });
    await batch.commit();
    logger.info('onCustomerCreated: welcome message sent', { customerId });
  },
);

// ── Auto trigger: award stamps on completed + paid order ──────────────────────
// 1 stamp per gallon for Refill and New Gallon orders only. Idempotent via
// stampsAwarded field. Reward redemption orders earn 0 stamps.
export const awardStampsForOrder = onDocumentUpdated(
  { document: 'orders/{orderId}', timeoutSeconds: 60 },
  async (event) => {
    const orderId = event.params['orderId'];
    const after   = event.data?.after.data() as Record<string, unknown> | undefined;
    if (!after) return;

    if (after['stampsAwarded'] === true) return;
    if (after['isRewardRedemption'] === true) return;
    // Logbook (paper) records never earn stamps — creating one doesn't fire
    // this trigger, so editing one must not award them either.
    if (after['isHistorical'] === true) return;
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
// Staff collection: trusted, idempotent partial/full payment.
export const collectPayment = onCall(
  { timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError('unauthenticated', 'Authentication required.');
    }
    const db = getFirestore();
    await requireSession(db, request.auth.uid, request.data);
    const actor = await actorFor(db, request.auth.uid);
    const parsed = parseCollectPaymentRequest(request.data);
    const result = await collectPaymentCore(db, actor, parsed);
    logger.info('collectPayment: payment reconciled', {
      actorUid: actor.uid,
      requestId: parsed.requestId,
      orderCount: result.allocations.length,
      amountReceived: result.amountReceived,
      duplicate: result.duplicate,
    });
    return result;
  },
);

export const notifyCustomerSms = onCall(
  { secrets: [uniSmsKey], timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError('unauthenticated', 'Authentication required.');
    }
    // Newest login wins: refuse calls from a device that was signed out.
    await requireSession(getFirestore(), request.auth.uid, request.data);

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

    const configSnap2     = await db.doc('config/sms').get();
    const smsConfig2      = (configSnap2.data() ?? {}) as Record<string, unknown>;
    const demoMode2       = (smsConfig2['demoMode'] as boolean) ?? true;
    const maxManualPerDay = (smsConfig2['maxManualPerDay'] as number) ?? 200;
    const today           = new Date().toISOString().split('T')[0];
    const staffLimitRef   = db.doc(`smsManualLimit/${request.auth.uid}_${today}`);
    const staffSentToday  = demoMode2 ? 0 : ((await staffLimitRef.get()).data()?.['count'] as number) ?? 0;
    if (!demoMode2 && staffSentToday >= maxManualPerDay) {
      throw new HttpsError(
        'resource-exhausted',
        `Daily manual SMS limit (${maxManualPerDay}) reached. Try again tomorrow.`,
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

// ── Callable: fetch UniSMS credit balance ────────────────────────────────────
export const getSmsCredits = onCall(
  { secrets: [uniSmsKey], timeoutSeconds: 15 },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError('unauthenticated', 'Authentication required.');
    }
    // Newest login wins: refuse calls from a device that was signed out.
    await requireSession(getFirestore(), request.auth.uid, request.data);
    const db       = getFirestore();
    const userSnap = await db.collection('users').doc(request.auth.uid).get();
    const role     = userSnap.data()?.['role'] as string | undefined;
    if (role !== 'admin' && role !== 'staff') {
      throw new HttpsError('permission-denied', 'Only admin or staff can check credits.');
    }
    const { fetchUniSmsCredits } = await import('./sms');
    const credits = await fetchUniSmsCredits(uniSmsKey.value());
    return { credits };
  },
);

// ── Admin: set temporary password ─────────────────────────────────────────────
export const setTemporaryPassword = onCall(
  { timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError('unauthenticated', 'Authentication required.');
    }
    const db = getFirestore();
    await requireSession(db, request.auth.uid, request.data);
    requireRecentAuth(request.auth.token.auth_time);
    const payload = request.data && typeof request.data === 'object'
      ? request.data as Record<string, unknown> : {};
    const result = await setTemporaryPasswordCore(db, getAuth(), request.auth.uid, payload);
    logger.info('setTemporaryPassword: temporary credential issued', {
      resetBy: request.auth.uid,
      targetUid: request.data?.['uid'],
    });
    return result;
  },
);

export const manageStaffAccount = onCall({ timeoutSeconds: 30 }, async (request) => {
  if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
  const db = getFirestore();
  await requireSession(db, request.auth.uid, request.data);
  requireRecentAuth(request.auth.token.auth_time);
  return manageStaffAccountCore(
    db,
    await actorFor(db, request.auth.uid),
    request.data && typeof request.data === 'object'
      ? request.data as Record<string, unknown> : {},
  );
});

export const updateBranding = onCall({ timeoutSeconds: 30 }, async (request) => {
  if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
  const db = getFirestore();
  await requireSession(db, request.auth.uid, request.data);
  requireRecentAuth(request.auth.token.auth_time);
  return updateBrandingCore(
    db,
    await actorFor(db, request.auth.uid),
    request.data && typeof request.data === 'object'
      ? request.data as Record<string, unknown> : {},
  );
});

// ── Reward redemption (stamp-based) ───────────────────────────────────────────
// Reads stamp cost SERVER-SIDE from config/rewards — ignores any client-sent cost.
// Deducts from stamps (not points). Writes to stampLog (not pointsLog).
export const redeemRewardOrder = onCall(
  { timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError('unauthenticated', 'Authentication required.');
    }
    // Newest login wins: refuse calls from a device that was signed out.
    await requireSession(getFirestore(), request.auth.uid, request.data);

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

    // Items 4, 5, 7: block when closed / outside hours / at daily capacity.
    await checkNotClosed(db);
    await checkStoreOpen(db);
    await checkDailyCapacity(db);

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
    const invName  = REWARD_INVENTORY[rewardItem];

    await db.runTransaction(async (tx) => {
      const customerRef  = db.collection('customers').doc(uid);
      const customerSnap = await tx.get(customerRef);
      // Inventory read must precede every write in the transaction.
      const invSnap = invName
        ? await tx.get(db.collection('inventory').where('name', '==', invName).limit(1))
        : null;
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

      // Stock: deduct one unit of the matching item; refuse when it is out of
      // stock; with no stock record at all, deduct nothing and say so.
      let inventoryFields: Record<string, unknown> = {};
      if (invName && invSnap && !invSnap.empty) {
        const inv   = invSnap.docs[0];
        const avail = (inv.data()['available'] as number | undefined) ?? 0;
        if (avail < 1) {
          throw new HttpsError('resource-exhausted', `${rewardItem} is out of stock right now.`);
        }
        tx.update(inv.ref, {
          available: avail - 1,
          outInUse:  ((inv.data()['outInUse'] as number | undefined) ?? 0) + 1,
          updatedAt: FieldValue.serverTimestamp(),
        });
        inventoryFields = { inventoryItemName: invName, inventoryDeducted: true };
      } else if (invName) {
        inventoryFields = { inventoryNote: `No stock record for ${invName} — nothing deducted.` };
      }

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
        // Own category — never "New Gallon": rewards are not sales.
        orderCategory:      'Reward',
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
        ...inventoryFields,
        createdAt:          FieldValue.serverTimestamp(),
        updatedAt:          FieldValue.serverTimestamp(),
      });
    });

    logger.info('redeemRewardOrder: reward redeemed', { uid, rewardItem, stampCost });
    return { success: true };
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
  { maxInstances: 1, timeoutSeconds: 540 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Auth required.');
    // Newest login wins: refuse calls from a device that was signed out.
    await requireSession(getFirestore(), request.auth.uid, request.data);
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

// ── Debt definition (single source of truth) ──────────────────────────────
// An order is debt ("utang") only when it is a live (non-logbook) order,
// paymentStatus 'Unpaid', and already handed over: Delivered / Picked Up /
// Completed. Pending..In Transit cash orders are "Pay on delivery", not
// debt; Cancelled orders are never debt; isHistorical (paper logbook)
// records are excluded everywhere operational. Mirrors
// lib/core/orders/order_debt.dart.
function isDebtOrder(d: Record<string, unknown>): boolean {
  return d['isHistorical'] !== true &&
    d['paymentStatus'] === 'Unpaid' &&
    UNPAID_COMPLETED.includes((d['status'] as string | undefined) ?? '');
}

// What is still owed on an order: amount minus any partial payments so far.
function debtAmount(d: Record<string, unknown>): number {
  const amount = (d['amount'] as number | undefined) ?? 0;
  const paid   = (d['amountPaid'] as number | undefined) ?? 0;
  return Math.max(0, amount - paid);
}

function sumDebt(docs: QueryDocumentSnapshot[]): { count: number; balance: number } {
  let count = 0;
  let balance = 0;
  for (const doc of docs) {
    const d = doc.data();
    if (!isDebtOrder(d)) continue;
    count++;
    balance += debtAmount(d);
  }
  return { count, balance };
}

export const recomputeUnpaidBalance = onDocumentWritten(
  { document: 'orders/{orderId}', timeoutSeconds: 30 },
  async (event) => {
    const after  = event.data?.after?.data()  as Record<string, unknown> | undefined;
    const before = event.data?.before?.data() as Record<string, unknown> | undefined;

    const customerId = (after?.['customerId'] ?? before?.['customerId']) as string | undefined;
    if (!customerId) return;

    // Only recompute when payment or status changed — reduces fan-out on SMS-only updates.
    const statusChanged  = before?.['status']        !== after?.['status'];
    const paymentChanged = before?.['paymentStatus'] !== after?.['paymentStatus'] ||
      before?.['amountPaid'] !== after?.['amountPaid'];
    const isDelete       = !after;
    if (!statusChanged && !paymentChanged && !isDelete) return;

    const db   = getFirestore();
    const snap = await db.collection('orders')
      .where('customerId',    '==',    customerId)
      .where('paymentStatus', '==',    'Unpaid')
      .where('status',        'in',    UNPAID_COMPLETED)
      .get();

    const { count: unpaidCount, balance: unpaidBalance } = sumDebt(snap.docs);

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

    // Household aggregate: recompute if the order carries a householdId.
    const orderHouseholdId = (
      (after?.['householdId'] ?? before?.['householdId']) as string | undefined
    );
    if (orderHouseholdId) {
      const hSnap = await db.collection('orders')
        .where('householdId',    '==', orderHouseholdId)
        .where('paymentStatus', '==', 'Unpaid')
        .where('status',        'in', UNPAID_COMPLETED)
        .get();
      const { count: hUnpaidCount, balance: hUnpaidBalance } = sumDebt(hSnap.docs);
      try {
        await db.collection('households').doc(orderHouseholdId).update({
          unpaidCount:   hUnpaidCount,
          unpaidBalance: hUnpaidBalance,
          updatedAt:     FieldValue.serverTimestamp(),
        });
      } catch (e: unknown) {
        logger.warn('recomputeUnpaidBalance: household update skipped',
          { orderHouseholdId, error: String(e) });
      }
      logger.info('recomputeUnpaidBalance: household updated',
        { orderHouseholdId, hUnpaidCount, hUnpaidBalance });
    }
  },
);

// ── Auto-confirm order received after 24 h ────────────────────────────────────
export const autoConfirmOrderReceived = onSchedule(
  { schedule: 'every 60 minutes', timeoutSeconds: 120 },
  async () => {
    const db        = getFirestore();
    const cutoff    = new Date(Date.now() - 24 * 60 * 60 * 1000);

    // Only orders touched in the last 7 days: the job runs hourly, so anything
    // delivered more than 24 h ago has had ~6 days of chances already. Keeps
    // the hourly read cost flat instead of growing with every past delivery.
    // Index: orders [status ASC, updatedAt ASC].
    const since = new Date(Date.now() - 7 * 24 * 60 * 60 * 1000);
    const snap = await db.collection('orders')
      .where('status', 'in', ['Delivered', 'Picked Up'])
      .where('updatedAt', '>=', since)
      .get();

    let batch = db.batch();
    let inBatch = 0;
    let count = 0;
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
      if (++inBatch === 400) { await batch.commit(); batch = db.batch(); inBatch = 0; }
    }
    if (inBatch > 0) await batch.commit();
    logger.info('autoConfirmOrderReceived: auto-confirmed', { count });
  },
);

// ════════════════════════════════════════════════════════════════════════════
// Household callables
// All household writes go through these functions; clients cannot write
// households docs directly (Firestore rules deny all client writes).
// ════════════════════════════════════════════════════════════════════════════

async function requireCustomerRole(
  db: ReturnType<typeof getFirestore>,
  uid: string,
): Promise<void> {
  const snap = await db.collection('users').doc(uid).get();
  if (snap.data()?.['role'] !== 'customer') {
    throw new HttpsError('permission-denied', 'Only customers can perform this action.');
  }
}

// Recompute unpaidCount/unpaidBalance for a customer and optionally a household.
// Called after member removal/leave so the balances reflect the post-removal state.
async function recomputeBalances(
  db: ReturnType<typeof getFirestore>,
  customerId: string,
  householdId?: string,
): Promise<void> {
  const UNPAID_STATUSES = ['Delivered', 'Picked Up', 'Completed'];

  const custSnap = await db.collection('orders')
    .where('customerId', '==', customerId)
    .where('paymentStatus', '==', 'Unpaid')
    .where('status', 'in', UNPAID_STATUSES)
    .get();
  const { count: unpaidCount, balance: unpaidBalance } = sumDebt(custSnap.docs);
  try {
    await db.collection('customers').doc(customerId).update({
      unpaidCount, unpaidBalance, updatedAt: FieldValue.serverTimestamp(),
    });
  } catch (_) {}

  if (householdId) {
    const hSnap = await db.collection('orders')
      .where('householdId', '==', householdId)
      .where('paymentStatus', '==', 'Unpaid')
      .where('status', 'in', UNPAID_STATUSES)
      .get();
    const { count: hCount, balance: hBalance } = sumDebt(hSnap.docs);
    try {
      await db.collection('households').doc(householdId).update({
        unpaidCount: hCount, unpaidBalance: hBalance,
        updatedAt: FieldValue.serverTimestamp(),
      });
    } catch (_) {}
  }
}

// Display info for the household card, kept on the household doc because
// members cannot read each other's customer docs.
function memberEntry(name: string, role: 'owner' | 'member', joinedAt?: unknown) {
  // undefined = now; null = unknown (pre-existing members).
  return { name, role, joinedAt: joinedAt === undefined ? FieldValue.serverTimestamp() : joinedAt };
}

// The requester's own view of their latest join request, on their customer
// doc (server-managed; rules block client writes). Drives the Home banner:
// pending / approved / declined.
function joinRequestState(hid: string, householdName: string,
    status: 'pending' | 'approved' | 'declined') {
  return { householdId: hid, householdName, status, updatedAt: FieldValue.serverTimestamp() };
}

// ── createHousehold(name) ─────────────────────────────────────────────────────
export const createHousehold = onCall(
  { timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
    const db  = getFirestore();
    const uid = request.auth.uid;
    await requireCustomerRole(db, uid);

    const name = ((request.data?.['name'] as string | undefined) ?? '').trim();
    if (!name || name.length > 40) {
      throw new HttpsError('invalid-argument', 'Household name must be 1–40 characters.');
    }

    const custRef  = db.collection('customers').doc(uid);
    const custSnap = await custRef.get();
    if (!custSnap.exists) throw new HttpsError('not-found', 'Customer record not found.');
    if (custSnap.data()?.['householdId']) {
      throw new HttpsError('already-exists', 'You are already a member of a household.');
    }

    const address = (custSnap.data()?.['address'] as string | undefined) ?? '';
    const hRef    = db.collection('households').doc();

    await db.runTransaction(async (tx) => {
      tx.set(hRef, {
        name,
        ownerUid:      uid,
        memberUids:    [uid],
        members: {
          [uid]: memberEntry(
            (custSnap.data()?.['fullName'] as string | undefined) ?? '', 'owner'),
        },
        address,
        createdAt:     FieldValue.serverTimestamp(),
        updatedAt:     FieldValue.serverTimestamp(),
        unpaidCount:   0,
        unpaidBalance: 0,
      });
      tx.update(custRef, {
        householdId:   hRef.id,
        householdRole: 'owner',
        updatedAt:     FieldValue.serverTimestamp(),
      });
    });

    logger.info('createHousehold', { uid, householdId: hRef.id });
    return { householdId: hRef.id };
  },
);

// ── renameHousehold(name) ─────────────────────────────────────────────────────
export const renameHousehold = onCall(
  { timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
    const db  = getFirestore();
    const uid = request.auth.uid;
    await requireCustomerRole(db, uid);

    const name = ((request.data?.['name'] as string | undefined) ?? '').trim();
    if (!name || name.length > 40) {
      throw new HttpsError('invalid-argument', 'Household name must be 1–40 characters.');
    }

    const custSnap = await db.collection('customers').doc(uid).get();
    const hid      = custSnap.data()?.['householdId'] as string | undefined;
    if (!hid) throw new HttpsError('not-found', 'You are not in a household.');

    const hSnap = await db.collection('households').doc(hid).get();
    if (!hSnap.exists) throw new HttpsError('not-found', 'Household not found.');
    if (hSnap.data()?.['ownerUid'] !== uid) {
      throw new HttpsError('permission-denied', 'Only the owner can rename the household.');
    }

    const batch = db.batch();
    batch.update(db.collection('households').doc(hid), {
      name,
      updatedAt: FieldValue.serverTimestamp(),
    });
    // Sync name on any active (non-revoked) invite tokens
    const tokenSnap = await db.collection('inviteTokens')
      .where('householdId', '==', hid)
      .where('revoked', '==', false)
      .get();
    for (const t of tokenSnap.docs) {
      batch.update(t.ref, { householdName: name });
    }
    await batch.commit();

    return { success: true };
  },
);

// ── createInvite() → { token, link } ─────────────────────────────────────────
export const createInvite = onCall(
  { timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
    const db  = getFirestore();
    const uid = request.auth.uid;
    await requireCustomerRole(db, uid);

    const custSnap = await db.collection('customers').doc(uid).get();
    const hid      = custSnap.data()?.['householdId'] as string | undefined;
    if (!hid) throw new HttpsError('not-found', 'You are not in a household.');

    const hSnap = await db.collection('households').doc(hid).get();
    if (!hSnap.exists) throw new HttpsError('not-found', 'Household not found.');
    if (hSnap.data()?.['ownerUid'] !== uid) {
      throw new HttpsError('permission-denied', 'Only the owner can create invite links.');
    }

    const token      = randomBytes(16).toString('hex'); // 32 hex chars
    const expiresAt  = new Date(Date.now() + 48 * 60 * 60 * 1000);
    const hName      = (hSnap.data()?.['name'] as string) ?? '';
    const expTs      = Timestamp.fromDate(expiresAt);

    await db.runTransaction(async (tx) => {
      tx.set(db.collection('households').doc(hid).collection('invites').doc(token), {
        token,
        createdBy: uid,
        expiresAt: expTs,
        revoked:   false,
        createdAt: FieldValue.serverTimestamp(),
      });
      tx.set(db.collection('inviteTokens').doc(token), {
        householdId:   hid,
        householdName: hName,
        expiresAt:     expTs,
        revoked:       false,
        createdAt:     FieldValue.serverTimestamp(),
      });
    });

    const link = `https://aqualink-ph.com/join/${token}`;
    logger.info('createInvite', { uid, hid, token });
    return { token, link };
  },
);

// ── revokeInvite(token) ───────────────────────────────────────────────────────
export const revokeInvite = onCall(
  { timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
    const db  = getFirestore();
    const uid = request.auth.uid;
    await requireCustomerRole(db, uid);

    const token = ((request.data?.['token'] as string | undefined) ?? '').trim();
    if (!token) throw new HttpsError('invalid-argument', 'token is required.');

    const custSnap = await db.collection('customers').doc(uid).get();
    const hid      = custSnap.data()?.['householdId'] as string | undefined;
    if (!hid) throw new HttpsError('not-found', 'You are not in a household.');

    const hSnap = await db.collection('households').doc(hid).get();
    if (hSnap.data()?.['ownerUid'] !== uid) {
      throw new HttpsError('permission-denied', 'Only the owner can revoke invite links.');
    }

    const batch = db.batch();
    batch.update(db.collection('households').doc(hid).collection('invites').doc(token),
      { revoked: true, revokedAt: FieldValue.serverTimestamp() });
    batch.update(db.collection('inviteTokens').doc(token),
      { revoked: true, revokedAt: FieldValue.serverTimestamp() });
    await batch.commit();

    return { success: true };
  },
);

// ── requestJoin(token, name, contact, leaveCurrent?) ─────────────────────────
// A customer already in a household may only request to join another one
// when they own a SOLO household (only themselves). The first call without
// leaveCurrent fails with failed-precondition + details.reason='solo-owner'
// so the client can confirm; the retry with leaveCurrent=true saves the
// request with leavingHouseholdId, and approveMember dissolves it.
export const requestJoin = onCall(
  { timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
    const db  = getFirestore();
    const uid = request.auth.uid;
    await requireCustomerRole(db, uid);

    const token   = ((request.data?.['token']   as string | undefined) ?? '').trim();
    const name    = ((request.data?.['name']    as string | undefined) ?? '').trim();
    const contact = ((request.data?.['contact'] as string | undefined) ?? '').trim();
    const leaveCurrent = request.data?.['leaveCurrent'] === true;
    if (!token)   throw new HttpsError('invalid-argument', 'token is required.');
    if (!name)    throw new HttpsError('invalid-argument', 'name is required.');
    if (!contact) throw new HttpsError('invalid-argument', 'contact is required.');

    const custSnap = await db.collection('customers').doc(uid).get();
    if (!custSnap.exists) throw new HttpsError('not-found', 'Customer record not found.');

    const tokenSnap = await db.collection('inviteTokens').doc(token).get();
    if (!tokenSnap.exists) throw new HttpsError('not-found', 'Invite link is invalid or expired.');
    const tokenData = tokenSnap.data()!;
    if (tokenData['revoked'] === true) {
      throw new HttpsError('permission-denied', 'This invite link has been revoked.');
    }
    const expiresAt = (tokenData['expiresAt'] as Timestamp).toDate();
    if (expiresAt < new Date()) {
      throw new HttpsError('deadline-exceeded', 'This invite link has expired.');
    }

    const hid = tokenData['householdId'] as string;
    const hSnap = await db.collection('households').doc(hid).get();
    if (!hSnap.exists) throw new HttpsError('not-found', 'Household not found.');
    const targetName = (hSnap.data()?.['name'] as string | undefined) ??
      (tokenData['householdName'] as string | undefined) ?? '';

    // Existing household membership.
    const currentHid = (custSnap.data()?.['householdId'] as string | undefined) ?? '';
    let leavingHouseholdId = '';
    if (currentHid) {
      if (currentHid === hid) {
        if (hSnap.data()?.['ownerUid'] === uid) {
          throw new HttpsError('failed-precondition', "This is your own household's invite link.");
        }
        throw new HttpsError('already-exists', 'You are already a member of this household.');
      }
      const curSnap = await db.collection('households').doc(currentHid).get();
      const curData = curSnap.data();
      if (curSnap.exists && curData?.['ownerUid'] !== uid) {
        throw new HttpsError('failed-precondition', 'Leave your current household first.');
      }
      const curMembers = (curData?.['memberUids'] as string[] | undefined) ?? [];
      if (curMembers.some((m) => m !== uid)) {
        throw new HttpsError('failed-precondition',
          'You own a household with members. Remove them before joining another household.');
      }
      // Solo owner (or a dangling householdId whose household is gone).
      if (!leaveCurrent) {
        const curName = (curData?.['name'] as string | undefined) ?? '';
        throw new HttpsError('failed-precondition',
          `You'll leave your household '${curName}' to join '${targetName}'.`,
          { reason: 'solo-owner', householdName: curName, targetName });
      }
      leavingHouseholdId = currentHid;
    }

    const memberUids = (hSnap.data()?.['memberUids'] as string[] | undefined) ?? [];
    if (memberUids.length >= 6) {
      throw new HttpsError('resource-exhausted', 'This household is full (max 6 members).');
    }
    if (memberUids.includes(uid)) {
      throw new HttpsError('already-exists', 'You are already a member of this household.');
    }

    await db.collection('households').doc(hid).collection('requests').doc(uid).set({
      name,
      contact,
      status:    'pending',
      leavingHouseholdId: leavingHouseholdId ? leavingHouseholdId : FieldValue.delete(),
      createdAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
    }, { merge: true });

    await db.collection('customers').doc(uid).update({
      joinRequest: joinRequestState(hid, targetName, 'pending'),
    });

    logger.info('requestJoin', { uid, hid, leavingHouseholdId });
    return { success: true, householdName: targetName };
  },
);

// ── approveMember(uid) ────────────────────────────────────────────────────────
// When the request carries leavingHouseholdId, the requester's solo household
// is dissolved in the same transaction: household doc deleted, its invite
// tokens revoked, householdId cleared from their orders and moved to the new
// household on their gallons.
export const approveMember = onCall(
  { timeoutSeconds: 60 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
    const db  = getFirestore();
    const uid = request.auth.uid;
    await requireCustomerRole(db, uid);

    const targetUid = ((request.data?.['uid'] as string | undefined) ?? '').trim();
    if (!targetUid) throw new HttpsError('invalid-argument', 'uid is required.');

    const custSnap = await db.collection('customers').doc(uid).get();
    const hid      = custSnap.data()?.['householdId'] as string | undefined;
    if (!hid) throw new HttpsError('not-found', 'You are not in a household.');

    const hRef          = db.collection('households').doc(hid);
    const reqRef        = hRef.collection('requests').doc(targetUid);
    const targetCustRef = db.collection('customers').doc(targetUid);

    await db.runTransaction(async (tx) => {
      // ── Reads ──
      const [hSnap, reqSnap, targetCustSnap] = await Promise.all([
        tx.get(hRef), tx.get(reqRef), tx.get(targetCustRef),
      ]);
      if (!hSnap.exists) throw new HttpsError('not-found', 'Household not found.');
      if (hSnap.data()?.['ownerUid'] !== uid) {
        throw new HttpsError('permission-denied', 'Only the owner can approve members.');
      }
      if (!reqSnap.exists || reqSnap.data()?.['status'] !== 'pending') {
        throw new HttpsError('not-found', 'No pending request from this person.');
      }
      const memberUids = (hSnap.data()?.['memberUids'] as string[] | undefined) ?? [];
      if (memberUids.length >= 6) {
        throw new HttpsError('resource-exhausted', 'Household is full (max 6 members).');
      }
      if (memberUids.includes(targetUid)) {
        throw new HttpsError('already-exists', 'User is already a member.');
      }
      if (!targetCustSnap.exists) {
        throw new HttpsError('not-found', 'Customer record not found.');
      }

      const currentHid = (targetCustSnap.data()?.['householdId'] as string | undefined) ?? '';
      const leavingHid = (reqSnap.data()?.['leavingHouseholdId'] as string | undefined) ?? '';
      let dissolveRef: DocumentReference | null = null;
      if (currentHid) {
        if (currentHid !== leavingHid) {
          throw new HttpsError('already-exists', 'This person is already in another household.');
        }
        const lRef  = db.collection('households').doc(currentHid);
        const lSnap = await tx.get(lRef);
        if (lSnap.exists) {
          const lMembers = (lSnap.data()?.['memberUids'] as string[] | undefined) ?? [];
          if (lSnap.data()?.['ownerUid'] !== targetUid || lMembers.some((m) => m !== targetUid)) {
            throw new HttpsError('failed-precondition',
              'This person\'s own household now has other members. Ask them to remove them first.');
          }
          dissolveRef = lRef;
        }
      }

      const galSnap = await tx.get(
        db.collection('gallons').where('customerId', '==', targetUid));
      let tokenDocs: QueryDocumentSnapshot[] = [];
      let inviteDocs: QueryDocumentSnapshot[] = [];
      let orderDocs: QueryDocumentSnapshot[] = [];
      if (currentHid) {
        const [tSnap, iSnap, oSnap] = await Promise.all([
          tx.get(db.collection('inviteTokens').where('householdId', '==', currentHid)),
          tx.get(db.collection('households').doc(currentHid).collection('invites')),
          tx.get(db.collection('orders').where('householdId', '==', currentHid)),
        ]);
        tokenDocs  = tSnap.docs.filter((d) => d.data()['revoked'] !== true);
        inviteDocs = iSnap.docs.filter((d) => d.data()['revoked'] !== true);
        orderDocs  = oSnap.docs;
      }

      // ── Writes ──
      const memberName = (targetCustSnap.data()?.['fullName'] as string | undefined) ||
        ((reqSnap.data()?.['name'] as string | undefined) ?? '');
      tx.update(hRef, {
        memberUids: FieldValue.arrayUnion(targetUid),
        [`members.${targetUid}`]: memberEntry(memberName, 'member'),
        updatedAt:  FieldValue.serverTimestamp(),
      });
      tx.update(targetCustRef, {
        householdId:   hid,
        householdRole: 'member',
        joinRequest:   joinRequestState(hid,
          (hSnap.data()?.['name'] as string | undefined) ?? '', 'approved'),
        updatedAt:     FieldValue.serverTimestamp(),
      });
      tx.update(reqRef, { status: 'approved', updatedAt: FieldValue.serverTimestamp() });
      // Gallons move to the new household (replaces any old householdId).
      for (const g of galSnap.docs) tx.update(g.ref, { householdId: hid });
      if (dissolveRef) tx.delete(dissolveRef);
      for (const t of tokenDocs) {
        tx.update(t.ref, { revoked: true, revokedAt: FieldValue.serverTimestamp() });
      }
      for (const i of inviteDocs) {
        tx.update(i.ref, { revoked: true, revokedAt: FieldValue.serverTimestamp() });
      }
      for (const o of orderDocs) tx.update(o.ref, { householdId: FieldValue.delete() });
    });

    // Balances: the customer's own aggregate and the new household's.
    await recomputeBalances(db, targetUid, hid);

    logger.info('approveMember', { uid, targetUid, hid });
    return { success: true };
  },
);

// ── declineMember(uid) ────────────────────────────────────────────────────────
export const declineMember = onCall(
  { timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
    const db  = getFirestore();
    const uid = request.auth.uid;
    await requireCustomerRole(db, uid);

    const targetUid = ((request.data?.['uid'] as string | undefined) ?? '').trim();
    if (!targetUid) throw new HttpsError('invalid-argument', 'uid is required.');

    const custSnap = await db.collection('customers').doc(uid).get();
    const hid      = custSnap.data()?.['householdId'] as string | undefined;
    if (!hid) throw new HttpsError('not-found', 'You are not in a household.');

    const hSnap = await db.collection('households').doc(hid).get();
    if (hSnap.data()?.['ownerUid'] !== uid) {
      throw new HttpsError('permission-denied', 'Only the owner can decline requests.');
    }

    await db.collection('households').doc(hid).collection('requests').doc(targetUid).update({
      status:    'declined',
      updatedAt: FieldValue.serverTimestamp(),
    });
    // Tell the requester — unless they have since requested another household.
    const targetCustRef = db.collection('customers').doc(targetUid);
    const targetCust    = await targetCustRef.get();
    if (targetCust.data()?.['joinRequest']?.['householdId'] === hid) {
      await targetCustRef.update({
        joinRequest: joinRequestState(hid,
          (hSnap.data()?.['name'] as string | undefined) ?? '', 'declined'),
      });
    }

    return { success: true };
  },
);

// ── removeMember(uid) ─────────────────────────────────────────────────────────
export const removeMember = onCall(
  { timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
    const db  = getFirestore();
    const uid = request.auth.uid;
    await requireCustomerRole(db, uid);

    const targetUid = ((request.data?.['uid'] as string | undefined) ?? '').trim();
    if (!targetUid) throw new HttpsError('invalid-argument', 'uid is required.');
    if (targetUid === uid) {
      throw new HttpsError('invalid-argument',
        'Use leaveHousehold() to remove yourself. Remove all members before leaving as owner.');
    }

    const custSnap = await db.collection('customers').doc(uid).get();
    const hid      = custSnap.data()?.['householdId'] as string | undefined;
    if (!hid) throw new HttpsError('not-found', 'You are not in a household.');

    const hRef  = db.collection('households').doc(hid);
    const hSnap = await hRef.get();
    if (!hSnap.exists) throw new HttpsError('not-found', 'Household not found.');
    if (hSnap.data()?.['ownerUid'] !== uid) {
      throw new HttpsError('permission-denied', 'Only the owner can remove members.');
    }

    const targetCustRef = db.collection('customers').doc(targetUid);
    await db.runTransaction(async (tx) => {
      tx.update(hRef, {
        memberUids: FieldValue.arrayRemove(targetUid),
        [`members.${targetUid}`]: FieldValue.delete(),
        updatedAt:  FieldValue.serverTimestamp(),
      });
      tx.update(targetCustRef, {
        householdId:   FieldValue.delete(),
        householdRole: FieldValue.delete(),
        updatedAt:     FieldValue.serverTimestamp(),
      });
    });

    // Recompute balances now that the member's future orders won't be tied to
    // the household, and the household aggregate loses their pending orders.
    await recomputeBalances(db, targetUid, hid);

    // Clear householdId from removed member's gallons.
    const galSnap = await db.collection('gallons').where('customerId', '==', targetUid).get();
    if (!galSnap.empty) {
      const galBatch = db.batch();
      for (const g of galSnap.docs) galBatch.update(g.ref, { householdId: FieldValue.delete() });
      await galBatch.commit();
    }

    logger.info('removeMember', { uid, targetUid, hid });
    return { success: true };
  },
);

// ── leaveHousehold() ──────────────────────────────────────────────────────────
export const leaveHousehold = onCall(
  { timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
    const db  = getFirestore();
    const uid = request.auth.uid;
    await requireCustomerRole(db, uid);

    const custRef  = db.collection('customers').doc(uid);
    const custSnap = await custRef.get();
    if (!custSnap.exists) throw new HttpsError('not-found', 'Customer record not found.');

    const hid  = custSnap.data()?.['householdId'] as string | undefined;
    const role = custSnap.data()?.['householdRole'] as string | undefined;
    if (!hid) throw new HttpsError('not-found', 'You are not in a household.');

    const hRef  = db.collection('households').doc(hid);
    const hSnap = await hRef.get();
    if (!hSnap.exists) throw new HttpsError('not-found', 'Household not found.');

    if (role === 'owner') {
      const memberUids = (hSnap.data()?.['memberUids'] as string[] | undefined) ?? [];
      if (memberUids.length > 1) {
        throw new HttpsError('failed-precondition',
          'Remove all other members before leaving as the owner.');
      }
      // Dissolve household (only owner remaining)
      await db.runTransaction(async (tx) => {
        tx.update(hRef, { memberUids: [], members: {}, updatedAt: FieldValue.serverTimestamp() });
        tx.update(custRef, {
          householdId:   FieldValue.delete(),
          householdRole: FieldValue.delete(),
          updatedAt:     FieldValue.serverTimestamp(),
        });
      });
    } else {
      await db.runTransaction(async (tx) => {
        tx.update(hRef, {
          memberUids: FieldValue.arrayRemove(uid),
          [`members.${uid}`]: FieldValue.delete(),
          updatedAt:  FieldValue.serverTimestamp(),
        });
        tx.update(custRef, {
          householdId:   FieldValue.delete(),
          householdRole: FieldValue.delete(),
          updatedAt:     FieldValue.serverTimestamp(),
        });
      });
    }

    await recomputeBalances(db, uid, hid);

    // Clear householdId from leaving member's gallons.
    const galSnap = await db.collection('gallons').where('customerId', '==', uid).get();
    if (!galSnap.empty) {
      const galBatch = db.batch();
      for (const g of galSnap.docs) galBatch.update(g.ref, { householdId: FieldValue.delete() });
      await galBatch.commit();
    }

    logger.info('leaveHousehold', { uid, hid });
    return { success: true };
  },
);

// ════════════════════════════════════════════════════════════════════════════
// Gallon locking
// ════════════════════════════════════════════════════════════════════════════

const GALLON_TERMINAL = ['Delivered', 'Picked Up', 'Completed', 'Cancelled'];
const ORDER_ACTIVE_STATUSES = [
  'Pending', 'Confirmed', 'On the Way to Pick Up',
  'Gallons Collected', 'Refilling', 'In Transit', 'Ready for Pickup',
];

function gallonLocationForStatus(status: string): string {
  if (['Gallons Collected', 'Refilling', 'Ready for Pickup'].includes(status)) {
    return 'At station · Refilling';
  }
  if (status === 'In Transit') return 'Out for delivery';
  return 'With customer';
}

function gallonStatusForOrderStatus(status: string): string {
  if (['Gallons Collected', 'Refilling', 'Ready for Pickup'].includes(status)) {
    return 'At Station';
  }
  if (status === 'In Transit') return 'In Transit';
  return 'In Use';
}

function gallonStatusPatch(currentStatus: string, nextStatus: string): Record<string, string> {
  return ['Damaged', 'Voided'].includes(currentStatus) ? {} : { status: nextStatus };
}

// ── syncGallonLocations ────────────────────────────────────────────────────
// Keeps activeOrderId + location in sync with the parent Refill order's status.
// Detects conflicts when a new order claims gallons already held by another
// active order, and writes gallonConflict/conflictGallons/conflictWith back.
export const syncGallonLocations = onDocumentWritten(
  { document: 'orders/{orderId}', timeoutSeconds: 60 },
  async (event) => {
    const orderId = event.params['orderId'];
    const db      = getFirestore();
    const after   = event.data?.after.data()  as Record<string, unknown> | undefined;
    const before  = event.data?.before.data() as Record<string, unknown> | undefined;

    // Document deleted — clear gallons from the old order.
    if (!after) {
      const prevIds = (before?.['gallonIds'] as string[] | undefined) ?? [];
      if (prevIds.length === 0) return;
      const batch = db.batch();
      for (const gid of prevIds) {
        batch.update(db.collection('gallons').doc(gid), {
          activeOrderId: FieldValue.delete(),
          location:      'With customer',
        });
      }
      await batch.commit();
      return;
    }

    // Only track Refill orders — New Gallon orders register gallons on delivery.
    if ((after['orderCategory'] as string | undefined) !== 'Refill') return;

    // Nothing gallon-related changed (e.g. SMS bookkeeping, stamps, notes):
    // skip — avoids rewriting every gallon on every order update.
    if (before &&
        before['status'] === after['status'] &&
        JSON.stringify(before['gallonIds'] ?? []) === JSON.stringify(after['gallonIds'] ?? [])) {
      return;
    }

    const gallonIds = (after['gallonIds'] as string[] | undefined) ?? [];
    if (gallonIds.length === 0) return;

    const status = (after['status'] as string | undefined) ?? '';

    // Firestore rules deny every direct client transition to Gallons
    // Collected. Both trusted server paths commit the order and all linked
    // gallons atomically, so repeating those writes here would only create a
    // second location update after the transaction succeeds.
    if (status === 'Gallons Collected') {
      return;
    }

    // Terminal → release locks this order holds (never another order's).
    if (GALLON_TERMINAL.includes(status)) {
      const snaps = await Promise.all(
        gallonIds.map((gid) => db.collection('gallons').doc(gid).get()));
      const batch = db.batch();
      let n = 0;
      for (const g of snaps) {
        if (!g.exists) continue;
        const holder = (g.data()?.['activeOrderId'] as string | undefined) ?? '';
        if (holder && holder !== orderId) continue;
        const currentStatus = (g.data()?.['status'] as string | undefined) ?? '';
        batch.update(g.ref, {
          activeOrderId: FieldValue.delete(),
          location: 'With customer',
          ...gallonStatusPatch(currentStatus, 'In Use'),
        });
        n++;
      }
      if (n > 0) await batch.commit();
      return;
    }

    const location = gallonLocationForStatus(status);
    const gallonStatus = gallonStatusForOrderStatus(status);

    // Conflict detection: only relevant on create (no prior gallonIds).
    const prevIds  = (before?.['gallonIds'] as string[] | undefined) ?? [];
    const isCreate = prevIds.length === 0 && gallonIds.length > 0;

    if (isCreate) {
      const conflictGallons: string[] = [];
      const conflictWith:    string[] = [];
      const currentStatuses = new Map<string, string>();
      for (const gid of gallonIds) {
        const gSnap   = await db.collection('gallons').doc(gid).get();
        const current = (gSnap.data()?.['activeOrderId'] as string | undefined) ?? '';
        currentStatuses.set(gid, (gSnap.data()?.['status'] as string | undefined) ?? '');
        if (current && current !== orderId) {
          conflictGallons.push(gid);
          if (!conflictWith.includes(current)) conflictWith.push(current);
        }
      }
      if (conflictGallons.length > 0) {
        await db.collection('orders').doc(orderId).update({
          gallonConflict:  true,
          conflictGallons,
          conflictWith,
        });
        // Still lock non-conflicting gallons.
        const safe = gallonIds.filter(gid => !conflictGallons.includes(gid));
        if (safe.length > 0) {
          const batch = db.batch();
          for (const gid of safe) {
            batch.update(db.collection('gallons').doc(gid), {
              activeOrderId: orderId,
              location,
              ...gallonStatusPatch(currentStatuses.get(gid) ?? '', gallonStatus),
            });
          }
          await batch.commit();
        }
        return;
      }
    }

    // Update location on gallons this order holds. placeRefillOrder already
    // set activeOrderId; never take over a gallon another order holds.
    const snaps = await Promise.all(
      gallonIds.map((gid) => db.collection('gallons').doc(gid).get()));
    const batch = db.batch();
    let n = 0;
    for (const g of snaps) {
      if (!g.exists) continue;
      const holder = (g.data()?.['activeOrderId'] as string | undefined) ?? '';
      if (holder && holder !== orderId) continue;
      const currentStatus = (g.data()?.['status'] as string | undefined) ?? '';
      batch.update(g.ref, {
        activeOrderId: orderId,
        location,
        ...gallonStatusPatch(currentStatus, gallonStatus),
      });
      n++;
    }
    if (n > 0) await batch.commit();
  },
);

// ── restoreInventoryOnCustomerCancel ──────────────────────────────────────
// A customer cancel only writes their own order (status/cancel fields). The
// stock that New Gallon order deducted at placement is put back here, once:
// inventoryRestored on the order makes re-runs a no-op. Staff cancels keep
// restoring inventory in their own client transaction, so they are skipped.
export const restoreInventoryOnCustomerCancel = onDocumentUpdated(
  { document: 'orders/{orderId}', timeoutSeconds: 30 },
  async (event) => {
    const before = event.data?.before.data() as Record<string, unknown> | undefined;
    const after  = event.data?.after.data()  as Record<string, unknown> | undefined;
    if (!before || !after) return;
    if (before['status'] === 'Cancelled' || after['status'] !== 'Cancelled') return;
    if (after['cancelledByRole'] !== 'customer') return;
    if (after['orderCategory'] !== 'New Gallon') return;
    if (after['inventoryRestored'] === true) return;

    const db       = getFirestore();
    const orderRef = event.data!.after.ref;
    const itemName = (after['inventoryItemName'] as string | undefined) ?? '5-Gallon Container';

    await db.runTransaction(async (tx) => {
      const orderSnap = await tx.get(orderRef);
      if (orderSnap.data()?.['inventoryRestored'] === true) return;
      const qty = (orderSnap.data()?.['quantity'] as number | undefined) ?? 1;
      const invSnap = await tx.get(
        db.collection('inventory').where('name', '==', itemName).limit(1));
      // An older app build restores stock itself in the cancel transaction
      // (rules allow it, stamping cancelOrderId). Don't restore twice.
      const clientRestored = !invSnap.empty &&
        invSnap.docs[0].data()['cancelOrderId'] === event.params['orderId'];
      if (!invSnap.empty && !clientRestored) {
        const inv      = invSnap.docs[0];
        const avail    = (inv.data()['available'] as number | undefined) ?? 0;
        const outInUse = (inv.data()['outInUse']  as number | undefined) ?? 0;
        tx.update(inv.ref, {
          available: avail + qty,
          outInUse:  Math.max(0, outInUse - qty),
          updatedAt: FieldValue.serverTimestamp(),
        });
      }
      tx.update(orderRef, { inventoryRestored: true });
    });
    logger.info('restoreInventoryOnCustomerCancel', { orderId: event.params['orderId'] });
  },
);

// ── refundCancelledReward ─────────────────────────────────────────────────
// A cancelled reward redemption (by the customer or staff) gives the stamps
// back and returns the stock it took — once each (stampsRefunded /
// inventoryRestored flags, both CF-only).
export const refundCancelledReward = onDocumentUpdated(
  { document: 'orders/{orderId}', timeoutSeconds: 30 },
  async (event) => {
    const before = event.data?.before.data() as Record<string, unknown> | undefined;
    const after  = event.data?.after.data()  as Record<string, unknown> | undefined;
    if (!before || !after) return;
    if (before['status'] === 'Cancelled' || after['status'] !== 'Cancelled') return;
    if (after['isRewardRedemption'] !== true) return;

    const db       = getFirestore();
    const orderRef = event.data!.after.ref;
    const orderId  = event.params['orderId'];
    await db.runTransaction(async (tx) => {
      const o = (await tx.get(orderRef)).data() ?? {};
      const customerId = (o['customerId'] as string | undefined) ?? '';
      const custRef = customerId ? db.collection('customers').doc(customerId) : null;
      const custSnap = custRef ? await tx.get(custRef) : null;
      const itemName = (o['inventoryItemName'] as string | undefined) ?? '';
      const invSnap = o['inventoryDeducted'] === true && o['inventoryRestored'] !== true && itemName
        ? await tx.get(db.collection('inventory').where('name', '==', itemName).limit(1))
        : null;

      const update: Record<string, unknown> = {};
      const cost = (o['stampCost'] as number | undefined) ?? 0;
      if (o['stampsRefunded'] !== true && custRef && custSnap?.exists && cost > 0) {
        const bal = ((custSnap.data()?.['stamps'] as number | undefined) ?? 0) + cost;
        tx.update(custRef, { stamps: FieldValue.increment(cost), updatedAt: FieldValue.serverTimestamp() });
        tx.set(custRef.collection('stampLog').doc(), {
          type: 'refunded', stamps: cost, balance: bal, orderId,
          rewardItem: o['rewardItem'] ?? '', at: FieldValue.serverTimestamp(),
        });
        update['stampsRefunded'] = true;
      }
      if (invSnap && !invSnap.empty) {
        const inv = invSnap.docs[0];
        tx.update(inv.ref, {
          available: ((inv.data()['available'] as number | undefined) ?? 0) + 1,
          outInUse:  Math.max(0, ((inv.data()['outInUse'] as number | undefined) ?? 0) - 1),
          updatedAt: FieldValue.serverTimestamp(),
        });
        update['inventoryRestored'] = true;
      }
      if (Object.keys(update).length > 0) tx.update(orderRef, update);
    });
    logger.info('refundCancelledReward', { orderId });
  },
);

// ── backfillRewardOrders ───────────────────────────────────────────────────
// Admin. Reward orders created before the "Reward" category stored the
// reward name as orderCategory (shown as "New Gallon" in the app). Sets
// orderCategory 'Reward', keeps rewardItem, forces amount 0 and
// stampsAwarded. Also reports gallons that were auto-registered for bottle
// rewards (listed, never deleted). dryRun=true (default) writes nothing.
export const backfillRewardOrders = onCall(
  { maxInstances: 1, timeoutSeconds: 300 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
    // Newest login wins: refuse calls from a device that was signed out.
    await requireSession(getFirestore(), request.auth.uid, request.data);
    const db = getFirestore();
    if ((await db.collection('users').doc(request.auth.uid).get()).data()?.['role'] !== 'admin') {
      throw new HttpsError('permission-denied', 'Admin access required.');
    }
    const dryRun = (request.data?.['dryRun'] as boolean | undefined) ?? true;
    const snap = await db.collection('orders').where('isRewardRedemption', '==', true).get();
    const toFix = snap.docs.filter((d) => d.data()['orderCategory'] !== 'Reward' ||
      (d.data()['amount'] ?? 0) !== 0 || d.data()['stampsAwarded'] !== true);
    const wrongGallons: { orderId: string; gallonCode: string }[] = [];
    for (const d of snap.docs) {
      const item = (d.data()['rewardItem'] as string | undefined) ?? (d.data()['orderCategory'] as string);
      if (item === 'New Gallon') continue;
      const g = await db.collection('gallons').where('registeredFrom', '==', d.id).get();
      for (const gd of g.docs) {
        wrongGallons.push({ orderId: orderCode(d.id), gallonCode: (gd.data()['gallonCode'] as string) ?? gd.id });
      }
    }
    if (!dryRun) {
      for (let i = 0; i < toFix.length; i += 400) {
        const batch = db.batch();
        for (const d of toFix.slice(i, i + 400)) {
          const item = (d.data()['rewardItem'] as string | undefined) ?? (d.data()['orderCategory'] as string);
          batch.update(d.ref, {
            orderCategory: 'Reward', rewardItem: item, amount: 0, stampsAwarded: true,
            updatedAt: FieldValue.serverTimestamp(),
          });
        }
        await batch.commit();
      }
    }
    logger.info('backfillRewardOrders', { dryRun, toFix: toFix.length, wrongGallons: wrongGallons.length });
    return {
      dryRun,
      rewardOrders: snap.size,
      toFix: toFix.length,
      samples: toFix.slice(0, 20).map((d) => ({
        orderId: orderCode(d.id),
        from: d.data()['orderCategory'] ?? '',
        rewardItem: d.data()['rewardItem'] ?? d.data()['orderCategory'] ?? '',
      })),
      wrongGallons,
    };
  },
);

// ── stampGallonHousehold / stampOrderHousehold ────────────────────────────
// householdId is server-managed on gallons (rules deny it on client creates)
// and may be missing on orders placed before the client loaded the customer
// doc. Copy the owner's current householdId onto new docs so household
// members see them. Never clears an existing value.
async function stampHouseholdFromCustomer(
  ref: DocumentReference,
  data: Record<string, unknown> | undefined,
): Promise<void> {
  if (!data) return;
  if ((data['householdId'] as string | undefined) ?? '') return;
  if (data['isHistorical'] === true) return;
  const customerId = (data['customerId'] as string | undefined) ?? '';
  if (!customerId) return;
  const custSnap = await getFirestore().collection('customers').doc(customerId).get();
  const hid = (custSnap.data()?.['householdId'] as string | undefined) ?? '';
  if (!hid) return;
  await ref.update({ householdId: hid });
}

export const stampGallonHousehold = onDocumentCreated(
  { document: 'gallons/{gallonId}', timeoutSeconds: 30 },
  async (event) => {
    if (!event.data) return;
    await stampHouseholdFromCustomer(event.data.ref, event.data.data());
  },
);

export const stampOrderHousehold = onDocumentCreated(
  { document: 'orders/{orderId}', timeoutSeconds: 30 },
  async (event) => {
    if (!event.data) return;
    // The update re-fires recomputeUnpaidBalance, which then includes the
    // order in the household aggregate.
    await stampHouseholdFromCustomer(event.data.ref, event.data.data());
  },
);

// ── backfillGallonHouseholds ───────────────────────────────────────────────
// Admin/staff callable. Scans every gallon and sets householdId to match
// the owning customer's current householdId, and stamps householdId on
// household members' ACTIVE orders that are missing it (orders placed before
// joining). dryRun=true (default) reports the counts without writing.
export const backfillGallonHouseholds = onCall(
  { maxInstances: 1, timeoutSeconds: 540 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
    // Newest login wins: refuse calls from a device that was signed out.
    await requireSession(getFirestore(), request.auth.uid, request.data);
    const db  = getFirestore();
    const uid = request.auth.uid;

    const userSnap = await db.collection('users').doc(uid).get();
    const role = (userSnap.data()?.['role'] as string | undefined) ?? '';
    if (role !== 'admin' && role !== 'staff') {
      throw new HttpsError('permission-denied', 'Admin or staff access required.');
    }

    const dryRun = (request.data?.['dryRun'] as boolean | undefined) ?? true;

    // Build customerId → householdId map.
    const custSnap   = await db.collection('customers').get();
    const hIdByUid: Record<string, string> = {};
    for (const doc of custSnap.docs) {
      hIdByUid[doc.id] = (doc.data()['householdId'] as string | undefined) ?? '';
    }

    // Process in batches of 400 to stay under the 500-op limit.
    const BATCH_SIZE = 400;
    let batch = db.batch();
    let batchCount = 0;
    const queue = async (
      ref: DocumentReference,
      update: Record<string, unknown>,
    ): Promise<void> => {
      if (dryRun) return;
      batch.update(ref, update);
      batchCount++;
      if (batchCount >= BATCH_SIZE) {
        await batch.commit();
        batch = db.batch();
        batchCount = 0;
      }
    };

    const galSnap = await db.collection('gallons').get();
    let changed = 0;
    for (const gDoc of galSnap.docs) {
      const customerId  = (gDoc.data()['customerId']  as string | undefined) ?? '';
      const currentHid  = (gDoc.data()['householdId'] as string | undefined) ?? '';
      const expectedHid = hIdByUid[customerId] ?? '';
      if (currentHid === expectedHid) continue;
      changed++;
      await queue(gDoc.ref, {
        householdId: expectedHid ? expectedHid : FieldValue.delete(),
      });
    }

    // Active orders of household members that are missing householdId.
    // Completed history is left as-is; customer screens merge own orders in.
    const ordSnap = await db.collection('orders')
      .where('status', 'in', ORDER_ACTIVE_STATUSES)
      .get();
    let ordersChanged = 0;
    const touchedHouseholds = new Set<string>();
    for (const oDoc of ordSnap.docs) {
      const customerId  = (oDoc.data()['customerId']  as string | undefined) ?? '';
      const currentHid  = (oDoc.data()['householdId'] as string | undefined) ?? '';
      const expectedHid = hIdByUid[customerId] ?? '';
      if (!expectedHid || currentHid === expectedHid) continue;
      ordersChanged++;
      touchedHouseholds.add(expectedHid);
      await queue(oDoc.ref, { householdId: expectedHid });
    }

    if (!dryRun && batchCount > 0) await batch.commit();

    logger.info('backfillGallonHouseholds',
      { dryRun, changed, ordersChanged, households: touchedHouseholds.size });
    // stamped/skipped are the field names the admin screen reads.
    return {
      dryRun,
      changed,
      stamped:       changed,
      skipped:       galSnap.size - changed,
      ordersChanged,
    };
  },
);

// ── recomputeAllBalances ───────────────────────────────────────────────────
// Admin-only one-time repair. Recomputes customers/{id}.unpaidCount /
// unpaidBalance and households/{id}.unpaidCount / unpaidBalance from orders
// with the shared debt definition (isDebtOrder). dryRun=true (default)
// returns what would change without writing. Also reports how much of the
// stored balance came from logbook (isHistorical) or other non-debt orders.
export const recomputeAllBalances = onCall(
  { maxInstances: 1, timeoutSeconds: 540 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
    // Newest login wins: refuse calls from a device that was signed out.
    await requireSession(getFirestore(), request.auth.uid, request.data);
    const db = getFirestore();
    const userSnap = await db.collection('users').doc(request.auth.uid).get();
    if (userSnap.data()?.['role'] !== 'admin') {
      throw new HttpsError('permission-denied', 'Admin access required.');
    }
    const dryRun = (request.data?.['dryRun'] as boolean | undefined) ?? true;

    // Every Unpaid order (debt is a subset of these).
    const unpaidSnap = await db.collection('orders')
      .where('paymentStatus', '==', 'Unpaid').get();
    const byCust: Record<string, { count: number; balance: number }> = {};
    const byHh:   Record<string, { count: number; balance: number }> = {};
    let historicalUnpaid = 0;
    let historicalAmount = 0;
    for (const doc of unpaidSnap.docs) {
      const d = doc.data();
      if (d['isHistorical'] === true &&
          UNPAID_COMPLETED.includes((d['status'] as string | undefined) ?? '')) {
        historicalUnpaid++;
        historicalAmount += (d['amount'] as number | undefined) ?? 0;
      }
      if (!isDebtOrder(d)) continue;
      const amt = debtAmount(d);
      const cid = (d['customerId'] as string | undefined) ?? '';
      const hid = (d['householdId'] as string | undefined) ?? '';
      if (cid) {
        byCust[cid] ??= { count: 0, balance: 0 };
        byCust[cid].count++;
        byCust[cid].balance += amt;
      }
      if (hid) {
        byHh[hid] ??= { count: 0, balance: 0 };
        byHh[hid].count++;
        byHh[hid].balance += amt;
      }
    }

    type Change = { id: string; name: string; from: number; to: number;
                    fromCount: number; toCount: number };
    const customerChanges: Change[] = [];
    const householdChanges: Change[] = [];
    const writes: Array<[DocumentReference, Record<string, unknown>]> = [];

    const custSnap = await db.collection('customers').get();
    for (const c of custSnap.docs) {
      const want = byCust[c.id] ?? { count: 0, balance: 0 };
      const haveCount   = (c.data()['unpaidCount']   as number | undefined) ?? 0;
      const haveBalance = (c.data()['unpaidBalance'] as number | undefined) ?? 0;
      if (haveCount === want.count && Math.abs(haveBalance - want.balance) < 0.005) continue;
      customerChanges.push({
        id: c.id, name: (c.data()['fullName'] as string | undefined) ?? '',
        from: haveBalance, to: want.balance, fromCount: haveCount, toCount: want.count,
      });
      writes.push([c.ref, { unpaidCount: want.count, unpaidBalance: want.balance }]);
    }
    const hhSnap = await db.collection('households').get();
    for (const h of hhSnap.docs) {
      const want = byHh[h.id] ?? { count: 0, balance: 0 };
      const haveCount   = (h.data()['unpaidCount']   as number | undefined) ?? 0;
      const haveBalance = (h.data()['unpaidBalance'] as number | undefined) ?? 0;
      if (haveCount === want.count && Math.abs(haveBalance - want.balance) < 0.005) continue;
      householdChanges.push({
        id: h.id, name: (h.data()['name'] as string | undefined) ?? '',
        from: haveBalance, to: want.balance, fromCount: haveCount, toCount: want.count,
      });
      writes.push([h.ref, { unpaidCount: want.count, unpaidBalance: want.balance }]);
    }

    if (!dryRun) {
      for (let i = 0; i < writes.length; i += 400) {
        const batch = db.batch();
        for (const [ref, data] of writes.slice(i, i + 400)) {
          batch.update(ref, { ...data, updatedAt: FieldValue.serverTimestamp() });
        }
        await batch.commit();
      }
    }

    logger.info('recomputeAllBalances', {
      dryRun, customers: customerChanges.length, households: householdChanges.length,
      historicalUnpaid,
    });
    if (!dryRun) {
      const a = await actorFor(db, request.auth.uid);
      await writeAudit(db, a, 'recompute_balances', { type: 'balances', id: 'all' },
        `Recomputed balances: ${customerChanges.length} customer(s), ${householdChanges.length} household(s) changed`,
        { before: customerChanges.slice(0, 20).map((c) => `${c.name}: ₱${c.from}`).join(', '),
          after: customerChanges.slice(0, 20).map((c) => `${c.name}: ₱${c.to}`).join(', ') });
    }
    customerChanges.sort((a, b) => Math.abs(b.from - b.to) - Math.abs(a.from - a.to));
    return {
      dryRun,
      customersChanged:  customerChanges.length,
      householdsChanged: householdChanges.length,
      historicalUnpaid,
      historicalAmount,
      // Largest differences first; capped to keep the payload small.
      customers:  customerChanges.slice(0, 50),
      households: householdChanges.slice(0, 50),
    };
  },
);

// ── refreshHouseholdMembers() ──────────────────────────────────────────────
// Any member may call it. Fills households/{hid}.members for current members
// that have no entry yet (households created before the members map
// existed). Joined date: the approved request's time, or the household's
// creation time for the owner.
export const refreshHouseholdMembers = onCall(
  { timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
    const db  = getFirestore();
    const uid = request.auth.uid;
    await requireCustomerRole(db, uid);

    const custSnap = await db.collection('customers').doc(uid).get();
    const hid = (custSnap.data()?.['householdId'] as string | undefined) ?? '';
    if (!hid) throw new HttpsError('not-found', 'You are not in a household.');
    const hRef  = db.collection('households').doc(hid);
    const hSnap = await hRef.get();
    if (!hSnap.exists) throw new HttpsError('not-found', 'Household not found.');

    const ownerUid   = hSnap.data()?.['ownerUid'] as string | undefined;
    const memberUids = (hSnap.data()?.['memberUids'] as string[] | undefined) ?? [];
    const members    = (hSnap.data()?.['members'] as Record<string, unknown> | undefined) ?? {};
    const update: Record<string, unknown> = {};
    for (const m of memberUids) {
      if (members[m]) continue;
      const [c, r] = await Promise.all([
        db.collection('customers').doc(m).get(),
        hRef.collection('requests').doc(m).get(),
      ]);
      const role = m === ownerUid ? 'owner' : 'member';
      const joinedAt = role === 'owner'
        ? (hSnap.data()?.['createdAt'] ?? null)
        : (r.data()?.['status'] === 'approved' ? (r.data()?.['updatedAt'] ?? null) : null);
      update[`members.${m}`] = memberEntry(
        (c.data()?.['fullName'] as string | undefined) ?? '', role, joinedAt);
    }
    if (Object.keys(update).length > 0) await hRef.update(update);
    return { filled: Object.keys(update).length };
  },
);

// ── placeRefillOrder ───────────────────────────────────────────────────────
// The only way a customer creates a Refill order (rules deny the client
// path). See refill.ts: ownership, price, credit limit, gallon locks and
// clientRequestId idempotency in one transaction.
export const placeRefillOrder = onCall(
  { timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
    // Newest login wins: refuse calls from a device that was signed out.
    await requireSession(getFirestore(), request.auth.uid, request.data);
    const db  = getFirestore();
    const uid = request.auth.uid;
    await requireCustomerRole(db, uid);
    // Items 4, 5, 7: block when closed / outside hours / at daily capacity.
    await checkNotClosed(db);
    await checkStoreOpen(db);
    await checkDailyCapacity(db);
    const req = parseRefillRequest(request.data);
    const res = await placeRefillOrderCore(db, uid, req);
    logger.info('placeRefillOrder', { uid, orderId: res.orderId, duplicate: res.duplicate,
      gallons: req.gallonIds.length });
    return { orderId: res.orderId, orderCode: orderCode(res.orderId), duplicate: res.duplicate };
  },
);

// ── Trusted Refill pickup verification ─────────────────────────────────────
// These callables deliberately remain separate from the generic client status
// transaction. Only finalization may move an order to Gallons Collected, and it
// commits the order, history and every linked gallon in one transaction.
export const beginPickupVerification = onCall(
  { timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
    const db = getFirestore();
    await requireSession(db, request.auth.uid, request.data);
    return beginPickupVerificationCore(db, request.auth.uid, {
      orderId: request.data?.['orderId'],
      requestId: request.data?.['requestId'],
      sessionId: request.data?.['sessionId'],
    });
  },
);

export const verifyPickupGallon = onCall(
  { timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
    const db = getFirestore();
    await requireSession(db, request.auth.uid, request.data);
    return verifyPickupGallonCore(db, request.auth.uid, {
      orderId: request.data?.['orderId'],
      attemptId: request.data?.['attemptId'],
      gallonId: request.data?.['gallonId'],
      method: request.data?.['method'],
      requestId: request.data?.['requestId'],
      qrValue: request.data?.['qrValue'],
      manualReason: request.data?.['manualReason'],
      sessionId: request.data?.['sessionId'],
    });
  },
);

export const finalizeVerifiedPickup = onCall(
  { timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
    const db = getFirestore();
    await requireSession(db, request.auth.uid, request.data);
    return finalizeVerifiedPickupCore(db, request.auth.uid, {
      orderId: request.data?.['orderId'],
      attemptId: request.data?.['attemptId'],
      requestId: request.data?.['requestId'],
      sessionId: request.data?.['sessionId'],
    });
  },
);

// Trusted one-click collection. This is intentionally separate from pickup
// verification: it records no scan/manual evidence and performs the same
// actor, order, ownership, lock and gallon-state validation in one transaction.
export const markGallonsCollected = onCall(
  { timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
    const db = getFirestore();
    await requireSession(db, request.auth.uid, request.data);
    return markGallonsCollectedCore(db, request.auth.uid, {
      orderId: request.data?.['orderId'],
      requestId: request.data?.['requestId'],
      sessionId: request.data?.['sessionId'],
    });
  },
);

// Trusted individual final delivery. The core revalidates the active session,
// role, payment snapshot, physical handoff and every gallon inside one
// transaction. The existing client path remains available until Batch 4C.
export const finalizeDelivery = onCall(
  { timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
    return finalizeDeliveryCore(getFirestore(), request.auth.uid, request.data ?? {});
  },
);

// ── findDuplicateGallonOrders ──────────────────────────────────────────────
// Admin/staff check (list only, never cancels): gallons that appear in more
// than one in-progress order.
export const findDuplicateGallonOrders = onCall(
  { timeoutSeconds: 60 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
    // Newest login wins: refuse calls from a device that was signed out.
    await requireSession(getFirestore(), request.auth.uid, request.data);
    const db = getFirestore();
    const role = (await db.collection('users').doc(request.auth.uid).get()).data()?.['role'];
    if (role !== 'admin' && role !== 'staff') {
      throw new HttpsError('permission-denied', 'Admin or staff access required.');
    }
    const snap = await db.collection('orders')
      .where('orderCategory', '==', 'Refill')
      .where('status', 'in', ORDER_ACTIVE_STATUSES)
      .get();
    const byGallon: Record<string, { orderId: string; status: string; customerName: string }[]> = {};
    const codeOf: Record<string, string> = {};
    for (const o of snap.docs) {
      const d = o.data();
      const ids   = (d['gallonIds']   as string[] | undefined) ?? [];
      const codes = (d['gallonCodes'] as string[] | undefined) ?? [];
      ids.forEach((gid, i) => {
        (byGallon[gid] ??= []).push({
          orderId: orderCode(o.id),
          status: (d['status'] as string | undefined) ?? '',
          customerName: (d['customerName'] as string | undefined) ?? '',
        });
        if (codes[i]) codeOf[gid] = codes[i];
      });
    }
    const dupIds = Object.keys(byGallon).filter((g) => byGallon[g].length > 1);
    // Fill codes for older orders that stored only gallonIds.
    for (const gid of dupIds) {
      if (codeOf[gid]) continue;
      const g = await db.collection('gallons').doc(gid).get();
      codeOf[gid] = (g.data()?.['gallonCode'] as string | undefined) ?? gid;
    }
    return {
      duplicates: dupIds.map((gid) => ({
        gallonId: gid, gallonCode: codeOf[gid], orders: byGallon[gid],
      })),
    };
  },
);


// Issues a replacement for a damaged gallon. This is server-side because
// location and householdId are protected tracking fields in Firestore rules.
export const replaceDamagedGallon = onCall({ timeoutSeconds: 30 }, async (request) => {
  if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
  const db = getFirestore();
  await requireSession(db, request.auth.uid, request.data);
  const actor = await actorFor(db, request.auth.uid);
  if (actor.role !== 'admin' &&
      !(actor.role === 'staff' && ['Staff (all)', 'Refiller'].includes(actor.staffRole ?? ''))) {
    throw new HttpsError('permission-denied', 'Inventory access required.');
  }

  const originalId = String(request.data?.['originalGallonId'] ?? '').trim();
  if (!originalId) throw new HttpsError('invalid-argument', 'Gallon is required.');
  const originalRef = db.collection('gallons').doc(originalId);
  const replacementRef = db.collection('gallons').doc();
  const prefix = replacementRef.id.substring(0, 6).toUpperCase();
  const newCode = `GAL-${prefix}-01`;
  const inventorySnap = await db.collection('inventory')
    .where('name', '==', '5-Gallon Container').limit(1).get();

  await db.runTransaction(async (tx) => {
    const originalSnap = await tx.get(originalRef);
    if (!originalSnap.exists) throw new HttpsError('not-found', 'Gallon not found.');
    const original = originalSnap.data() ?? {};
    if (original['condition'] !== 'Damaged') {
      throw new HttpsError('failed-precondition', 'Only a damaged gallon can be replaced.');
    }
    if (original['replacedBy']) {
      throw new HttpsError('already-exists', 'This gallon already has a replacement.');
    }

    const customerId = String(original['customerId'] ?? '');
    const customerName = String(original['customerName'] ?? '');
    const householdId = String(original['householdId'] ?? '');
    tx.create(replacementRef, {
      gallonCode: newCode,
      qrCode: `AQUALINK:${newCode}:${customerId}`,
      customerId,
      customerName,
      status: 'In Use',
      fillCount: 0,
      condition: 'Good',
      printed: false,
      location: 'With customer',
      ...(householdId ? { householdId } : {}),
      replacedFrom: originalId,
      createdAt: FieldValue.serverTimestamp(),
    });
    tx.update(originalRef, {
      condition: 'Replaced',
      replacedBy: replacementRef.id,
      replacedAt: FieldValue.serverTimestamp(),
    });
    if (!inventorySnap.empty) {
      tx.update(inventorySnap.docs[0]!.ref, {
        total: FieldValue.increment(1),
        available: FieldValue.increment(1),
        updatedAt: FieldValue.serverTimestamp(),
      });
    }
    tx.create(db.collection('auditLog').doc(), {
      at: FieldValue.serverTimestamp(),
      actorUid: actor.uid,
      actorName: actor.name,
      actorRole: actor.role,
      action: 'replace_gallon',
      targetType: 'gallon',
      targetId: originalId,
      targetLabel: String(original['gallonCode'] ?? originalId),
      summary: `Replaced damaged gallon with ${newCode}`,
      after: `replacedBy: ${replacementRef.id}`,
      source: 'server',
    });
  });

  return { replacementId: replacementRef.id, gallonCode: newCode };
});

// ── Recycle bin (archive) ────────────────────────────────────────────────────
// See archive.ts. Staff may archive; only an admin restores or deletes.
export const archiveItem = onCall({ timeoutSeconds: 30 }, async (request) => {
  if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
  const db = getFirestore();
  await requireSession(db, request.auth.uid, request.data);
  const actor = await actorFor(db, request.auth.uid);
  return archiveItemCore(db, actor, {
    type: request.data?.['type'], id: request.data?.['id'], reason: request.data?.['reason'],
  });
});

export const restoreArchivedItem = onCall({ timeoutSeconds: 30 }, async (request) => {
  if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
  const db = getFirestore();
  await requireSession(db, request.auth.uid, request.data);
  await restoreItemCore(db, await actorFor(db, request.auth.uid), String(request.data?.['archiveId'] ?? ''));
  return { ok: true };
});

export const deleteArchivedItem = onCall({ timeoutSeconds: 60 }, async (request) => {
  if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
  const db = getFirestore();
  await requireSession(db, request.auth.uid, request.data);
  requireRecentAuth(request.auth.token.auth_time);
  await deleteArchivedCore(db, await actorFor(db, request.auth.uid), String(request.data?.['archiveId'] ?? ''));
  return { ok: true };
});

export const emptyArchive = onCall({ maxInstances: 1, timeoutSeconds: 300 }, async (request) => {
  if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
  const db = getFirestore();
  await requireSession(db, request.auth.uid, request.data);
  requireRecentAuth(request.auth.token.auth_time);
  return emptyArchiveCore(db, await actorFor(db, request.auth.uid), String(request.data?.['confirm'] ?? ''));
});

export const setArchiveAutoPurge = onCall({ timeoutSeconds: 30 }, async (request) => {
  if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
  const db = getFirestore();
  await requireSession(db, request.auth.uid, request.data);
  requireRecentAuth(request.auth.token.auth_time);
  const actor = await actorFor(db, request.auth.uid);
  requireSuperAdmin(actor);
  const enabled = request.data?.['enabled'];
  if (typeof enabled !== 'boolean') {
    throw new HttpsError('invalid-argument', 'enabled must be true or false.');
  }
  await db.doc('config/archive').set({ autoPurge: enabled }, { merge: true });
  await writeAudit(
    db,
    actor,
    'archive_settings',
    { type: 'config', id: 'archive' },
    `Turned automatic archive purge ${enabled ? 'on' : 'off'}`,
  );
  return { ok: true };
});

/** Admin preview (dryRun, default) or run of the 30-day purge. */
export const purgeArchiveNow = onCall({ maxInstances: 1, timeoutSeconds: 300 }, async (request) => {
  if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
  const db = getFirestore();
  await requireSession(db, request.auth.uid, request.data);
  const actor = await actorFor(db, request.auth.uid);
  requireAdmin(actor);
  const dryRun = (request.data?.['dryRun'] as boolean | undefined) ?? true;
  if (!dryRun) {
    requireSuperAdmin(actor);
    requireRecentAuth(request.auth.token.auth_time);
  }
  return purgeArchiveCore(db, { dryRun, actor });
});

// Daily. Deletes items archived over 30 days ago only when the admin turned
// on config/archive.autoPurge; otherwise it is a dry run (logged + audited).
export const purgeArchive = onSchedule(
  { schedule: 'every day 03:17', timeZone: 'Asia/Manila', timeoutSeconds: 300 },
  async () => {
    const db = getFirestore();
    const cfg = (await db.doc('config/archive').get()).data() ?? {};
    await purgeArchiveCore(db, {
      dryRun: cfg['autoPurge'] !== true,
      recordDryRun: true,
    });
  },
);


// ── Search keys (server-side, paginated search) ──────────────────────────────
// Keeps searchKeys in sync on every write; writes only when they change, so
// the follow-up write ends the loop. See search.ts.
function searchIndexer(coll: string, fn: (id: string, d: DocumentData) => string[],
    extra: (d: DocumentData) => Record<string, unknown> = () => ({})) {
  return onDocumentWritten({ document: `${coll}/{id}`, timeoutSeconds: 30 }, async (event) => {
    const after = event.data?.after;
    if (!after?.exists) return;
    const d = after.data()!;
    const keys = fn(after.id, d);
    const more = extra(d);
    if (sameKeys(d['searchKeys'], keys) && Object.keys(more).length === 0) return;
    await after.ref.update({ searchKeys: keys, ...more });
  });
}
export const indexOrderSearch    = searchIndexer('orders', orderSearchKeys);
export const indexCustomerSearch = searchIndexer('customers', customerSearchKeys, customerListFields);
export const indexGallonSearch   = searchIndexer('gallons', gallonSearchKeys, gallonListFields);

/** Admin: build searchKeys for records written before search existed. */
export const backfillSearchKeys = onCall({ maxInstances: 1, timeoutSeconds: 540 }, async (request) => {
  if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
  const db = getFirestore();
  await requireSession(db, request.auth.uid, request.data);
  requireAdmin(await actorFor(db, request.auth.uid));
  const dryRun = (request.data?.['dryRun'] as boolean | undefined) ?? true;
  return backfillSearchKeysCore(db, dryRun);
});

// ══════════════════════════════════════════════════════════════════════════════
// Item 2: Queue number
// ══════════════════════════════════════════════════════════════════════════════

// Assigns a daily queue number to every new (non-historical) order.
// The counter in stats/queueCounter resets each Manila day.
export const assignQueueNumber = onDocumentCreated(
  { document: 'orders/{orderId}', timeoutSeconds: 30 },
  async (event) => {
    const orderId = event.params['orderId'];
    const d = event.data?.data() as Record<string, unknown> | undefined;
    if (!d || d['isHistorical'] === true) return;

    const db = getFirestore();
    // YYYY-MM-DD in Asia/Manila (UTC+8).
    const today = new Date(Date.now() + 8 * 3_600_000)
      .toISOString().split('T')[0]!;
    const counterRef = db.doc('stats/queueCounter');
    const orderRef = db.collection('orders').doc(orderId);
    let queueNumber: number | null = null;

    await db.runTransaction(async (tx) => {
      // A test cleanup, cancellation archive, or other legitimate removal can
      // win the race after onCreate was queued. Do not fail or consume a queue
      // number when the source order no longer exists.
      if (!(await tx.get(orderRef)).exists) return;
      const snap    = await tx.get(counterRef);
      const data    = snap.data() ?? {};
      const prev    = data['date'] === today ? ((data['current'] as number) ?? 0) : 0;
      queueNumber   = prev + 1;
      tx.set(counterRef, { current: queueNumber, date: today });
      tx.update(orderRef, { queueNumber });
    });

    if (queueNumber === null) {
      logger.info('assignQueueNumber: skipped removed order', { orderId });
      return;
    }
    logger.info('assignQueueNumber', { orderId, queueNumber });
  },
);

// ══════════════════════════════════════════════════════════════════════════════
// Item 3: Hourly busy-times tracking
// ══════════════════════════════════════════════════════════════════════════════

// Increments the hour bucket (h0..h23, Manila time) in stats/busyTimes
// whenever a new (non-historical) order is created.
export const updateBusyTimes = onDocumentCreated(
  { document: 'orders/{orderId}', timeoutSeconds: 30 },
  async (event) => {
    const d = event.data?.data() as Record<string, unknown> | undefined;
    if (!d || d['isHistorical'] === true) return;
    const manilaHour = Math.floor((Date.now() / 3_600_000 + 8) % 24);
    const db = getFirestore();
    await db.doc('stats/busyTimes').set(
      { [`h${manilaHour}`]: FieldValue.increment(1), updatedAt: FieldValue.serverTimestamp() },
      { merge: true },
    );
    logger.info('updateBusyTimes', { hour: manilaHour });
  },
);

// ══════════════════════════════════════════════════════════════════════════════
// Items 4, 5, 7: Shared order-gate helpers
// ══════════════════════════════════════════════════════════════════════════════

// Manila-local time helpers (UTC+8, no DST).
function _manilaHhmm(): { day: number; hhmm: number } {
  const now     = new Date(Date.now() + 8 * 3_600_000);
  const day     = now.getUTCDay();
  const hhmm    = now.getUTCHours() * 60 + now.getUTCMinutes();
  return { day, hhmm };
}

export function parseHhmm(s: string): number {
  const parts = s.split(':');
  return (parseInt(parts[0] ?? '0', 10)) * 60 + (parseInt(parts[1] ?? '0', 10));
}

// Item 7 — throws if settings/closure.active === true.
async function checkNotClosed(db: ReturnType<typeof getFirestore>): Promise<void> {
  const snap = await db.doc('settings/closure').get();
  if (snap.exists && snap.data()?.['active'] === true) {
    const msg = (snap.data()!['message'] as string | undefined)
      ?? 'The store is temporarily closed. Please check back later.';
    throw new HttpsError('failed-precondition', msg);
  }
}

// Item 4 — throws if settings/storeHours.enabled and current Manila time is
//           outside the open window or on a closed day.
async function checkStoreOpen(db: ReturnType<typeof getFirestore>): Promise<void> {
  const snap = await db.doc('settings/storeHours').get();
  if (!snap.exists || snap.data()?.['enabled'] !== true) return;
  const d          = snap.data()!;
  const { day, hhmm } = _manilaHhmm();
  const closedDays = (d['closedDays'] as number[] | undefined) ?? [];
  if (closedDays.includes(day)) {
    throw new HttpsError('failed-precondition', 'The store is closed today.');
  }
  const open  = parseHhmm((d['openTime']  as string | undefined) ?? '06:00');
  const close = parseHhmm((d['closeTime'] as string | undefined) ?? '20:00');
  if (hhmm < open || hhmm >= close) {
    throw new HttpsError('failed-precondition',
      `Orders can be placed between ${d['openTime'] ?? '06:00'} and ${d['closeTime'] ?? '20:00'}.`);
  }
}

// Item 5 — throws if settings/capacity.enabled and today's order count ≥ dailyLimit.
async function checkDailyCapacity(db: ReturnType<typeof getFirestore>): Promise<void> {
  const capSnap = await db.doc('settings/capacity').get();
  if (!capSnap.exists || capSnap.data()?.['enabled'] !== true) return;
  const limit = (capSnap.data()!['dailyLimit'] as number | undefined) ?? 50;
  const today = new Date(Date.now() + 8 * 3_600_000).toISOString().split('T')[0]!;
  const countSnap = await db.doc(`stats/dailyCapacity_${today}`).get();
  const count = (countSnap.data()?.['count'] as number | undefined) ?? 0;
  if (count >= limit) {
    throw new HttpsError('failed-precondition',
      'We are fully booked for today. Please try again tomorrow.');
  }
}

// ── Item 5: Increment daily capacity counter ──────────────────────────────────
export const trackDailyCapacity = onDocumentCreated(
  { document: 'orders/{orderId}', timeoutSeconds: 30 },
  async (event) => {
    const d = event.data?.data() as Record<string, unknown> | undefined;
    if (!d || d['isHistorical'] === true) return;
    const today = new Date(Date.now() + 8 * 3_600_000).toISOString().split('T')[0]!;
    const db = getFirestore();
    await db.doc(`stats/dailyCapacity_${today}`).set(
      { count: FieldValue.increment(1), date: today },
      { merge: true },
    );
  },
);

// ══════════════════════════════════════════════════════════════════════════════
// Item 7: Closure announcement
// ══════════════════════════════════════════════════════════════════════════════

// Admin callable: set or clear the store closure.
export const setClosureStatus = onCall(
  { timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
    const db = getFirestore();
    await requireSession(db, request.auth.uid, request.data);
    requireAdmin(await actorFor(db, request.auth.uid));

    const active      = request.data?.['active'] === true;
    const message     = ((request.data?.['message'] as string | undefined) ?? '').trim();
    const rawReopen   = request.data?.['autoReopenAt'] as string | null | undefined;

    if (active && !message) {
      throw new HttpsError('invalid-argument', 'A closure message is required.');
    }

    const update: Record<string, unknown> = {
      active, message, updatedAt: FieldValue.serverTimestamp(),
      autoReopenAt: rawReopen ? Timestamp.fromDate(new Date(rawReopen)) : null,
    };
    await db.doc('settings/closure').set(update, { merge: true });
    logger.info('setClosureStatus', { active, message });
    return { ok: true };
  },
);

// Admin callable: store-hour changes affect server-side order admission, so
// clients may read the schedule but cannot write it directly.
export const setStoreHours = onCall(
  { timeoutSeconds: 30 },
  async (request) => {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Authentication required.');
    const db = getFirestore();
    await requireSession(db, request.auth.uid, request.data);
    const actor = await actorFor(db, request.auth.uid);
    requireAdmin(actor);
    const settings = await setStoreHoursCore(db, actor, request.data);
    logger.info('setStoreHours', {
      actorUid: actor.uid,
      enabled: settings.enabled,
      openTime: settings.openTime,
      closeTime: settings.closeTime,
      closedDays: settings.closedDays,
    });
    return { ok: true, ...settings };
  },
);

// Scheduled: lift the closure when autoReopenAt has passed.
export const checkAutoReopen = onSchedule(
  { schedule: 'every 30 minutes', timeoutSeconds: 30 },
  async () => {
    const db   = getFirestore();
    const snap = await db.doc('settings/closure').get();
    if (!snap.exists || snap.data()?.['active'] !== true) return;
    const reopen = snap.data()?.['autoReopenAt'] as Timestamp | null | undefined;
    if (!reopen || reopen.toDate() > new Date()) return;
    await db.doc('settings/closure').update({
      active: false, autoReopenAt: null, updatedAt: FieldValue.serverTimestamp(),
    });
    logger.info('checkAutoReopen: store auto-reopened');
  },
);
