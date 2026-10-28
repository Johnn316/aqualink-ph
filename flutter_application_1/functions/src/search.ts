/**
 * Server-side search keys for paginated lists (Firestore has no substring
 * search). Each order / customer / gallon keeps `searchKeys`: lower-case
 * words of the name with their prefixes (≥2 letters), the order/customer/
 * gallon codes and the phone's last 4 digits. Lists query
 * `where('searchKeys', arrayContains: <typed word>)` with their filters,
 * orderBy and a page limit, so search stays server-side and paginated.
 */
import { Firestore, DocumentData } from 'firebase-admin/firestore';

const MAX_KEYS = 120;

function words(s: unknown): string[] {
  return typeof s === 'string'
    ? s.toLowerCase().split(/[^a-z0-9ñ@.+-]+/).filter((w) => w.length > 0)
    : [];
}

function withPrefixes(ws: string[]): string[] {
  const out: string[] = [];
  for (const w of ws) {
    for (let i = 2; i <= Math.min(w.length, 15); i++) out.push(w.slice(0, i));
  }
  return out;
}

function last4(phone: unknown): string[] {
  const d = typeof phone === 'string' ? phone.replace(/\D/g, '') : '';
  return d.length >= 4 ? [d.slice(-4), d.length >= 10 ? d.slice(-10) : d] : [];
}

const code = (prefix: string, id: string) => `${prefix}-${id.substring(0, 6).toLowerCase()}`;

export function orderSearchKeys(id: string, d: DocumentData): string[] {
  const keys = [
    ...withPrefixes(words(d['customerName'])),
    code('ord', id), id.substring(0, 6).toLowerCase(),
    ...(d['customerId'] ? [code('aq', d['customerId'] as string)] : []),
    ...last4(d['customerContact']),
    ...((d['gallonCodes'] as string[] | undefined) ?? []).map((c) => c.toLowerCase()),
  ];
  return [...new Set(keys)].slice(0, MAX_KEYS);
}

export function customerSearchKeys(id: string, d: DocumentData): string[] {
  const keys = [
    ...withPrefixes(words(d['fullName'] ?? `${d['firstName'] ?? ''} ${d['lastName'] ?? ''}`)),
    code('aq', id), id.substring(0, 6).toLowerCase(),
    ...last4(d['contact']),
    ...withPrefixes(words(d['householdName'])),
  ];
  return [...new Set(keys)].slice(0, MAX_KEYS);
}

export function gallonSearchKeys(id: string, d: DocumentData): string[] {
  const c = ((d['gallonCode'] as string | undefined) ?? id).toLowerCase();
  const keys = [
    c, ...c.split('-').filter((p) => p.length >= 2),
    ...withPrefixes(words(d['customerName'])),
    ...(d['customerId'] ? [code('aq', d['customerId'] as string)] : []),
    ...withPrefixes(words(d['householdName'])),
  ];
  return [...new Set(keys)].slice(0, MAX_KEYS);
}

export function sameKeys(a: unknown, b: string[]): boolean {
  if (!Array.isArray(a) || a.length !== b.length) return false;
  return a.every((x, i) => x === b[i]);
}

/** Backfill (admin). Returns how many docs needed new keys. */
export async function backfillSearchKeysCore(db: Firestore, dryRun: boolean) {
  const result: Record<string, number> = {};
  const jobs: [string, (id: string, d: DocumentData) => string[]][] = [
    ['orders', orderSearchKeys], ['customers', customerSearchKeys], ['gallons', gallonSearchKeys],
  ];
  for (const [coll, fn] of jobs) {
    const snap = await db.collection(coll).get();
    const extra = (d: DocumentData) => (coll === 'customers' ? customerListFields(d)
      : coll === 'gallons' ? gallonListFields(d) : {});
    const todo = snap.docs.filter((d) => !sameKeys(d.data()['searchKeys'], fn(d.id, d.data())) ||
      Object.keys(extra(d.data())).length > 0);
    result[coll] = todo.length;
    if (!dryRun) {
      for (let i = 0; i < todo.length; i += 400) {
        const b = db.batch();
        for (const d of todo.slice(i, i + 400)) {
          b.update(d.ref, { searchKeys: fn(d.id, d.data()), ...extra(d.data()) });
        }
        await b.commit();
      }
    }
  }
  return { dryRun, ...result };
}

/** Extra list fields kept by the customer indexer: `nameLower` for the
 * Name A–Z sort and a `createdAt` (from termsAcceptedAt) for older records
 * that were saved without one, so date-sorted pages include them. */
export function customerListFields(d: DocumentData): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  const name = ((d['fullName'] as string | undefined) ??
    `${d['firstName'] ?? ''} ${d['lastName'] ?? ''}`).trim().toLowerCase();
  if (d['nameLower'] !== name) out['nameLower'] = name;
  if (!d['createdAt'] && d['termsAcceptedAt']) out['createdAt'] = d['termsAcceptedAt'];
  return out;
}

/** Gallons: `lastFilledAt` for the "Last filled" sort (falls back to the
 * registration time so never-refilled gallons are still listed). */
export function gallonListFields(d: DocumentData): Record<string, unknown> {
  return !d['lastFilledAt'] && d['createdAt'] ? { lastFilledAt: d['createdAt'] } : {};
}
