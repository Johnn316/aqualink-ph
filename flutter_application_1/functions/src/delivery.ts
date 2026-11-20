import { createHash } from 'crypto';
import {
  DocumentData,
  FieldValue,
  Firestore,
  Timestamp,
  Transaction,
} from 'firebase-admin/firestore';
import { HttpsError } from 'firebase-functions/v2/https';
import { STALE_SESSION_MESSAGE } from './session';

const SOURCE_STATUS = 'In Transit';
const TARGET_STATUS = 'Delivered';
const MAX_QUANTITY = 10;
const REQUEST_ID = /^[A-Za-z0-9_-]{8,128}$/;
const GCASH_REFERENCE = /^\d{10,13}$/;
const MONEY_EPSILON_CENTS = 1;
const DELIVERY_STAFF_ROLES = new Set(['Staff (all)', 'Rider']);

export type DeliveryPaymentDecision =
  | 'already-paid'
  | 'collect-remaining'
  | 'keep-pending';

export interface FinalizeDeliveryRequest {
  orderId: string;
  requestId: string;
  sessionId?: string;
  expectedStatus: typeof SOURCE_STATUS;
  handoffConfirmed: boolean;
  paymentDecision: DeliveryPaymentDecision;
  expectedPaymentStatus: 'Paid' | 'Unpaid';
  expectedAmountPaid: number;
  expectedBalanceDue: number;
  paymentMethod?: 'Cash' | 'GCash';
  gcashRefNumber?: string;
  duplicateGcashAcknowledged?: boolean;
}

export interface FinalizeDeliveryResult {
  duplicate: boolean;
  orderId: string;
  status: typeof TARGET_STATUS;
  paymentStatus: 'Paid' | 'Unpaid';
  amountCollected: number;
  balanceDue: number;
  finalizedGallonIds: string[];
  finalizedByName: string;
  finalizedAt: Timestamp;
}

interface DeliveryActor {
  uid: string;
  name: string;
  role: 'admin' | 'staff';
  staffRole: string;
}

interface ParsedRequest extends FinalizeDeliveryRequest {
  expectedAmountPaidCents: number;
  expectedBalanceDueCents: number;
  fingerprint: string;
}

function requiredId(value: unknown, label: string): string {
  const id = typeof value === 'string' ? value.trim() : '';
  if (!id || id.length > 128 || id.includes('/')) {
    throw new HttpsError('invalid-argument', `${label} is invalid.`);
  }
  return id;
}

function requiredRequestId(value: unknown): string {
  const requestId = typeof value === 'string' ? value.trim() : '';
  if (!REQUEST_ID.test(requestId)) {
    throw new HttpsError('invalid-argument', 'A valid requestId is required.');
  }
  return requestId;
}

function cents(value: unknown, label: string, allowZero = true): number {
  if (typeof value !== 'number' || !Number.isFinite(value)) {
    throw new HttpsError('invalid-argument', `${label} must be a valid amount.`);
  }
  const rounded = Math.round(value * 100);
  if (Math.abs(value * 100 - rounded) >= 0.01 || rounded < (allowZero ? 0 : 1) ||
      rounded > 100_000_000) {
    throw new HttpsError(
      'invalid-argument',
      `${label} must be between ${allowZero ? 'P0.00' : 'P0.01'} and P1,000,000.00.`,
    );
  }
  return rounded;
}

function money(value: number): number {
  return Math.round(value) / 100;
}

function fingerprintOf(value: Record<string, unknown>): string {
  return createHash('sha256').update(JSON.stringify(value)).digest('hex');
}

