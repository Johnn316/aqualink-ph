import { randomBytes } from 'crypto';
import {
  DocumentData,
  Firestore,
  Timestamp,
  Transaction,
} from 'firebase-admin/firestore';
import { HttpsError } from 'firebase-functions/v2/https';
import { STALE_SESSION_MESSAGE } from './session';

const SOURCE_STATUS = 'On the Way to Pick Up';
const TARGET_STATUS = 'Gallons Collected';
const MAX_GALLONS = 10;
const REQUEST_ID = /^[A-Za-z0-9_-]{8,128}$/;
const ALLOWED_STAFF_ROLES = new Set(['Staff (all)', 'Rider', 'Refiller']);

export type PickupVerificationMethod = 'qr' | 'manual';

export interface BeginPickupVerificationRequest {
  orderId: string;
  requestId: string;
  sessionId?: string;
}

export interface VerifyPickupGallonRequest {
  orderId: string;
  attemptId: string;
  gallonId: string;
  method: PickupVerificationMethod;
  requestId: string;
  qrValue?: string;
  manualReason?: string;
  sessionId?: string;
}

export interface FinalizeVerifiedPickupRequest {
  orderId: string;
  attemptId: string;
  requestId: string;
  sessionId?: string;
}

export interface MarkGallonsCollectedRequest {
  orderId: string;
  requestId: string;
  sessionId?: string;
}

interface PickupActor {
  uid: string;
  name: string;
  role: 'admin' | 'staff';
  staffRole: string;
}

interface VerificationEntry {
  gallonId: string;
  gallonCode: string;
  method: PickupVerificationMethod;
  requestId: string;
  verifiedByUid: string;
  verifiedByName: string;
  verifiedByRole: string;
  verifiedAt: Timestamp;
  manualReason?: string;
}

