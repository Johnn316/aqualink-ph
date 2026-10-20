import { initializeApp } from 'firebase-admin/app';
initializeApp();

import { onDocumentUpdated }      from 'firebase-functions/v2/firestore';
import { onCall, HttpsError }     from 'firebase-functions/v2/https';
import { logger }                 from 'firebase-functions/v2';
import { getFirestore, FieldValue } from 'firebase-admin/firestore';
import { getAuth }                from 'firebase-admin/auth';
import { uniSmsKey }              from './secrets';
import { sendSms }                from './sms';

// ── Auto trigger ──────────────────────────────────────────────────────────────
// Fires when any order document changes. Sends an SMS if the `status` field
// changed to a value that has an SMS template. Idempotent via smsSent map.
export const onOrderStatusWrite = onDocumentUpdated(
  { document: 'orders/{orderId}', secrets: [uniSmsKey], region: 'asia-southeast1' },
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
  { secrets: [uniSmsKey], region: 'asia-southeast1' },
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
    const role     = userSnap.data()?.['role'] as string | undefined;
    if (role !== 'admin' && role !== 'staff') {
      throw new HttpsError('permission-denied', 'Only admin or staff can send SMS.');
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

    return { success: true, smsSent: result.sent, reason: result.reason };
  },
);

// ── Admin: set temporary password ─────────────────────────────────────────────
// Verifies the caller is an active admin, enforces rate limits, generates an
// 8-character temp password (no ambiguous characters), sets it via Admin SDK,
// marks customers/{uid}.mustChangePassword = true, and writes an audit log
// entry with verification results. Never logs or returns the password in logs.
export const setTemporaryPassword = onCall(
  { region: 'asia-southeast1' },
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
