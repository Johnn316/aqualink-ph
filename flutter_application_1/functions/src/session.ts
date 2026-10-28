/**
 * Newest login wins. Each sign-in stores a random sessionId in
 * users/{uid}.activeSessionId; callables must send the caller's sessionId
 * and are refused when it is not the active one. Accounts that have never
 * signed in with a session-aware app (no activeSessionId yet) are not
 * blocked, so older app versions keep working until the user signs in again.
 */
import { HttpsError } from 'firebase-functions/v2/https';
import { Firestore } from 'firebase-admin/firestore';

export const STALE_SESSION_MESSAGE = 'Your account was signed in on another device.';

export async function requireSession(db: Firestore, uid: string, data: unknown) {
  const active = (await db.collection('users').doc(uid).get()).data()?.['activeSessionId'];
  if (typeof active !== 'string' || active.length === 0) return;
  const sent = (data as Record<string, unknown> | null | undefined)?.['sessionId'];
  if (sent !== active) throw new HttpsError('unauthenticated', STALE_SESSION_MESSAGE);
}
