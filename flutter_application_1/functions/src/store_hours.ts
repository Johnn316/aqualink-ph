import { HttpsError } from 'firebase-functions/v2/https';
import { FieldValue, Firestore } from 'firebase-admin/firestore';
import { Actor, requireAdmin } from './archive';

export interface StoreHoursInput {
  enabled: boolean;
  openTime: string;
  closeTime: string;
  closedDays: number[];
}

const HHMM = /^(?:[01]\d|2[0-3]):[0-5]\d$/;

function minutes(value: string): number {
  const [hour, minute] = value.split(':').map(Number);
  return hour * 60 + minute;
}

export function parseStoreHoursInput(payload: unknown): StoreHoursInput {
  if (!payload || typeof payload !== 'object' || Array.isArray(payload)) {
    throw new HttpsError('invalid-argument', 'Store hours settings are required.');
  }
  const data = payload as Record<string, unknown>;
  if (typeof data['enabled'] !== 'boolean') {
    throw new HttpsError('invalid-argument', 'Enabled must be true or false.');
  }
  const openTime = typeof data['openTime'] === 'string' ? data['openTime'].trim() : '';
  const closeTime = typeof data['closeTime'] === 'string' ? data['closeTime'].trim() : '';
  if (!HHMM.test(openTime) || !HHMM.test(closeTime)) {
    throw new HttpsError('invalid-argument', 'Use valid 24-hour times in HH:MM format.');
  }
  if (minutes(openTime) >= minutes(closeTime)) {
    throw new HttpsError(
      'invalid-argument',
      'Closing time must be later than opening time. Overnight schedules are not supported.',
    );
  }
  const rawDays = data['closedDays'];
  if (!Array.isArray(rawDays) || rawDays.some((day) =>
    typeof day !== 'number' || !Number.isInteger(day) || day < 0 || day > 6)) {
    throw new HttpsError('invalid-argument', 'Closed days must use whole numbers from 0 to 6.');
  }
  const closedDays = rawDays as number[];
  if (new Set(closedDays).size !== closedDays.length) {
    throw new HttpsError('invalid-argument', 'Closed days cannot contain duplicates.');
  }
  return {
    enabled: data['enabled'],
    openTime,
    closeTime,
    closedDays: [...closedDays].sort((a, b) => a - b),
  };
}

export async function setStoreHoursCore(
    db: Firestore, actor: Actor, payload: unknown): Promise<StoreHoursInput> {
  requireAdmin(actor);
  const settings = parseStoreHoursInput(payload);
  const batch = db.batch();
  batch.set(db.doc('settings/storeHours'), {
    ...settings,
    updatedAt: FieldValue.serverTimestamp(),
    updatedBy: actor.uid,
    updatedByName: actor.name,
  }, { merge: true });
  batch.set(db.collection('auditLog').doc(), {
    at: FieldValue.serverTimestamp(),
    actorUid: actor.uid,
    actorName: actor.name,
    actorRole: actor.role,
    action: 'settings_change',
    targetType: 'settings',
    targetId: 'storeHours',
    targetLabel: 'Store Hours',
    summary: settings.enabled
      ? `Store hours set to ${settings.openTime}-${settings.closeTime}; closed days: ${settings.closedDays.join(',') || 'none'}.`
      : 'Store-hours order restriction disabled.',
    source: 'server',
  });
  await batch.commit();
  return settings;
}
