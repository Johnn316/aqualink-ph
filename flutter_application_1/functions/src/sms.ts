import { getFirestore, FieldValue } from 'firebase-admin/firestore';
import { logger } from 'firebase-functions/v2';
import axios from 'axios';

// Maps Firestore status values → template keys stored in config/sms.templates.
// 'In Transit' and 'Delivered' are NOT in this map — they are category-aware.
const STATUS_KEY: Record<string, string> = {
  'On the Way to Pick Up': 'onTheWayToPickUp',
  'Ready for Pickup':      'readyForPickup',
};

// Resolved per-flow:
//   New Gallon delivery  → In Transit (inTransit)    + Delivered
//   Refill delivery      → On the Way to Pick Up     + In Transit (inTransitRefill)
//                          (Delivered is intentionally skipped — no SMS for final step)
//   Walk-in / Pick-up    → Ready for Pickup only
function resolveStatusKey(
  status: string,
  orderData: Record<string, unknown>,
): string | null {
  const cat  = (orderData['orderCategory'] as string) ?? 'New Gallon';
  const type = (orderData['type']          as string) ?? 'Delivery';
  if (status === 'In Transit') {
    return cat === 'Refill' ? 'inTransitRefill' : 'inTransit';
  }
  if (status === 'Delivered') {
    // Refill+Delivery customers already received an 'inTransitRefill' SMS.
    // Skipping 'Delivered' avoids wasteful "Not sent" log entries.
    if (cat === 'Refill' && type === 'Delivery') return null;
    return 'delivered';
  }
  return STATUS_KEY[status] ?? null;
}

