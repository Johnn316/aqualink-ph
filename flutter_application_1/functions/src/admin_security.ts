import { randomInt } from 'crypto';
import { HttpsError } from 'firebase-functions/v2/https';
import { Firestore, FieldValue } from 'firebase-admin/firestore';
import { Actor } from './archive';

export const RECENT_AUTH_SECONDS = 5 * 60;
const TEMP_PASSWORD_CHARS = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789';
const STAFF_ROLES = ['Cashier', 'Rider', 'Refiller', 'Staff (all)'];

export interface PasswordUpdater {
  updateUser(uid: string, properties: { password: string }): Promise<unknown>;
}

export function requireRecentAuth(authTime: unknown, nowSeconds = Math.floor(Date.now() / 1000)) {
  if (typeof authTime !== 'number' || !Number.isFinite(authTime) ||
      authTime > nowSeconds + 60 || nowSeconds - authTime > RECENT_AUTH_SECONDS) {
    throw new HttpsError(
      'failed-precondition',
      'Confirm your administrator password again before continuing.',
    );
  }
}

export function generateTemporaryPassword(length = 12): string {
  if (!Number.isInteger(length) || length < 8 || length > 128) {
    throw new Error('Temporary password length must be between 8 and 128.');
  }
  let value = '';
  for (let i = 0; i < length; i++) {
    value += TEMP_PASSWORD_CHARS[randomInt(TEMP_PASSWORD_CHARS.length)];
  }
  return value;
}

function activeAdmin(data: FirebaseFirestore.DocumentData | undefined) {
  return data?.['role'] === 'admin' && data?.['active'] !== false;
}

export async function setTemporaryPasswordCore(
    db: Firestore,
    auth: PasswordUpdater,
    callerUid: string,
    payload: Record<string, unknown>,
    now = new Date()) {
  const callerRef = db.collection('users').doc(callerUid);
  const callerData = (await callerRef.get()).data();
  if (!activeAdmin(callerData)) {
    throw new HttpsError('permission-denied', 'Only active admins can set temporary passwords.');
  }

  const targetUid = typeof payload['uid'] === 'string' ? payload['uid'].trim() : '';
  if (!targetUid || targetUid.length > 128 || targetUid.includes('/')) {
    throw new HttpsError('invalid-argument', 'A valid customer uid is required.');
  }
  const checks = payload['verificationChecks'] as Record<string, unknown> | undefined;
  const verificationChecks = {
    phone: checks?.['phone'] === true,
    address: checks?.['address'] === true,
    order: checks?.['order'] === true,
  };
  if (!verificationChecks.phone || !verificationChecks.address || !verificationChecks.order) {
    throw new HttpsError(
      'failed-precondition',
      'Confirm the customer mobile number, address, and recent order before resetting the password.',
    );
  }

  const targetUserRef = db.collection('users').doc(targetUid);
  const targetCustomerRef = db.collection('customers').doc(targetUid);
  const [targetUserSnap, targetCustomerSnap] = await Promise.all([
    targetUserRef.get(), targetCustomerRef.get(),
  ]);
  if (!targetUserSnap.exists || !targetCustomerSnap.exists) {
    throw new HttpsError('not-found', 'Customer account not found.');
  }
  const targetData = targetUserSnap.data() ?? {};
  if (targetData['role'] !== 'customer') {
    throw new HttpsError('invalid-argument', 'Temporary password can only be set for customer accounts.');
  }

  const since24h = new Date(now.getTime() - 24 * 60 * 60 * 1000);
  const [customerResets, adminResets] = await Promise.all([
    db.collection('passwordResetLog')
      .where('targetUid', '==', targetUid).where('createdAt', '>=', since24h).get(),
    db.collection('passwordResetLog')
      .where('resetBy', '==', callerUid).where('createdAt', '>=', since24h).get(),
  ]);
  if (customerResets.size >= 3) {
    throw new HttpsError(
      'resource-exhausted',
      'This customer has already had 3 password resets in the last 24 hours. Try again later.',
    );
  }
  if (adminResets.size >= 10) {
    throw new HttpsError(
      'resource-exhausted',
      'You have reached the daily limit of 10 password resets. Try again tomorrow.',
    );
  }

  const tempPassword = generateTemporaryPassword();
  await auth.updateUser(targetUid, { password: tempPassword });

  const resetRef = db.collection('passwordResetLog').doc();
  const auditRef = db.collection('auditLog').doc();
  const targetName = String(targetData['name'] ?? targetCustomerSnap.data()?.['fullName'] ?? '');
  const batch = db.batch();
  batch.update(targetCustomerRef, {
    mustChangePassword: true,
    updatedAt: FieldValue.serverTimestamp(),
  });
  batch.set(resetRef, {
    resetBy: callerUid,
    resetByName: callerData?.['name'] ?? '',
    resetByRole: 'admin',
    targetUid,
    targetName,
    type: 'admin_temp_password',
    verificationChecks,
    createdAt: FieldValue.serverTimestamp(),
  });
  batch.set(auditRef, {
    at: FieldValue.serverTimestamp(),
    actorUid: callerUid,
    actorName: callerData?.['name'] ?? '',
    actorRole: 'admin',
    action: 'temporary_password_reset',
    targetType: 'customer',
    targetId: targetUid,
    targetLabel: targetName,
    summary: `Issued a temporary password for ${targetName || targetUid}`,
    source: 'server',
  });
  await batch.commit();
  return { tempPassword };
}

