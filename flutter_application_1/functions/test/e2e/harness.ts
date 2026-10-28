/**
 * Shared harness for the emulator end-to-end suite (test/e2e.test.ts).
 *
 * Two kinds of handles:
 *  • admin  — Admin SDK (bypasses rules): seeding and asserting final state.
 *  • Client — the Firebase JS SDK signed in as a real emulator Auth user, so
 *             every write goes through firestore.rules and every callable
 *             through the deployed function code, exactly like the app.
 *
 * The app* helpers below mirror the Dart code in
 * lib/core/services/firestore_service.dart field-for-field (same payloads,
 * same transactions), so the suite exercises the real write paths.
 */
import { initializeApp as initAdmin, getApps as adminApps } from 'firebase-admin/app';
import { getFirestore as getAdminDb, FieldValue as AdminFieldValue, Timestamp as AdminTimestamp } from 'firebase-admin/firestore';
import { getAuth as getAdminAuth } from 'firebase-admin/auth';
import { initializeApp as initClient, type FirebaseApp } from 'firebase/app';
import { getAuth, connectAuthEmulator, signInWithEmailAndPassword } from 'firebase/auth';
import {
  getFirestore, connectFirestoreEmulator, type Firestore,
  doc, collection, query, where, limit, getDocs, runTransaction, writeBatch,
  updateDoc, addDoc, serverTimestamp, increment,
} from 'firebase/firestore';
import { getFunctions, connectFunctionsEmulator, httpsCallable } from 'firebase/functions';

export const PROJECT = 'demo-aqualink';

if (!process.env.FIRESTORE_EMULATOR_HOST) {
  throw new Error('FIRESTORE_EMULATOR_HOST is not set — run via "npm run test:e2e" (emulators:exec).');
}
// emulators:exec does not always export the Auth host; ports are pinned in firebase.json.
process.env.FIREBASE_AUTH_EMULATOR_HOST ??= '127.0.0.1:9099';

if (adminApps().length === 0) initAdmin({ projectId: PROJECT });
export const admin     = getAdminDb();
export const adminAuth = getAdminAuth();
export const FV        = AdminFieldValue;
/** Timestamp for Admin SDK writes (the client SDK has its own class). */
export const ATs       = AdminTimestamp;

// ── Polling ────────────────────────────────────────────────────────────────

/** Polls [check] until it returns a truthy value (triggers settled). */
export async function waitFor<T>(
  label: string,
  check: () => Promise<T | null | undefined | false>,
  timeoutMs = 30_000,
  intervalMs = 200,
): Promise<T> {
  const start = Date.now();
  let last: unknown;
  for (;;) {
    try {
      const v = await check();
      if (v) return v as T;
    } catch (e) {
      last = e;
    }
    if (Date.now() - start > timeoutMs) {
      throw new Error(`Timed out waiting for: ${label}${last ? ` (last error: ${String(last)})` : ''}`);
    }
    await new Promise((r) => setTimeout(r, intervalMs));
  }
}

/** Waits until [read] returns the same JSON for [quietMs] (no more trigger writes). */
export async function settle(read: () => Promise<unknown>, quietMs = 1500, timeoutMs = 30_000) {
  const start = Date.now();
  let prev = JSON.stringify(await read());
  let since = Date.now();
  while (Date.now() - since < quietMs) {
    if (Date.now() - start > timeoutMs) throw new Error('settle: still changing');
    await new Promise((r) => setTimeout(r, 250));
    const cur = JSON.stringify(await read());
    if (cur !== prev) { prev = cur; since = Date.now(); }
  }
}

export const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

export async function data(path: string): Promise<Record<string, any>> {
  return (await admin.doc(path).get()).data() ?? {};
}

// ── Clients ────────────────────────────────────────────────────────────────

export interface Client {
  uid:  string;
  name: string;
  app:  FirebaseApp;
  db:   Firestore;
  call: <T = any>(fn: string, payload?: unknown) => Promise<T>;
}

let appSeq = 0;

export async function createUser(
  uid: string, role: 'admin' | 'staff' | 'customer', name: string,
  extraCustomer: Record<string, unknown> = {},
): Promise<void> {
  try { await adminAuth.deleteUser(uid); } catch { /* fresh */ }
  await adminAuth.createUser({ uid, email: `${uid}@e2e.test`, password: 'password123', displayName: name });
  await admin.doc(`users/${uid}`).set({ role, name, active: true, email: `${uid}@e2e.test` });
  if (role === 'customer') {
    await admin.doc(`customers/${uid}`).set({
      uid, fullName: name, firstName: name.split(' ')[0], lastName: name.split(' ').slice(1).join(' '),
      email: `${uid}@e2e.test`, contact: '+639171234567', address: '1 Test St, Makati',
      verified: true, type: 'Regular', points: 0, stamps: 0,
      unpaidCount: 0, unpaidBalance: 0,
      termsAcceptedAt: AdminTimestamp.now(), termsVersion: '1.0',
      createdAt: AdminTimestamp.now(),
      ...extraCustomer,
    });
  }
}

