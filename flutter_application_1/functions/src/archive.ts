/**
 * Recycle bin + audit log.
 *
 * Archiving MOVES a document into `archive/{collection}__{id}` (original data
 * kept under `data`) instead of deleting it. Every existing query, listener
 * and ledger total therefore stops seeing it with no extra filter. Restore
 * writes the data back to the same path; subcollections (paymentLog,
 * stampLog) are never moved, so they re-attach on restore. Permanent delete
 * also removes those subcollections.
 *
 * Every action writes an append-only `auditLog` entry (Admin SDK; clients
 * cannot edit or delete entries — see firestore.rules).
 */
import { HttpsError } from 'firebase-functions/v2/https';
import { logger } from 'firebase-functions/v2';
import { Firestore, FieldValue, Timestamp, DocumentData } from 'firebase-admin/firestore';
import { getAuth } from 'firebase-admin/auth';

export const ARCHIVE_TYPES = ['order', 'logbook', 'customer', 'expense', 'gallon', 'staff'] as const;
export type ArchiveType = typeof ARCHIVE_TYPES[number];

const COLLECTION: Record<ArchiveType, string> = {
  order: 'orders', logbook: 'orders', customer: 'customers',
  expense: 'expenses', gallon: 'gallons', staff: 'users',
};
// Who may archive: staff may archive operational records; expenses and
// staff accounts are admin-only. Nobody but an admin restores or deletes.
const STAFF_MAY_ARCHIVE: ArchiveType[] = ['order', 'logbook', 'customer', 'gallon'];

export const PURGE_AFTER_DAYS = 30;

export interface Actor {
  uid: string;
  name: string;
  role: string;
  staffRole?: string;
  isSuperAdmin?: boolean;
}

// Staff roles that may archive (see lib/core/models/staff_role.dart).
const STAFF_ROLES_MAY_ARCHIVE = ['Staff (all)', 'Cashier'];

export async function actorFor(db: Firestore, uid: string): Promise<Actor> {
  const u = (await db.collection('users').doc(uid).get()).data() ?? {};
  const role = (u['role'] as string | undefined) ?? '';
  if (role !== 'admin' && role !== 'staff') {
    throw new HttpsError('permission-denied', 'Staff or admin access required.');
  }
  if (u['active'] === false) throw new HttpsError('permission-denied', 'This account is deactivated.');
  return {
    uid, role,
    name: (u['name'] as string | undefined) ?? (u['email'] as string | undefined) ?? 'Staff',
    staffRole: (u['staffRole'] as string | undefined) ?? 'Staff (all)',
    isSuperAdmin: u['isSuperAdmin'] === true,
  };
}

export function requireAdmin(a: Actor) {
  if (a.role !== 'admin') throw new HttpsError('permission-denied', 'Admin access required.');
}

export function requireSuperAdmin(a: Actor) {
  requireAdmin(a);
  if (a.isSuperAdmin !== true) {
    throw new HttpsError('permission-denied', 'Super Admin access required.');
  }
}

/** Append one audit entry (server-side). */
export async function writeAudit(db: Firestore, a: Actor | { uid: string; name: string; role: string },
    action: string, target: { type: string; id: string; label?: string },
    summary: string, extra: Record<string, unknown> = {}) {
  await db.collection('auditLog').add({
    at: FieldValue.serverTimestamp(),
    actorUid: a.uid, actorName: a.name, actorRole: a.role,
    action, targetType: target.type, targetId: target.id,
    targetLabel: target.label ?? '', summary, source: 'server', ...extra,
  });
}

function code(prefix: string, id: string) {
  return `${prefix}-${id.substring(0, 6).toUpperCase()}`;
}

/** Short human label for lists and search. */
export function labelFor(type: ArchiveType, id: string, d: DocumentData): string {
  switch (type) {
    case 'order':
    case 'logbook':
      return `${code('ORD', id)} · ${d['customerName'] ?? 'Walk-in'} · ₱${d['amount'] ?? 0}`;
    case 'customer':
      return `${d['fullName'] ?? d['name'] ?? 'Customer'} · ${d['contact'] ?? ''}`.trim();
    case 'expense':
      return `${d['category'] ?? 'Expense'} · ₱${d['amount'] ?? 0}${d['description'] ? ` · ${d['description']}` : ''}`;
    case 'gallon':
      return `${d['gallonCode'] ?? id} · ${d['customerName'] ?? ''}`.trim();
    case 'staff':
      return `${d['name'] ?? d['email'] ?? 'Staff'} · ${d['email'] ?? ''}`.trim();
  }
}