export type StaffMutationAction = 'role' | 'staffRole' | 'active' | 'revokeSessions';

export async function manageStaffAccountCore(
    db: Firestore,
    actor: Actor,
    payload: Record<string, unknown>) {
  if (actor.role !== 'admin') throw new HttpsError('permission-denied', 'Admin access required.');
  const targetUid = typeof payload['uid'] === 'string' ? payload['uid'].trim() : '';
  const action = payload['action'] as StaffMutationAction | undefined;
  if (!targetUid || targetUid.length > 128 || targetUid.includes('/')) {
    throw new HttpsError('invalid-argument', 'A valid staff uid is required.');
  }
  if (!['role', 'staffRole', 'active', 'revokeSessions'].includes(action ?? '')) {
    throw new HttpsError('invalid-argument', 'Unknown staff account action.');
  }

  const targetRef = db.collection('users').doc(targetUid);
  const auditRef = db.collection('auditLog').doc();
  return db.runTransaction(async (tx) => {
    const targetSnap = await tx.get(targetRef);
    if (!targetSnap.exists) throw new HttpsError('not-found', 'Staff account not found.');
    const target = targetSnap.data() ?? {};
    const oldRole = String(target['role'] ?? '');
    if (oldRole !== 'admin' && oldRole !== 'staff') {
      throw new HttpsError('invalid-argument', 'Only staff and admin accounts can be managed here.');
    }
    if (target['isSuperAdmin'] === true && actor.isSuperAdmin !== true) {
      throw new HttpsError('permission-denied', 'Only a Super Admin can manage another Super Admin.');
    }
    if (targetUid === actor.uid && action !== 'revokeSessions') {
      throw new HttpsError('failed-precondition', 'You cannot change your own role or active status.');
    }

    let update: Record<string, unknown>;
    let summary: string;
    let before = '';
    let after = '';
    if (action === 'role') {
      const next = payload['value'];
      if (next !== 'admin' && next !== 'staff') {
        throw new HttpsError('invalid-argument', 'Role must be admin or staff.');
      }
      if (next === oldRole) throw new HttpsError('already-exists', 'This account already has that role.');
      update = { role: next };
      summary = `Changed role from ${oldRole} to ${next}`;
      before = `role: ${oldRole}`;
      after = `role: ${next}`;
    } else if (action === 'staffRole') {
      const next = payload['value'];
      if (oldRole !== 'staff' || typeof next !== 'string' || !STAFF_ROLES.includes(next)) {
        throw new HttpsError('invalid-argument', 'Choose a valid staff role for a staff account.');
      }
      const previous = String(target['staffRole'] ?? 'Staff (all)');
      update = { staffRole: next };
      summary = `Changed staff role from ${previous} to ${next}`;
      before = `staffRole: ${previous}`;
      after = `staffRole: ${next}`;
    } else if (action === 'active') {
      const next = payload['value'];
      if (typeof next !== 'boolean') throw new HttpsError('invalid-argument', 'Active status must be true or false.');
      const previous = target['active'] !== false;
      update = { active: next };
      summary = `${next ? 'Reactivated' : 'Deactivated'} staff account`;
      before = `active: ${previous}`;
      after = `active: ${next}`;
    } else {
      update = {
        activeSessionId: `revoked-${randomInt(0x100000000).toString(16).padStart(8, '0')}`,
        sessionRevokedAt: FieldValue.serverTimestamp(),
      };
      summary = 'Signed staff account out on every device';
    }

    const demotesActiveAdmin = oldRole === 'admin' && target['active'] !== false &&
      ((action === 'role' && payload['value'] === 'staff') ||
       (action === 'active' && payload['value'] === false));
    if (demotesActiveAdmin) {
      const adminDocs = await tx.get(db.collection('users').where('role', '==', 'admin'));
      const activeAdmins = adminDocs.docs.filter((d) => d.data()['active'] !== false);
      if (activeAdmins.length <= 1) {
        throw new HttpsError('failed-precondition', 'At least one active Admin must remain.');
      }
      if (target['isSuperAdmin'] === true) {
        const activeSupers = activeAdmins.filter((d) => d.data()['isSuperAdmin'] === true);
        if (activeSupers.length <= 1) {
          throw new HttpsError('failed-precondition', 'At least one active Super Admin must remain.');
        }
      }
    }

    tx.update(targetRef, update);
    tx.set(auditRef, {
      at: FieldValue.serverTimestamp(),
      actorUid: actor.uid,
      actorName: actor.name,
      actorRole: actor.role,
      action: action === 'revokeSessions' ? 'sign_out_everywhere' :
        (action === 'active' ? 'staff_status' : 'role_change'),
      targetType: 'staff',
      targetId: targetUid,
      targetLabel: target['name'] ?? target['email'] ?? '',
      summary,
      before,
      after,
      source: 'server',
    });
    return { ok: true };
  });
}