export async function clientFor(uid: string, name = uid): Promise<Client> {
  const app = initClient({ projectId: PROJECT, apiKey: 'demo-key', authDomain: 'localhost' },
    `e2e-${uid}-${appSeq++}`);
  const auth = getAuth(app);
  connectAuthEmulator(auth, `http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}`, { disableWarnings: true });
  const db = getFirestore(app);
  const [host, port] = (process.env.FIRESTORE_EMULATOR_HOST ?? '127.0.0.1:8080').split(':');
  connectFirestoreEmulator(db, host, Number(port));
  const fns = getFunctions(app, 'asia-southeast1');
  connectFunctionsEmulator(fns, '127.0.0.1', 5001);
  await signInWithEmailAndPassword(auth, `${uid}@e2e.test`, 'password123');
  return {
    uid, name, app, db,
    call: async (fn, payload = {}) => (await httpsCallable(fns, fn)(payload)).data as any,
  };
}

/** Resolves to the error code of a rejected promise ('' if it resolved). */
export async function errorCode(p: Promise<unknown>): Promise<string> {
  try { await p; return ''; } catch (e) {
    const err = e as { code?: string; message?: string };
    return (err.code ?? err.message ?? 'error').replace(/^functions\//, '');
  }
}

export async function errorOf(p: Promise<unknown>): Promise<{ code: string; message: string } | null> {
  try { await p; return null; } catch (e) {
    const err = e as { code?: string; message?: string };
    return { code: (err.code ?? '').replace(/^functions\//, ''), message: err.message ?? '' };
  }
}

// ── App write paths (mirror firestore_service.dart) ─────────────────────────

export class StaleOrderError extends Error {
  constructor(public current: string) { super(`Already updated to "${current}"`); }
}

/** Mirrors FirestoreService._retryInventoryRace. */
async function retryInventoryRace<T>(run: () => Promise<T>): Promise<T> {
  for (let attempt = 1; ; attempt++) {
    try {
      return await run();
    } catch (e) {
      const code = (e as { code?: string }).code ?? '';
      if (code !== 'permission-denied' || attempt >= 5) throw e;
      await new Promise((r) => setTimeout(r, 100 * attempt + Math.floor(Math.random() * 150)));
    }
  }
}

/** customer_order_screen._placeOrder (New Gallon) → deductInventoryAndAddOrder. */
export async function appPlaceNewGallon(c: Client, opts: {
  qty: number; type?: 'Delivery' | 'Pick-up'; paymentMethod?: 'Cash' | 'GCash';
  householdId?: string; price?: number;
}): Promise<string> {
  const qty = opts.qty;
  const type = opts.type ?? 'Delivery';
  const price = opts.price ?? 250;
  const inv = await getDocs(query(collection(c.db, 'inventory'),
    where('name', '==', '5-Gallon Container'), limit(1)));
  const invRef = inv.docs[0].ref;
  const orderRef = doc(collection(c.db, 'orders'));
  await retryInventoryRace(() => runTransaction(c.db, async (tx) => {
    const s = await tx.get(invRef);
    const available = (s.data()?.['available'] as number) ?? 0;
    const outInUse  = (s.data()?.['outInUse']  as number) ?? 0;
    if (available < qty) {
      throw new Error(`Not enough "5-Gallon Container" in stock. Available: ${available}, Requested: ${qty}.`);
    }
    tx.update(invRef, { available: available - qty, outInUse: outInUse + qty, updatedAt: serverTimestamp() });
    tx.set(orderRef, {
      customerId:      c.uid,
      customerName:    c.name,
      customerContact: '+639171234567',
      address:         type === 'Delivery' ? '1 Test St, Makati' : 'Pick-up — Station',
      quantity:        qty,
      amount:          qty * price,
      orderCategory:   'New Gallon',
      type,
      paymentMethod:   opts.paymentMethod ?? 'Cash',
      paymentStatus:   'Unpaid',
      status:          'Pending',
      notes:           '',
      inventoryItemName: '5-Gallon Container',
      ...(opts.householdId ? { householdId: opts.householdId } : {}),
      isHistorical:    false,
      createdAt:       serverTimestamp(),
    });
  }));
  return orderRef.id;
}

/** placeRefillOrder callable, as FirestoreService.placeRefillOrder sends it. */
export async function appPlaceRefill(c: Client, gallonIds: string[], clientRequestId: string,
    opts: { type?: 'Delivery' | 'Pick-up' } = {}): Promise<string> {
  const res = await c.call<{ orderId: string }>('placeRefillOrder', {
    gallonIds, orderType: opts.type ?? 'Delivery', paymentMethod: 'Cash',
    address: '1 Test St, Makati', notes: '', gcashRefNumber: '', clientRequestId,
  });
  return res.orderId;
}

/** FirestoreService.updateOrderStatusTx (staff advance with stale guard). */
export async function appStatusTx(s: Client, id: string, newStatus: string, expected: string) {
  const ref = doc(s.db, 'orders', id);
  let stale: string | null = null;
  try {
    await runTransaction(s.db, async (tx) => {
      const snap = await tx.get(ref);
      if (!snap.exists()) return;
      const cur = (snap.data()['status'] as string) ?? '';
      if (cur !== expected) { stale = cur; throw new Error('stale'); }
      tx.update(ref, {
        status: newStatus, handledBy: s.uid, handledByName: s.name, updatedAt: serverTimestamp(),
      });
    });
  } catch (e) {
    if (stale !== null) throw new StaleOrderError(stale);
    throw e;
  }
  await updateDoc(ref, {
    [`statusHistory.${newStatus}`]: serverTimestamp(),
    [`statusHistory.${newStatus}_by`]: s.name,
  });
}

/** FirestoreService.completeDeliveryAndPay. */
export async function appDeliverAndPay(s: Client, id: string, status: 'Delivered' | 'Picked Up',
    expected: string, paymentMethod = 'Cash') {
  const ref = doc(s.db, 'orders', id);
  let stale: string | null = null;
  try {
    await runTransaction(s.db, async (tx) => {
      const snap = await tx.get(ref);
      if (!snap.exists()) return;
      const cur = (snap.data()['status'] as string) ?? '';
      if (expected && cur !== expected) { stale = cur; throw new Error('stale'); }
      tx.update(ref, {
        status, handledBy: s.uid, handledByName: s.name,
        paymentStatus: 'Paid', paidBy: s.uid, paidByName: s.name, paidAt: serverTimestamp(),
        paymentMethod, updatedAt: serverTimestamp(),
      });
      tx.set(doc(collection(s.db, 'orders', id, 'paymentLog')),
        { status: 'Paid', by: s.uid, byName: s.name, at: serverTimestamp() });
    });
  } catch (e) {
    if (stale !== null) throw new StaleOrderError(stale);
    throw e;
  }
  await updateDoc(ref, {
    [`statusHistory.${status}`]: serverTimestamp(),
    [`statusHistory.${status}_by`]: s.name,
  });
  await appAwardPoints(s, id);
}

/** FirestoreService.completeDeliveryPaymentPending ("Pay later"). */
export async function appDeliverPayLater(s: Client, id: string, status: 'Delivered' | 'Picked Up',
    expected: string) {
  const ref = doc(s.db, 'orders', id);
  await runTransaction(s.db, async (tx) => {
    const snap = await tx.get(ref);
    const cur = (snap.data()?.['status'] as string) ?? '';
    if (expected && cur !== expected) throw new StaleOrderError(cur);
    tx.update(ref, {
      status, handledBy: s.uid, handledByName: s.name, updatedAt: serverTimestamp(),
    });
    tx.set(doc(collection(s.db, 'orders', id, 'paymentLog')),
      { status: 'PendingAcknowledged', by: s.uid, byName: s.name, at: serverTimestamp() });
  });
  await updateDoc(ref, {
    [`statusHistory.${status}`]: serverTimestamp(),
    [`statusHistory.${status}_by`]: s.name,
  });
}

/** FirestoreService.awardPointsForOrder (legacy points; idempotent). */
export async function appAwardPoints(s: Client, id: string) {
  await runTransaction(s.db, async (tx) => {
    const oRef = doc(s.db, 'orders', id);
    const o = await tx.get(oRef);
    if (!o.exists()) return;
    const d = o.data();
    if (d['pointsAwarded'] === true) return;
    if (d['paymentStatus'] !== 'Paid' ||
        !['Delivered', 'Picked Up', 'Completed'].includes(d['status'])) return;
    const cid = (d['customerId'] as string) ?? '';
    if (!cid) return;
    const cRef = doc(s.db, 'customers', cid);
    const c = await tx.get(cRef);
    if (!c.exists()) return;
    const earned = Math.floor((d['amount'] as number) ?? 0);
    const cur = (c.data()['points'] as number) ?? 0;
    tx.update(cRef, { points: cur + earned, updatedAt: serverTimestamp() });
    tx.set(doc(collection(s.db, 'customers', cid, 'pointsLog')), {
      type: 'earned', points: earned, orderId: id, amount: d['amount'], balance: cur + earned,
      at: serverTimestamp(), by: 'system',
    });
    tx.update(oRef, { pointsAwarded: true, updatedAt: serverTimestamp() });
  });
}

/** FirestoreService.collectPayment (staff collects later). */
export async function appCollectPayment(s: Client, ids: string[], paymentMethod = 'Cash') {
  await runTransaction(s.db, async (tx) => {
    const refs = ids.map((id) => doc(s.db, 'orders', id));
    const snaps = await Promise.all(refs.map((r) => tx.get(r)));
    snaps.forEach((snap, i) => {
      if (snap.data()?.['paymentStatus'] !== 'Unpaid') {
        throw new Error(`Order ${ids[i]} was already paid — refresh and try again.`);
      }
      tx.update(refs[i], {
        paymentStatus: 'Paid', paidBy: s.uid, paidByName: s.name, paidAt: serverTimestamp(),
        paymentMethod, collectedLater: true, updatedAt: serverTimestamp(),
      });
      tx.set(doc(collection(s.db, 'orders', ids[i], 'paymentLog')),
        { status: 'Paid', by: s.uid, byName: s.name, note: 'Collected later', at: serverTimestamp() });
    });
  });
  for (const id of ids) await appAwardPoints(s, id);
}

/** FirestoreService.cancelOrderByCustomer (order-only write). */
export async function appCustomerCancel(c: Client, id: string, reason = 'Changed my mind') {
  const ref = doc(c.db, 'orders', id);
  await runTransaction(c.db, async (tx) => {
    const snap = await tx.get(ref);
    const d = snap.data() ?? {};
    if (d['customerId'] !== c.uid) throw new Error('Only the person who placed this order can cancel it.');
    if (d['status'] !== 'Pending') throw new Error('This order was just confirmed by the station.');
    tx.update(ref, {
      status: 'Cancelled', cancelledBy: c.uid, cancelledByRole: 'customer',
      cancelReason: reason, cancelledAt: serverTimestamp(), updatedAt: serverTimestamp(),
      'statusHistory.Cancelled': serverTimestamp(),
    });
  });
}

/** FirestoreService.updateGallonsAtStation / refillGallons (staff). */
export async function appGallonsAtStation(s: Client, ids: string[]) {
  const b = writeBatch(s.db);
  for (const id of ids) b.update(doc(s.db, 'gallons', id), { status: 'At Station', lastUpdated: serverTimestamp() });
  await b.commit();
}
export async function appRefillGallons(s: Client, ids: string[]) {
  const b = writeBatch(s.db);
  for (const id of ids) {
    b.update(doc(s.db, 'gallons', id), { fillCount: increment(1), status: 'In Use', lastUpdated: serverTimestamp() });
  }
  await b.commit();
}

/** FirestoreService.autoRegisterGallons (staff, New Gallon delivered). */
export async function appAutoRegisterGallons(s: Client, orderId: string, customerId: string,
    customerName: string, qty: number) {
  const prefix = orderId.slice(0, 6).toUpperCase();
  const b = writeBatch(s.db);
  for (let i = 0; i < qty; i++) {
    const code = `GAL-${prefix}-${String(i + 1).padStart(2, '0')}`;
    b.set(doc(collection(s.db, 'gallons')), {
      gallonCode: code, qrCode: `AQUALINK:${code}:${customerId}`, customerId, customerName,
      status: 'In Use', fillCount: 1, condition: 'Good', registeredFrom: orderId,
      createdAt: serverTimestamp(), lastUpdated: serverTimestamp(),
    });
  }
  await b.commit();
}

/** orders_screen Quick Sale (walk-in): born Completed + Paid. */
export async function appQuickSale(s: Client, amount: number, gallons: number): Promise<string> {
  const ref = await addDoc(collection(s.db, 'orders'), {
    customerId: '', customerName: 'Walk-in Customer', customerContact: '',
    address: 'Walk-in — Counter', type: 'Walk-in', orderCategory: 'Refill',
    quantity: gallons, amount, paymentMethod: 'Cash', paymentStatus: 'Paid',
    status: 'Completed', notes: `Refill ×${gallons}`,
    cashTendered: amount, change: 0,
    isHistorical: false, createdAt: serverTimestamp(),
  });
  await appAwardPoints(s, ref.id);
  return ref.id;
}
