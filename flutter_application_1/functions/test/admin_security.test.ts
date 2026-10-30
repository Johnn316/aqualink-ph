import { initializeApp, getApps } from 'firebase-admin/app';
import { getFirestore, Timestamp } from 'firebase-admin/firestore';
import { describe, it, beforeEach } from 'mocha';
import * as assert from 'assert';
import {
  generateTemporaryPassword,
  manageStaffAccountCore,
  requireRecentAuth,
  setTemporaryPasswordCore,
  updateBrandingCore,
  PasswordUpdater,
} from '../src/admin_security';
import { Actor, archiveItemCore, deleteArchivedCore, emptyArchiveCore } from '../src/archive';

if (!process.env.FIRESTORE_EMULATOR_HOST) {
  throw new Error('Run under the Firestore emulator.');
}
if (getApps().length === 0) initializeApp({ projectId: 'demo-aqualink' });
const db = getFirestore();

const adminActor: Actor = {
  uid: 'admin-1', name: 'Admin One', role: 'admin', isSuperAdmin: false,
};
const superActor: Actor = {
  uid: 'super-1', name: 'Super One', role: 'admin', isSuperAdmin: true,
};

class FakeAuth implements PasswordUpdater {
  updates: Array<{ uid: string; password: string }> = [];
  async updateUser(uid: string, properties: { password: string }) {
    this.updates.push({ uid, password: properties.password });
    return {};
  }
}

async function clear() {
  for (const name of ['users', 'customers', 'passwordResetLog', 'auditLog', 'archive', 'config']) {
    await db.recursiveDelete(db.collection(name));
  }
}

async function seed() {
  await Promise.all([
    db.doc('users/admin-1').set({ role: 'admin', active: true, name: 'Admin One' }),
    db.doc('users/super-1').set({ role: 'admin', active: true, isSuperAdmin: true, name: 'Super One' }),
    db.doc('users/staff-1').set({ role: 'staff', active: true, name: 'Staff One', staffRole: 'Cashier' }),
    db.doc('users/customer-1').set({ role: 'customer', name: 'Customer One' }),
    db.doc('customers/customer-1').set({ fullName: 'Customer One', mustChangePassword: false }),
  ]);
}

function resetPayload(extra: Record<string, unknown> = {}) {
  return {
    uid: 'customer-1',
    verificationChecks: { phone: true, address: true, order: true },
    ...extra,
  };
}

async function expectError(promise: Promise<unknown>, code: string, message?: RegExp) {
  try {
    await promise;
  } catch (error) {
    const value = error as { code?: string; message?: string };
    assert.strictEqual(value.code, code, value.message);
    if (message) assert.match(value.message ?? '', message);
    return;
  }
  assert.fail(`Expected ${code}`);
}