// No emojis, no URLs.
// All verified ≤154 chars with 15-char name + worst-case " Amt: P3,500" (12) + short reminder (38).
const FALLBACK_TEMPLATES: Record<string, string> = {
  onTheWayToPickUp:
    'Hi {{firstName}}, our rider is on the way to pick up your empty gallons for order {{orderId}}. Please prepare them.',
  inTransit:
    'Hi {{firstName}}, your AquaLink order {{orderId}} is on its way. ' +
    'Driver is heading to your location.',
  inTransitRefill:
    'Hi {{firstName}}, your refilled AquaLink gallon {{orderId}} is on its way back. ' +
    "We'll be there shortly.",
  readyForPickup:
    'Hi {{firstName}}, your AquaLink order {{orderId}} is ready for pickup ' +
    'at the station. See you soon!',
  delivered:
    'Hi {{firstName}}, your AquaLink order {{orderId}} has been delivered. ' +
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

export interface SmsResult {
  sent:   boolean;
  reason: string | null;
}

export async function sendSms(
  orderId:   string,
  orderData: Record<string, unknown>,
  status:    string,
  options:   SendSmsOptions,
): Promise<SmsResult> {
  const db = getFirestore();

  // 1. Map status → template key (category-aware for 'In Transit').
  const statusKey = resolveStatusKey(status, orderData);
  if (!statusKey) {
    logger.info('sendSms: skip — no SMS template for this status', {
      orderId,
      status,
      orderCategory: orderData['orderCategory'] ?? '(missing)',
    });
    return { sent: false, reason: 'no_template' };
  }

  // 2. Read SMS config; abort if feature is disabled.
  const configSnap = await db.doc('config/sms').get();
  const config     = (configSnap.data() ?? {}) as Record<string, unknown>;
  if (!config['enabled']) {
    logger.info('sendSms: skip — SMS disabled or config/sms missing', {
      orderId,
      statusKey,
      configDocExists: configSnap.exists,
      enabledValue: config['enabled'] ?? '(field missing)',
    });
    return { sent: false, reason: 'sms_disabled' };
  }
  logger.info('sendSms: config OK — proceeding', {
    orderId,
    statusKey,
    senderId:     config['senderId']     ?? '(missing)',
    linksEnabled: config['linksEnabled'] ?? false,
    manual:       options.manual,
  });

  // 3. Resolve phone number: prefer customer's CURRENT contact over the order snapshot.
  //    Falls back to the snapshot for walk-in / manual orders that have no customerId.
  const customerId = (orderData['customerId'] as string) ?? '';
  let rawPhone = (orderData['customerContact'] as string) ?? '';
  if (customerId) {
    try {
      const customerSnap = await db.collection('customers').doc(customerId).get();
      const currentContact = (customerSnap.data()?.['contact'] as string | undefined) ?? '';
      if (currentContact) rawPhone = currentContact;
    } catch {
      // keep rawPhone from order snapshot
    }
  }
  const phone    = normalizePhone(rawPhone);
  if (!phone) {
    logger.warn('sendSms: skip — invalid/missing phone', {
      orderId, statusKey, rawPhone: rawPhone || '(empty)',
    });
    await logSms({
      orderId, orderData, status, statusKey,
      phone: rawPhone || 'missing', content: '',
      manual: options.manual, success: false,
      errorMessage: 'invalid_phone', referenceId: null, staffUid: options.staffUid,
    });
    return { sent: false, reason: 'invalid_phone' };
  }
  logger.info('sendSms: phone resolved', {
    orderId, statusKey, phoneSuffix: phone.slice(-4),
  });

  // 4. Smart/TNT/Sun detection — not reachable with default Sender ID (Globe/DITO only).
  if (isSmartTntSun(phone)) {
    logger.info('sendSms: skip — Smart/TNT/Sun number, incompatible with default Sender ID', {
      orderId, statusKey, prefix: phone.substring(3, 6),
    });
    await logSms({
      orderId, orderData, status, statusKey,
      phone, content: '',
      manual: options.manual, success: false,
      errorMessage: 'Network not supported by current Sender ID (Globe/DITO only)',
      referenceId: null, staffUid: options.staffUid,
    });
    return { sent: false, reason: 'network_not_supported' };
  }

  // 5. Idempotency guard for automatic triggers (at-most-once per status per order).
  //    NOTE: the flag is set before the send attempt. If the API call later fails,
  //    the order will not receive another auto-trigger SMS for this status.
  //    Staff can always resend via the manual "Notify" button, which bypasses this guard.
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
    if (alreadySent) {
      logger.info('sendSms: skip — idempotency guard: already attempted for this status', {
        orderId, statusKey,
        note: 'Use manual Notify button to retry regardless of this guard.',
      });
      return { sent: false, reason: 'idempotency_guard' };
    }
  }

  // 6. Per-phone daily rate limit — at most 5 SMS per phone number per calendar day.
  const today         = new Date().toISOString().split('T')[0];
  const rateLimitRef  = db.doc(`smsRateLimit/${phone.replace('+', '')}_${today}`);
  const rateLimitSnap = await rateLimitRef.get();
  const dailyCount    = (rateLimitSnap.data()?.['count'] as number) ?? 0;
  if (dailyCount >= 5) {
    logger.info('sendSms: skip — per-phone daily rate limit reached', {
      orderId, statusKey, dailyCount, today,
    });
    await logSms({
      orderId, orderData, status, statusKey, phone, content: '',
      manual: options.manual, success: false,
      errorMessage: 'rate_limit_exceeded', referenceId: null, staffUid: options.staffUid,
    });
    return { sent: false, reason: 'rate_limit_exceeded' };
  }

  // 7. Per-order cap — at most 2 SMS per order (auto + manual combined).
  const orderSnap = await db.collection('orders').doc(orderId).get();
  const smsTotal  = (orderSnap.data()?.['smsTotal'] as number) ?? 0;
  if (smsTotal >= 2) {
    logger.info('sendSms: skip — per-order SMS cap reached', {
      orderId, statusKey, smsTotal,
    });
    await logSms({
      orderId, orderData, status, statusKey, phone, content: '',
      manual: options.manual, success: false,
      errorMessage: 'per_order_limit_reached', referenceId: null, staffUid: options.staffUid,
    });
    return { sent: false, reason: 'per_order_limit_reached' };
  }

  // 8. Build message content from Firestore config template or fallback,
  //    then append the tracking reminder (with or without link per config).
  const templates = (config['templates'] as Record<string, string>) ?? {};
  const template  = templates[statusKey] ?? FALLBACK_TEMPLATES[statusKey] ?? '';
  const firstName = ((orderData['customerName'] as string) ?? '').split(' ')[0] || 'Customer';

  // sender_id: use config value (default "Unisoft"). Omit if explicitly set to "system".
  const senderId     = (config['senderId'] as string | undefined) ?? 'Unisoft';
  const senderLower  = senderId.trim().toLowerCase();
  const senderIsDefault = !senderLower || senderLower === 'unisoft' || senderLower === 'system';

  // Links are only permitted with a registered Sender ID — UniSMS returns 422 otherwise.
  // This mirrors _linksAllowed on the admin screen; enforce it server-side too.
  const linksEnabledRaw = (config['linksEnabled'] as boolean) ?? false;
  if (linksEnabledRaw && senderIsDefault) {
    logger.warn('sendSms: linksEnabled=true but sender is default — forcing no-link reminder', {
      orderId, statusKey, senderId,
      hint: 'Set a registered Sender ID on the SMS Alerts screen to enable links.',
    });
  }
  const linksEnabled = linksEnabledRaw && !senderIsDefault;
  const siteUrl      = (config['siteUrl'] as string) ?? 'aqualink-ph.com';
  // Shortened reminder keeps worst-case (base + Amt: P3,500 + reminder) ≤ 154 GSM chars.
  const reminder = linksEnabled && siteUrl
    ? ` Track it here: ${siteUrl}`
    : ' Check status on the AquaLink website.';
  const content  = fillTemplate(template, firstName, shortId(orderId)) + reminder;

  logger.info('sendSms: sending', {
    orderId, statusKey,
    senderId: senderId !== 'system' ? senderId : '(omitted)',
    contentLength: content.length,
    dailyCount,
    smsTotal,
  });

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
    logger.info('sendSms: API success', {
      orderId, statusKey, referenceId,
      httpStatus: response.status,
    });
  } catch (err: unknown) {
    const e = err as {
      response?: { status?: number; data?: unknown };
      message?: string;
    };
    const httpStatus  = e?.response?.status ?? null;
    const apiBody     = JSON.stringify(e?.response?.data ?? null);
    errorMessage = (e?.response?.data as { message?: string })?.message
      ?? e?.message
      ?? 'unknown';
    logger.error('sendSms: API error', {
      orderId, statusKey, httpStatus, apiBody, errorMessage,
    });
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

  return { sent: success, reason: success ? null : errorMessage };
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