interface PickupVerification {
  schemaVersion: 1;
  state: 'draft' | 'finalized';
  attemptId: string;
  beginRequestId: string;
  expectedStatus: typeof SOURCE_STATUS;
  expectedQuantity: number;
  expectedGallonIds: string[];
  basisVersion: string;
  entries: VerificationEntry[];
  verifiedGallonIds: string[];
  overallMethod: 'none' | PickupVerificationMethod | 'mixed';
  startedAt: Timestamp;
  startedByUid: string;
  startedByName: string;
  startedByRole: string;
  finalizedAt?: Timestamp;
  finalizedByUid?: string;
  finalizedByName?: string;
  finalizedByRole?: string;
  finalizeRequestId?: string;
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

function versionOf(value: unknown): string {
  if (value && typeof value === 'object') {
    const candidate = value as { seconds?: unknown; nanoseconds?: unknown };
    if (typeof candidate.seconds === 'number' && typeof candidate.nanoseconds === 'number') {
      return `${candidate.seconds}:${candidate.nanoseconds}`;
    }
  }
  return 'missing';
}

function currentBasisVersion(order: DocumentData): string {
  return versionOf(order['updatedAt'] ?? order['createdAt']);
}

function canonicalGallonIds(order: DocumentData): string[] {
  const raw = order['gallonIds'];
  const quantity = order['quantity'];
  if (!Array.isArray(raw) || !Number.isInteger(quantity) || quantity < 1 || quantity > MAX_GALLONS) {
    throw new HttpsError(
      'failed-precondition',
      'Linked gallon IDs are missing or do not match the order quantity.',
    );
  }
  const ids = raw.map((value) => typeof value === 'string' ? value.trim() : '');
  if (ids.some((id) => !id || id.length > 128 || id.includes('/')) ||
      ids.length !== quantity || new Set(ids).size !== ids.length) {
    throw new HttpsError(
      'failed-precondition',
      'Linked gallon IDs are missing, duplicated, or do not match the order quantity.',
    );
  }
  return [...ids].sort();
}

function validateOrder(order: DocumentData): string[] {
  if (order['orderCategory'] !== 'Refill' || order['type'] !== 'Delivery' ||
      order['isHistorical'] === true) {
    throw new HttpsError(
      'failed-precondition',
      'Pickup verification is available only for active Refill delivery orders.',
    );
  }
  if (order['status'] !== SOURCE_STATUS) {
    throw new HttpsError(
      'failed-precondition',
      `Order must be ${SOURCE_STATUS}; it is currently ${String(order['status'] ?? 'unknown')}.`,
    );
  }
  if (order['gallonConflict'] === true ||
      (Array.isArray(order['conflictGallons']) && order['conflictGallons'].length > 0)) {
    throw new HttpsError(
      'failed-precondition',
      'This order has a linked-gallon conflict and must be reviewed individually.',
    );
  }
  return canonicalGallonIds(order);
}

function actorFrom(
  uid: string,
  user: DocumentData | undefined,
  sessionId: unknown,
): PickupActor {
  const data = user ?? {};
  const activeSessionId = data['activeSessionId'];
  if (typeof activeSessionId === 'string' && activeSessionId.length > 0 &&
      sessionId !== activeSessionId) {
    throw new HttpsError('unauthenticated', STALE_SESSION_MESSAGE);
  }
  const role = data['role'];
  const staffRole = typeof data['staffRole'] === 'string' ? data['staffRole'] : 'Staff (all)';
  if (data['active'] === false ||
      (role !== 'admin' && (role !== 'staff' || !ALLOWED_STAFF_ROLES.has(staffRole)))) {
    throw new HttpsError(
      'permission-denied',
      'Admin, Staff (all), Rider, or Refiller access is required.',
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

function verificationFrom(order: DocumentData): PickupVerification {
  const raw = order['pickupVerification'];
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) {
    throw new HttpsError('failed-precondition', 'Start pickup verification first.');
  }
  const value = raw as PickupVerification;
  if (value.schemaVersion !== 1 || typeof value.attemptId !== 'string' ||
      !Array.isArray(value.expectedGallonIds) || !Array.isArray(value.entries)) {
    throw new HttpsError('failed-precondition', 'Pickup verification evidence is invalid.');
  }
  return value;
}

function assertCurrentAttempt(
  order: DocumentData,
  verification: PickupVerification,
  attemptId: string,
  currentIds: string[],
): void {
  if (verification.state !== 'draft' || verification.attemptId !== attemptId) {
    throw new HttpsError('failed-precondition', 'This pickup verification attempt is no longer current.');
  }
  if (verification.expectedStatus !== SOURCE_STATUS ||
      verification.expectedQuantity !== currentIds.length ||
      JSON.stringify(verification.expectedGallonIds) !== JSON.stringify(currentIds) ||
      verification.basisVersion !== currentBasisVersion(order)) {
    throw new HttpsError(
      'failed-precondition',
      'The order changed after verification started. Start a new verification attempt.',
    );
  }
}

function assertGallonLinked(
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
    throw new HttpsError('failed-precondition', `${String(gallon['gallonCode'] ?? gallonId)} is damaged or voided.`);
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
}

function methodSummary(entries: VerificationEntry[]): PickupVerification['overallMethod'] {
  if (entries.length === 0) return 'none';
  const methods = new Set(entries.map((entry) => entry.method));
  return methods.size === 1 ? entries[0].method : 'mixed';
}

async function readActor(
  tx: Transaction,
  db: Firestore,
  uid: string,
  sessionId: unknown,
): Promise<PickupActor> {
  const snap = await tx.get(db.collection('users').doc(uid));
  return actorFrom(uid, snap.data(), sessionId);
}

export async function beginPickupVerificationCore(
  db: Firestore,
  uid: string,
  request: BeginPickupVerificationRequest,
): Promise<{ attemptId: string; duplicate: boolean; expectedGallonIds: string[] }> {
  const orderId = requiredId(request.orderId, 'orderId');
  const requestId = requiredRequestId(request.requestId);
  const orderRef = db.collection('orders').doc(orderId);

  return db.runTransaction(async (tx) => {
    const actor = await readActor(tx, db, uid, request.sessionId);
    const orderSnap = await tx.get(orderRef);
    if (!orderSnap.exists) throw new HttpsError('not-found', 'Order not found.');
    const order = orderSnap.data() ?? {};
    const ids = validateOrder(order);
    const gallonSnaps = await Promise.all(
      ids.map((id) => tx.get(db.collection('gallons').doc(id))),
    );
    for (let i = 0; i < ids.length; i++) {
      assertGallonLinked(orderId, order, ids[i], gallonSnaps[i].data());
    }

    const current = order['pickupVerification'] as Partial<PickupVerification> | undefined;
    const currentDraftMatches = current?.state === 'draft' &&
        typeof current.attemptId === 'string' &&
        current.expectedStatus === SOURCE_STATUS &&
        current.expectedQuantity === ids.length &&
        JSON.stringify(current.expectedGallonIds) === JSON.stringify(ids) &&
        current.basisVersion === currentBasisVersion(order);
    if (currentDraftMatches && current) {
      if (current.beginRequestId === requestId && current.startedByUid === actor.uid) {
        return { attemptId: current.attemptId!, duplicate: true, expectedGallonIds: ids };
      }
      if (current.beginRequestId === requestId) {
        throw new HttpsError('already-exists', 'That requestId belongs to another staff account.');
      }
      throw new HttpsError(
        'failed-precondition',
        'Pickup verification is already in progress. Resume the current attempt.',
      );
    }

    const attemptId = randomBytes(16).toString('hex');
    const now = Timestamp.now();
    const verification: PickupVerification = {
      schemaVersion: 1,
      state: 'draft',
      attemptId,
      beginRequestId: requestId,
      expectedStatus: SOURCE_STATUS,
      expectedQuantity: ids.length,
      expectedGallonIds: ids,
      basisVersion: currentBasisVersion(order),
      entries: [],
      verifiedGallonIds: [],
      overallMethod: 'none',
      startedAt: now,
      startedByUid: actor.uid,
      startedByName: actor.name,
      startedByRole: actor.staffRole,
    };
    tx.update(orderRef, { pickupVerification: verification });
    return { attemptId, duplicate: false, expectedGallonIds: ids };
  });
}

export async function verifyPickupGallonCore(
  db: Firestore,
  uid: string,
  request: VerifyPickupGallonRequest,
): Promise<{ duplicate: boolean; verifiedGallonIds: string[]; complete: boolean }> {
  const orderId = requiredId(request.orderId, 'orderId');
  const attemptId = requiredId(request.attemptId, 'attemptId');
  const gallonId = requiredId(request.gallonId, 'gallonId');
  const requestId = requiredRequestId(request.requestId);
  if (request.method !== 'qr' && request.method !== 'manual') {
    throw new HttpsError('invalid-argument', 'Verification method must be qr or manual.');
  }
  const manualReason = typeof request.manualReason === 'string' ? request.manualReason.trim() : '';
  if (request.method === 'manual' && (manualReason.length < 5 || manualReason.length > 200)) {
    throw new HttpsError(
      'invalid-argument',
      'Manual verification requires a reason between 5 and 200 characters.',
    );
  }
  const qrValue = typeof request.qrValue === 'string' ? request.qrValue.trim() : '';
  if (request.method === 'qr' && (!qrValue || qrValue.length > 500)) {
    throw new HttpsError('invalid-argument', 'A valid scanned QR value is required.');
  }

  const orderRef = db.collection('orders').doc(orderId);
  return db.runTransaction(async (tx) => {
    const actor = await readActor(tx, db, uid, request.sessionId);
    const orderSnap = await tx.get(orderRef);
    if (!orderSnap.exists) throw new HttpsError('not-found', 'Order not found.');
    const order = orderSnap.data() ?? {};
    const ids = validateOrder(order);
    const verification = verificationFrom(order);
    assertCurrentAttempt(order, verification, attemptId, ids);
    if (!ids.includes(gallonId)) {
      throw new HttpsError('failed-precondition', 'That gallon is not linked to this order.');
    }

    const gallonSnap = await tx.get(db.collection('gallons').doc(gallonId));
    const gallon = gallonSnap.data();
    assertGallonLinked(orderId, order, gallonId, gallon);
    if (request.method === 'qr' && gallon?.['qrCode'] !== qrValue) {
      throw new HttpsError('failed-precondition', 'The scanned QR does not match this linked gallon.');
    }

    const requestEntry = verification.entries.find((entry) => entry.requestId === requestId);
    if (requestEntry) {
      if (requestEntry.gallonId !== gallonId || requestEntry.verifiedByUid !== actor.uid) {
        throw new HttpsError('already-exists', 'That requestId was already used for this attempt.');
      }
      return {
        duplicate: true,
        verifiedGallonIds: verification.verifiedGallonIds,
        complete: verification.verifiedGallonIds.length === ids.length,
      };
    }
    const existing = verification.entries.find((entry) => entry.gallonId === gallonId);
    if (existing) {
      throw new HttpsError('already-exists', 'This gallon was already verified for this attempt.');
    }

    const entry: VerificationEntry = {
      gallonId,
      gallonCode: String(gallon?.['gallonCode'] ?? gallonId),
      method: request.method,
      requestId,
      verifiedByUid: actor.uid,
      verifiedByName: actor.name,
      verifiedByRole: actor.staffRole,
      verifiedAt: Timestamp.now(),
      ...(request.method === 'manual' ? { manualReason } : {}),
    };
    const entries = [...verification.entries, entry];
    const verifiedGallonIds = entries.map((item) => item.gallonId).sort();
    tx.update(orderRef, {
      pickupVerification: {
        ...verification,
        entries,
        verifiedGallonIds,
        overallMethod: methodSummary(entries),
      } satisfies PickupVerification,
    });
    return {
      duplicate: false,
      verifiedGallonIds,
      complete: verifiedGallonIds.length === ids.length,
    };
  });
}

export async function finalizeVerifiedPickupCore(
  db: Firestore,
  uid: string,
  request: FinalizeVerifiedPickupRequest,
): Promise<{ duplicate: boolean; status: typeof TARGET_STATUS }> {
  const orderId = requiredId(request.orderId, 'orderId');
  const attemptId = requiredId(request.attemptId, 'attemptId');
  const requestId = requiredRequestId(request.requestId);
  const orderRef = db.collection('orders').doc(orderId);

  return db.runTransaction(async (tx) => {
    const actor = await readActor(tx, db, uid, request.sessionId);
    const orderSnap = await tx.get(orderRef);
    if (!orderSnap.exists) throw new HttpsError('not-found', 'Order not found.');
    const order = orderSnap.data() ?? {};
    const existing = order['pickupVerification'] as Partial<PickupVerification> | undefined;
    if (order['status'] === TARGET_STATUS) {
      if (existing?.state === 'finalized' && existing.attemptId === attemptId &&
          existing.finalizeRequestId === requestId && existing.finalizedByUid === actor.uid) {
        return { duplicate: true, status: TARGET_STATUS };
      }
      throw new HttpsError('failed-precondition', 'This pickup was already finalized.');
    }

    const ids = validateOrder(order);
    const verification = verificationFrom(order);
    assertCurrentAttempt(order, verification, attemptId, ids);
    const entryIds = verification.entries.map((entry) => entry.gallonId).sort();
    if (verification.entries.length !== ids.length ||
        new Set(entryIds).size !== ids.length ||
        JSON.stringify(entryIds) !== JSON.stringify(ids) ||
        JSON.stringify(verification.verifiedGallonIds) !== JSON.stringify(ids)) {
      throw new HttpsError(
        'failed-precondition',
        'Every linked gallon must be verified before collection.',
      );
    }

    const gallonRefs = ids.map((id) => db.collection('gallons').doc(id));
    const gallonSnaps = await Promise.all(gallonRefs.map((ref) => tx.get(ref)));
    for (let i = 0; i < ids.length; i++) {
      assertGallonLinked(orderId, order, ids[i], gallonSnaps[i].data());
    }

    const now = Timestamp.now();
    const finalized: PickupVerification = {
      ...verification,
      state: 'finalized',
      finalizedAt: now,
      finalizedByUid: actor.uid,
      finalizedByName: actor.name,
      finalizedByRole: actor.staffRole,
      finalizeRequestId: requestId,
    };
    tx.update(orderRef, {
      status: TARGET_STATUS,
      handledBy: actor.uid,
      handledByName: actor.name,
      updatedAt: now,
      pickupVerification: finalized,
      [`statusHistory.${TARGET_STATUS}`]: now,
      [`statusHistory.${TARGET_STATUS}_by`]: actor.name,
    });
    for (const ref of gallonRefs) {
      tx.update(ref, {
        status: 'At Station',
        location: 'At station · Refilling',
        activeOrderId: orderId,
        lastUpdated: now,
      });
    }
    return { duplicate: false, status: TARGET_STATUS };
  });
}

/**
 * Trusted one-click collection for normal station operations.
 *
 * This deliberately does not create or mutate pickupVerification evidence.
 * The request record is server-only and makes an ambiguous retry safe even
 * after the order has advanced beyond Gallons Collected.
 */
export async function markGallonsCollectedCore(
  db: Firestore,
  uid: string,
  request: MarkGallonsCollectedRequest,
): Promise<{ duplicate: boolean; status: typeof TARGET_STATUS }> {
  const orderId = requiredId(request.orderId, 'orderId');
  const requestId = requiredRequestId(request.requestId);
  const orderRef = db.collection('orders').doc(orderId);
  const requestRef = db.collection('pickupCollectionRequests').doc(orderId);

  return db.runTransaction(async (tx) => {
    const actor = await readActor(tx, db, uid, request.sessionId);
    const requestSnap = await tx.get(requestRef);
    if (requestSnap.exists) {
      const saved = requestSnap.data() ?? {};
      if (saved['actorUid'] === actor.uid && saved['orderId'] === orderId &&
          saved['requestId'] === requestId && saved['status'] === TARGET_STATUS) {
        return { duplicate: true, status: TARGET_STATUS };
      }
      throw new HttpsError('already-exists', 'This order was already collected by another request.');
    }

    const orderSnap = await tx.get(orderRef);
    if (!orderSnap.exists) throw new HttpsError('not-found', 'Order not found.');
    const order = orderSnap.data() ?? {};
    const ids = validateOrder(order);
    const gallonRefs = ids.map((id) => db.collection('gallons').doc(id));
    const gallonSnaps = await Promise.all(gallonRefs.map((ref) => tx.get(ref)));
    for (let i = 0; i < ids.length; i++) {
      assertGallonLinked(orderId, order, ids[i], gallonSnaps[i].data());
    }

    const now = Timestamp.now();
    tx.update(orderRef, {
      status: TARGET_STATUS,
      handledBy: actor.uid,
      handledByName: actor.name,
      updatedAt: now,
      [`statusHistory.${TARGET_STATUS}`]: now,
      [`statusHistory.${TARGET_STATUS}_by`]: actor.name,
    });
    for (const ref of gallonRefs) {
      tx.update(ref, {
        status: 'At Station',
        location: 'At station · Refilling',
        activeOrderId: orderId,
        lastUpdated: now,
      });
    }
    tx.create(requestRef, {
      schemaVersion: 1,
      actorUid: actor.uid,
      actorName: actor.name,
      actorRole: actor.staffRole,
      orderId,
      requestId,
      sourceStatus: SOURCE_STATUS,
      status: TARGET_STATUS,
      gallonIds: ids,
      completedAt: now,
    });
    return { duplicate: false, status: TARGET_STATUS };
  });
}