export function parseFinalizeDeliveryRequest(data: unknown): ParsedRequest {
  const d = (data ?? {}) as Record<string, unknown>;
  const orderId = requiredId(d['orderId'], 'orderId');
  const requestId = requiredRequestId(d['requestId']);
  if (d['expectedStatus'] !== SOURCE_STATUS) {
    throw new HttpsError('invalid-argument', `expectedStatus must be ${SOURCE_STATUS}.`);
  }
  if (d['handoffConfirmed'] !== true) {
    throw new HttpsError('failed-precondition', 'Confirm the physical customer handoff first.');
  }
  const paymentDecision = d['paymentDecision'];
  if (!['already-paid', 'collect-remaining', 'keep-pending'].includes(String(paymentDecision))) {
    throw new HttpsError('invalid-argument', 'Choose a valid payment decision.');
  }
  const expectedPaymentStatus = d['expectedPaymentStatus'];
  if (expectedPaymentStatus !== 'Paid' && expectedPaymentStatus !== 'Unpaid') {
    throw new HttpsError('invalid-argument', 'expectedPaymentStatus must be Paid or Unpaid.');
  }
  const expectedAmountPaidCents = cents(d['expectedAmountPaid'], 'Expected amount paid');
  const expectedBalanceDueCents = cents(d['expectedBalanceDue'], 'Expected balance due');
  const paymentMethod = d['paymentMethod'];
  if (paymentMethod !== undefined && paymentMethod !== 'Cash' && paymentMethod !== 'GCash') {
    throw new HttpsError('invalid-argument', 'Payment method must be Cash or GCash.');
  }
  const gcashRefNumber = typeof d['gcashRefNumber'] === 'string'
    ? d['gcashRefNumber'].trim() : undefined;
  if (paymentDecision === 'collect-remaining') {
    if (paymentMethod !== 'Cash' && paymentMethod !== 'GCash') {
      throw new HttpsError('invalid-argument', 'Payment method is required when collecting payment.');
    }
    if (paymentMethod === 'GCash' && !GCASH_REFERENCE.test(gcashRefNumber ?? '')) {
      throw new HttpsError('invalid-argument', 'GCash reference number must be 10-13 digits.');
    }
  }

  const normalized = {
    orderId,
    requestId,
    expectedStatus: SOURCE_STATUS,
    handoffConfirmed: true,
    paymentDecision,
    expectedPaymentStatus,
    expectedAmountPaidCents,
    expectedBalanceDueCents,
    paymentMethod: paymentMethod ?? '',
    gcashRefNumber: gcashRefNumber ?? '',
    duplicateGcashAcknowledged: d['duplicateGcashAcknowledged'] === true,
  };
  return {
    orderId,
    requestId,
    sessionId: typeof d['sessionId'] === 'string' ? d['sessionId'] : undefined,
    expectedStatus: SOURCE_STATUS,
    handoffConfirmed: true,
    paymentDecision: paymentDecision as DeliveryPaymentDecision,
    expectedPaymentStatus,
    expectedAmountPaid: money(expectedAmountPaidCents),
    expectedBalanceDue: money(expectedBalanceDueCents),
    ...(paymentMethod ? { paymentMethod } : {}),
    ...(gcashRefNumber ? { gcashRefNumber } : {}),
    duplicateGcashAcknowledged: d['duplicateGcashAcknowledged'] === true,
    expectedAmountPaidCents,
    expectedBalanceDueCents,
    fingerprint: fingerprintOf(normalized),
  };
}

function actorFrom(uid: string, user: DocumentData | undefined, sessionId: unknown): DeliveryActor {
  const data = user ?? {};
  const activeSessionId = data['activeSessionId'];
  if (typeof activeSessionId !== 'string' || activeSessionId.length === 0 ||
      sessionId !== activeSessionId) {
    throw new HttpsError('unauthenticated', STALE_SESSION_MESSAGE);
  }
  const role = data['role'];
  const staffRole = typeof data['staffRole'] === 'string' ? data['staffRole'] : 'Staff (all)';
  if (data['active'] === false ||
      (role !== 'admin' && (role !== 'staff' || !DELIVERY_STAFF_ROLES.has(staffRole)))) {
    throw new HttpsError(
      'permission-denied',
      'Admin, Staff (all), or Rider access is required to complete delivery.',
    );
  }
  return {
    uid,
    role,
    staffRole: role === 'admin' ? 'Admin' : staffRole,
    name: typeof data['name'] === 'string' && data['name'].trim()
      ? data['name'].trim()
      : typeof data['email'] === 'string' && data['email'].trim()
        ? data['email'].trim()
        : 'Staff',
  };
}

