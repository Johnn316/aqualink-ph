import { initializeApp } from 'firebase-admin/app';
initializeApp();

import { onDocumentUpdated }      from 'firebase-functions/v2/firestore';
import { onCall, HttpsError }     from 'firebase-functions/v2/https';
import { onSchedule }             from 'firebase-functions/v2/scheduler';
import { logger }                 from 'firebase-functions/v2';
import { getFirestore, FieldValue, Timestamp } from 'firebase-admin/firestore';
import { getAuth }                from 'firebase-admin/auth';
import { uniSmsKey }              from './secrets';
import { sendSms }                from './sms';

// ── Auto trigger ──────────────────────────────────────────────────────────────
// Fires when any order document changes. Sends an SMS if the `status` field
// changed to a value that has an SMS template. Idempotent via smsSent map.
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
    // Non-status writes (updatedAt, paymentStatus, etc.) are the majority — skip silently.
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

// ── Manual callable ───────────────────────────────────────────────────────────
// Staff presses "Notify" in the Orders screen. Reads the current order status
// and sends an SMS to the customer. No idempotency check — staff can retry.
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

    // Verify caller is admin or staff — client-side gating is already present
    // but a server check provides defence-in-depth.
    const db       = getFirestore();
    const userSnap = await db.collection('users').doc(request.auth.uid).get();
    const userData = userSnap.data();
    const role     = userData?.['role'] as string | undefined;
    if (role !== 'admin' && role !== 'staff') {
      throw new HttpsError('permission-denied', 'Only admin or staff can send SMS.');
    }

    // L-2: per-staff daily manual send limit (30/day).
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
// Verifies the caller is an active admin, enforces rate limits, generates an
// 8-character temp password (no ambiguous characters), sets it via Admin SDK,
// marks customers/{uid}.mustChangePassword = true, and writes an audit log
// entry with verification results. Never logs or returns the password in logs.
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

    // Rate limits — query passwordResetLog for entries within the last 24 hours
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

    // Parse caller-supplied verification results
    const rawChecks = request.data?.['verificationChecks'] as Record<string, unknown> | undefined;
    const verificationChecks = {
      phone:   rawChecks?.['phone']   === true,
      address: rawChecks?.['address'] === true,
      order:   rawChecks?.['order']   === true,
    };

    // Generate 8-char password: letters + digits, no ambiguous chars (0 O 1 l I)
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

    // Audit log — no password stored; no IP address (not in Privacy Notice)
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

// ── Reward redemption ─────────────────────────────────────────────────────────
// C-1 fix: reward orders are created exclusively server-side so that the points
// deduction and order creation are atomic and verified. Firestore rules no longer
// allow clients to create orders with isRewardRedemption:true or paymentStatus:'Paid'.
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
    const pointsCost      = request.data?.['pointsCost']      as number | undefined;
    const orderType       = (request.data?.['orderType']       as string | undefined)?.trim();
    const deliveryAddress = (request.data?.['deliveryAddress'] as string | undefined)?.trim() ?? '';
    const notes           = (request.data?.['notes']           as string | undefined)?.trim() ?? '';

    if (!rewardItem || typeof pointsCost !== 'number' || pointsCost <= 0 || !orderType) {
      throw new HttpsError('invalid-argument', 'rewardItem, pointsCost, and orderType are required.');
    }
    if (!['Delivery', 'Pick-up'].includes(orderType)) {
      throw new HttpsError('invalid-argument', 'orderType must be "Delivery" or "Pick-up".');
    }
    if (orderType === 'Delivery' && !deliveryAddress) {
      throw new HttpsError('invalid-argument', 'deliveryAddress is required for Delivery orders.');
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

      const currentPoints = (customerData['points'] as number) ?? 0;
      if (currentPoints < pointsCost) {
        throw new HttpsError(
          'resource-exhausted',
          `Not enough points. You have ${currentPoints} pts but need ${pointsCost} pts.`,
        );
      }

      const newBalance      = currentPoints - pointsCost;
      const customerName    = (customerData['fullName'] as string) ?? '';
      const customerContact = (customerData['contact']  as string) ?? '';

      tx.update(customerRef, {
        points:    newBalance,
        updatedAt: FieldValue.serverTimestamp(),
      });

      tx.set(
        db.collection('customers').doc(uid).collection('pointsLog').doc(),
        {
          type:       'redeemed',
          points:     -pointsCost,
          balance:    newBalance,
          rewardItem,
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
        paymentMethod:      'Points',
        paymentStatus:      'Paid',
        status:             'Pending',
        isHistorical:       false,
        isRewardRedemption: true,
        rewardItem,
        pointsCost,
        notes,
        pointsAwarded:      true,
        createdAt:          FieldValue.serverTimestamp(),
        updatedAt:          FieldValue.serverTimestamp(),
      });
    });

    logger.info('redeemRewardOrder: reward redeemed', { uid, rewardItem, pointsCost });
    return { success: true };
  },
);

// ── Auto-confirm order received after 24 h ────────────────────────────────────
// Runs hourly. Finds Delivered/Picked Up orders that the customer has not yet
// confirmed and where the delivery timestamp is ≥ 24 h ago, then sets
// customerConfirmedAt so the order disappears from the customer's Track screen.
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
      // Skip if customer already confirmed.
      if (data['customerConfirmedAt'] != null) continue;
      // Use the status-specific timestamp if available, otherwise updatedAt.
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
