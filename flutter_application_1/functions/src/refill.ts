// Server-side placement of customer REFILL orders.
//
// Customers cannot create Refill orders directly (firestore.rules); the
// placeRefillOrder callable runs placeRefillOrderCore, which in ONE
// transaction validates ownership, price, credit limit and gallon locks,
// creates the order with the gallons' real ids + codes, locks the gallons
// (activeOrderId) and records the clientRequestId for idempotency.
import { FieldValue, type Firestore, type DocumentReference } from 'firebase-admin/firestore';
import { HttpsError } from 'firebase-functions/v2/https';

/** Order statuses that no longer hold a gallon lock. */
export const LOCK_RELEASED_STATUSES = ['Delivered', 'Picked Up', 'Completed', 'Cancelled'];

export function orderCode(orderId: string): string {
  return `ORD-${orderId.slice(0, 6).toUpperCase()}`;
}

export interface RefillRequest {
  gallonIds:        string[];
  orderType:        'Delivery' | 'Pick-up';
  paymentMethod:    'Cash' | 'GCash';
  address:          string;
  notes:            string;
  gcashRefNumber:   string;
  clientRequestId:  string;
  cashTendered?:    number;
  amountSent?:      number;
  landmark?:        string;
  lat?:             number;
  lng?:             number;
  locationAccuracy?: number;
}

/** Validates and normalises the callable payload. */
export function parseRefillRequest(data: unknown): RefillRequest {
  const d = (data ?? {}) as Record<string, unknown>;
  const ids = Array.isArray(d['gallonIds']) ? d['gallonIds'] : [];
  const gallonIds = [...new Set(ids.filter((x): x is string =>
    typeof x === 'string' && x.length > 0 && x.length <= 128))];
  if (gallonIds.length < 1 || gallonIds.length > 10 || gallonIds.length !== ids.length) {
    throw new HttpsError('invalid-argument', 'Select between 1 and 10 different gallons.');
  }
  const orderType = d['orderType'];
  if (orderType !== 'Delivery' && orderType !== 'Pick-up') {
    throw new HttpsError('invalid-argument', 'Choose Delivery or Pick-up.');
  }
  const paymentMethod = d['paymentMethod'];
  if (paymentMethod !== 'Cash' && paymentMethod !== 'GCash') {
    throw new HttpsError('invalid-argument', 'Choose Cash or GCash.');
  }
  const address = typeof d['address'] === 'string' ? d['address'].trim() : '';
  if (orderType === 'Delivery' && (address.length === 0 || address.length > 200)) {
    throw new HttpsError('invalid-argument', 'Please enter your delivery address (max 200 characters).');
  }
  const notes = typeof d['notes'] === 'string' ? d['notes'].trim() : '';
  if (notes.length > 500) throw new HttpsError('invalid-argument', 'Notes are too long.');
  const gcashRefNumber = typeof d['gcashRefNumber'] === 'string' ? d['gcashRefNumber'].trim() : '';
  if (paymentMethod === 'GCash' && !/^\d{10,13}$/.test(gcashRefNumber)) {
    throw new HttpsError('invalid-argument', 'GCash reference number must be 10–13 digits.');
  }
  const clientRequestId = typeof d['clientRequestId'] === 'string' ? d['clientRequestId'] : '';
  if (!/^[A-Za-z0-9_-]{8,64}$/.test(clientRequestId)) {
    throw new HttpsError('invalid-argument', 'Invalid request id — please reload the order screen.');
  }
  const cash = d['cashTendered'];
  const cashTendered = typeof cash === 'number' && Number.isFinite(cash) && cash >= 0 && cash <= 100000
    ? Math.floor(cash) : undefined;
  if (paymentMethod === 'Cash' && orderType === 'Delivery' && cashTendered === undefined) {
    throw new HttpsError('invalid-argument', 'Please enter how much you will pay with.');
  }
  const sent = d['amountSent'];
  const amountSent = paymentMethod === 'GCash' &&
    typeof sent === 'number' && Number.isFinite(sent) && sent > 0 && sent <= 100000
    ? Math.floor(sent) : undefined;
  if (paymentMethod === 'GCash' && amountSent === undefined) {
    throw new HttpsError('invalid-argument', 'Please enter the amount you sent via GCash.');
  }
  const landmark = typeof d['landmark'] === 'string' ? d['landmark'].trim() : '';
  if (landmark.length > 100) {
    throw new HttpsError('invalid-argument', 'Landmark or directions must be 100 characters or fewer.');
  }
  const latRaw = d['lat'];
  const lngRaw = d['lng'];
  const accRaw = d['locationAccuracy'];
  const lat = typeof latRaw === 'number' && isFinite(latRaw) ? latRaw : undefined;
  const lng = typeof lngRaw === 'number' && isFinite(lngRaw) ? lngRaw : undefined;
  const locationAccuracy = typeof accRaw === 'number' && isFinite(accRaw) ? accRaw : undefined;
  return {
    gallonIds, orderType, paymentMethod,
    address: orderType === 'Delivery' ? address : 'Pick-up — Station',
    notes, gcashRefNumber: paymentMethod === 'GCash' ? gcashRefNumber : '',
    clientRequestId, cashTendered, amountSent,
    ...(landmark ? { landmark } : {}),
    ...(lat !== undefined && lng !== undefined
      ? { lat, lng, ...(locationAccuracy !== undefined ? { locationAccuracy } : {}) }
      : {}),
  };
}

