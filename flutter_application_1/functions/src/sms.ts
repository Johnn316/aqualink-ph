import { getFirestore, FieldValue } from 'firebase-admin/firestore';
import axios from 'axios';

// Maps Firestore status values → template keys stored in config/sms.templates.
const STATUS_KEY: Record<string, string> = {
  'In Transit':       'inTransit',
  'Ready for Pickup': 'readyForPickup',
  'Delivered':        'delivered',
  'Picked Up':        'pickedUp',
};

// No emojis, no URLs, all under 160 characters.
const FALLBACK_TEMPLATES: Record<string, string> = {
  inTransit:
    'Hi {{firstName}}, your AquaLink order {{orderId}} is on its way. ' +
    'Driver is heading to your location.',
  readyForPickup:
    'Hi {{firstName}}, your AquaLink order {{orderId}} is ready for pickup ' +
    'at the station. See you soon!',
  delivered:
    'Hi {{firstName}}, your AquaLink order {{orderId}} has been delivered. ' +
    'Thank you for choosing AquaLink.',
  pickedUp:
    'Hi {{firstName}}, your AquaLink order {{orderId}} has been picked up. ' +
    'Thank you for choosing AquaLink.',
};

// Philippine Smart/TNT/Sun prefixes in E.164 (+639XX → check chars [3..5]).
// UniSMS default Sender ID (Unisoft) supports Globe and DITO only.
const SMART_TNT_SUN_PREFIXES = new Set([
  // Smart / TNT
  '908','910','911','912','913','914','918','919','920','921',
  '928','929','930','938','939','940','942','946','947','948','949','998','999',
  // Sun (now under Smart/PLDT)
  '922','923','924','925','931','932','933','934','944',
]);

// Mirrors normalizePhone() in auth_service.dart — keep in sync.
export function normalizePhone(raw: string): string | null {
  const digits = raw.replace(/\D/g, '');
  if (digits.length === 11 && digits.startsWith('0')) return '+63' + digits.slice(1);
  if (digits.length === 12 && digits.startsWith('63')) return '+' + digits;
  if (digits.length === 10) return '+63' + digits;
  return null;
}

function isSmartTntSun(phone: string): boolean {
  // phone = '+639XXXXXXXXX' → prefix is phone[3..5], e.g. '+639181234567' → '918'
  return phone.length >= 6 && SMART_TNT_SUN_PREFIXES.has(phone.substring(3, 6));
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

  // 3. Normalize phone number; abort on invalid.
  const rawPhone = (orderData['customerContact'] as string) ?? '';
  const phone    = normalizePhone(rawPhone);
  if (!phone) {
    await logSms({
      orderId, orderData, status, statusKey,
      phone: rawPhone || 'missing', content: '',
      manual: options.manual, success: false,
      errorMessage: 'invalid_phone', referenceId: null, staffUid: options.staffUid,
    });
    return;
  }

  // 4. Smart/TNT/Sun detection — not reachable with default Sender ID (Globe/DITO only).
  if (isSmartTntSun(phone)) {
    await logSms({
      orderId, orderData, status, statusKey,
      phone, content: '',
      manual: options.manual, success: false,
      errorMessage: 'Network not supported by current Sender ID (Globe/DITO only)',
      referenceId: null, staffUid: options.staffUid,
    });
    return;
  }

  // 5. Idempotency guard for automatic triggers (at-most-once per status per order).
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

  // 6. Per-phone daily rate limit — at most 5 SMS per phone number per calendar day.
  const today         = new Date().toISOString().split('T')[0];
  const rateLimitRef  = db.doc(`smsRateLimit/${phone.replace('+', '')}_${today}`);
  const rateLimitSnap = await rateLimitRef.get();
  const dailyCount    = (rateLimitSnap.data()?.['count'] as number) ?? 0;
  if (dailyCount >= 5) {
    await logSms({
      orderId, orderData, status, statusKey, phone, content: '',
      manual: options.manual, success: false,
      errorMessage: 'rate_limit_exceeded', referenceId: null, staffUid: options.staffUid,
    });
    return;
  }

  // 7. Per-order cap — at most 2 SMS per order (auto + manual combined).
  const orderSnap = await db.collection('orders').doc(orderId).get();
  const smsTotal  = (orderSnap.data()?.['smsTotal'] as number) ?? 0;
  if (smsTotal >= 2) {
    await logSms({
      orderId, orderData, status, statusKey, phone, content: '',
      manual: options.manual, success: false,
      errorMessage: 'per_order_limit_reached', referenceId: null, staffUid: options.staffUid,
    });
    return;
  }

  // 8. Build message content from Firestore config template or fallback,
  //    then append the tracking reminder (with or without link per config).
  const templates    = (config['templates'] as Record<string, string>) ?? {};
  const template     = templates[statusKey] ?? FALLBACK_TEMPLATES[statusKey] ?? '';
  const firstName    = ((orderData['customerName'] as string) ?? '').split(' ')[0] || 'Customer';
  const linksEnabled = (config['linksEnabled'] as boolean) ?? false;
  const siteUrl      = (config['siteUrl'] as string)       ?? 'aqualink-ph.com';
  const reminder     = linksEnabled && siteUrl
    ? ` Track it here: ${siteUrl}`
    : ' Check your order status on the AquaLink website.';
  const content      = fillTemplate(template, firstName, shortId(orderId)) + reminder;

  // sender_id: use config value (default "Unisoft"). Omit if explicitly set to "system".
  const senderId  = (config['senderId'] as string | undefined) ?? 'Unisoft';

  // 9. Call UniSMS API.
  //    Confirmed field names from UniSMS docs: recipient, content, sender_id.
  //    Auth: HTTP Basic, secret key as username, empty password.
  let success      = false;
  let errorMessage: string | null = null;
  let referenceId:  string | null = null;
  try {
    const payload: Record<string, string> = { recipient: phone, content };
    if (senderId && senderId !== 'system') payload['sender_id'] = senderId;
    const response = await axios.post('https://unismsapi.com/api/sms', payload, {
      auth:    { username: options.apiKey, password: '' },
      timeout: 10_000,
    });
    referenceId = (response.data?.['reference_id'] as string) ?? null;
    success     = true;
  } catch (err: unknown) {
    const e = err as { response?: { data?: { message?: string } }; message?: string };
    errorMessage = e?.response?.data?.message ?? e?.message ?? 'unknown';
  }

  // 10. Append an immutable audit log entry.
  await logSms({
    orderId, orderData, status, statusKey, phone, content,
    manual: options.manual, success, errorMessage, referenceId, staffUid: options.staffUid,
  });

  // 11. On success: increment per-phone daily counter and per-order total.
  if (success) {
    await rateLimitRef.set({ count: dailyCount + 1, date: today }, { merge: true });
    await db.collection('orders').doc(orderId).update({
      smsTotal: FieldValue.increment(1),
    });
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
  referenceId:  string | null;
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
    referenceId:  p.referenceId,
    triggeredBy:  p.manual ? 'staff' : 'auto',
    staffUid:     p.staffUid ?? null,
    sentAt:       FieldValue.serverTimestamp(),
  });
}