function canonicalRefillGallonIds(order: DocumentData): string[] {
  const raw = order['gallonIds'];
  const quantity = order['quantity'];
  if (!Array.isArray(raw) || !Number.isInteger(quantity) || quantity < 1 ||
      quantity > MAX_QUANTITY || raw.length !== quantity) {
    throw new HttpsError(
      'failed-precondition',
      'Linked gallon IDs are missing or do not match the order quantity.',
    );
  }
  const ids = raw.map((value) => typeof value === 'string' ? value.trim() : '');
  if (ids.some((id) => !id || id.length > 128 || id.includes('/')) ||
      new Set(ids).size !== ids.length) {
    throw new HttpsError('failed-precondition', 'Linked gallon IDs are invalid or duplicated.');
  }
  return [...ids].sort();
}

function assertRefillGallon(
  orderId: string,
  order: DocumentData,
  gallonId: string,
  gallon: DocumentData | undefined,
): void {
  if (!gallon) throw new HttpsError('not-found', `Linked gallon ${gallonId} no longer exists.`);
  const status = String(gallon['status'] ?? '').toLowerCase();
  const condition = String(gallon['condition'] ?? '').toLowerCase();
  if (status === 'damaged' || status === 'voided' ||
      condition === 'damaged' || condition === 'voided') {
    throw new HttpsError(
      'failed-precondition',
      `${String(gallon['gallonCode'] ?? gallonId)} is damaged or voided.`,
    );
  }
  if (gallon['activeOrderId'] !== orderId) {
    throw new HttpsError(
      'failed-precondition',
      `${String(gallon['gallonCode'] ?? gallonId)} is not locked to this order.`,
    );
  }
  const customerId = String(order['customerId'] ?? '');
  const householdId = String(order['householdId'] ?? '');
  const owned = gallon['customerId'] === customerId ||
    (householdId !== '' && gallon['householdId'] === householdId);
  if (!owned) {
    throw new HttpsError(
      'failed-precondition',
      `${String(gallon['gallonCode'] ?? gallonId)} does not belong to this customer or household.`,
    );
  }
  const fillCount = gallon['fillCount'] ?? 0;
  if (!Number.isInteger(fillCount) || fillCount < 0) {
    throw new HttpsError('failed-precondition', `${gallonId} has an invalid fill count.`);
  }
}

function newGallonCode(orderId: string, index: number): string {
  const prefix = orderId.length >= 6
    ? orderId.substring(0, 6).toUpperCase()
    : orderId.toUpperCase();
  return `GAL-${prefix}-${String(index + 1).padStart(2, '0')}`;
}

function newGallonId(orderId: string, index: number): string {
  return `delivery_${orderId}_${String(index + 1).padStart(2, '0')}`;
}

function paymentLogId(actorUid: string, requestId: string): string {
  return `delivery_${actorUid}_${requestId}`;
}

function savedResult(order: DocumentData): FinalizeDeliveryResult | null {
  const marker = order['deliveryFinalization'];
  if (!marker || typeof marker !== 'object' || Array.isArray(marker)) return null;
  const result = (marker as Record<string, unknown>)['result'];
  if (!result || typeof result !== 'object' || Array.isArray(result)) return null;
  return result as FinalizeDeliveryResult;
}

async function readActor(
  tx: Transaction,
  db: Firestore,
  uid: string,
  sessionId: unknown,
): Promise<DeliveryActor> {
  const snap = await tx.get(db.collection('users').doc(uid));
  return actorFrom(uid, snap.data(), sessionId);
}

