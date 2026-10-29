import { Firestore, FieldValue, Timestamp } from 'firebase-admin/firestore';
import { HttpsError } from 'firebase-functions/v2/https';
import { Actor } from './archive';

const DEBT_STATUSES = ['Delivered', 'Picked Up', 'Completed'];
const PAYMENT_ROLES = ['Staff (all)', 'Cashier', 'Rider'];
const MONEY_EPSILON = 0.005;

export interface CollectPaymentRequest {
  orderIds: string[];
  paymentMethod: 'Cash' | 'GCash';
  amountReceived: number;
  expectedOutstanding: number;
  requestId: string;
  gcashRefNumber?: string;
  cashTendered?: number;
}

export interface PaymentAllocation {
  orderId: string;
  originalAmount: number;
  previouslyPaid: number;
  amount: number;
  remainingAfter: number;
  settlement: 'Partial' | 'Full';
}

export interface CollectPaymentResult {
  duplicate: boolean;
  amountReceived: number;
  outstandingBefore: number;
  remainingAfter: number;
  allocations: PaymentAllocation[];
}

function money(value: unknown, label: string): number {
  if (typeof value !== 'number' || !Number.isFinite(value)) {
    throw new HttpsError('invalid-argument', `${label} must be a valid amount.`);
  }
  const rounded = Math.round(value * 100) / 100;
  if (Math.abs(value - rounded) >= 0.0001 || rounded <= 0 || rounded > 1_000_000) {
    throw new HttpsError('invalid-argument', `${label} must be between ₱0.01 and ₱1,000,000.`);
  }
  return rounded;
}

export function parseCollectPaymentRequest(data: unknown): CollectPaymentRequest {
  const d = (data ?? {}) as Record<string, unknown>;
  const rawIds = Array.isArray(d['orderIds']) ? d['orderIds'] : [];
  const orderIds = rawIds.filter((id): id is string =>
    typeof id === 'string' && id.length > 0 && id.length <= 128 && !id.includes('/'));
  if (orderIds.length === 0 || orderIds.length > 20 ||
      orderIds.length !== rawIds.length || new Set(orderIds).size !== orderIds.length) {
    throw new HttpsError('invalid-argument', 'Select between 1 and 20 different orders.');
  }

  const paymentMethod = d['paymentMethod'];
  if (paymentMethod !== 'Cash' && paymentMethod !== 'GCash') {
    throw new HttpsError('invalid-argument', 'Choose Cash or GCash.');
  }
  const requestId = typeof d['requestId'] === 'string' ? d['requestId'] : '';
  if (!/^[A-Za-z0-9_-]{8,64}$/.test(requestId)) {
    throw new HttpsError('invalid-argument', 'Invalid payment request id. Close and reopen Collect Payment.');
  }

  const amountReceived = money(d['amountReceived'], 'Amount received');
  const expectedOutstanding = money(d['expectedOutstanding'], 'Outstanding balance');
  const gcashRefNumber = typeof d['gcashRefNumber'] === 'string'
    ? d['gcashRefNumber'].trim() : '';
  if (paymentMethod === 'GCash' && !/^\d{10,13}$/.test(gcashRefNumber)) {
    throw new HttpsError('invalid-argument', 'GCash reference number must be 10–13 digits.');
  }

  const cashTendered = paymentMethod === 'Cash'
    ? money(d['cashTendered'] ?? amountReceived, 'Cash tendered')
    : undefined;
  return {
    orderIds,
    paymentMethod,
    amountReceived,
    expectedOutstanding,
    requestId,
    ...(gcashRefNumber ? { gcashRefNumber } : {}),
    ...(cashTendered !== undefined ? { cashTendered } : {}),
  };
}

function requirePaymentActor(actor: Actor) {
  if (actor.role === 'admin') return;
  if (actor.role !== 'staff' || !PAYMENT_ROLES.includes(actor.staffRole ?? 'Staff (all)')) {
    throw new HttpsError('permission-denied', 'Your staff role cannot collect payments.');
  }
}

function changeCap(total: number, pricing: Record<string, unknown>): number {
  if (total < 100) return (pricing['changeCap1'] as number | undefined) ?? 100;
  if (total < 1000) return (pricing['changeCap2'] as number | undefined) ?? 500;
  return (pricing['changeCap3'] as number | undefined) ?? 1000;
}