export async function updateBrandingCore(
    db: Firestore,
    actor: Actor,
    payload: Record<string, unknown>) {
  if (actor.role !== 'admin' || actor.isSuperAdmin !== true) {
    throw new HttpsError('permission-denied', 'Super Admin access required.');
  }
  const stationName = typeof payload['stationName'] === 'string' ? payload['stationName'].trim() : '';
  const stationTagline = typeof payload['stationTagline'] === 'string' ? payload['stationTagline'].trim() : '';
  if (!stationName || stationName.length > 80 || stationTagline.length > 80) {
    throw new HttpsError('invalid-argument', 'Branding fields must be 80 characters or fewer.');
  }
  const brandingRef = db.doc('config/branding');
  const auditRef = db.collection('auditLog').doc();
  const batch = db.batch();
  batch.set(brandingRef, {
    stationName,
    stationTagline,
    updatedAt: FieldValue.serverTimestamp(),
  }, { merge: true });
  batch.set(auditRef, {
    at: FieldValue.serverTimestamp(),
    actorUid: actor.uid,
    actorName: actor.name,
    actorRole: actor.role,
    action: 'branding_change',
    targetType: 'config',
    targetId: 'branding',
    targetLabel: stationName,
    summary: 'Updated application branding',
    source: 'server',
  });
  await batch.commit();
  return { ok: true };
}
