import { getFirestore, FieldValue } from 'firebase-admin/firestore';
import { logger } from 'firebase-functions/v2';
import axios from 'axios';

/**
 * Dry-run mode: never call the real UniSMS API. Always on inside the Firebase
 * emulator (FUNCTIONS_EMULATOR=true), or when SMS_DRY_RUN=true. A dry-run
 * send is logged like a real one with referenceId 'dry-run'.
 */
export function smsDryRun(): boolean {
  return process.env.FUNCTIONS_EMULATOR === 'true' || process.env.SMS_DRY_RUN === 'true';
}

// Direct status → template key (non-category-aware).
const STATUS_KEY: Record<string, string> = {
  'Confirmed':             'confirmed',
  'On the Way to Pick Up': 'onTheWayToPickUp',
  'Ready for Pickup':      'readyForPickup',
};

// Category-aware resolution for In Transit, Delivered, Picked Up.
function resolveStatusKey(
  status: string,
  orderData: Record<string, unknown>,
): string | null {
  const cat  = (orderData['orderCategory'] as string) ?? 'New Gallon';
  if (status === 'In Transit') {
    return cat === 'Refill' ? 'inTransitRefill' : 'inTransit';
  }
  if (status === 'Delivered' || status === 'Picked Up') {
    return 'delivered';
  }
  return STATUS_KEY[status] ?? null;
}

// GSM-7, under 160 chars (checked with worst-case values + reminder suffix).
// {{orderId}} = ORD-ABCDEF (10), {{amount}} = 3500 (4), {{unpaidLine}} = 0 or " Balance due: P3500" (18)
const FALLBACK_TEMPLATES: Record<string, string> = {
  confirmed:
    "Edelycalie: Order {{orderId}} confirmed. We'll update you on your delivery. -AquaLink PH",
  onTheWayToPickUp:
    'Edelycalie: Our rider is on the way to pick up your gallons for {{orderId}}.',
  inTransit:
    'Edelycalie: Order {{orderId}} is out for delivery. Please prepare P{{amount}} if paying cash.',
  inTransitRefill:
    'Edelycalie: Order {{orderId}} is out for delivery. Please prepare P{{amount}} if paying cash.',
  readyForPickup:
    'Edelycalie: Order {{orderId}} is ready for pickup at the station.',
  delivered:
    'Edelycalie: Order {{orderId}} completed. Thank you!{{unpaidLine}}',
};

