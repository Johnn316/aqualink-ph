import { initializeApp } from 'firebase-admin/app';
initializeApp();

import { onDocumentUpdated }      from 'firebase-functions/v2/firestore';
import { onCall, HttpsError }     from 'firebase-functions/v2/https';
import { logger }                 from 'firebase-functions/v2';
import { getFirestore }           from 'firebase-admin/firestore';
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