/** Lower-case words for array-contains search (Archive screen). */
export function tokens(text: string): string[] {
  const words = text.toLowerCase().split(/[^a-z0-9₱@.-]+/).filter((w) => w.length >= 2);
  return [...new Set(words)].slice(0, 40);
}

async function setAuthDisabled(uid: string, disabled: boolean) {
  try {
    await getAuth().updateUser(uid, { disabled });
  } catch (e) {
    logger.warn('archive: auth update skipped', { uid, error: String(e) });
  }
}

export async function archiveItemCore(db: Firestore, actor: Actor,
    req: { type: string; id: string; reason?: string }) {
  const type = req.type as ArchiveType;
  if (!ARCHIVE_TYPES.includes(type)) throw new HttpsError('invalid-argument', 'Unknown item type.');
  if (typeof req.id !== 'string' || req.id.length === 0 || req.id.length > 128 || req.id.includes('/')) {
    throw new HttpsError('invalid-argument', 'Invalid id.');
  }
  if (actor.role !== 'admin' && !STAFF_MAY_ARCHIVE.includes(type)) {
    throw new HttpsError('permission-denied', 'Only an admin can archive this.');
  }
  if (actor.role !== 'admin' && !STAFF_ROLES_MAY_ARCHIVE.includes(actor.staffRole ?? 'Staff (all)')) {
    throw new HttpsError('permission-denied', `A ${actor.staffRole} cannot archive records.`);
  }
  if (type === 'staff' && req.id === actor.uid) {
    throw new HttpsError('failed-precondition', 'You cannot archive your own account.');
  }
  const reason = (typeof req.reason === 'string' ? req.reason.trim() : '').slice(0, 200);
  const coll = COLLECTION[type];
  const ref = db.collection(coll).doc(req.id);
  const archRef = db.collection('archive').doc(`${coll}__${req.id}`);
  let label = '';
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) throw new HttpsError('not-found', 'This item no longer exists — refresh the list.');
    const d = snap.data()!;
    if (type === 'staff' && d['role'] === 'customer') {
      throw new HttpsError('invalid-argument', 'That account is a customer.');
    }
    if (type === 'staff' && d['isSuperAdmin'] === true && actor.isSuperAdmin !== true) {
      throw new HttpsError('permission-denied', 'Only a Super Admin can archive another Super Admin.');
    }
    if (type === 'staff' && d['role'] === 'admin' && d['active'] !== false) {
      const adminDocs = await tx.get(db.collection('users').where('role', '==', 'admin'));
      const activeAdmins = adminDocs.docs.filter((doc) => doc.data()['active'] !== false);
      if (activeAdmins.length <= 1) {
        throw new HttpsError('failed-precondition', 'At least one active Admin must remain.');
      }
      if (d['isSuperAdmin'] === true) {
        const activeSupers = activeAdmins.filter((doc) => doc.data()['isSuperAdmin'] === true);
        if (activeSupers.length <= 1) {
          throw new HttpsError('failed-precondition', 'At least one active Super Admin must remain.');
        }
      }
    }
    const realType: ArchiveType = coll === 'orders' ? (d['isHistorical'] === true ? 'logbook' : 'order') : type;
    label = labelFor(realType, req.id, d);
    tx.set(archRef, {
      type: realType, collection: coll, originalId: req.id, data: d,
      archived: true, archivedAt: FieldValue.serverTimestamp(),
      archivedBy: actor.uid, archivedByName: actor.name, archivedByRole: actor.role,
      archiveReason: reason, label,
      searchTokens: tokens(`${label} ${reason} ${actor.name} ${req.id}`),
    });
    tx.delete(ref);
  });
  if (type === 'customer' || type === 'staff') await setAuthDisabled(req.id, true);
  await writeAudit(db, actor, 'archive', { type, id: req.id, label },
    `Archived ${label}${reason ? ` — ${reason}` : ''}`);
  return { archiveId: archRef.id };
}

export async function restoreItemCore(db: Firestore, actor: Actor, archiveId: string) {
  requireAdmin(actor);
  const archRef = db.collection('archive').doc(archiveId);
  let label = ''; let type = ''; let originalId = ''; let coll = '';
  await db.runTransaction(async (tx) => {
    const a = await tx.get(archRef);
    if (!a.exists) throw new HttpsError('not-found', 'This archived item no longer exists.');
    const ad = a.data()!;
    coll = ad['collection'] as string; originalId = ad['originalId'] as string;
    type = ad['type'] as string; label = (ad['label'] as string) ?? '';
    const ref = db.collection(coll).doc(originalId);
    if ((await tx.get(ref)).exists) {
      throw new HttpsError('already-exists', 'A record with the same id already exists.');
    }
    tx.set(ref, ad['data'] as DocumentData);
    tx.delete(archRef);
  });
  if (type === 'customer' || type === 'staff') await setAuthDisabled(originalId, false);
  await writeAudit(db, actor, 'restore', { type, id: originalId, label }, `Restored ${label}`);
}