/**
 * Places a refill order for [uid]. Returns the existing order when the same
 * clientRequestId was already used (double tap / retry).
 */
export async function placeRefillOrderCore(
  db: Firestore,
  uid: string,
  req: RefillRequest,
): Promise<{ orderId: string; duplicate: boolean }> {
  const requestRef = db.collection('orderRequests').doc(`${uid}_${req.clientRequestId}`);
  const custRef    = db.collection('customers').doc(uid);
  const creditRef  = db.collection('config').doc('credit');
  const pricingRef = db.collection('config').doc('pricing');
  const gallonRefs = req.gallonIds.map((id) => db.collection('gallons').doc(id));
  const orderRef   = db.collection('orders').doc();

  return db.runTransaction(async (tx) => {
    // ── Reads (all before any write) ──
    const prior = await tx.get(requestRef);
    if (prior.exists) {
      return { orderId: prior.data()?.['orderId'] as string, duplicate: true };
    }
    const [custSnap, creditSnap, pricingSnap, ...gallonSnaps] = await Promise.all([
      tx.get(custRef), tx.get(creditRef), tx.get(pricingRef),
      ...gallonRefs.map((r) => tx.get(r)),
    ]);
    if (!custSnap.exists) throw new HttpsError('not-found', 'Customer record not found.');
    const cust = custSnap.data()!;
    const hid  = (cust['householdId'] as string | undefined) ?? '';
    const hhSnap = hid ? await tx.get(db.collection('households').doc(hid)) : null;

    // Ownership: own gallon, or a gallon of the caller's household.
    const codes: string[] = [];
    const lockedBy: DocumentReference[] = [];
    for (const g of gallonSnaps) {
      if (!g.exists) throw new HttpsError('not-found', 'One of the selected gallons no longer exists.');
      const gd   = g.data()!;
      const code = (gd['gallonCode'] as string | undefined) || g.id;
      const mine = gd['customerId'] === uid ||
        (hid !== '' && gd['householdId'] === hid);
      if (!mine) throw new HttpsError('permission-denied', `${code} is not one of your gallons.`);
      codes.push(code);
      const active = (gd['activeOrderId'] as string | undefined) ?? '';
      if (active) lockedBy.push(db.collection('orders').doc(active));
    }

    // Lock check: a lock only counts while its order is still in progress.
    const lockOrders = await Promise.all(lockedBy.map((r) => tx.get(r)));
    for (let i = 0; i < gallonSnaps.length; i++) {
      const active = (gallonSnaps[i].data()!['activeOrderId'] as string | undefined) ?? '';
      if (!active) continue;
      const o = lockOrders.find((s) => s.id === active);
      const status = (o?.data()?.['status'] as string | undefined) ?? '';
      if (o?.exists && !LOCK_RELEASED_STATUSES.includes(status)) {
        throw new HttpsError('failed-precondition',
          `${codes[i]} is already in order ${orderCode(active)} (${status}).`);
      }
    }

    // Credit limit — same logic as isBelowCreditLimit() in firestore.rules:
    // off unless enabled == true; a missing limit field means no limit.
    const credit = creditSnap.data() ?? {};
    if (credit['enabled'] === true) {
      const src = hhSnap?.data() ?? cust;
      const count   = (src['unpaidCount']   as number | undefined) ?? 0;
      const balance = (src['unpaidBalance'] as number | undefined) ?? 0;
      const maxO = credit['maxUnpaidOrders'] as number | undefined;
      const maxA = credit['maxUnpaidAmount'] as number | undefined;
      if ((maxO !== undefined && count >= maxO) || (maxA !== undefined && balance >= maxA)) {
        throw new HttpsError('failed-precondition',
          `You have ${count} unpaid order${count === 1 ? '' : 's'} (₱${balance.toFixed(0)}). ` +
          'Please settle with staff to order again.');
      }
    }

    const refillPrice = (pricingSnap.data()?.['refillPrice'] as number | undefined) ?? 35;
    const quantity = req.gallonIds.length;
    const amount   = quantity * refillPrice;
    const p   = pricingSnap.data() ?? {};
    const cap = amount < 100 ? ((p['changeCap1'] as number | undefined) ?? 100)
      : amount < 1000 ? ((p['changeCap2'] as number | undefined) ?? 500)
        : ((p['changeCap3'] as number | undefined) ?? 1000);
    if (req.paymentMethod === 'GCash' && req.amountSent !== undefined) {
      if (req.amountSent < amount) {
        throw new HttpsError('invalid-argument',
          `Amount sent ₱${req.amountSent} is less than the total (₱${amount}).`);
      }
      if (req.amountSent > amount + cap) {
        throw new HttpsError('invalid-argument',
          `₱${req.amountSent} is more than we can give back as change (max ₱${cap}). Please message the station.`);
      }
    }
    if (req.paymentMethod === 'Cash' && req.cashTendered !== undefined) {
      if (req.cashTendered < amount) {
        throw new HttpsError('invalid-argument',
          `₱${req.cashTendered} is less than the total (₱${amount}).`);
      }
      if (req.cashTendered > amount + cap) {
        throw new HttpsError('invalid-argument',
          `₱${req.cashTendered} is too large — our rider can only bring up to ₱${cap} in change.`);
      }
    }
    const name     = ((cust['fullName'] as string | undefined) ?? '').slice(0, 50) || 'Customer';

    // ── Writes ──
    tx.set(orderRef, {
      customerId:      uid,
      customerName:    name,
      customerContact: (cust['contact'] as string | undefined) ?? '',
      address:         req.address,
      quantity,
      amount,
      orderCategory:   'Refill',
      type:            req.orderType,
      paymentMethod:   req.paymentMethod,
      paymentStatus:   'Unpaid',
      status:          'Pending',
      notes:           req.notes,
      gallonIds:       req.gallonIds,
      gallonCodes:     codes,
      ...(hid ? { householdId: hid } : {}),
      ...(req.gcashRefNumber ? { gcashRefNumber: req.gcashRefNumber } : {}),
      ...(req.paymentMethod === 'GCash' && req.amountSent !== undefined ? {
        amountSent: req.amountSent,
        ...(req.amountSent > amount
          ? { overpaid: true, changeDue: req.amountSent - amount } : {}),
      } : {}),
      ...(req.paymentMethod === 'Cash' && req.cashTendered !== undefined
        ? { cashTendered: req.cashTendered, change: req.cashTendered - amount } : {}),
      ...(req.landmark ? { landmark: req.landmark } : {}),
      ...(req.lat !== undefined && req.lng !== undefined ? {
        lat: req.lat, lng: req.lng,
        ...(req.locationAccuracy !== undefined ? { locationAccuracy: req.locationAccuracy } : {}),
      } : {}),
      clientRequestId: req.clientRequestId,
      isHistorical:    false,
      createdAt:       FieldValue.serverTimestamp(),
    });
    for (const r of gallonRefs) {
      tx.update(r, { activeOrderId: orderRef.id, location: 'With customer' });
    }
    tx.set(requestRef, {
      uid, orderId: orderRef.id, createdAt: FieldValue.serverTimestamp(),
    });
    return { orderId: orderRef.id, duplicate: false };
  });
}
