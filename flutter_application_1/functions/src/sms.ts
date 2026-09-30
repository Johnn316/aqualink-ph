import { getFirestore, FieldValue } from 'firebase-admin/firestore';
import axios from 'axios';

// Maps Firestore status values → template keys stored in config/sms.templates.
const STATUS_KEY: Record<string, string> = {
  'In Transit':       'inTransit',
  'Ready for Pickup': 'readyForPickup',
  'Delivered':        'delivered',
  'Picked Up':        'pickedUp',
};

const FALLBACK_TEMPLATES: Record<string, string> = {
  inTransit:      'Hi {{firstName}}, your AquaLink order {{orderId}} is on its way! 🚚',
  readyForPickup: 'Hi {{firstName}}, your AquaLink order {{orderId}} is ready for pickup. 🏪',
  delivered:      'Hi {{firstName}}, your AquaLink order {{orderId}} has been delivered. Thank you! 💧',
  pickedUp:       'Hi {{firstName}}, your AquaLink order {{orderId}} has been picked up. Thank you! 💧',
};

// Mirrors normalizePhone() in auth_service.dart — keep in sync.
export function normalizePhone(raw: string): string | null {
  const digits = raw.replace(/\D/g, '');
  if (digits.length === 11 && digits.startsWith('0')) return '+63' + digits.slice(1);
  if (digits.length === 12 && digits.startsWith('63')) return '+' + digits;
  if (digits.length === 10) return '+63' + digits;
  return null;
}

function shortId(docId: string): string {
  return 'ORD-' + docId.substring(0, 6).toUpperCase();
}

function fillTemplate(template: string, firstName: string, orderId: string): string {
  return template
    .replace(/\{\{firstName\}\}/g, firstName)
    .replace(/\{\{orderId\}\}/g, orderId);
}

export interface SendSmsOptions {
  manual:    boolean;
  staffUid?: string;
  apiKey:    string;
}

export async function sendSms(
  orderId:   string,
  orderData: Record<string, unknown>,
  status:    string,
  options:   SendSmsOptions,
): Promise<void> {
  const db = getFirestore();

  // 1. Map status → template key; no template = nothing to send.
  const statusKey = STATUS_KEY[status];
  if (!statusKey) return;

  // 2. Read SMS config; abort if feature is disabled.
  const configSnap = await db.doc('config/sms').get();
  const config     = (configSnap.data() ?? {}) as Record<string, unknown>;
  if (!config['enabled']) return;

  // 3. Idempotency guard for automatic triggers (at-most-once per status per order).
  //    Uses a transaction to atomically check and set smsSent.{statusKey}.
  if (!options.manual) {
    const alreadySent = await db.runTransaction(async (tx) => {
      const orderRef  = db.collection('orders').doc(orderId);
      const orderSnap = await tx.get(orderRef);
      if (!orderSnap.exists) return true;
      const smsSent = ((orderSnap.data()?.['smsSent']) as Record<string, boolean>) ?? {};
      if (smsSent[statusKey]) return true;
      tx.update(orderRef, { [`smsSent.${statusKey}`]: true });
      return false;
    });
    if (alreadySent) return;
  }

  // 4. Resolve and normalize the customer's phone number.
  const rawPhone = (orderData['customerContact'] as string) ?? '';
  const phone    = normalizePhone(rawPhone);
  if (!phone) {
    await logSms({
      orderId, orderData, status, statusKey,
      phone: rawPhone || 'missing', content: '',
      manual: options.manual, success: false,
      errorMessage: 'invalid_phone', staffUid: options.staffUid,
    });
    return;
  }

  // 5. Daily rate limit — at most 5 SMS per phone number per calendar day.
  const today         = new Date().toISOString().split('T')[0];
  const rateLimitRef  = db.doc(`smsRateLimit/${phone.replace('+', '')}_${today}`);
  const rateLimitSnap = await rateLimitRef.get();
  const dailyCount    = (rateLimitSnap.data()?.['count'] as number) ?? 0;
  if (dailyCount >= 5) {
    await logSms({
      orderId, orderData, status, statusKey, phone, content: '',
      manual: options.manual, success: false,
      errorMessage: 'rate_limit_exceeded', staffUid: options.staffUid,
    });
    return;
  }

  // 6. Build message content from config template or fallback.
  const templates = (config['templates'] as Record<string, string>) ?? {};
  const template  = templates[statusKey] ?? FALLBACK_TEMPLATES[statusKey] ?? '';
  const firstName = ((orderData['customerName'] as string) ?? '').split(' ')[0] || 'Customer';
  const content   = fillTemplate(template, firstName, shortId(orderId));
  const senderId  = config['senderId'] as string | undefined;

  // 7. Call UniSMS API.
  //    VERIFY field names at https://unismsapi.com/docs before going live.
  //    Confirmed from spec: { recipient, content }. 'sender' field name unverified.
  let success      = false;
  let errorMessage: string | null = null;
  try {
    const payload: Record<string, string> = { recipient: phone, content };
    if (senderId && senderId !== 'system') payload['sender'] = senderId;
    await axios.post('https://unismsapi.com/api/sms', payload, {
      auth:    { username: options.apiKey, password: '' },
      timeout: 10_000,
    });
    success = true;
  } catch (err: unknown) {
    const e = err as { response?: { data?: { message?: string } }; message?: string };
    errorMessage = e?.response?.data?.message ?? e?.message ?? 'unknown';
  }

  // 8. Append an immutable audit log entry.
  await logSms({
    orderId, orderData, status, statusKey, phone, content,
    manual: options.manual, success, errorMessage, staffUid: options.staffUid,
  });

  // 9. Increment daily counter only on success.
  if (success) {
    await rateLimitRef.set({ count: dailyCount + 1, date: today }, { merge: true });
  }
}

interface LogParams {
  orderId:      string;
  orderData:    Record<string, unknown>;
  status:       string;
  statusKey:    string;
  phone:        string;
  content:      string;
  manual:       boolean;
  success:      boolean;
  errorMessage: string | null;
  staffUid?:    string;
}

async function logSms(p: LogParams): Promise<void> {
  const db = getFirestore();
  await db.collection('smsLog').add({
    orderId:      p.orderId,
    customerId:   (p.orderData['customerId']   as string) ?? '',
    customerName: (p.orderData['customerName'] as string) ?? '',
    phone:        p.phone,
    status:       p.status,
    templateKey:  p.statusKey,
    content:      p.content,
    manual:       p.manual,
    success:      p.success,
    errorMessage: p.errorMessage,
    triggeredBy:  p.manual ? 'staff' : 'auto',
    staffUid:     p.staffUid ?? null,
    sentAt:       FieldValue.serverTimestamp(),
  });
}