function orderCode(id: string): string {
  return `ORD-${id.substring(0, 6).toUpperCase()}`;
}

/**
 * Records a confirmed staff collection in one trusted transaction.
 * Allocation is deterministic: oldest selected order first, then document id.
 */
export async function collectPaymentCore(
  db: Firestore,
  actor: Actor,
  req: CollectPaymentRequest,
): Promise<CollectPaymentResult> {
  requirePaymentActor(actor);
  const requestRef = db.collection('paymentRequests').doc(`${actor.uid}_${req.requestId}`);
  const orderRefs = req.orderIds.map((id) => db.collection('orders').doc(id));
  const pricingRef = db.collection('config').doc('pricing');

  return db.runTransaction(async (tx) => {
    const [prior, pricingSnap, ...orderSnaps] = await Promise.all([
      tx.get(requestRef),
      tx.get(pricingRef),
      ...orderRefs.map((ref) => tx.get(ref)),
    ]);
    if (prior.exists) {
      const saved = prior.data()?.['result'] as CollectPaymentResult | undefined;
      if (!saved) throw new HttpsError('internal', 'Saved payment result is incomplete.');
      return { ...saved, duplicate: true };
    }

    const rows = orderSnaps.map((snap, index) => {
      if (!snap.exists) {
        throw new HttpsError('not-found', `${orderCode(req.orderIds[index])} no longer exists.`);
      }
      const data = snap.data() ?? {};
      if (data['isHistorical'] === true || data['paymentStatus'] !== 'Unpaid' ||
          !DEBT_STATUSES.includes((data['status'] as string | undefined) ?? '')) {
        throw new HttpsError(
          'failed-precondition',
          `${orderCode(req.orderIds[index])} is no longer eligible. Refresh Collect Payment.`,
        );
      }
      const amount = Math.round(((data['amount'] as number | undefined) ?? 0) * 100) / 100;
      const paid = Math.round(((data['amountPaid'] as number | undefined) ?? 0) * 100) / 100;
      if (amount <= 0 || paid < 0 || paid > amount + MONEY_EPSILON) {
        throw new HttpsError('failed-precondition', `${orderCode(req.orderIds[index])} has invalid payment data.`);
      }
      return {
        index,
        id: req.orderIds[index],
        data,
        amount,
        paid,
        remaining: Math.max(0, Math.round((amount - paid) * 100) / 100),
        createdAt: (data['createdAt'] as Timestamp | undefined)?.toMillis() ?? 0,
      };
    });

    const customerIds = new Set(rows.map((row) => row.data['customerId'] as string | undefined));
    if (customerIds.size !== 1 || customerIds.has(undefined) || customerIds.has('')) {
      throw new HttpsError('invalid-argument', 'Selected orders must belong to the same customer.');
    }

    const outstandingBefore = Math.round(
      rows.reduce((total, row) => total + row.remaining, 0) * 100,
    ) / 100;
    if (Math.abs(outstandingBefore - req.expectedOutstanding) >= MONEY_EPSILON) {
      throw new HttpsError(
        'failed-precondition',
        `The outstanding balance changed to ₱${outstandingBefore.toFixed(2)}. Refresh and review before saving.`,
      );
    }
    if (req.amountReceived > outstandingBefore + MONEY_EPSILON) {
      throw new HttpsError(
        'failed-precondition',
        `Payment exceeds the current outstanding balance of ₱${outstandingBefore.toFixed(2)}.`,
      );
    }

    const pricing = pricingSnap.data() ?? {};
    const tendered = req.cashTendered ?? req.amountReceived;
    if (req.paymentMethod === 'Cash') {
      if (tendered + MONEY_EPSILON < req.amountReceived) {
        throw new HttpsError('invalid-argument', 'Cash tendered is less than the amount being recorded.');
      }
      const cap = changeCap(req.amountReceived, pricing);
      if (tendered > req.amountReceived + cap + MONEY_EPSILON) {
        throw new HttpsError(
          'invalid-argument',
          `Cash tendered is too large — maximum change is ₱${cap.toFixed(2)}.`,
        );
      }
    }

    rows.sort((a, b) => a.createdAt - b.createdAt || a.id.localeCompare(b.id));
    let budget = req.amountReceived;
    const allocations: PaymentAllocation[] = [];
    const movementAt = Timestamp.now();
    for (const row of rows) {
      if (budget < MONEY_EPSILON) break;
      const allocated = Math.min(row.remaining, budget);
      const pay = Math.round(allocated * 100) / 100;
      if (pay <= 0) continue;
      budget = Math.round((budget - pay) * 100) / 100;
      const newPaid = Math.round((row.paid + pay) * 100) / 100;
      const remainingAfter = Math.max(0, Math.round((row.amount - newPaid) * 100) / 100);
      const full = remainingAfter < MONEY_EPSILON;
      const settlement = full ? 'Full' : 'Partial';
      const allocation: PaymentAllocation = {
        orderId: row.id,
        originalAmount: row.amount,
        previouslyPaid: row.paid,
        amount: pay,
        remainingAfter,
        settlement,
      };
      allocations.push(allocation);

      tx.update(orderRefs[row.index], {
        amountPaid: newPaid,
        payments: FieldValue.arrayUnion({
          amount: pay,
          method: req.paymentMethod,
          kind: 'payment',
          at: movementAt,
          by: actor.uid,
          byName: actor.name,
          requestId: req.requestId,
        }),
        updatedAt: FieldValue.serverTimestamp(),
        ...(req.gcashRefNumber ? { gcashRefNumber: req.gcashRefNumber } : {}),
        ...(full ? {
          paymentStatus: 'Paid',
          paidBy: actor.uid,
          paidByName: actor.name,
          paidAt: FieldValue.serverTimestamp(),
          paymentMethod: req.paymentMethod,
          collectedLater: true,
        } : {}),
      });
      tx.set(orderRefs[row.index].collection('paymentLog').doc(req.requestId), {
        orderId: row.id,
        status: settlement,
        settlement,
        originalAmount: row.amount,
        previouslyPaid: row.paid,
        amount: pay,
        remainingAfter,
        method: req.paymentMethod,
        by: actor.uid,
        byName: actor.name,
        referenceId: req.gcashRefNumber ?? '',
        verificationState: 'Confirmed',
        tenderedTotal: req.paymentMethod === 'Cash' ? tendered : req.amountReceived,
        changeGiven: req.paymentMethod === 'Cash'
          ? Math.round((tendered - req.amountReceived) * 100) / 100 : 0,
        requestId: req.requestId,
        note: full ? 'Collected later' : 'Partial payment',
        at: FieldValue.serverTimestamp(),
      });
      tx.set(db.collection('auditLog').doc(`payment_${actor.uid}_${req.requestId}_${row.index}`), {
        at: FieldValue.serverTimestamp(),
        actorUid: actor.uid,
        actorName: actor.name,
        actorRole: actor.role,
        action: 'payment_edit',
        targetType: 'order',
        targetId: row.id,
        targetLabel: orderCode(row.id),
        summary: `${settlement} ${req.paymentMethod} payment ₱${pay.toFixed(2)} on ${orderCode(row.id)}`,
        source: 'server',
        requestId: req.requestId,
        before: `amountPaid: ${row.paid.toFixed(2)}`,
        after: `amountPaid: ${newPaid.toFixed(2)}, remaining: ${remainingAfter.toFixed(2)}`,
      });
    }
    if (budget >= MONEY_EPSILON || allocations.length === 0) {
      throw new HttpsError('internal', 'Payment allocation did not reconcile. Nothing was recorded.');
    }

    const remainingAfter = Math.max(
      0,
      Math.round((outstandingBefore - req.amountReceived) * 100) / 100,
    );
    const result: CollectPaymentResult = {
      duplicate: false,
      amountReceived: req.amountReceived,
      outstandingBefore,
      remainingAfter,
      allocations,
    };
    tx.create(requestRef, {
      actorUid: actor.uid,
      actorName: actor.name,
      customerId: [...customerIds][0],
      orderIds: req.orderIds,
      paymentMethod: req.paymentMethod,
      amountReceived: req.amountReceived,
      expectedOutstanding: req.expectedOutstanding,
      gcashRefNumber: req.gcashRefNumber ?? '',
      createdAt: FieldValue.serverTimestamp(),
      result,
    });
    return result;
  });
}