export async function finalizeDeliveryCore(
  db: Firestore,
  uid: string,
  rawRequest: FinalizeDeliveryRequest | Record<string, unknown>,
): Promise<FinalizeDeliveryResult> {
  const request = parseFinalizeDeliveryRequest(rawRequest);
  const orderRef = db.collection('orders').doc(request.orderId);

  return db.runTransaction(async (tx) => {
    const actor = await readActor(tx, db, uid, request.sessionId);
    const orderSnap = await tx.get(orderRef);
    if (!orderSnap.exists) throw new HttpsError('not-found', 'Order not found.');
    const order = orderSnap.data() ?? {};
    const marker = order['deliveryFinalization'] as Record<string, unknown> | undefined;
    if (marker?.['state'] === 'finalized') {
      const sameRequest = marker['requestId'] === request.requestId &&
        marker['actorUid'] === actor.uid;
      if (!sameRequest) {
        throw new HttpsError('failed-precondition', 'This order was already finalized by another request.');
      }
      if (marker['requestFingerprint'] !== request.fingerprint) {
        throw new HttpsError('already-exists', 'That requestId was already used with different delivery details.');
      }
      const prior = savedResult(order);
      if (!prior) throw new HttpsError('internal', 'Saved delivery result is incomplete.');
      return { ...prior, duplicate: true };
    }

    if (order['status'] !== SOURCE_STATUS) {
      throw new HttpsError(
        'failed-precondition',
        `Order must be ${SOURCE_STATUS}; it is currently ${String(order['status'] ?? 'unknown')}.`,
      );
    }
    if (order['type'] !== 'Delivery' || order['isHistorical'] === true) {
      throw new HttpsError('failed-precondition', 'Only active Delivery orders can be finalized.');
    }
    const category = order['orderCategory'];
    if (category !== 'Refill' && category !== 'New Gallon') {
      throw new HttpsError('failed-precondition', 'Only Refill or New Gallon orders are supported.');
    }
    const quantity = order['quantity'];
    if (!Number.isInteger(quantity) || quantity < 1 || quantity > MAX_QUANTITY) {
      throw new HttpsError('failed-precondition', 'Order quantity must be between 1 and 10.');
    }
    if (order['gallonConflict'] === true ||
        (Array.isArray(order['conflictGallons']) && order['conflictGallons'].length > 0)) {
      throw new HttpsError('failed-precondition', 'This order has a linked-gallon conflict.');
    }

    const paymentStatus = order['paymentStatus'];
    if (paymentStatus !== 'Paid' && paymentStatus !== 'Unpaid') {
      throw new HttpsError('failed-precondition', 'Order payment status is invalid.');
    }
    const amountCents = cents(order['amount'], 'Order amount', false);
    const amountPaidCents = cents(order['amountPaid'] ?? 0, 'Recorded amount paid');
    if (amountPaidCents > amountCents) {
      throw new HttpsError('failed-precondition', 'Recorded payments exceed the order amount.');
    }
    const balanceDueCents = paymentStatus === 'Paid' ? 0 : amountCents - amountPaidCents;
    if (paymentStatus !== request.expectedPaymentStatus ||
        Math.abs(amountPaidCents - request.expectedAmountPaidCents) >= MONEY_EPSILON_CENTS ||
        Math.abs(balanceDueCents - request.expectedBalanceDueCents) >= MONEY_EPSILON_CENTS) {
      throw new HttpsError(
        'failed-precondition',
        `Payment changed. Current balance is P${money(balanceDueCents).toFixed(2)}. Refresh and review.`,
      );
    }
    if (order['overpaid'] === true && order['overpaymentStatus'] !== 'Change given') {
      throw new HttpsError('failed-precondition', 'Confirm the GCash overpayment and give the change first.');
    }

    if (request.paymentDecision === 'already-paid' && paymentStatus !== 'Paid') {
      throw new HttpsError('failed-precondition', 'This order is not fully paid.');
    }
    if (request.paymentDecision !== 'already-paid' && paymentStatus !== 'Unpaid') {
      throw new HttpsError('failed-precondition', 'This order is already paid.');
    }
    if (request.paymentDecision === 'collect-remaining') {
      if (balanceDueCents <= 0) throw new HttpsError('failed-precondition', 'There is no balance to collect.');
      const storedMethod = order['paymentMethod'] === 'COD' ? 'Cash' : order['paymentMethod'];
      if (storedMethod !== request.paymentMethod) {
        throw new HttpsError('failed-precondition', 'Payment method changed. Refresh and review.');
      }
    }

    const refillIds = category === 'Refill' ? canonicalRefillGallonIds(order) : [];
    const refillRefs = refillIds.map((id) => db.collection('gallons').doc(id));
    const refillSnaps = await Promise.all(refillRefs.map((ref) => tx.get(ref)));
    for (let i = 0; i < refillIds.length; i++) {
      assertRefillGallon(request.orderId, order, refillIds[i], refillSnaps[i].data());
    }

    const newIds = category === 'New Gallon'
      ? Array.from({ length: quantity }, (_, index) => newGallonId(request.orderId, index)) : [];
    const newCodes = category === 'New Gallon'
      ? Array.from({ length: quantity }, (_, index) => newGallonCode(request.orderId, index)) : [];
    const newRefs = newIds.map((id) => db.collection('gallons').doc(id));
    const newSnaps = await Promise.all(newRefs.map((ref) => tx.get(ref)));
    if (newSnaps.some((snap) => snap.exists)) {
      throw new HttpsError('already-exists', 'A deterministic gallon record already exists for this order.');
    }
    const codeQueries = newCodes.map((code) =>
      db.collection('gallons').where('gallonCode', '==', code).limit(1));
    const codeSnaps = await Promise.all(codeQueries.map((query) => tx.get(query)));
    if (codeSnaps.some((snap) => !snap.empty)) {
      throw new HttpsError('already-exists', 'A generated gallon code is already registered.');
    }
    // Empty Firestore queries do not provide a uniqueness lock. Every new
    // callable registration also claims the visible code's deterministic
    // reservation document so concurrent orders with the same six-character
    // prefix cannot both commit. The query above still protects legacy gallon
    // records created before this registry existed.
    const codeRegistryRefs = newCodes.map((code) =>
      db.collection('gallonCodeRegistry').doc(code));
    const codeRegistrySnaps = await Promise.all(
      codeRegistryRefs.map((ref) => tx.get(ref)),
    );
    if (codeRegistrySnaps.some((snap) => snap.exists)) {
      throw new HttpsError('already-exists', 'A generated gallon code is already reserved.');
    }

    if (request.paymentDecision === 'collect-remaining' && request.paymentMethod === 'GCash') {
      const duplicates = await tx.get(
        db.collection('orders').where('gcashRefNumber', '==', request.gcashRefNumber).limit(2),
      );
      const duplicate = duplicates.docs.some((doc) => doc.id !== request.orderId);
      if (duplicate && request.duplicateGcashAcknowledged !== true) {
        throw new HttpsError(
          'already-exists',
          'This GCash reference number is already used. Review and acknowledge before continuing.',
        );
      }
    }

    const now = Timestamp.now();
    const amountCollectedCents = request.paymentDecision === 'collect-remaining'
      ? balanceDueCents : 0;
    const finalPaymentStatus: 'Paid' | 'Unpaid' =
      request.paymentDecision === 'collect-remaining' ? 'Paid' : paymentStatus;
    const finalBalanceCents = finalPaymentStatus === 'Paid' ? 0 : balanceDueCents;
    const finalizedGallonIds = category === 'Refill' ? refillIds : newIds;
    const result: FinalizeDeliveryResult = {
      duplicate: false,
      orderId: request.orderId,
      status: TARGET_STATUS,
      paymentStatus: finalPaymentStatus,
      amountCollected: money(amountCollectedCents),
      balanceDue: money(finalBalanceCents),
      finalizedGallonIds,
      finalizedByName: actor.name,
      finalizedAt: now,
    };

    const orderUpdate: Record<string, unknown> = {
      status: TARGET_STATUS,
      handledBy: actor.uid,
      handledByName: actor.name,
      updatedAt: now,
      [`statusHistory.${TARGET_STATUS}`]: now,
      [`statusHistory.${TARGET_STATUS}_by`]: actor.name,
      deliveryFinalization: {
        schemaVersion: 1,
        state: 'finalized',
        requestId: request.requestId,
        requestFingerprint: request.fingerprint,
        actorUid: actor.uid,
        actorName: actor.name,
        actorRole: actor.role,
        actorStaffRole: actor.staffRole,
        handoffMethod: 'staff-attestation',
        paymentDecision: request.paymentDecision,
        finalizedAt: now,
        result,
      },
    };
    if (request.paymentDecision === 'collect-remaining') {
      orderUpdate['paymentStatus'] = 'Paid';
      orderUpdate['amountPaid'] = money(amountCents);
      orderUpdate['paidBy'] = actor.uid;
      orderUpdate['paidByName'] = actor.name;
      orderUpdate['paidAt'] = now;
      orderUpdate['paymentMethod'] = request.paymentMethod;
      if (request.gcashRefNumber) orderUpdate['gcashRefNumber'] = request.gcashRefNumber;
      const priorPayments = Array.isArray(order['payments']) ? order['payments'] : [];
      if (amountPaidCents > 0 || priorPayments.length > 0) {
        orderUpdate['payments'] = FieldValue.arrayUnion({
          amount: money(balanceDueCents),
          method: request.paymentMethod,
          kind: 'payment',
          at: now,
          by: actor.uid,
          byName: actor.name,
          requestId: request.requestId,
        });
      }
    }
    tx.update(orderRef, orderUpdate);

    if (request.paymentDecision !== 'already-paid') {
      tx.create(orderRef.collection('paymentLog').doc(paymentLogId(actor.uid, request.requestId)), {
        status: request.paymentDecision === 'collect-remaining' ? 'Paid' : 'PendingAcknowledged',
        orderId: request.orderId,
        amount: money(amountCollectedCents),
        remainingAfter: money(finalBalanceCents),
        method: request.paymentMethod ?? order['paymentMethod'] ?? 'Cash',
        referenceId: request.gcashRefNumber ?? '',
        by: actor.uid,
        byName: actor.name,
        requestId: request.requestId,
        at: now,
      });
    }

    for (let i = 0; i < refillRefs.length; i++) {
      tx.update(refillRefs[i], {
        fillCount: FieldValue.increment(1),
        status: 'In Use',
        location: 'With customer',
        activeOrderId: FieldValue.delete(),
        lastFilledAt: now,
        lastUpdated: now,
      });
    }
    for (let i = 0; i < newRefs.length; i++) {
      const gallonCode = newCodes[i];
      tx.create(newRefs[i], {
        gallonCode,
        qrCode: `AQUALINK:${gallonCode}:${String(order['customerId'] ?? '')}`,
        customerId: order['customerId'],
        customerName: order['customerName'] ?? '',
        ...(typeof order['householdId'] === 'string' && order['householdId']
          ? { householdId: order['householdId'] } : {}),
        status: 'In Use',
        location: 'With customer',
        fillCount: 1,
        condition: 'Good',
        registeredFrom: request.orderId,
        registrationIndex: i + 1,
        createdAt: now,
        lastFilledAt: now,
        lastUpdated: now,
      });
      tx.create(codeRegistryRefs[i], {
        gallonCode,
        gallonId: newRefs[i].id,
        orderId: request.orderId,
        createdAt: now,
      });
    }

    tx.create(db.collection('auditLog').doc(
      `delivery_${actor.uid}_${request.orderId}_${request.requestId}`,
    ), {
      at: now,
      actorUid: actor.uid,
      actorName: actor.name,
      actorRole: actor.role,
      action: 'staff_status',
      targetType: 'order',
      targetId: request.orderId,
      targetLabel: `ORD-${request.orderId.substring(0, 6).toUpperCase()}`,
      summary: `Finalized delivery (${request.paymentDecision})`,
      source: 'server',
      requestId: request.requestId,
      before: SOURCE_STATUS,
      after: TARGET_STATUS,
    });

    return result;
  });
}
