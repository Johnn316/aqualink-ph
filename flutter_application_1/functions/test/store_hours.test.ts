import { initializeApp, getApps } from 'firebase-admin/app';
import { getFirestore } from 'firebase-admin/firestore';
import { describe, it, beforeEach } from 'mocha';
import * as assert from 'assert';
import { Actor } from '../src/archive';
import { parseStoreHoursInput, setStoreHoursCore } from '../src/store_hours';

if (!process.env.FIRESTORE_EMULATOR_HOST) {
  throw new Error('Run under the Firestore emulator.');
}
if (getApps().length === 0) initializeApp({ projectId: 'demo-aqualink' });
const db = getFirestore();

const adminActor: Actor = { uid: 'admin-1', name: 'Admin One', role: 'admin' };
const staffActor: Actor = { uid: 'staff-1', name: 'Staff One', role: 'staff' };

async function expectError(promise: Promise<unknown> | (() => unknown), code: string) {
  try {
    if (typeof promise === 'function') promise(); else await promise;
  } catch (error) {
    assert.strictEqual((error as { code?: string }).code, code);
    return;
  }
  assert.fail(`Expected ${code}`);
}

describe('trusted store-hours settings', () => {
  beforeEach(async () => {
    await db.recursiveDelete(db.collection('settings'));
    await db.recursiveDelete(db.collection('auditLog'));
  });

  it('normalizes closed-day ordering and atomically writes an audit record', async () => {
    const result = await setStoreHoursCore(db, adminActor, {
      enabled: true, openTime: '06:00', closeTime: '20:00', closedDays: [6, 0],
    });
    assert.deepStrictEqual(result.closedDays, [0, 6]);
    const stored = (await db.doc('settings/storeHours').get()).data() ?? {};
    assert.strictEqual(stored['enabled'], true);
    assert.strictEqual(stored['openTime'], '06:00');
    assert.strictEqual(stored['closeTime'], '20:00');
    assert.deepStrictEqual(stored['closedDays'], [0, 6]);
    assert.strictEqual(stored['updatedBy'], adminActor.uid);
    const audits = await db.collection('auditLog').get();
    assert.strictEqual(audits.size, 1);
    assert.strictEqual(audits.docs[0].data()['action'], 'settings_change');
    assert.strictEqual(audits.docs[0].data()['source'], 'server');
  });

  it('preserves disabled schedules and existing defaults as explicit values', async () => {
    const result = await setStoreHoursCore(db, adminActor, {
      enabled: false, openTime: '06:00', closeTime: '20:00', closedDays: [],
    });
    assert.deepStrictEqual(result, {
      enabled: false, openTime: '06:00', closeTime: '20:00', closedDays: [],
    });
  });

  it('rejects non-Admin actors', async () => {
    await expectError(setStoreHoursCore(db, staffActor, {
      enabled: true, openTime: '06:00', closeTime: '20:00', closedDays: [],
    }), 'permission-denied');
    assert.strictEqual((await db.doc('settings/storeHours').get()).exists, false);
  });

  it('rejects malformed time, invalid days, duplicate days and non-boolean enabled', async () => {
    for (const payload of [
      { enabled: true, openTime: '6:00', closeTime: '20:00', closedDays: [] },
      { enabled: true, openTime: '06:00', closeTime: '24:00', closedDays: [] },
      { enabled: true, openTime: '06:00', closeTime: '20:00', closedDays: [-1] },
      { enabled: true, openTime: '06:00', closeTime: '20:00', closedDays: [0, 0] },
      { enabled: 'true', openTime: '06:00', closeTime: '20:00', closedDays: [] },
    ]) {
      await expectError(() => parseStoreHoursInput(payload), 'invalid-argument');
    }
  });

  it('rejects equal and overnight schedules', async () => {
    for (const [openTime, closeTime] of [['06:00', '06:00'], ['20:00', '06:00']]) {
      await expectError(() => parseStoreHoursInput({
        enabled: true, openTime, closeTime, closedDays: [],
      }), 'invalid-argument');
    }
  });
});