describe('Admin security', () => {
  beforeEach(async () => {
    await clear();
    await seed();
  });

  it('requires a present, recent and non-future Firebase auth_time', () => {
    const now = 2_000_000;
    assert.doesNotThrow(() => requireRecentAuth(now - 300, now));
    assert.throws(() => requireRecentAuth(undefined, now), /Confirm your administrator password/);
    assert.throws(() => requireRecentAuth(now - 301, now), /Confirm your administrator password/);
    assert.throws(() => requireRecentAuth(now + 61, now), /Confirm your administrator password/);
  });

  it('generates cryptographically sourced temporary passwords in the allowed format', () => {
    const values = new Set(Array.from({ length: 100 }, () => generateTemporaryPassword()));
    assert.strictEqual(values.size, 100);
    for (const value of values) assert.match(value, /^[A-HJ-NP-Za-km-z2-9]{12}$/);
  });

  it('resets only a customer after every verification check and writes server audit evidence', async () => {
    const auth = new FakeAuth();
    const result = await setTemporaryPasswordCore(db, auth, 'admin-1', resetPayload());
    assert.strictEqual(auth.updates.length, 1);
    assert.strictEqual(auth.updates[0].uid, 'customer-1');
    assert.strictEqual(auth.updates[0].password, result.tempPassword);
    assert.strictEqual((await db.doc('customers/customer-1').get()).data()?.['mustChangePassword'], true);
    assert.strictEqual((await db.collection('passwordResetLog').get()).size, 1);
    assert.strictEqual((await db.collection('auditLog').get()).size, 1);
    const persisted = JSON.stringify({
      reset: (await db.collection('passwordResetLog').get()).docs[0].data(),
      audit: (await db.collection('auditLog').get()).docs[0].data(),
    });
    assert.ok(!persisted.includes(result.tempPassword));
  });

  it('rejects false verification checks, non-admins, inactive admins, and non-customer targets', async () => {
    const auth = new FakeAuth();
    await expectError(setTemporaryPasswordCore(db, auth, 'admin-1', resetPayload({
      verificationChecks: { phone: true, address: false, order: true },
    })), 'failed-precondition');
    await expectError(setTemporaryPasswordCore(db, auth, 'staff-1', resetPayload()), 'permission-denied');
    await db.doc('users/admin-1').update({ active: false });
    await expectError(setTemporaryPasswordCore(db, auth, 'admin-1', resetPayload()), 'permission-denied');
    await db.doc('users/admin-1').update({ active: true });
    await expectError(setTemporaryPasswordCore(db, auth, 'admin-1', resetPayload({ uid: 'staff-1' })), 'not-found');
    assert.strictEqual(auth.updates.length, 0);
  });

  it('preserves customer and administrator reset rate limits', async () => {
    const now = new Date('2026-10-30T00:00:00Z');
    for (let i = 0; i < 3; i++) {
      await db.collection('passwordResetLog').add({
        targetUid: 'customer-1', resetBy: `other-${i}`, createdAt: Timestamp.fromDate(now),
      });
    }
    await expectError(
      setTemporaryPasswordCore(db, new FakeAuth(), 'admin-1', resetPayload(), now),
      'resource-exhausted', /3 password resets/,
    );
    await db.recursiveDelete(db.collection('passwordResetLog'));
    for (let i = 0; i < 10; i++) {
      await db.collection('passwordResetLog').add({
        targetUid: `other-${i}`, resetBy: 'admin-1', createdAt: Timestamp.fromDate(now),
      });
    }
    await expectError(
      setTemporaryPasswordCore(db, new FakeAuth(), 'admin-1', resetPayload(), now),
      'resource-exhausted', /daily limit of 10/,
    );
  });

  it('mutates staff privilege fields through one audited server transaction', async () => {
    await manageStaffAccountCore(db, adminActor, { uid: 'staff-1', action: 'role', value: 'admin' });
    assert.strictEqual((await db.doc('users/staff-1').get()).data()?.['role'], 'admin');
    const audits = await db.collection('auditLog').get();
    assert.strictEqual(audits.size, 1);
    assert.strictEqual(audits.docs[0].data()['source'], 'server');
  });

  it('blocks self-mutation, ordinary-admin changes to Super Admin, and the last active Admin', async () => {
    await expectError(
      manageStaffAccountCore(db, adminActor, { uid: 'admin-1', action: 'active', value: false }),
      'failed-precondition', /own/,
    );
    await expectError(
      manageStaffAccountCore(db, adminActor, { uid: 'super-1', action: 'active', value: false }),
      'permission-denied', /Super Admin/,
    );
    await db.doc('users/super-1').update({ active: false });
    await expectError(
      manageStaffAccountCore(db, superActor, { uid: 'admin-1', action: 'role', value: 'staff' }),
      'failed-precondition', /active Admin/,
    );
  });

  it('restricts branding updates to Super Admin and audits successful changes', async () => {
    await expectError(updateBrandingCore(db, adminActor, {
      stationName: 'AquaLink', stationTagline: 'Water',
    }), 'permission-denied');
    await updateBrandingCore(db, superActor, {
      stationName: 'AquaLink', stationTagline: 'Water',
    });
    assert.strictEqual((await db.doc('config/branding').get()).data()?.['stationName'], 'AquaLink');
    assert.strictEqual((await db.collection('auditLog').get()).size, 1);
  });

  it('purges Firestore account records without claiming to delete Auth accounts', async () => {
    await db.doc('archive/customers__customer-1').set({
      type: 'customer', collection: 'customers', originalId: 'customer-1', label: 'Customer One',
    });
    await deleteArchivedCore(db, adminActor, 'customers__customer-1');
    assert.strictEqual((await db.doc('archive/customers__customer-1').get()).exists, false);
    const audit = (await db.collection('auditLog').get()).docs[0].data();
    assert.strictEqual(audit['authAccountRetained'], true);
    assert.match(audit['summary'], /Firestore record/);
  });

  it('protects Super Admin archive and Admin-account purge operations', async () => {
    await expectError(
      archiveItemCore(db, adminActor, { type: 'staff', id: 'super-1' }),
      'permission-denied', /Super Admin/,
    );
    await db.doc('archive/users__archived-admin').set({
      type: 'staff', collection: 'users', originalId: 'archived-admin',
      label: 'Archived Admin', data: { role: 'admin', active: false },
    });
    await expectError(
      deleteArchivedCore(db, adminActor, 'users__archived-admin'),
      'permission-denied', /Super Admin/,
    );
    await deleteArchivedCore(db, superActor, 'users__archived-admin');
    assert.strictEqual((await db.doc('archive/users__archived-admin').get()).exists, false);
  });

  it('rejects purging a legacy archive entry for the caller account', async () => {
    await db.doc('archive/users__admin-1').set({
      type: 'staff', collection: 'users', originalId: 'admin-1',
      label: 'Admin One', data: { role: 'admin', active: false },
    });
    await expectError(
      deleteArchivedCore(db, adminActor, 'users__admin-1'),
      'failed-precondition', /own archived account/,
    );
  });

  it('allows only Super Admin to empty the archive', async () => {
    await db.doc('archive/orders__one').set({
      type: 'order', collection: 'orders', originalId: 'one', label: 'Order One',
    });
    await expectError(emptyArchiveCore(db, adminActor, 'EMPTY ARCHIVE'), 'permission-denied');
    const result = await emptyArchiveCore(db, superActor, 'EMPTY ARCHIVE');
    assert.strictEqual(result.deleted, 1);
  });
});