/** Deletes the archive entry and the original path's subcollections. */
async function purgeOne(db: Firestore, archRef: FirebaseFirestore.DocumentReference, ad: DocumentData) {
  const orig = db.collection(ad['collection'] as string).doc(ad['originalId'] as string);
  // Only when the original was not restored in the meantime.
  if (!(await orig.get()).exists) {
    for (const sub of await orig.listCollections()) await db.recursiveDelete(sub);
  }
  await archRef.delete();
}

export async function deleteArchivedCore(db: Firestore, actor: Actor, archiveId: string) {
  requireAdmin(actor);
  const archRef = db.collection('archive').doc(archiveId);
  const a = await archRef.get();
  if (!a.exists) throw new HttpsError('not-found', 'This archived item no longer exists.');
  const ad = a.data()!;
  if ((ad['type'] === 'customer' || ad['type'] === 'staff') && ad['originalId'] === actor.uid) {
    throw new HttpsError('failed-precondition', 'You cannot purge your own archived account.');
  }
  const archivedData = (ad['data'] as DocumentData | undefined) ?? {};
  if (ad['type'] === 'staff' &&
      (archivedData['role'] === 'admin' || archivedData['isSuperAdmin'] === true)) {
    requireSuperAdmin(actor);
  }
  await purgeOne(db, archRef, ad);
  await writeAudit(db, actor, 'delete', { type: ad['type'], id: ad['originalId'], label: ad['label'] },
    `Purged archived Firestore record ${ad['label'] ?? ''}`,
    { authAccountRetained: ad['type'] === 'customer' || ad['type'] === 'staff' });
}

export async function emptyArchiveCore(db: Firestore, actor: Actor, confirm: string) {
  requireSuperAdmin(actor);
  if (confirm !== 'EMPTY ARCHIVE') {
    throw new HttpsError('invalid-argument', 'Type EMPTY ARCHIVE to confirm.');
  }
  const snap = await db.collection('archive').get();
  for (const d of snap.docs) await purgeOne(db, d.ref, d.data());
  await writeAudit(db, actor, 'empty_archive', { type: 'archive', id: 'all' },
    `Purged ${snap.size} archived Firestore record${snap.size === 1 ? '' : 's'}; disabled Auth accounts were retained`);
  return { deleted: snap.size };
}

/**
 * Items archived more than PURGE_AFTER_DAYS ago. dryRun: only report.
 * The scheduled job runs dry unless config/archive.autoPurge == true.
 */
export async function purgeArchiveCore(db: Firestore, opts: { dryRun: boolean; now?: Date;
    actor?: Actor; recordDryRun?: boolean }) {
  const now = opts.now ?? new Date();
  const cutoff = Timestamp.fromMillis(now.getTime() - PURGE_AFTER_DAYS * 86_400_000);
  const snap = await db.collection('archive').where('archivedAt', '<', cutoff).get();
  const items = snap.docs.map((d) => ({ id: d.id, label: (d.data()['label'] as string) ?? '' }));
  if (!opts.dryRun) {
    for (const d of snap.docs) await purgeOne(db, d.ref, d.data());
  }
  if (!opts.dryRun || opts.recordDryRun === true) {
    const actor = opts.actor ?? { uid: 'system', name: 'Auto-purge', role: 'system' };
    await db.doc('config/archive').set({
      lastPurgeRun: { at: FieldValue.serverTimestamp(), dryRun: opts.dryRun, count: items.length },
    }, { merge: true });
    if (items.length > 0 || !opts.dryRun) {
      await writeAudit(db, actor, opts.dryRun ? 'purge_dry_run' : 'purge',
        { type: 'archive', id: 'older-than-30-days' },
        `${opts.dryRun ? 'Dry run: would delete' : 'Deleted'} ${items.length} item${items.length === 1 ? '' : 's'} archived over ${PURGE_AFTER_DAYS} days ago`,
        { items: items.slice(0, 50) });
    }
  }
  logger.info('purgeArchive', { dryRun: opts.dryRun, count: items.length });
  return { dryRun: opts.dryRun, count: items.length, items: items.slice(0, 100) };
}