// Philippine Smart/TNT/Sun prefixes in E.164 (+639XX → check chars [3..5]).
const SMART_TNT_SUN_PREFIXES = new Set([
  '908','910','911','912','913','914','918','919','920','921',
  '928','929','930','938','939','940','942','946','947','948','949','998','999',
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
  return phone.length >= 6 && SMART_TNT_SUN_PREFIXES.has(phone.substring(3, 6));
}

function shortId(docId: string): string {
  return 'ORD-' + docId.substring(0, 6).toUpperCase();
}

function fillTemplate(
  template: string,
  orderId: string,
  amount: string,
  unpaidLine: string,
): string {
  // {{firstName}} kept for backward-compat with admin-set custom templates.
  return template
    .replace(/\{\{orderId\}\}/g, orderId)
    .replace(/\{\{amount\}\}/g, amount)
    .replace(/\{\{unpaidLine\}\}/g, unpaidLine)
    .replace(/\{\{firstName\}\}/g, ''); // legacy placeholder — no-op for new templates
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
      orderId, status, orderCategory: orderData['orderCategory'] ?? '(missing)',
    });
    return { sent: false, reason: 'no_template' };
  }

  // 2. Read SMS config; abort if feature is disabled.
  const configSnap = await db.doc('config/sms').get();
  const config     = (configSnap.data() ?? {}) as Record<string, unknown>;
  if (!config['enabled']) {
    logger.info('sendSms: skip — SMS disabled', { orderId, statusKey });
    // Audit trail: the event happened, SMS was off. The status update itself
    // is unaffected (this runs in a trigger after the write).
    await logSms({
      orderId, orderData, status, statusKey, phone: '', content: '',
      manual: options.manual, success: false,
      errorMessage: 'disabled', referenceId: null, staffUid: options.staffUid,
    });
    return { sent: false, reason: 'disabled' };
  }

  // 2b. Per-event toggle (default ON when absent).
  const events       = (config['events'] as Record<string, boolean>) ?? {};
  const eventEnabled = events[statusKey] !== false;
  if (!eventEnabled) {
    logger.info('sendSms: skip — event disabled by config', { orderId, statusKey });
    return { sent: false, reason: 'event_disabled' };
  }

  // 2c. Demo mode and limit config.
  const demoMode           = (config['demoMode']           as boolean) ?? true;
  const maxPerOrder        = (config['maxPerOrder']        as number)  ?? 10;
  const maxPerNumberPerDay = (config['maxPerNumberPerDay'] as number)  ?? 100;

  logger.info('sendSms: config OK — proceeding', {
    orderId, statusKey, demoMode,
    senderId:     config['senderId'] ?? '(missing)',
    linksEnabled: config['linksEnabled'] ?? false,
    manual:       options.manual,
  });

  // 3. Resolve phone: prefer customer's CURRENT contact.
  const customerId = (orderData['customerId'] as string) ?? '';
  let rawPhone = (orderData['customerContact'] as string) ?? '';
  let unpaidBalance = 0;
  if (customerId) {
    try {
      const customerSnap = await db.collection('customers').doc(customerId).get();
      const cd = customerSnap.data() ?? {};
      const currentContact = (cd['contact'] as string | undefined) ?? '';
      if (currentContact) rawPhone = currentContact;
      if (statusKey === 'delivered') {
        unpaidBalance = (cd['unpaidBalance'] as number | undefined) ?? 0;
      }
    } catch {
      // keep rawPhone from order snapshot
    }
  }
  const phone = normalizePhone(rawPhone);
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

  // 4. Smart/TNT/Sun detection.
  if (isSmartTntSun(phone)) {
    logger.info('sendSms: skip — Smart/TNT/Sun number', {
      orderId, statusKey, prefix: phone.substring(3, 6),
    });
    await logSms({
      orderId, orderData, status, statusKey, phone, content: '',
      manual: options.manual, success: false,
      errorMessage: 'network_not_supported', referenceId: null, staffUid: options.staffUid,
    });
    return { sent: false, reason: 'network_not_supported' };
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
    if (alreadySent) {
      logger.info('sendSms: skip — idempotency guard', { orderId, statusKey });
      return { sent: false, reason: 'idempotency_guard' };
    }
  }

  // 6. Per-phone daily rate limit (skipped in demo mode).
  const today        = new Date().toISOString().split('T')[0];
  const rateLimitRef = db.doc(`smsRateLimit/${phone.replace('+', '')}_${today}`);
  let dailyCount = 0;
  if (!demoMode) {
    const rateLimitSnap = await rateLimitRef.get();
    dailyCount = (rateLimitSnap.data()?.['count'] as number) ?? 0;
    if (dailyCount >= maxPerNumberPerDay) {
      logger.info('sendSms: skip — per-phone daily limit reached', {
        orderId, statusKey, dailyCount, today,
      });
      await logSms({
        orderId, orderData, status, statusKey, phone, content: '',
        manual: options.manual, success: false,
        errorMessage: 'limit_daily', referenceId: null, staffUid: options.staffUid,
      });
      return { sent: false, reason: 'limit_daily' };
    }
  }

  // 7. Per-order SMS cap (skipped in demo mode).
  let smsTotal = 0;
  if (!demoMode) {
    const orderSnap = await db.collection('orders').doc(orderId).get();
    smsTotal = (orderSnap.data()?.['smsTotal'] as number) ?? 0;
    if (smsTotal >= maxPerOrder) {
      logger.info('sendSms: skip — per-order SMS cap reached', {
        orderId, statusKey, smsTotal,
      });
      await logSms({
        orderId, orderData, status, statusKey, phone, content: '',
        manual: options.manual, success: false,
        errorMessage: 'limit_order', referenceId: null, staffUid: options.staffUid,
      });
      return { sent: false, reason: 'limit_order' };
    }
  }

  // 8. Build message content.
  const templates = (config['templates'] as Record<string, string>) ?? {};
  const template  = templates[statusKey] ?? FALLBACK_TEMPLATES[statusKey] ?? '';

  const amount     = (orderData['amount'] as number | undefined);
  const amountStr  = amount !== undefined ? Math.round(amount).toString() : '';
  const unpaidLine = unpaidBalance > 0 ? ` Balance due: P${Math.round(unpaidBalance)}` : '';

  const senderId     = (config['senderId'] as string | undefined) ?? 'Unisoft';
  const senderLower  = senderId.trim().toLowerCase();
  const senderIsDefault = !senderLower || senderLower === 'unisoft' || senderLower === 'system';
  const linksEnabledRaw = (config['linksEnabled'] as boolean) ?? false;
  if (linksEnabledRaw && senderIsDefault) {
    logger.warn('sendSms: linksEnabled=true but sender is default — forcing no-link reminder', {
      orderId, statusKey, senderId,
      hint: 'Set a registered Sender ID on the SMS Alerts screen to enable links.',
    });
  }
  const linksEnabled = linksEnabledRaw && !senderIsDefault;
  const siteUrl      = (config['siteUrl'] as string) ?? 'aqualink-ph.com';
  const reminder     = linksEnabled && siteUrl
    ? ` Track it here: ${siteUrl}`
    : ' Check status on the AquaLink website.';
  const content = fillTemplate(template, shortId(orderId), amountStr, unpaidLine) + reminder;

  logger.info('sendSms: sending', {
    orderId, statusKey,
    senderId: senderId !== 'system' ? senderId : '(omitted)',
    contentLength: content.length,
    demoMode, dailyCount, smsTotal,
  });

  // 9. Call UniSMS API.
  let success      = false;
  let errorMessage: string | null = null;
  let referenceId:  string | null = null;
  if (smsDryRun()) {
    success     = true;
    referenceId = 'dry-run';
    logger.info('sendSms: DRY RUN — UniSMS not called', { orderId, statusKey });
  } else try {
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

  // 10. Audit log.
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

// Credits check — called by getSmsCredits callable in index.ts.
export async function fetchUniSmsCredits(apiKey: string): Promise<number | null> {
  if (smsDryRun()) return null;
  try {
    const response = await axios.get('https://unismsapi.com/api/balance', {
      auth:    { username: apiKey, password: '' },
      timeout: 8_000,
    });
    // Accept { balance: N }, { credits: N }, or { data: { balance: N } }
    const d = response.data as Record<string, unknown>;
    const credits =
      (d['balance']           as number | undefined) ??
      (d['credits']           as number | undefined) ??
      ((d['data'] as Record<string, unknown> | undefined)?.['balance'] as number | undefined) ??
      null;
    return credits;
  } catch {
    return null;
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
