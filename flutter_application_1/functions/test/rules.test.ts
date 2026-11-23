/**
 * Firestore security rules test suite — AquaLink PH
 *
 * Run with: npm run test:rules
 * (Requires Firebase Emulator; the script starts it via firebase emulators:exec.)
 *
 * Covers every collection, every role, and every Phase-2 security finding
 * as a regression test.
 */

import {
  initializeTestEnvironment,
  assertFails,
  assertSucceeds,
} from '@firebase/rules-unit-testing';
import type { RulesTestEnvironment } from '@firebase/rules-unit-testing';
import * as fs   from 'fs';
import * as path from 'path';
import { describe, it, before, after, afterEach, beforeEach } from 'mocha';
import { doc, getDoc, getDocs, setDoc, updateDoc, deleteDoc,
         collection, addDoc, query, where,
         serverTimestamp, Timestamp, writeBatch, arrayUnion,
         runTransaction, deleteField, onSnapshot } from 'firebase/firestore';

// ── Test environment ──────────────────────────────────────────────────────────

let env: RulesTestEnvironment;

const RULES_PATH = path.resolve(__dirname, '../../firestore.rules');

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-aqualink',
    firestore: {
      rules: fs.readFileSync(RULES_PATH, 'utf8'),
      host:  'localhost',
      port:  8080,
    },
  });
});

describe('Prompts 3-4 feature coverage', () => {
  beforeEach(seed);

  it('legacy location: old coordinates remain writable/readable for compatibility', async () => {
    await assertSucceeds(updateDoc(doc(asCust().firestore(), 'customers', UID.cust), {
      address: '5 Map St, Makati', landmark: 'Blue gate',
      lat: 14.5547, lng: 121.0244, locationAccuracy: 12,
    }));
    await assertFails(updateDoc(doc(asCust().firestore(), 'customers', UID.cust2), {
      lat: 14.5, lng: 121.0,
    }));
  });

  it('legacy location: old order coordinates remain accepted', async () => {
    await assertSucceeds(addDoc(collection(asCust().firestore(), 'orders'), {
      ...validNewGallonOrder(UID.cust),
      lat: 14.5547, lng: 121.0244, locationAccuracy: 12,
      landmark: 'Across the barangay hall',
    }));
  });

  it('delivery details: require address and cap optional directions', async () => {
    await assertFails(updateDoc(doc(asCust().firestore(), 'customers', UID.cust), {
      address: '',
    }));
    await assertFails(updateDoc(doc(asCust().firestore(), 'customers', UID.cust), {
      landmark: 'x'.repeat(101),
    }));
    await assertSucceeds(updateDoc(doc(asCust().firestore(), 'customers', UID.cust), {
      address: '22 Mabini St, Brgy. Uno, Manila',
      landmark: 'Green gate',
    }));
    await assertFails(addDoc(collection(asCust().firestore(), 'orders'), {
      ...validNewGallonOrder(UID.cust),
      address: '',
    }));
    await assertFails(addDoc(collection(asCust().firestore(), 'orders'), {
      ...validNewGallonOrder(UID.cust),
      landmark: 'x'.repeat(101),
    }));
    await assertSucceeds(addDoc(collection(asCust().firestore(), 'orders'), {
      ...validNewGallonOrder(UID.cust),
      address: '22 Mabini St, Brgy. Uno, Manila',
      landmark: 'Green gate',
    }));
  });

  for (const configDoc of ['faq', 'trust']) {
    it(`${configDoc}: signed-in users read, admin writes, staff cannot write`, async () => {
      await assertSucceeds(setDoc(doc(asAdmin().firestore(), 'config', configDoc), {
        updatedAt: serverTimestamp(), value: 'verified',
      }));
      await assertSucceeds(getDoc(doc(asCust().firestore(), 'config', configDoc)));
      await assertFails(setDoc(doc(asStaff().firestore(), 'config', configDoc), { value: 'tampered' }));
    });
  }

  it('[admin-security] branding direct client writes are denied; all signed-in roles can read', async () => {
    const payload = { stationName: 'AquaLink', stationTagline: 'Fresh water' };
    await assertFails(setDoc(doc(asAdmin().firestore(), 'config', 'branding'), payload));
    await assertFails(setDoc(doc(asStaff().firestore(), 'config', 'branding'), payload));
    await assertFails(setDoc(doc(asSuperAdmin().firestore(), 'config', 'branding'), payload));
    await assertSucceeds(getDoc(doc(asCust().firestore(), 'config', 'branding')));
  });

  it('[admin-security] archive auto-purge settings require the trusted callable', async () => {
    await assertFails(setDoc(doc(asAdmin().firestore(), 'config', 'archive'), {
      autoPurge: true,
    }));
    await assertFails(setDoc(doc(asSuperAdmin().firestore(), 'config', 'archive'), {
      autoPurge: true,
    }));
  });

  it('[admin-security] self-registration and regular admin cannot grant Super Admin', async () => {
    const selfUid = 'self-super-attempt';
    const self = env.authenticatedContext(selfUid, {}).firestore();
    await assertFails(setDoc(doc(self, 'users', selfUid), {
      role: 'customer', isSuperAdmin: true,
    }));
    await assertFails(updateDoc(doc(asAdmin().firestore(), 'users', UID.admin), {
      isSuperAdmin: true,
    }));
    await assertFails(setDoc(doc(asAdmin().firestore(), 'users', 'created-super-attempt'), {
      role: 'admin', active: true, isSuperAdmin: true,
    }));
    await assertSucceeds(setDoc(doc(asSuperAdmin().firestore(), 'users', 'created-super'), {
      role: 'admin', active: true, isSuperAdmin: true,
    }));
    await assertFails(updateDoc(doc(asSuperAdmin().firestore(), 'users', UID.admin), {
      isSuperAdmin: true,
    }));
  });

  it('damaged gallon: staff records damage and the required audit atomically', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'gallons', 'damage-test'), {
        gallonCode: 'GAL-DAMAGE-01', customerId: UID.cust,
        condition: 'Good', status: 'In Use',
      });
    });
    const db = asStaff().firestore();
    const batch = writeBatch(db);
    batch.update(doc(db, 'gallons', 'damage-test'), {
      condition: 'Damaged', damagedReason: 'Cracked neck',
      damagedAt: serverTimestamp(),
    });
    batch.set(doc(collection(db, 'auditLog')), {
      at: serverTimestamp(), actorUid: UID.staff, actorName: 'Staff',
      actorRole: 'staff', action: 'mark_damaged', targetType: 'gallon',
      targetId: 'damage-test', targetLabel: 'GAL-DAMAGE-01',
      summary: 'Marked damaged. Reason: Cracked neck',
      before: '', after: '', source: 'client',
    });
    await assertSucceeds(batch.commit());
  });
});

afterEach(async () => {
  await env.clearFirestore();
});

after(async () => {
  await env.cleanup();
});

// ── Context helpers ───────────────────────────────────────────────────────────

const UID = {
  admin:       'admin-uid',
  superAdmin:  'super-admin-uid',
  staff:       'staff-uid',
  deactStaff:  'deact-staff-uid',
  deactAdmin:  'deact-admin-uid',
  cust:        'cust-uid',
  cust2:       'cust2-uid',
  anon:        null,
};

function anon()          { return env.unauthenticatedContext(); }
function asAdmin()       { return env.authenticatedContext(UID.admin,      {}); }
function asSuperAdmin()  { return env.authenticatedContext(UID.superAdmin, {}); }
function asStaff()       { return env.authenticatedContext(UID.staff,      {}); }
function asDeactStaff()  { return env.authenticatedContext(UID.deactStaff, {}); }
function asDeactAdmin()  { return env.authenticatedContext(UID.deactAdmin, {}); }
function asCust(uid = UID.cust) { return env.authenticatedContext(uid, {}); }

describe('settings/storeHours', () => {
  beforeEach(seed);

  it('allows authenticated reads and denies anonymous reads', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'settings', 'storeHours'), {
        enabled: true, openTime: '06:00', closeTime: '20:00', closedDays: [],
      });
    });
    await assertSucceeds(getDoc(doc(asCust().firestore(), 'settings', 'storeHours')));
    await assertSucceeds(getDoc(doc(asAdmin().firestore(), 'settings', 'storeHours')));
    await assertSucceeds(getDoc(doc(asStaff().firestore(), 'settings', 'storeHours')));
    await assertFails(getDoc(doc(anon().firestore(), 'settings', 'storeHours')));
  });

  it('denies every direct client write, including Admin and Super Admin', async () => {
    for (const ctx of [asCust(), asStaff(), asAdmin(), asSuperAdmin()]) {
      await assertFails(setDoc(doc(ctx.firestore(), 'settings', 'storeHours'), {
        enabled: true, openTime: '06:00', closeTime: '20:00', closedDays: [],
      }));
    }
  });

  it('does not broaden closure or capacity access', async () => {
    for (const name of ['closure', 'capacity']) {
      await assertFails(getDoc(doc(asCust().firestore(), 'settings', name)));
      await assertFails(getDoc(doc(asAdmin().firestore(), 'settings', name)));
      await assertFails(setDoc(doc(asAdmin().firestore(), 'settings', name), { enabled: true }));
    }
  });
});

/** Seed required user/customer docs with security rules disabled. */
async function seed() {
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'users', UID.admin),      { role: 'admin',    active: true });
    await setDoc(doc(db, 'users', UID.superAdmin), { role: 'admin',    active: true, isSuperAdmin: true });
    await setDoc(doc(db, 'users', UID.staff),      { role: 'staff',    active: true });
    await setDoc(doc(db, 'users', UID.deactStaff), { role: 'staff',    active: false });
    await setDoc(doc(db, 'users', UID.deactAdmin), { role: 'admin',    active: false });
    await setDoc(doc(db, 'users', UID.cust),       { role: 'customer' });
    await setDoc(doc(db, 'users', UID.cust2),      { role: 'customer' });
    await setDoc(doc(db, 'customers', UID.cust),   {
      fullName: 'Test Customer', contact: '+639171234567',
      verified: true, points: 500, type: 'Regular',
      termsAcceptedAt: Timestamp.now(), termsVersion: '1.0',
    });
    await setDoc(doc(db, 'customers', UID.cust2),  {
      fullName: 'Other Customer', contact: '+639179999999',
      verified: true, points: 0, type: 'New',
      termsAcceptedAt: Timestamp.now(), termsVersion: '1.0',
    });
    // Seed default pricing so the isValidOrderAmount rule reads real data.
    await setDoc(doc(db, 'config', 'pricing'), {
      refillPrice: 35.0, halfRefillPrice: 20.0,
      newGallonPrice: 250.0, largeBottlePrice: 17.0, smallBottlePrice: 12.0,
      updatedAt: serverTimestamp(), updatedBy: UID.admin, updatedByName: 'Admin',
    });
  });
}

/**
 * Exact payload the app writes for a Refill+Cash+Delivery order.
 * Mirrors customer_order_screen.dart _placeOrder() + firestore_service.dart addOrder().
 *
 * Notable absences (intentional):
 *   isRewardRedemption — app never sets this field; rule checks "!= true" which
 *                        evaluates to true when the field is absent (null != true).
 *   updatedAt          — not written on order create; only on status advances.
 */
function validCustomerOrder(uid: string) {
  return {
    customerId:      uid,
    customerName:    'Test Customer',
    customerContact: '+639171234567',
    address:         '123 Test St, Makati',
    quantity:        2,
    amount:          70,          // 2 × kPriceRefill (35.0)
    orderCategory:   'Refill',
    type:            'Delivery',
    paymentMethod:   'Cash',
    paymentStatus:   'Unpaid',
    status:          'Pending',
    notes:           '',
    gallonIds:       ['gal-001', 'gal-002'],
    isHistorical:    false,       // appended by FirestoreService.addOrder()
    createdAt:       serverTimestamp(),  // appended by FirestoreService.addOrder()
  };
}

/** Exact payload for a New Gallon+Cash+Delivery order (inventory deducted separately). */
function validNewGallonOrder(uid: string) {
  return {
    customerId:       uid,
    customerName:     'Test Customer',
    customerContact:  '+639171234567',
    address:          '123 Test St, Makati',
    quantity:         1,
    amount:           250,        // 1 × kPriceNewGallon (250.0)
    orderCategory:    'New Gallon',
    type:             'Delivery',
    paymentMethod:    'Cash',
    paymentStatus:    'Unpaid',
    status:           'Pending',
    notes:            '',
    inventoryItemName: '5-Gallon Container',
    cashTendered:     250,        // required for Cash + Delivery (Exact amount)
    isHistorical:     false,
    createdAt:        serverTimestamp(),
  };
}

/** Exact payload for a Pickup order (address is the station placeholder). */
function validPickupOrder(uid: string) {
  return {
    ...validCustomerOrder(uid),
    type:    'Pickup',
    address: 'Pick-up — Station',
  };
}

// ══ users/{uid} ══════════════════════════════════════════════════════════════

describe('users/{uid}', () => {
  beforeEach(seed);

  it('allow: customer reads own doc', async () => {
    await assertSucceeds(getDoc(doc(asCust().firestore(), 'users', UID.cust)));
  });

  it('deny: customer reads other user doc', async () => {
    await assertFails(getDoc(doc(asCust().firestore(), 'users', UID.admin)));
  });

  it('allow: admin reads any user doc', async () => {
    await assertSucceeds(getDoc(doc(asAdmin().firestore(), 'users', UID.cust)));
  });

  it('deny: anonymous reads any user doc', async () => {
    await assertFails(getDoc(doc(anon().firestore(), 'users', UID.cust)));
  });

  it('allow: customer creates own doc with role=customer', async () => {
    const newUid = 'new-cust-uid';
    await env.withSecurityRulesDisabled(async (ctx) => {
      // Ensure no users doc yet — just the auth session exists
    });
    await assertSucceeds(
      setDoc(doc(env.authenticatedContext(newUid, {}).firestore(), 'users', newUid), {
        role: 'customer', email: 'new@test.com',
      }),
    );
  });

  it('deny: customer creates doc for another uid', async () => {
    await assertFails(
      setDoc(doc(asCust().firestore(), 'users', 'someone-else'), {
        role: 'customer', email: 'x@test.com',
      }),
    );
  });

  it('deny: customer creates doc with role=admin', async () => {
    await assertFails(
      setDoc(doc(asCust().firestore(), 'users', UID.cust), {
        role: 'admin', email: 'x@test.com',
      }),
    );
  });

  // H-1 regression: cannot self-activate
  it('H-1: deny: customer cannot set active:true on own doc', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'users', UID.cust), { role: 'customer', active: false }, { merge: true });
    });
    await assertFails(
      updateDoc(doc(env.authenticatedContext(UID.cust, {}).firestore(), 'users', UID.cust), { active: true }),
    );
  });

  it('H-1: deny: deactivated staff cannot self-update anything', async () => {
    await assertFails(
      updateDoc(doc(asDeactStaff().firestore(), 'users', UID.deactStaff), { name: 'new name' }),
    );
  });

  it('H-1: deny: customer cannot change role', async () => {
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'users', UID.cust), { role: 'staff' }),
    );
  });

  it('H-1: deny: customer cannot change verified', async () => {
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'users', UID.cust), { verified: true }),
    );
  });

  it('allow: customer updates own non-blocked field', async () => {
    await assertSucceeds(
      updateDoc(doc(asCust().firestore(), 'users', UID.cust), { name: 'New Name' }),
    );
  });

  // L-3: email format
  it('L-3: deny: customer sets email without @', async () => {
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'users', UID.cust), { email: 'notanemail' }),
    );
  });

  it('L-3: allow: customer sets valid email', async () => {
    await assertSucceeds(
      updateDoc(doc(asCust().firestore(), 'users', UID.cust), { email: 'me@example.com' }),
    );
  });

  // L-3: contact length
  it('L-3: deny: customer sets contact longer than 15 chars', async () => {
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'users', UID.cust), { contact: '+6391712345671234' }),
    );
  });

  it('allow: admin updates non-privileged user fields', async () => {
    await assertSucceeds(
      updateDoc(doc(asAdmin().firestore(), 'users', UID.cust), { name: 'Updated Customer' }),
    );
  });

  it('[admin-security] deny direct role, active, staff-role and session changes', async () => {
    const ref = doc(asAdmin().firestore(), 'users', UID.staff);
    await assertFails(updateDoc(ref, { role: 'admin' }));
    await assertFails(updateDoc(ref, { active: false }));
    await assertFails(updateDoc(ref, { staffRole: 'Staff (all)' }));
    await assertFails(updateDoc(ref, { activeSessionId: 'revoked-direct' }));
  });

  it('deny: staff cannot delete user', async () => {
    await assertFails(deleteDoc(doc(asStaff().firestore(), 'users', UID.cust)));
  });

  it('deny: admin hard-deletes a user (accounts are archived via archiveItem)', async () => {
    await assertFails(deleteDoc(doc(asAdmin().firestore(), 'users', UID.cust)));
  });
});

// ══ customers/{customerId} ═══════════════════════════════════════════════════

describe('customers/{customerId}', () => {
  beforeEach(seed);

  it('allow: customer reads own doc', async () => {
    await assertSucceeds(getDoc(doc(asCust().firestore(), 'customers', UID.cust)));
  });

  it('deny: customer reads other customer doc', async () => {
    await assertFails(getDoc(doc(asCust().firestore(), 'customers', UID.cust2)));
  });

  it('allow: admin reads any customer doc', async () => {
    await assertSucceeds(getDoc(doc(asAdmin().firestore(), 'customers', UID.cust)));
  });

  it('allow: staff reads any customer doc', async () => {
    await assertSucceeds(getDoc(doc(asStaff().firestore(), 'customers', UID.cust)));
  });

  it('deny: anonymous reads customer doc', async () => {
    await assertFails(getDoc(doc(anon().firestore(), 'customers', UID.cust)));
  });

  // H-3 regression: cannot self-promote type
  it('H-3: deny: customer cannot change type field', async () => {
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'customers', UID.cust), { type: 'VIP' }),
    );
  });

  it('H-3: deny: customer cannot change createdAt', async () => {
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'customers', UID.cust), { createdAt: serverTimestamp() }),
    );
  });

  it('deny: customer cannot change verified', async () => {
    // Seed has verified:true; setting it to false is a real diff change that must be blocked.
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'customers', UID.cust), { verified: false }),
    );
  });

  it('deny: customer cannot increase points', async () => {
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'customers', UID.cust), { points: 9999 }),
    );
  });

  it('deny: customer cannot set mustChangePassword:true', async () => {
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'customers', UID.cust), { mustChangePassword: true }),
    );
  });

  it('allow: customer clears mustChangePassword', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'customers', UID.cust), { mustChangePassword: true }, { merge: true });
    });
    await assertSucceeds(
      updateDoc(doc(asCust().firestore(), 'customers', UID.cust), { mustChangePassword: false }),
    );
  });

  // L-3: contact format
  it('L-3: deny: customer sets contact >15 chars', async () => {
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'customers', UID.cust), { contact: '+6391712345678901' }),
    );
  });

  // Profile update — exact path that customer_order_screen saves delivery address
  it('allow: customer updates own address (exact place-order follow-up write)', async () => {
    await assertSucceeds(
      updateDoc(doc(asCust().firestore(), 'customers', UID.cust), { address: '456 New St, Manila' }),
    );
  });

  // points guard: line 91-93 only runs when 'points' is in affectedKeys().
  // An address update never touches points, so resource.data.get('points',0) is never reached.
  it('allow: customer updates address when customer doc has no points field', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'customers', UID.cust), {
        fullName: 'Test Customer', contact: '+639171234567',
        verified: true, type: 'Regular',
        termsAcceptedAt: Timestamp.now(), termsVersion: '1.0',
        // no 'points' field — simulates legacy or pre-rewards customer doc
      });
    });
    await assertSucceeds(
      updateDoc(doc(asCust().firestore(), 'customers', UID.cust), { address: '456 New St, Manila' }),
    );
  });

  it('allow: customer updates address exactly 200 chars', async () => {
    await assertSucceeds(
      updateDoc(doc(asCust().firestore(), 'customers', UID.cust), { address: 'A'.repeat(200) }),
    );
  });

  it('deny: customer updates address > 200 chars', async () => {
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'customers', UID.cust), { address: 'A'.repeat(201) }),
    );
  });

  it('allow: customer updates firstName exactly 50 chars', async () => {
    await assertSucceeds(
      updateDoc(doc(asCust().firestore(), 'customers', UID.cust), { firstName: 'A'.repeat(50) }),
    );
  });

  it('deny: customer updates firstName > 50 chars', async () => {
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'customers', UID.cust), { firstName: 'A'.repeat(51) }),
    );
  });

  it('allow: admin updates any customer field', async () => {
    await assertSucceeds(
      updateDoc(doc(asAdmin().firestore(), 'customers', UID.cust), { type: 'VIP', verified: true }),
    );
  });

  it('deny: deactivated staff cannot update customer', async () => {
    await assertFails(
      updateDoc(doc(asDeactStaff().firestore(), 'customers', UID.cust), { address: 'New Address' }),
    );
  });

  // Terms acceptance — exact payload from register_screen.dart (customers doc created at registration)
  it('allow: customer creates own customer doc with valid termsAcceptedAt', async () => {
    const newUid = 'new-reg-uid';
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'users', newUid), { role: 'customer' });
    });
    await assertSucceeds(
      setDoc(doc(env.authenticatedContext(newUid, {}).firestore(), 'customers', newUid), {
        fullName: 'New User', contact: '+639181234567', address: '1 Test St',
        landmark: 'Beside the green gate',
        termsAcceptedAt: serverTimestamp(), termsVersion: '1.0',
      }),
    );
  });

  it('allow: new self-registration defers address to onboarding', async () => {
    const newUid = 'new-reg-no-address';
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'users', newUid), { role: 'customer' });
    });
    await assertSucceeds(
      setDoc(doc(env.authenticatedContext(newUid, {}).firestore(), 'customers', newUid), {
        fullName: 'New User', contact: '+639181234567', onboardingComplete: false,
        termsAcceptedAt: serverTimestamp(), termsVersion: '1.0',
      }),
    );
  });

  it('deny: completed self-registration without a complete address', async () => {
    const newUid = 'new-reg-complete-no-address';
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'users', newUid), { role: 'customer' });
    });
    await assertFails(
      setDoc(doc(env.authenticatedContext(newUid, {}).firestore(), 'customers', newUid), {
        fullName: 'New User', contact: '+639181234567', onboardingComplete: true,
        termsAcceptedAt: serverTimestamp(), termsVersion: '1.0',
      }),
    );
  });

  it('deny: customer completes onboarding before saving an address', async () => {
    const newUid = 'new-reg-bypass-onboarding';
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'users', newUid), { role: 'customer' });
      await setDoc(doc(ctx.firestore(), 'customers', newUid), {
        fullName: 'New User', contact: '+639181234567', onboardingComplete: false,
        termsAcceptedAt: Timestamp.now(), termsVersion: '1.0',
      });
    });
    await assertFails(
      updateDoc(
        doc(env.authenticatedContext(newUid, {}).firestore(), 'customers', newUid),
        { onboardingComplete: true },
      ),
    );
  });

  it('deny: customer creates customer doc without termsAcceptedAt', async () => {
    const newUid = 'new-reg-uid2';
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'users', newUid), { role: 'customer' });
    });
    await assertFails(
      setDoc(doc(env.authenticatedContext(newUid, {}).firestore(), 'customers', newUid), {
        fullName: 'New User', contact: '+639181234567', address: '1 Test St', termsVersion: '1.0',
        // termsAcceptedAt absent — must fail
      }),
    );
  });

  it('deny: customer creates customer doc with stale termsAcceptedAt (>5 min old)', async () => {
    const newUid = 'new-reg-uid3';
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'users', newUid), { role: 'customer' });
    });
    const stale = Timestamp.fromMillis(Date.now() - 10 * 60 * 1000); // 10 min ago
    await assertFails(
      setDoc(doc(env.authenticatedContext(newUid, {}).firestore(), 'customers', newUid), {
        fullName: 'New User', contact: '+639181234567', address: '1 Test St',
        termsAcceptedAt: stale, termsVersion: '1.0',
      }),
    );
  });
});

// ══ customers/{id}/pointsLog/{entry} ══════════════════════════════════════════

describe('customers/{id}/pointsLog/{entry}', () => {
  beforeEach(seed);

  it('allow: customer reads own pointsLog', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'customers', UID.cust, 'pointsLog', 'e1'), { type: 'earned', points: 10 });
    });
    await assertSucceeds(
      getDoc(doc(asCust().firestore(), 'customers', UID.cust, 'pointsLog', 'e1')),
    );
  });

  it('deny: customer reads other customer pointsLog', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'customers', UID.cust2, 'pointsLog', 'e1'), { type: 'earned', points: 10 });
    });
    await assertFails(
      getDoc(doc(asCust().firestore(), 'customers', UID.cust2, 'pointsLog', 'e1')),
    );
  });

  // C-1 regression: customer may no longer write pointsLog
  it('C-1: deny: customer cannot create own pointsLog entry', async () => {
    await assertFails(
      addDoc(collection(asCust().firestore(), 'customers', UID.cust, 'pointsLog'), {
        type: 'redeemed', points: -350,
      }),
    );
  });

  it('allow: admin creates pointsLog entry', async () => {
    await assertSucceeds(
      addDoc(collection(asAdmin().firestore(), 'customers', UID.cust, 'pointsLog'), {
        type: 'earned', points: 10,
      }),
    );
  });
});

// ══ orders/{orderId} ══════════════════════════════════════════════════════════

describe('orders/{orderId}', () => {
  beforeEach(seed);

  async function seedOrder(id: string, overrides: Record<string, unknown> = {}) {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'orders', id), {
        customerId: UID.cust, status: 'Pending', isHistorical: false,
        paymentStatus: 'Unpaid', quantity: 1, amount: 60,
        ...overrides,
      });
    });
  }

  it('allow: customer reads own order', async () => {
    await seedOrder('ord1');
    await assertSucceeds(getDoc(doc(asCust().firestore(), 'orders', 'ord1')));
  });

  it('deny: customer reads other customer order', async () => {
    await seedOrder('ord1', { customerId: UID.cust2 });
    await assertFails(getDoc(doc(asCust().firestore(), 'orders', 'ord1')));
  });

  it('allow: staff reads any order', async () => {
    await seedOrder('ord1');
    await assertSucceeds(getDoc(doc(asStaff().firestore(), 'orders', 'ord1')));
  });

  it('deny: anonymous reads order', async () => {
    await seedOrder('ord1');
    await assertFails(getDoc(doc(anon().firestore(), 'orders', 'ord1')));
  });

  // Valid customer order creation — exact app payloads
  // Refill orders are created only by the placeRefillOrder Cloud Function.
  it('deny: customer creates Refill+Cash+Delivery order directly (placeRefillOrder only)', async () => {
    await assertFails(
      addDoc(collection(asCust().firestore(), 'orders'), validCustomerOrder(UID.cust)),
    );
  });

  it('allow: customer creates New Gallon+Cash+Delivery order (exact app payload)', async () => {
    await assertSucceeds(
      addDoc(collection(asCust().firestore(), 'orders'), validNewGallonOrder(UID.cust)),
    );
  });

  it('allow: customer creates Pickup+Cash order (address = station placeholder)', async () => {
    await assertSucceeds(
      addDoc(collection(asCust().firestore(), 'orders'), {
        ...validNewGallonOrder(UID.cust), type: 'Pickup', address: 'Pick-up — Station',
      }),
    );
  });

  it('deny: customer creates GCash+Refill+Delivery order directly (placeRefillOrder only)', async () => {
    await assertFails(
      addDoc(collection(asCust().firestore(), 'orders'), {
        ...validCustomerOrder(UID.cust),
        paymentMethod: 'GCash',
        gcashRefNumber: 'GCX-99887766',
      }),
    );
  });

  // H-4 regression: quantity bound
  it('H-4: deny: customer creates order with quantity=51', async () => {
    await assertFails(
      addDoc(collection(asCust().firestore(), 'orders'), {
        ...validCustomerOrder(UID.cust), quantity: 51,
      }),
    );
  });

  it('H-4: deny: customer creates order with quantity=0', async () => {
    await assertFails(
      addDoc(collection(asCust().firestore(), 'orders'), {
        ...validCustomerOrder(UID.cust), quantity: 0,
      }),
    );
  });

  it('H-4: deny: customer creates order with negative amount', async () => {
    await assertFails(
      addDoc(collection(asCust().firestore(), 'orders'), {
        ...validCustomerOrder(UID.cust), amount: -1,
      }),
    );
  });

  it('H-4: deny: customer creates order with amount > 100000', async () => {
    await assertFails(
      addDoc(collection(asCust().firestore(), 'orders'), {
        ...validCustomerOrder(UID.cust), amount: 100001,
      }),
    );
  });

  it('H-4: deny: customer creates order with address > 200 chars', async () => {
    await assertFails(
      addDoc(collection(asCust().firestore(), 'orders'), {
        ...validCustomerOrder(UID.cust), address: 'A'.repeat(201),
      }),
    );
  });

  it('H-4: allow: customer creates order with address exactly 200 chars', async () => {
    await assertSucceeds(
      addDoc(collection(asCust().firestore(), 'orders'), {
        ...validNewGallonOrder(UID.cust), address: 'A'.repeat(200),
      }),
    );
  });

  it('H-4: deny: customer creates order with customerName > 50 chars', async () => {
    await assertFails(
      addDoc(collection(asCust().firestore(), 'orders'), {
        ...validCustomerOrder(UID.cust), customerName: 'A'.repeat(51),
      }),
    );
  });

  it('H-4: allow: customer creates order with customerName exactly 50 chars', async () => {
    await assertSucceeds(
      addDoc(collection(asCust().firestore(), 'orders'), {
        ...validNewGallonOrder(UID.cust), customerName: 'A'.repeat(50),
      }),
    );
  });

  // C-1 regression: reward bypass blocked
  it('C-1: deny: customer creates order with paymentStatus=Paid', async () => {
    await assertFails(
      addDoc(collection(asCust().firestore(), 'orders'), {
        ...validCustomerOrder(UID.cust), paymentStatus: 'Paid',
      }),
    );
  });

  it('C-1: deny: customer creates order with isRewardRedemption=true', async () => {
    await assertFails(
      addDoc(collection(asCust().firestore(), 'orders'), {
        ...validCustomerOrder(UID.cust), isRewardRedemption: true,
      }),
    );
  });

  it('deny: customer creates order for another customer', async () => {
    await assertFails(
      addDoc(collection(asCust().firestore(), 'orders'), {
        ...validCustomerOrder(UID.cust2), customerId: UID.cust2,
      }),
    );
  });

  it('deny: customer creates order with status=Delivered', async () => {
    await assertFails(
      addDoc(collection(asCust().firestore(), 'orders'), {
        ...validCustomerOrder(UID.cust), status: 'Delivered',
      }),
    );
  });

  // GCash must carry reference number
  it('deny: customer creates GCash order without gcashRefNumber', async () => {
    await assertFails(
      addDoc(collection(asCust().firestore(), 'orders'), {
        ...validCustomerOrder(UID.cust), paymentMethod: 'GCash',
      }),
    );
  });

  it('allow: customer creates GCash order with gcashRefNumber', async () => {
    await assertSucceeds(
      addDoc(collection(asCust().firestore(), 'orders'), (() => {
        const { cashTendered: _c, ...o } = validNewGallonOrder(UID.cust);
        return { ...o, paymentMethod: 'GCash', gcashRefNumber: 'GCX12345', amountSent: 250 };
      })()),
    );
  });

  // ── Cash + Delivery: "How much will you pay with" is required ───────────
  describe('cash tendered — required for Cash + Delivery', () => {
    const base = () => {
      const o: Record<string, unknown> = { ...validNewGallonOrder(UID.cust) };
      delete o['cashTendered'];
      return o;
    };
    const place = (extra: Record<string, unknown>) =>
      addDoc(collection(asCust().firestore(), 'orders'), { ...base(), ...extra });

    it('deny: Cash + Delivery without cashTendered', async () => {
      await assertFails(place({}));
    });
    it('allow: Cash + Delivery with the exact amount', async () => {
      await assertSucceeds(place({ cashTendered: 250 }));
    });
    it('allow: Cash + Delivery at total + change cap (₱500 for ₱100–999)', async () => {
      await assertSucceeds(place({ cashTendered: 750 }));
    });
    it('deny: Cash + Delivery above total + change cap', async () => {
      await assertFails(place({ cashTendered: 751 }));
    });
    it('deny: Cash + Delivery below the total', async () => {
      await assertFails(place({ cashTendered: 200 }));
    });
    it('deny: cashTendered not an integer / not a number', async () => {
      await assertFails(place({ cashTendered: 250.5 }));
      await assertFails(place({ cashTendered: '250' }));
    });
    it('allow: Cash + Pick-up without cashTendered', async () => {
      await assertSucceeds(place({ type: 'Pick-up', address: 'Pick-up — Station' }));
    });
    it('deny: GCash order carrying cashTendered', async () => {
      await assertFails(place({ paymentMethod: 'GCash', gcashRefNumber: '1234567890', cashTendered: 250, amountSent: 250 }));
    });
    it('allow: GCash + Delivery without cashTendered', async () => {
      await assertSucceeds(place({ paymentMethod: 'GCash', gcashRefNumber: '1234567890', amountSent: 250 }));
    });
  });

  // ── Server-side price check (config/pricing) ─────────────────────────────

  // Refill pricing is now enforced by placeRefillOrder (functions/test/refill.test.ts).
  it('pricing: deny: customer creates refill order directly even at the correct price', async () => {
    // seed() already seeds config/pricing with refillPrice=35.0
    await assertFails(
      addDoc(collection(asCust().firestore(), 'orders'), {
        ...validCustomerOrder(UID.cust), quantity: 3, amount: 105, // 3 × 35
        gallonIds: ['g1', 'g2', 'g3'],
      }),
    );
  });

  it('pricing: allow: customer creates new-gallon order with correct amount at custom price', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'config', 'pricing'), {
        refillPrice: 35.0, newGallonPrice: 300.0,
      });
    });
    await assertSucceeds(
      addDoc(collection(asCust().firestore(), 'orders'), {
        ...validNewGallonOrder(UID.cust), quantity: 2, amount: 600, // 2 × 300
        cashTendered: 600,
      }),
    );
  });

  it('pricing: deny: customer tampers refill order amount (too low)', async () => {
    await assertFails(
      addDoc(collection(asCust().firestore(), 'orders'), {
        ...validCustomerOrder(UID.cust), amount: 1,
      }),
    );
  });

  it('pricing: deny: customer tampers new-gallon order amount (inflated)', async () => {
    await assertFails(
      addDoc(collection(asCust().firestore(), 'orders'), {
        ...validNewGallonOrder(UID.cust), amount: 99999,
      }),
    );
  });

  it('pricing: deny: customer creates order with unknown orderCategory', async () => {
    // amount=250 matches the else-branch of officialUnitPrice — deny is from category allowlist
    await assertFails(
      addDoc(collection(asCust().firestore(), 'orders'), {
        ...validNewGallonOrder(UID.cust),
        orderCategory: 'FreeWater',
        amount: 250,
      }),
    );
  });

  it('pricing: allow: staff creates order with any amount (no price check on staff path)', async () => {
    await assertSucceeds(
      addDoc(collection(asStaff().firestore(), 'orders'), {
        ...validCustomerOrder(UID.cust),
        isHistorical: false,
        amount: 9999, // staff path has no price check
      }),
    );
  });

  // Customer cancel
  it('allow: customer cancels own pending order', async () => {
    await seedOrder('ord1');
    await assertSucceeds(
      updateDoc(doc(asCust().firestore(), 'orders', 'ord1'), {
        status: 'Cancelled', cancelledBy: UID.cust, cancelledByRole: 'customer',
        cancelReason: 'Changed mind', cancelledAt: serverTimestamp(),
        updatedAt: serverTimestamp(),
      }),
    );
  });

  // Exact payload cancelOrderByCustomer writes after the statusHistory fix
  it('allow: customer cancels own pending order (with statusHistory.Cancelled)', async () => {
    await seedOrder('ord1');
    await assertSucceeds(
      updateDoc(doc(asCust().firestore(), 'orders', 'ord1'), {
        status: 'Cancelled', cancelledBy: UID.cust, cancelledByRole: 'customer',
        cancelReason: 'Changed mind', cancelledAt: serverTimestamp(),
        updatedAt: serverTimestamp(),
        'statusHistory.Cancelled': serverTimestamp(),
      }),
    );
  });

  it('deny: customer cannot update order to Delivered', async () => {
    await seedOrder('ord1');
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'orders', 'ord1'), { status: 'Delivered' }),
    );
  });

  // Staff order-status advances — each mirrors the exact Firestore write from FirestoreService
  it('allow: staff accepts order (Pending → Confirmed)', async () => {
    await seedOrder('ord1');
    await assertSucceeds(
      updateDoc(doc(asStaff().firestore(), 'orders', 'ord1'), {
        status: 'Confirmed', updatedAt: serverTimestamp(),
      }),
    );
  });

  it('allow: staff marks order In Transit', async () => {
    await seedOrder('ord1', { status: 'Confirmed' });
    await assertSucceeds(
      updateDoc(doc(asStaff().firestore(), 'orders', 'ord1'), {
        status: 'In Transit', updatedAt: serverTimestamp(),
      }),
    );
  });

  it('deny: staff directly delivers and marks Paid (trusted callable only)', async () => {
    await seedOrder('ord1', { status: 'In Transit' });
    await assertFails(
      updateDoc(doc(asStaff().firestore(), 'orders', 'ord1'), {
        status: 'Delivered', paymentStatus: 'Paid',
        deliveredAt: serverTimestamp(), updatedAt: serverTimestamp(),
        deliveredBy: UID.staff, deliveredByName: 'Staff Member',
      }),
    );
  });

  it('deny: staff directly delivers with payment pending (trusted callable only)', async () => {
    await seedOrder('ord1', { status: 'In Transit' });
    await assertFails(
      updateDoc(doc(asStaff().firestore(), 'orders', 'ord1'), {
        status: 'Delivered', paymentStatus: 'Unpaid',
        deliveredAt: serverTimestamp(), updatedAt: serverTimestamp(),
        deliveredBy: UID.staff, deliveredByName: 'Staff Member',
      }),
    );
  });

  // Exact payload FirestoreService.updateOrderStatus() writes (mixed String+FieldPath map)
  it('deny: legacy updateOrderStatus payload cannot advance to Delivered', async () => {
    await seedOrder('ord1', { status: 'In Transit' });
    await assertFails(
      updateDoc(doc(asStaff().firestore(), 'orders', 'ord1'), {
        status: 'Delivered', updatedAt: serverTimestamp(),
        'statusHistory.Delivered':     serverTimestamp(),
        'statusHistory.Delivered_by':  'Staff Member',
      }),
    );
  });

  // Exact order-doc update from completeDeliveryAndPay batch
  it('deny: legacy completeDeliveryAndPay payload cannot advance to Delivered', async () => {
    await seedOrder('ord1', { status: 'In Transit' });
    await assertFails(
      updateDoc(doc(asStaff().firestore(), 'orders', 'ord1'), {
        status: 'Delivered', paymentStatus: 'Paid',
        paidBy: UID.staff, paidByName: 'Staff Member',
        paidAt: serverTimestamp(), updatedAt: serverTimestamp(),
      }),
    );
  });

  // Exact statusHistory write from completeDeliveryAndPay / completeDeliveryPaymentPending
  it('allow: staff writes statusHistory after status update (separate write)', async () => {
    await seedOrder('ord1', { status: 'Delivered' });
    await assertSucceeds(
      updateDoc(doc(asStaff().firestore(), 'orders', 'ord1'), {
        'statusHistory.Delivered':    serverTimestamp(),
        'statusHistory.Delivered_by': 'Staff Member',
      }),
    );
  });

  it('allow: staff cancels In Transit order', async () => {
    await seedOrder('ord1', { status: 'In Transit' });
    await assertSucceeds(
      updateDoc(doc(asStaff().firestore(), 'orders', 'ord1'), {
        status: 'Cancelled', cancelledBy: UID.staff, cancelledByRole: 'staff',
        cancelReason: 'Customer unreachable', cancelledAt: serverTimestamp(),
        updatedAt: serverTimestamp(),
      }),
    );
  });

  it('allow: staff cancels In Transit order when inventory doc is missing total/damaged', async () => {
    // Inventory doc seeded WITHOUT total/damaged fields (legacy doc) — rules must not throw.
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'inventory', 'inv-legacy'), {
        name: '5-Gallon Container', available: 9, outInUse: 5,
        // intentionally omit: total, damaged, reorderLevel
      });
      await setDoc(doc(ctx.firestore(), 'orders', 'ord-transit'), {
        customerId: UID.cust, status: 'In Transit', isHistorical: false,
        paymentStatus: 'Unpaid', quantity: 1, amount: 250,
        orderCategory: 'New Gallon', inventoryItemName: '5-Gallon Container',
      });
    });
    await assertSucceeds(
      updateDoc(doc(asStaff().firestore(), 'orders', 'ord-transit'), {
        status: 'Cancelled', cancelledBy: UID.staff, cancelledByRole: 'staff',
        cancelReason: 'Customer unreachable', cancelledAt: serverTimestamp(),
        updatedAt: serverTimestamp(),
      }),
    );
  });

  it('deny: customer cannot update order status', async () => {
    await seedOrder('ord1');
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'orders', 'ord1'), { status: 'Confirmed' }),
    );
  });

  it('deny: customer deletes order', async () => {
    await seedOrder('ord1');
    await assertFails(deleteDoc(doc(asCust().firestore(), 'orders', 'ord1')));
  });

  it('allow: admin creates historical order', async () => {
    await assertSucceeds(
      addDoc(collection(asAdmin().firestore(), 'orders'), {
        customerId: UID.cust, status: 'Delivered', isHistorical: true,
        paymentStatus: 'Paid', quantity: 1, amount: 60,
      }),
    );
  });

  it('deny: staff creates historical order', async () => {
    await assertFails(
      addDoc(collection(asStaff().firestore(), 'orders'), {
        customerId: UID.cust, status: 'Delivered', isHistorical: true,
        paymentStatus: 'Paid', quantity: 1, amount: 60,
      }),
    );
  });

  // ── GCash payment verification ──────────────────────────────────────────────

  // Exact payload FirestoreService.updateOrderPayment() writes when a staff
  // member marks a GCash order as Paid (isAdminOrStaff() covers any field set).
  it('allow: staff verifies GCash payment (exact updateOrderPayment payload)', async () => {
    await seedOrder('ord-gcash', {
      status: 'Delivered', paymentMethod: 'GCash', paymentStatus: 'Unpaid',
    });
    await assertSucceeds(
      updateDoc(doc(asStaff().firestore(), 'orders', 'ord-gcash'), {
        paymentStatus:  'Paid',
        paymentMethod:  'GCash',
        gcashRefNumber: '12345678901',
        paidBy:         UID.staff,
        paidByName:     'Staff Member',
        paidAt:         serverTimestamp(),
        updatedAt:      serverTimestamp(),
      }),
    );
  });

  // Customer update rule: hasOnly([cancel fields]) — paymentStatus not in list.
  it('deny: customer sets paymentStatus on own delivered order', async () => {
    await seedOrder('ord1', {
      customerId: UID.cust, status: 'Delivered', paymentStatus: 'Unpaid',
    });
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'orders', 'ord1'), {
        paymentStatus: 'Paid', updatedAt: serverTimestamp(),
      }),
    );
  });

  // Customer update rule: gcashRefNumber not in the allowed cancel-field list.
  it('deny: customer sets gcashRefNumber on own pending order', async () => {
    await seedOrder('ord1', { customerId: UID.cust, status: 'Pending' });
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'orders', 'ord1'), {
        gcashRefNumber: '12345678901',
      }),
    );
  });

  // Duplicate-ref query rules — scoping for findOrderByGcashRef
  it('deny: customer queries orders by gcashRefNumber without customerId filter', async () => {
    await seedOrder('ord-gcash2', {
      customerId: UID.cust, paymentMethod: 'GCash', gcashRefNumber: '11122233344',
    });
    await assertFails(
      getDocs(query(
        collection(asCust().firestore(), 'orders'),
        where('gcashRefNumber', '==', '11122233344'),
      )),
    );
  });

  it('allow: customer queries own orders by gcashRefNumber (customerId == uid)', async () => {
    await seedOrder('ord-gcash3', {
      customerId: UID.cust, paymentMethod: 'GCash', gcashRefNumber: '55566677788',
    });
    await assertSucceeds(
      getDocs(query(
        collection(asCust().firestore(), 'orders'),
        where('customerId',      '==', UID.cust),
        where('gcashRefNumber',  '==', '55566677788'),
      )),
    );
  });

  it('allow: staff queries all orders by gcashRefNumber (global dup-ref check)', async () => {
    await seedOrder('ord-gcash4', {
      customerId: UID.cust, paymentMethod: 'GCash', gcashRefNumber: '99988877766',
    });
    await assertSucceeds(
      getDocs(query(
        collection(asStaff().firestore(), 'orders'),
        where('gcashRefNumber', '==', '99988877766'),
      )),
    );
  });

  // ── customerConfirmedAt ───────────────────────────────────────────────────
  it('allow: customer confirms receipt of own Delivered order', async () => {
    await seedOrder('ord-confirm1', { customerId: UID.cust, status: 'Delivered' });
    await assertSucceeds(
      updateDoc(doc(asCust().firestore(), 'orders', 'ord-confirm1'), {
        customerConfirmedAt: serverTimestamp(),
        updatedAt:           serverTimestamp(),
      }),
    );
  });

  it('allow: customer confirms receipt of own Picked Up order', async () => {
    await seedOrder('ord-confirm2', { customerId: UID.cust, status: 'Picked Up' });
    await assertSucceeds(
      updateDoc(doc(asCust().firestore(), 'orders', 'ord-confirm2'), {
        customerConfirmedAt: serverTimestamp(),
        updatedAt:           serverTimestamp(),
      }),
    );
  });

  it('deny: customer cannot confirm already-confirmed order', async () => {
    await seedOrder('ord-confirm3', {
      customerId: UID.cust, status: 'Delivered', customerConfirmedAt: new Date(),
    });
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'orders', 'ord-confirm3'), {
        customerConfirmedAt: serverTimestamp(),
        updatedAt:           serverTimestamp(),
      }),
    );
  });

  it('deny: customer cannot confirm another customer\'s Delivered order', async () => {
    await seedOrder('ord-confirm4', { customerId: UID.staff, status: 'Delivered' });
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'orders', 'ord-confirm4'), {
        customerConfirmedAt: serverTimestamp(),
        updatedAt:           serverTimestamp(),
      }),
    );
  });

  it('deny: customer cannot confirm a Pending order', async () => {
    await seedOrder('ord-confirm5', { customerId: UID.cust, status: 'Pending' });
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'orders', 'ord-confirm5'), {
        customerConfirmedAt: serverTimestamp(),
        updatedAt:           serverTimestamp(),
      }),
    );
  });

  it('deny: customer cannot add extra fields alongside customerConfirmedAt', async () => {
    await seedOrder('ord-confirm6', { customerId: UID.cust, status: 'Delivered' });
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'orders', 'ord-confirm6'), {
        customerConfirmedAt: serverTimestamp(),
        updatedAt:           serverTimestamp(),
        status:              'Completed',
      }),
    );
  });

  it('race: concurrent trigger metadata does not prevent a valid confirmation', async () => {
    await seedOrder('ord-confirm-race', {
      customerId: UID.cust, status: 'Delivered', updatedAt: new Date(),
    });
    const customerWrite = updateDoc(
      doc(asCust().firestore(), 'orders', 'ord-confirm-race'),
      { customerConfirmedAt: serverTimestamp(), updatedAt: serverTimestamp() },
    );
    const triggerWrite = env.withSecurityRulesDisabled(async (ctx) =>
      updateDoc(doc(ctx.firestore(), 'orders', 'ord-confirm-race'), {
        triggerObservedAt: serverTimestamp(),
      }));
    await Promise.all([customerWrite, triggerWrite]);
    const snap = await getDoc(doc(asCust().firestore(), 'orders', 'ord-confirm-race'));
    if (snap.data()?.['customerConfirmedAt'] == null ||
        snap.data()?.['triggerObservedAt'] == null) {
      throw new Error('Concurrent writes were not both preserved.');
    }
  });

  it('race: duplicate direct confirmations commit once and retain the success', async () => {
    await seedOrder('ord-confirm-double', {
      customerId: UID.cust, status: 'Delivered',
    });
    const ref = doc(asCust().firestore(), 'orders', 'ord-confirm-double');
    const confirm = () => updateDoc(ref, {
      customerConfirmedAt: serverTimestamp(), updatedAt: serverTimestamp(),
    });
    const results = await Promise.allSettled([confirm(), confirm()]);
    const fulfilled = results.filter((result) => result.status === 'fulfilled');
    const rejected = results.filter((result) => result.status === 'rejected');
    if (fulfilled.length !== 1 || rejected.length !== 1) {
      throw new Error(`Expected one commit and one rules rejection; got ${fulfilled.length}/${rejected.length}.`);
    }
    const snap = await getDoc(ref);
    if (snap.data()?.['customerConfirmedAt'] == null) {
      throw new Error('The successful primary confirmation was lost.');
    }
  });

  it('race: a failed follow-up write does not roll back primary confirmation', async () => {
    await seedOrder('ord-confirm-follow-up', {
      customerId: UID.cust, status: 'Delivered',
    });
    const ref = doc(asCust().firestore(), 'orders', 'ord-confirm-follow-up');
    await assertSucceeds(updateDoc(ref, {
      customerConfirmedAt: serverTimestamp(), updatedAt: serverTimestamp(),
    }));
    await assertFails(updateDoc(ref, {
      customerConfirmedAt: serverTimestamp(), updatedAt: serverTimestamp(),
    }));
    const snap = await getDoc(ref);
    if (snap.data()?.['customerConfirmedAt'] == null) {
      throw new Error('Primary confirmation did not remain committed.');
    }
  });

  it('deny: stale customer session cannot confirm receipt', async () => {
    await seedOrder('ord-confirm-stale', {
      customerId: UID.cust, status: 'Delivered',
    });
    await env.withSecurityRulesDisabled(async (ctx) => {
      await updateDoc(doc(ctx.firestore(), 'users', UID.cust), {
        activeSessionId: 'current-session',
      });
    });
    await assertFails(updateDoc(
      doc(asCust().firestore(), 'orders', 'ord-confirm-stale'),
      {
        sessionId: 'stale-session',
        customerConfirmedAt: serverTimestamp(),
        updatedAt: serverTimestamp(),
      },
    ));
  });

  it('realtime: listener observes confirmation while the order remains readable for History', async () => {
    await seedOrder('ord-confirm-listener', {
      customerId: UID.cust, status: 'Delivered',
    });
    const db = asCust().firestore();
    const ref = doc(db, 'orders', 'ord-confirm-listener');
    let unsubscribe = () => {};
    const observed = new Promise<void>((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error('Listener did not observe confirmation.')), 3000);
      unsubscribe = onSnapshot(ref, (snap) => {
        if (snap.data()?.['customerConfirmedAt'] != null) {
          clearTimeout(timer);
          resolve();
        }
      }, reject);
    });
    await assertSucceeds(updateDoc(ref, {
      customerConfirmedAt: serverTimestamp(), updatedAt: serverTimestamp(),
    }));
    await observed;
    unsubscribe();
    const historySnap = await getDoc(ref);
    if (historySnap.data()?.['status'] !== 'Delivered') {
      throw new Error('Confirmed delivered order was not available to History.');
    }
  });
});

// ══ inventory/{itemId} ═══════════════════════════════════════════════════════
// Mirrors deductInventoryAndAddOrder (New Gallon) and cancelOrder (restore).

describe('inventory/{itemId}', () => {
  beforeEach(seed);

  async function seedInventory(id = 'inv1', available = 10, outInUse = 5) {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'inventory', id), {
        name: '5-Gallon Container', available, outInUse,
      });
    });
  }

  it('allow: customer reads inventory (stock check)', async () => {
    await seedInventory();
    await assertSucceeds(getDoc(doc(asCust().firestore(), 'inventory', 'inv1')));
  });

  // Exact deduct path from deductInventoryAndAddOrder — available↓, outInUse↑, zero-sum
  it('allow: customer deducts inventory for New Gallon order (exact tx payload)', async () => {
    await seedInventory('inv1', 10, 5);
    await assertSucceeds(
      updateDoc(doc(asCust().firestore(), 'inventory', 'inv1'), {
        available: 9, outInUse: 6, updatedAt: serverTimestamp(),
      }),
    );
  });

  it('deny: customer deducts more than conservation allows (amount mismatch)', async () => {
    await seedInventory('inv1', 10, 5);
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'inventory', 'inv1'), {
        available: 8, outInUse: 6, updatedAt: serverTimestamp(), // took 2 but only +1 outInUse
      }),
    );
  });

  it('deny: customer deducts to negative available', async () => {
    await seedInventory('inv1', 0, 5);
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'inventory', 'inv1'), {
        available: -1, outInUse: 6, updatedAt: serverTimestamp(),
      }),
    );
  });

  it('deny: customer deducts with extra fields', async () => {
    await seedInventory('inv1', 10, 5);
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'inventory', 'inv1'), {
        available: 9, outInUse: 6, updatedAt: serverTimestamp(), name: 'Changed',
      }),
    );
  });

  // Inventory restore on customer cancel — must be a batch with the order cancel
  it('allow: customer restores inventory on cancel (batch with order cancel)', async () => {
    await seedInventory('inv1', 9, 6);
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'orders', 'ord1'), {
        customerId: UID.cust, status: 'Pending', quantity: 1,
        isHistorical: false, paymentStatus: 'Unpaid',
      });
    });
    const custDb = asCust().firestore();
    const b = writeBatch(custDb);
    b.update(doc(custDb, 'orders', 'ord1'), {
      status: 'Cancelled', cancelledBy: UID.cust, cancelledByRole: 'customer',
      cancelReason: 'Changed mind', cancelledAt: serverTimestamp(), updatedAt: serverTimestamp(),
    });
    b.update(doc(custDb, 'inventory', 'inv1'), {
      available: 10, outInUse: 5, updatedAt: serverTimestamp(), cancelOrderId: 'ord1',
    });
    await assertSucceeds(b.commit());
  });

  // Exact batch payload after the statusHistory fix (order update includes statusHistory.Cancelled)
  it('allow: customer cancels New Gallon order with inventory restore (with statusHistory)', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await setDoc(doc(db, 'orders', 'ord-ng'), {
        customerId: UID.cust, status: 'Pending', isHistorical: false,
        paymentStatus: 'Unpaid', quantity: 1, amount: 250,
        orderCategory: 'New Gallon',
      });
      await setDoc(doc(db, 'inventory', 'inv-ng'), {
        available: 9, outInUse: 5, name: '5-Gallon Container',
      });
    });
    const custDb = asCust().firestore();
    const b = writeBatch(custDb);
    b.update(doc(custDb, 'orders', 'ord-ng'), {
      status: 'Cancelled', cancelledBy: UID.cust, cancelledByRole: 'customer',
      cancelReason: 'Changed mind', cancelledAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
      'statusHistory.Cancelled': serverTimestamp(),
    });
    b.update(doc(custDb, 'inventory', 'inv-ng'), {
      available: 10, outInUse: 4, updatedAt: serverTimestamp(), cancelOrderId: 'ord-ng',
    });
    await assertSucceeds(b.commit());
  });

  it('deny: customer restores inventory without matching order cancel in batch', async () => {
    await seedInventory('inv1', 9, 6);
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'orders', 'ord1'), {
        customerId: UID.cust, status: 'Pending', quantity: 1,
        isHistorical: false, paymentStatus: 'Unpaid',
      });
    });
    // Inventory restore alone (no order cancel in same batch) — getAfter still sees Pending
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'inventory', 'inv1'), {
        available: 10, outInUse: 5, updatedAt: serverTimestamp(), cancelOrderId: 'ord1',
      }),
    );
  });

  it('deny: customer creates inventory document', async () => {
    await assertFails(
      setDoc(doc(asCust().firestore(), 'inventory', 'inv-new'), {
        name: 'Fake Item', available: 999, outInUse: 0,
      }),
    );
  });

  it('allow: staff creates inventory document', async () => {
    await assertSucceeds(
      setDoc(doc(asStaff().firestore(), 'inventory', 'inv-new'), {
        name: '5-Gallon Container',
        total: 60, available: 50, outInUse: 5, damaged: 0, reorderLevel: 10,
      }),
    );
  });

  it('allow: staff creates inventory with total=500 (boundary)', async () => {
    await assertSucceeds(
      setDoc(doc(asStaff().firestore(), 'inventory', 'inv-500'), {
        name: 'Test Item',
        total: 500, available: 500, outInUse: 0, damaged: 0, reorderLevel: 10,
      }),
    );
  });

  it('deny: staff creates inventory with total=501 (exceeds max)', async () => {
    await assertFails(
      setDoc(doc(asStaff().firestore(), 'inventory', 'inv-501'), {
        name: 'Test Item',
        total: 501, available: 500, outInUse: 0, damaged: 0, reorderLevel: 10,
      }),
    );
  });

  it('deny: staff creates inventory with negative available', async () => {
    await assertFails(
      setDoc(doc(asStaff().firestore(), 'inventory', 'inv-neg'), {
        name: 'Test Item',
        total: 10, available: -1, outInUse: 0, damaged: 0, reorderLevel: 5,
      }),
    );
  });

  it('allow: customer New Gallon deduct still ALLOW after qty rules added', async () => {
    await seedInventory('inv-qty', 10, 5);
    await assertSucceeds(
      updateDoc(doc(asCust().firestore(), 'inventory', 'inv-qty'), {
        available: 9, outInUse: 6, updatedAt: serverTimestamp(),
      }),
    );
  });
});

// ══ phoneIndex/{phone} ════════════════════════════════════════════════════════

describe('phoneIndex/{phone}', () => {
  beforeEach(seed);

  async function seedPhone() {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'phoneIndex', '+639171234567'), { uid: UID.cust });
    });
  }

  // H-2 regression: single-doc get allowed, list denied for customers
  it('H-2: allow: customer gets specific phone doc (duplicate check)', async () => {
    await seedPhone();
    await assertSucceeds(
      getDoc(doc(asCust().firestore(), 'phoneIndex', '+639171234567')),
    );
  });

  it('H-2: deny: customer lists entire phoneIndex collection', async () => {
    await seedPhone();
    await assertFails(
      getDocs(collection(asCust().firestore(), 'phoneIndex')),
    );
  });

  it('allow: staff lists phoneIndex', async () => {
    await seedPhone();
    await assertSucceeds(
      getDocs(collection(asStaff().firestore(), 'phoneIndex')),
    );
  });

  it('deny: anonymous reads phoneIndex', async () => {
    await seedPhone();
    await assertFails(
      getDoc(doc(anon().firestore(), 'phoneIndex', '+639171234567')),
    );
  });

  it('allow: customer creates own phoneIndex entry', async () => {
    await assertSucceeds(
      setDoc(doc(asCust().firestore(), 'phoneIndex', '+639179876543'), { uid: UID.cust }),
    );
  });

  it('deny: customer creates phoneIndex entry for another uid', async () => {
    await assertFails(
      setDoc(doc(asCust().firestore(), 'phoneIndex', '+639179876543'), { uid: UID.cust2 }),
    );
  });

  it('deny: customer updates phoneIndex entry', async () => {
    await seedPhone();
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'phoneIndex', '+639171234567'), { uid: UID.cust2 }),
    );
  });

  it('allow: admin updates phoneIndex', async () => {
    await seedPhone();
    await assertSucceeds(
      updateDoc(doc(asAdmin().firestore(), 'phoneIndex', '+639171234567'), { uid: UID.admin }),
    );
  });
});

// ══ gallons/{gallonId} ════════════════════════════════════════════════════════

describe('gallons/{gallonId}', () => {
  beforeEach(seed);

  async function seedGallon() {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'gallons', 'gal1'), { qrCode: 'AQUALINK:GAL-000001-01:cust1' });
    });
  }

  it('allow: customer reads gallon (QR lookup)', async () => {
    await seedGallon();
    await assertSucceeds(getDoc(doc(asCust().firestore(), 'gallons', 'gal1')));
  });

  it('deny: anonymous reads gallon', async () => {
    await seedGallon();
    await assertFails(getDoc(doc(anon().firestore(), 'gallons', 'gal1')));
  });

  it('deny: customer writes gallon', async () => {
    await assertFails(
      setDoc(doc(asCust().firestore(), 'gallons', 'gal2'), { qrCode: 'AQUALINK:GAL-000002-01:x' }),
    );
  });

  it('allow: staff writes gallon', async () => {
    await assertSucceeds(
      setDoc(doc(asStaff().firestore(), 'gallons', 'gal2'), { qrCode: 'AQUALINK:GAL-000002-01:x' }),
    );
  });
});

// ══ expenses/{expenseId} ══════════════════════════════════════════════════════

describe('expenses/{expenseId}', () => {
  beforeEach(seed);

  it('allow: admin reads expenses', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'expenses', 'e1'), { amount: 500, note: 'supplies' });
    });
    await assertSucceeds(getDoc(doc(asAdmin().firestore(), 'expenses', 'e1')));
  });

  it('deny: staff reads expenses', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'expenses', 'e1'), { amount: 500 });
    });
    await assertFails(getDoc(doc(asStaff().firestore(), 'expenses', 'e1')));
  });

  it('deny: customer reads expenses', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'expenses', 'e1'), { amount: 500 });
    });
    await assertFails(getDoc(doc(asCust().firestore(), 'expenses', 'e1')));
  });

  it('allow: admin creates expense', async () => {
    await assertSucceeds(
      addDoc(collection(asAdmin().firestore(), 'expenses'), { amount: 200, note: 'container' }),
    );
  });

  it('deny: staff creates expense', async () => {
    await assertFails(
      addDoc(collection(asStaff().firestore(), 'expenses'), { amount: 200 }),
    );
  });
});

// ══ config/{doc} ══════════════════════════════════════════════════════════════

describe('config/{doc}', () => {
  beforeEach(seed);

  it('allow: customer reads config', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'config', 'sms'), { enabled: true });
    });
    await assertSucceeds(getDoc(doc(asCust().firestore(), 'config', 'sms')));
  });

  it('deny: anonymous reads config', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'config', 'sms'), { enabled: true });
    });
    await assertFails(getDoc(doc(anon().firestore(), 'config', 'sms')));
  });

  it('deny: staff writes config', async () => {
    await assertFails(
      setDoc(doc(asStaff().firestore(), 'config', 'sms'), { enabled: false }),
    );
  });

  it('allow: admin writes config', async () => {
    await assertSucceeds(
      setDoc(doc(asAdmin().firestore(), 'config', 'sms'), { enabled: true }),
    );
  });

  for (const configId of ['faq', 'trust']) {
    it(`allow: admin atomically saves config/${configId} with a valid settings audit`, async () => {
      const db = asAdmin().firestore();
      const batch = writeBatch(db);
      batch.set(doc(db, 'config', configId), configId === 'faq'
        ? { items: [{ q: 'When are you open?', a: 'Daily.' }] }
        : { permitNumber: 'PERMIT-001' });
      batch.set(doc(collection(db, 'auditLog')), {
        at: serverTimestamp(), actorUid: UID.admin, actorName: 'Admin',
        actorRole: 'admin', action: 'settings_change', targetType: 'config',
        targetId: configId, targetLabel: '', summary: `Changed ${configId}`,
        before: '', after: '', source: 'client',
      });
      await assertSucceeds(batch.commit());
    });

    it(`allow: customer reads config/${configId}; deny unauthorized writes`, async () => {
      await env.withSecurityRulesDisabled(async (ctx) => {
        await setDoc(doc(ctx.firestore(), 'config', configId), { visible: true });
      });
      await assertSucceeds(getDoc(doc(asCust().firestore(), 'config', configId)));
      await assertFails(setDoc(doc(asCust().firestore(), 'config', configId), { visible: false }));
      await assertFails(setDoc(doc(asStaff().firestore(), 'config', configId), { visible: false }));
    });
  }

  // ── GCash config: config/gcashQr and config/app gcash fields ─────────────

  it('allow: signed-in customer reads config/gcashQr', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'config', 'gcashQr'), {
        image: 'data:image/jpeg;base64,abc', updatedAt: serverTimestamp(),
      });
    });
    await assertSucceeds(getDoc(doc(asCust().firestore(), 'config', 'gcashQr')));
  });

  it('deny: anonymous reads config/gcashQr', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'config', 'gcashQr'), { image: 'data:...' });
    });
    await assertFails(getDoc(doc(anon().firestore(), 'config', 'gcashQr')));
  });

  it('allow: admin writes config/gcashQr (QR image save)', async () => {
    await assertSucceeds(
      setDoc(doc(asAdmin().firestore(), 'config', 'gcashQr'), {
        image: 'data:image/jpeg;base64,abc',
        updatedAt: serverTimestamp(), updatedBy: UID.admin,
      }),
    );
  });

  it('deny: staff writes config/gcashQr', async () => {
    await assertFails(
      setDoc(doc(asStaff().firestore(), 'config', 'gcashQr'), {
        image: 'data:image/jpeg;base64,abc', updatedAt: serverTimestamp(),
      }),
    );
  });

  it('deny: customer writes config/gcashQr', async () => {
    await assertFails(
      setDoc(doc(asCust().firestore(), 'config', 'gcashQr'), {
        image: 'data:image/jpeg;base64,abc',
      }),
    );
  });

  it('allow: admin writes GCash account fields to config/app', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'config', 'app'), { appName: 'AquaLink' });
    });
    await assertSucceeds(
      updateDoc(doc(asAdmin().firestore(), 'config', 'app'), {
        gcashAccountName:   'Juan Santos',
        gcashAccountNumber: '09171234567',
        updatedAt:          serverTimestamp(),
      }),
    );
  });

  // ── config/pricing ────────────────────────────────────────────────────────

  it('allow: admin writes config/pricing', async () => {
    await assertSucceeds(
      setDoc(doc(asAdmin().firestore(), 'config', 'pricing'), {
        refillPrice: 40.0, halfRefillPrice: 22.0,
        newGallonPrice: 280.0, largeBottlePrice: 18.0, smallBottlePrice: 13.0,
        updatedAt: serverTimestamp(), updatedBy: UID.admin, updatedByName: 'Admin',
      }),
    );
  });

  it('deny: staff writes config/pricing', async () => {
    await assertFails(
      setDoc(doc(asStaff().firestore(), 'config', 'pricing'), { refillPrice: 40.0 }),
    );
  });

  it('deny: customer writes config/pricing', async () => {
    await assertFails(
      setDoc(doc(asCust().firestore(), 'config', 'pricing'), { refillPrice: 40.0 }),
    );
  });

  it('allow: customer reads config/pricing', async () => {
    await assertSucceeds(getDoc(doc(asCust().firestore(), 'config', 'pricing')));
  });

  it('deny: anonymous reads config/pricing', async () => {
    await assertFails(getDoc(doc(anon().firestore(), 'config', 'pricing')));
  });
});

// ══ smsLog / smsRateLimit / smsManualLimit / passwordResetLog ════════════════

describe('append-only logs (smsLog, smsRateLimit, smsManualLimit, passwordResetLog)', () => {
  beforeEach(seed);

  const logCollections = ['smsLog', 'smsRateLimit', 'smsManualLimit'];

  for (const col of logCollections) {
    it(`deny: customer writes to ${col}`, async () => {
      await assertFails(
        setDoc(doc(asCust().firestore(), col, 'entry1'), { x: 1 }),
      );
    });

    it(`deny: staff writes to ${col}`, async () => {
      await assertFails(
        setDoc(doc(asStaff().firestore(), col, 'entry1'), { x: 1 }),
      );
    });

    it(`deny: admin writes to ${col} (CF-only)`, async () => {
      await assertFails(
        setDoc(doc(asAdmin().firestore(), col, 'entry1'), { x: 1 }),
      );
    });
  }

  it('deny: staff reads smsRateLimit', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'smsRateLimit', 'e1'), { count: 3 });
    });
    await assertFails(getDoc(doc(asStaff().firestore(), 'smsRateLimit', 'e1')));
  });

  it('allow: admin reads smsRateLimit', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'smsRateLimit', 'e1'), { count: 3 });
    });
    await assertSucceeds(getDoc(doc(asAdmin().firestore(), 'smsRateLimit', 'e1')));
  });

  it('allow: admin reads smsManualLimit', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'smsManualLimit', 'e1'), { count: 5 });
    });
    await assertSucceeds(getDoc(doc(asAdmin().firestore(), 'smsManualLimit', 'e1')));
  });

  it('allow: admin+staff read smsLog', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'smsLog', 'e1'), { message: 'ok' });
    });
    await assertSucceeds(getDoc(doc(asAdmin().firestore(), 'smsLog', 'e1')));
    await assertSucceeds(getDoc(doc(asStaff().firestore(), 'smsLog', 'e1')));
  });

  it('deny: customer reads smsLog', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'smsLog', 'e1'), { message: 'ok' });
    });
    await assertFails(getDoc(doc(asCust().firestore(), 'smsLog', 'e1')));
  });

  it('deny: client writes passwordResetLog', async () => {
    await assertFails(
      addDoc(collection(asAdmin().firestore(), 'passwordResetLog'), { type: 'admin_temp_password' }),
    );
  });

  it('allow: admin reads passwordResetLog', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'passwordResetLog', 'r1'), { type: 'admin_temp_password' });
    });
    await assertSucceeds(getDoc(doc(asAdmin().firestore(), 'passwordResetLog', 'r1')));
  });

  it('deny: staff reads passwordResetLog', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'passwordResetLog', 'r1'), { type: 'admin_temp_password' });
    });
    await assertFails(getDoc(doc(asStaff().firestore(), 'passwordResetLog', 'r1')));
  });
});

// ══ conversations/{customerId} + messages ════════════════════════════════════

describe('conversations/{customerId}', () => {
  beforeEach(seed);

  async function seedConv() {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'conversations', UID.cust), {
        customerId: UID.cust, lastMessage: 'hi',
      });
    });
  }

  it('allow: customer reads own conversation', async () => {
    await seedConv();
    await assertSucceeds(getDoc(doc(asCust().firestore(), 'conversations', UID.cust)));
  });

  it('deny: customer reads other conversation', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'conversations', UID.cust2), { customerId: UID.cust2 });
    });
    await assertFails(getDoc(doc(asCust().firestore(), 'conversations', UID.cust2)));
  });

  it('deny: customer creates conversation for another uid', async () => {
    await assertFails(
      setDoc(doc(asCust().firestore(), 'conversations', UID.cust2), {
        customerId: UID.cust2,
      }),
    );
  });

  it('allow: customer creates own conversation', async () => {
    await assertSucceeds(
      setDoc(doc(asCust().firestore(), 'conversations', UID.cust), {
        customerId: UID.cust, lastMessage: 'hello',
      }),
    );
  });

  it('deny: customer deletes conversation', async () => {
    await seedConv();
    await assertFails(deleteDoc(doc(asCust().firestore(), 'conversations', UID.cust)));
  });

  it('allow: admin deletes conversation', async () => {
    await seedConv();
    await assertSucceeds(deleteDoc(doc(asAdmin().firestore(), 'conversations', UID.cust)));
  });

  // Messages
  it('allow: customer sends message with senderRole=customer', async () => {
    await seedConv();
    await assertSucceeds(
      addDoc(collection(asCust().firestore(), 'conversations', UID.cust, 'messages'), {
        senderId: UID.cust, senderRole: 'customer', text: 'hello',
      }),
    );
  });

  it('deny: customer sends message with senderRole=staff (impersonation)', async () => {
    await seedConv();
    await assertFails(
      addDoc(collection(asCust().firestore(), 'conversations', UID.cust, 'messages'), {
        senderId: UID.cust, senderRole: 'staff', text: 'I am staff',
      }),
    );
  });

  it('deny: customer edits a message', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'conversations', UID.cust, 'messages', 'm1'), {
        senderId: UID.cust, senderRole: 'customer', text: 'original',
      });
    });
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'conversations', UID.cust, 'messages', 'm1'), {
        text: 'edited',
      }),
    );
  });

  it('[admin-security] deny staff message with senderRole=admin', async () => {
    await seedConv();
    await assertFails(
      addDoc(collection(asStaff().firestore(), 'conversations', UID.cust, 'messages'), {
        senderId: UID.staff, senderRole: 'admin', text: 'I am admin',
      }),
    );
  });

  it('[admin-security] allow staff message with senderRole=staff', async () => {
    await seedConv();
    await assertSucceeds(
      addDoc(collection(asStaff().firestore(), 'conversations', UID.cust, 'messages'), {
        senderId: UID.staff, senderRole: 'staff', text: 'Your order is ready.',
      }),
    );
  });

  it('[admin-security] allow admin message with senderRole=admin', async () => {
    await seedConv();
    await assertSucceeds(
      addDoc(collection(asAdmin().firestore(), 'conversations', UID.cust, 'messages'), {
        senderId: UID.admin, senderRole: 'admin', text: 'Administrator reply.',
      }),
    );
  });

  it('allow: customer sends message with text exactly 500 chars', async () => {
    await seedConv();
    await assertSucceeds(
      addDoc(collection(asCust().firestore(), 'conversations', UID.cust, 'messages'), {
        senderId: UID.cust, senderRole: 'customer', text: 'A'.repeat(500),
      }),
    );
  });

  it('deny: customer sends message with text > 500 chars', async () => {
    await seedConv();
    await assertFails(
      addDoc(collection(asCust().firestore(), 'conversations', UID.cust, 'messages'), {
        senderId: UID.cust, senderRole: 'customer', text: 'A'.repeat(501),
      }),
    );
  });

  // unreadByStaff write restrictions
  it('allow: customer can set unreadByStaff to true', async () => {
    await seedConv();
    await assertSucceeds(
      updateDoc(doc(asCust().firestore(), 'conversations', UID.cust), {
        lastMessage: 'new message', unreadByStaff: true,
      }),
    );
  });

  it('deny: customer cannot set unreadByStaff to false', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'conversations', UID.cust), {
        customerId: UID.cust, lastMessage: 'hi', unreadByStaff: true,
      });
    });
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'conversations', UID.cust), {
        unreadByStaff: false,
      }),
    );
  });

  it('allow: staff can set unreadByStaff to false', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'conversations', UID.cust), {
        customerId: UID.cust, lastMessage: 'hi', unreadByStaff: true,
      });
    });
    await assertSucceeds(
      updateDoc(doc(asStaff().firestore(), 'conversations', UID.cust), {
        unreadByStaff: false,
      }),
    );
  });
});

// ═══════════════════════════════════════════════════════════════════════════════
// Tests added after commit 3cd283f (restored from post-3cd283f history)
// Uses the same `env` infrastructure above; isolated UIDs avoid conflicts.
// ═══════════════════════════════════════════════════════════════════════════════

// ── Per-test customer-seeding helpers ────────────────────────────────────────

async function seedCust(
  uid: string,
  opts: { contact?: string; active?: boolean } = {},
) {
  const contact = opts.contact ?? '+639170000000';
  const active  = opts.active  ?? true;
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'users', uid), {
      role: 'customer', name: 'Test User',
      email: `${uid}@test.com`, contact, active,
    });
    await setDoc(doc(db, 'customers', uid), {
      uid, fullName: 'Test User', firstName: 'Test', lastName: 'User',
      email: `${uid}@test.com`, contact, address: '123 Test St',
      type: 'New', points: 0,
    });
  });
}

async function seedPhoneIdx(number: string, uid: string, legacy = false) {
  await env.withSecurityRulesDisabled(async (ctx) => {
    const data: Record<string, unknown> = { createdAt: new Date() };
    if (!legacy) data['uid'] = uid;
    await setDoc(doc(ctx.firestore(), 'phoneIndex', number), data);
  });
}

// ── customers — profile update (legacy-fix regression) ──────────────────────

describe('customers — profile update', () => {
  const uid = 'cust-profile';

  beforeEach(() => seedCust(uid));

  it('name + address update (no contact field) → ALLOW', async () => {
    const db = env.authenticatedContext(uid).firestore();
    await assertSucceeds(
      updateDoc(doc(db, 'customers', uid), {
        fullName: 'New Name', firstName: 'New', lastName: 'Name',
        address: '123 Test St', updatedAt: serverTimestamp(),
      }),
    );
  });

  it('address-only update → ALLOW', async () => {
    const db = env.authenticatedContext(uid).firestore();
    await assertSucceeds(
      updateDoc(doc(db, 'customers', uid), {
        address: 'New Address', updatedAt: serverTimestamp(),
      }),
    );
  });

  it('contact update with normalized E.164 (13 chars) → ALLOW', async () => {
    const db = env.authenticatedContext(uid).firestore();
    await assertSucceeds(
      updateDoc(doc(db, 'customers', uid), {
        contact: '+639991234567', updatedAt: serverTimestamp(),
      }),
    );
  });

  it('contact with spaces (16 chars) → DENY (size > 15)', async () => {
    const db = env.authenticatedContext(uid).firestore();
    await assertFails(
      updateDoc(doc(db, 'customers', uid), {
        contact: '+63 999 123 4567', updatedAt: serverTimestamp(),
      }),
    );
  });

  it('cannot self-set verified → DENY', async () => {
    const db = env.authenticatedContext(uid).firestore();
    await assertFails(
      updateDoc(doc(db, 'customers', uid), {
        verified: true, updatedAt: serverTimestamp(),
      }),
    );
  });

  it('cannot self-set type → DENY', async () => {
    const db = env.authenticatedContext(uid).firestore();
    await assertFails(
      updateDoc(doc(db, 'customers', uid), {
        type: 'Regular', updatedAt: serverTimestamp(),
      }),
    );
  });
});

// ── users — profile update (legacy-fix regression) ──────────────────────────

describe('users — profile update', () => {
  const uid = 'cust-users';

  beforeEach(() => seedCust(uid));

  it('name-only update → ALLOW', async () => {
    const db = env.authenticatedContext(uid).firestore();
    await assertSucceeds(
      updateDoc(doc(db, 'users', uid), {
        name: 'New Name', updatedAt: serverTimestamp(),
      }),
    );
  });

  it('name + contact (E.164, 13 chars) update → ALLOW', async () => {
    const db = env.authenticatedContext(uid).firestore();
    await assertSucceeds(
      updateDoc(doc(db, 'users', uid), {
        name: 'New Name', contact: '+639991234567', updatedAt: serverTimestamp(),
      }),
    );
  });

  it('contact with spaces (16 chars) → DENY (size > 15)', async () => {
    const db = env.authenticatedContext(uid).firestore();
    await assertFails(
      updateDoc(doc(db, 'users', uid), {
        name: 'New Name', contact: '+63 999 123 4567', updatedAt: serverTimestamp(),
      }),
    );
  });

  it('cannot self-change role → DENY', async () => {
    const db = env.authenticatedContext(uid).firestore();
    await assertFails(
      updateDoc(doc(db, 'users', uid), {
        role: 'admin', name: 'New Name', updatedAt: serverTimestamp(),
      }),
    );
  });
});

// ── phoneIndex — legacy ownership scenarios ──────────────────────────────────

describe('phoneIndex — legacy ownership checks', () => {
  const uid      = 'cust-phone-leg';
  const otherUid = 'cust-phone-other-leg';
  const myNumber    = '+639170001001';
  const otherNumber = '+639170001002';

  beforeEach(async () => {
    await seedCust(uid,      { contact: myNumber });
    await seedCust(otherUid, { contact: otherNumber });
    await seedPhoneIdx(myNumber,    uid);
    await seedPhoneIdx(otherNumber, otherUid);
  });

  it('own number swap — delete old entry → ALLOW', async () => {
    const db = env.authenticatedContext(uid).firestore();
    await assertSucceeds(deleteDoc(doc(db, 'phoneIndex', myNumber)));
  });

  it('own number swap — create new entry with own uid → ALLOW', async () => {
    const newNumber = '+639170001099';
    const db = env.authenticatedContext(uid).firestore();
    await assertSucceeds(
      setDoc(doc(db, 'phoneIndex', newNumber), {
        uid, createdAt: serverTimestamp(),
      }),
    );
  });

  it('overwrite another uid entry → DENY (update is admin-only)', async () => {
    const db = env.authenticatedContext(uid).firestore();
    await assertFails(
      setDoc(doc(db, 'phoneIndex', otherNumber), {
        uid, createdAt: serverTimestamp(),
      }),
    );
  });

  it('delete entry belonging to another user → DENY', async () => {
    const db = env.authenticatedContext(uid).firestore();
    await assertFails(deleteDoc(doc(db, 'phoneIndex', otherNumber)));
  });

  it('legacy: phoneIndex missing → new create still succeeds', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await deleteDoc(doc(ctx.firestore(), 'phoneIndex', myNumber));
    });
    const newNumber = '+639990001099';
    const db = env.authenticatedContext(uid).firestore();
    await assertSucceeds(
      setDoc(doc(db, 'phoneIndex', newNumber), {
        uid, createdAt: serverTimestamp(),
      }),
    );
  });

  it('legacy: no uid field → delete denied + new create succeeds', async () => {
    await seedPhoneIdx(myNumber, uid, /* legacy = */ true);
    const newNumber = '+639990001088';
    const db = env.authenticatedContext(uid).firestore();
    await assertFails(deleteDoc(doc(db, 'phoneIndex', myNumber)));
    await assertSucceeds(
      setDoc(doc(db, 'phoneIndex', newNumber), {
        uid, createdAt: serverTimestamp(),
      }),
    );
  });
});

// ── phoneIndex — staff create for customer uid ───────────────────────────────

describe('phoneIndex — staff create for customer uid', () => {
  const staffUid    = 'staff-add-cust-2';
  const customerUid = 'new-cust-added-by-staff-2';
  const newPhone    = '+639181234560';

  beforeEach(async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await setDoc(doc(db, 'users', staffUid), {
        role: 'staff', name: 'Staff User', active: true,
      });
    });
  });

  it('staff creating phoneIndex for a different (customer) uid → ALLOW', async () => {
    const db = env.authenticatedContext(staffUid).firestore();
    await assertSucceeds(
      setDoc(doc(db, 'phoneIndex', newPhone), {
        uid: customerUid,
        createdAt: serverTimestamp(),
      }),
    );
  });

  it('customer creating phoneIndex for a different uid → DENY', async () => {
    await seedCust('cust-dupe-deny-2');
    const db = env.authenticatedContext('cust-dupe-deny-2').firestore();
    await assertFails(
      setDoc(doc(db, 'phoneIndex', '+639189999998'), {
        uid: customerUid,
        createdAt: serverTimestamp(),
      }),
    );
  });
});

// ── orders — customer quantity limit (max 10) ────────────────────────────────

describe('orders — customer quantity limit (max 10)', () => {
  const customerUid = 'order-qty-cust-2';
  const staffUid    = 'order-qty-staff-2';

  // Default new-gallon price from rules fallback = 250.0
  const validOrder = (qty: number) => ({
    customerId:    customerUid,
    status:        'Pending',
    isHistorical:  false,
    paymentStatus: 'Unpaid',
    quantity:      qty,
    orderCategory: 'New Gallon',
    amount:        qty * 250.0,
    address:       '123 Test St',
    customerName:  'Test User',
    paymentMethod: 'Cash',
    type:          'Delivery',
    cashTendered:  qty * 250,
    createdAt:     serverTimestamp(),
  });

  beforeEach(async () => {
    await seedCust(customerUid);
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'users', staffUid), {
        role: 'staff', name: 'Staff User', active: true,
      });
    });
  });

  it('customer qty 10 → ALLOW', async () => {
    const db = env.authenticatedContext(customerUid).firestore();
    await assertSucceeds(
      setDoc(doc(db, 'orders', 'ord-qty-10-b'), validOrder(10)),
    );
  });

  it('customer qty 11 → DENY', async () => {
    const db = env.authenticatedContext(customerUid).firestore();
    await assertFails(
      setDoc(doc(db, 'orders', 'ord-qty-11-b'), validOrder(11)),
    );
  });

  it('customer qty 0 → DENY', async () => {
    const db = env.authenticatedContext(customerUid).firestore();
    await assertFails(
      setDoc(doc(db, 'orders', 'ord-qty-0-b'), validOrder(0)),
    );
  });

  it('staff qty 20 → ALLOW (no quantity cap for staff)', async () => {
    const db = env.authenticatedContext(staffUid).firestore();
    await assertSucceeds(
      setDoc(doc(db, 'orders', 'ord-staff-20-b'), {
        isHistorical: false,
        quantity:     20,
        createdAt:    serverTimestamp(),
      }),
    );
  });
});

// ══ stamps field on customers/{id} ═══════════════════════════════════════════

describe('customers/{id} stamps field', () => {
  beforeEach(seed);

  it('deny: customer cannot write stamps to own doc', async () => {
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'customers', UID.cust), { stamps: 999 }),
    );
  });

  it('deny: customer cannot decrease stamps (blocked field)', async () => {
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'customers', UID.cust), { stamps: 0 }),
    );
  });

  it('deny: admin cannot write stamps field from client', async () => {
    await assertFails(
      updateDoc(doc(asAdmin().firestore(), 'customers', UID.cust), { stamps: 100 }),
    );
  });

  it('deny: staff cannot write stamps field from client', async () => {
    await assertFails(
      updateDoc(doc(asStaff().firestore(), 'customers', UID.cust), { stamps: 100 }),
    );
  });

  it('allow: admin can update other customer fields', async () => {
    await assertSucceeds(
      updateDoc(doc(asAdmin().firestore(), 'customers', UID.cust), { type: 'VIP' }),
    );
  });
});

// ══ customers/{id}/stampLog/{entry} ══════════════════════════════════════════

describe('customers/{id}/stampLog/{entry}', () => {
  beforeEach(seed);

  it('allow: customer reads own stampLog', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'customers', UID.cust, 'stampLog', 's1'), {
        type: 'earned', stamps: 2,
      });
    });
    await assertSucceeds(
      getDoc(doc(asCust().firestore(), 'customers', UID.cust, 'stampLog', 's1')),
    );
  });

  it('deny: customer reads other customer stampLog', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'customers', UID.cust2, 'stampLog', 's1'), {
        type: 'earned', stamps: 2,
      });
    });
    await assertFails(
      getDoc(doc(asCust().firestore(), 'customers', UID.cust2, 'stampLog', 's1')),
    );
  });

  it('allow: admin reads stampLog', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'customers', UID.cust, 'stampLog', 's1'), {
        type: 'earned', stamps: 2,
      });
    });
    await assertSucceeds(
      getDoc(doc(asAdmin().firestore(), 'customers', UID.cust, 'stampLog', 's1')),
    );
  });

  it('deny: customer cannot create stampLog entry', async () => {
    await assertFails(
      addDoc(collection(asCust().firestore(), 'customers', UID.cust, 'stampLog'), {
        type: 'earned', stamps: 5,
      }),
    );
  });

  it('deny: admin cannot create stampLog entry from client', async () => {
    await assertFails(
      addDoc(collection(asAdmin().firestore(), 'customers', UID.cust, 'stampLog'), {
        type: 'earned', stamps: 5,
      }),
    );
  });

  it('deny: staff cannot create stampLog entry from client', async () => {
    await assertFails(
      addDoc(collection(asStaff().firestore(), 'customers', UID.cust, 'stampLog'), {
        type: 'earned', stamps: 5,
      }),
    );
  });
});

// ══ stampsAwarded field on orders/{orderId} ═══════════════════════════════════

describe('orders stampsAwarded field', () => {
  beforeEach(seed);

  async function seedPaidOrder(id: string) {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'orders', id), {
        customerId: UID.cust, status: 'Delivered', paymentStatus: 'Paid',
        isHistorical: false, quantity: 2, amount: 70,
      });
    });
  }

  it('deny: admin cannot write stampsAwarded on order', async () => {
    await seedPaidOrder('ord-sa-1');
    await assertFails(
      updateDoc(doc(asAdmin().firestore(), 'orders', 'ord-sa-1'), {
        stampsAwarded: true,
      }),
    );
  });

  it('deny: staff cannot write stampsAwarded on order', async () => {
    await seedPaidOrder('ord-sa-2');
    await assertFails(
      updateDoc(doc(asStaff().firestore(), 'orders', 'ord-sa-2'), {
        stampsAwarded: true,
      }),
    );
  });

  it('allow: admin can update other order fields', async () => {
    await seedPaidOrder('ord-sa-3');
    await assertSucceeds(
      updateDoc(doc(asAdmin().firestore(), 'orders', 'ord-sa-3'), {
        status: 'Completed',
      }),
    );
  });
});

// ══ config/rewards ═══════════════════════════════════════════════════════════

describe('config/rewards', () => {
  beforeEach(seed);

  it('allow: admin can write config/rewards', async () => {
    await assertSucceeds(
      setDoc(doc(asAdmin().firestore(), 'config', 'rewards'), {
        refill: 50, newGallon: 350, halfRefill: 30,
        smallBottle500ml: 15, largeBottle1L: 25,
      }),
    );
  });

  it('deny: staff cannot write config/rewards', async () => {
    await assertFails(
      setDoc(doc(asStaff().firestore(), 'config', 'rewards'), { refill: 50 }),
    );
  });

  it('deny: customer cannot write config/rewards', async () => {
    await assertFails(
      setDoc(doc(asCust().firestore(), 'config', 'rewards'), { refill: 50 }),
    );
  });

  it('allow: signed-in user can read config/rewards', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'config', 'rewards'), { refill: 50 });
    });
    await assertSucceeds(
      getDoc(doc(asCust().firestore(), 'config', 'rewards')),
    );
  });
});

// ══ cancel order — all 4 app reason strings × Refill and New Gallon ══════════

describe('cancel order — all 4 app reasons × order types', () => {
  const custUid  = 'cust-cancel-reasons';
  const staffUid = 'staff-cancel-reasons';

  // Exact strings from _cancelReasons in customer_track_screen.dart.
  // Reason 4 is a sample free-text "Other" entry (≤200 chars).
  const REASONS: [string, string][] = [
    ['Changed my mind',           'Changed my mind'],
    ['Ordered by mistake',        'Ordered by mistake'],
    ['Wrong address or details',  'Wrong address or details'],
    ['Other (free text)',         'My delivery address changed unexpectedly'],
  ];

  function cancelPayload(reason: string) {
    return {
      status: 'Cancelled', cancelledBy: custUid, cancelledByRole: 'customer',
      cancelReason: reason, cancelledAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
      'statusHistory.Cancelled': serverTimestamp(),
    };
  }

  beforeEach(async () => {
    await seedCust(custUid);
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'users', staffUid), {
        role: 'staff', name: 'Staff Cancel Test', active: true,
      });
    });
  });

  // ─── Refill order × all 4 reasons ──────────────────────────────────────────

  for (const [label, reason] of REASONS) {
    it(`allow: customer cancels Refill order — "${label}"`, async () => {
      const orderId = `ord-refill-${label.replace(/\s+/g, '-').toLowerCase()}`;
      await env.withSecurityRulesDisabled(async (ctx) => {
        await setDoc(doc(ctx.firestore(), 'orders', orderId), {
          customerId: custUid, status: 'Pending', isHistorical: false,
          paymentStatus: 'Unpaid', quantity: 1, orderCategory: 'Refill',
        });
      });
      await assertSucceeds(
        updateDoc(
          doc(env.authenticatedContext(custUid).firestore(), 'orders', orderId),
          cancelPayload(reason),
        ),
      );
    });
  }

  // ─── New Gallon order × all 4 reasons (batch with inventory restore) ────────

  for (const [label, reason] of REASONS) {
    it(`allow: customer cancels New Gallon order with inventory restore — "${label}"`, async () => {
      const orderId = `ord-ng-${label.replace(/\s+/g, '-').toLowerCase()}`;
      const invId   = `inv-ng-${label.replace(/\s+/g, '-').toLowerCase()}`;
      await env.withSecurityRulesDisabled(async (ctx) => {
        const db = ctx.firestore();
        await setDoc(doc(db, 'orders', orderId), {
          customerId: custUid, status: 'Pending', isHistorical: false,
          paymentStatus: 'Unpaid', quantity: 1, orderCategory: 'New Gallon',
        });
        await setDoc(doc(db, 'inventory', invId), {
          name: '5-Gallon Container', available: 9, outInUse: 5,
        });
      });
      const custDb = env.authenticatedContext(custUid).firestore();
      const b = writeBatch(custDb);
      b.update(doc(custDb, 'orders', orderId), cancelPayload(reason));
      b.update(doc(custDb, 'inventory', invId), {
        available: 10, outInUse: 4, updatedAt: serverTimestamp(),
        cancelOrderId: orderId,
      });
      await assertSucceeds(b.commit());
    });
  }

  // ─── Edge cases ─────────────────────────────────────────────────────────────

  it('deny: cancelReason 201 chars → DENY', async () => {
    const orderId = 'ord-cancel-toolong';
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'orders', orderId), {
        customerId: custUid, status: 'Pending', isHistorical: false,
        paymentStatus: 'Unpaid', quantity: 1, orderCategory: 'Refill',
      });
    });
    await assertFails(
      updateDoc(
        doc(env.authenticatedContext(custUid).firestore(), 'orders', orderId),
        cancelPayload('A'.repeat(201)),
      ),
    );
  });

  it('deny: customer cancels non-Pending (Confirmed) order → DENY', async () => {
    const orderId = 'ord-cancel-confirmed';
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'orders', orderId), {
        customerId: custUid, status: 'Confirmed', isHistorical: false,
        paymentStatus: 'Unpaid', quantity: 1, orderCategory: 'Refill',
      });
    });
    await assertFails(
      updateDoc(
        doc(env.authenticatedContext(custUid).firestore(), 'orders', orderId),
        cancelPayload('Changed my mind'),
      ),
    );
  });

  // ─── Staff cancel — Pending × all 4 reasons ─────────────────────────────────

  for (const [label, reason] of REASONS) {
    it(`allow: staff cancels Pending order — "${label}"`, async () => {
      const orderId = `ord-staff-pend-${label.replace(/\s+/g, '-').toLowerCase()}`;
      await env.withSecurityRulesDisabled(async (ctx) => {
        await setDoc(doc(ctx.firestore(), 'orders', orderId), {
          customerId: custUid, status: 'Pending', isHistorical: false,
          paymentStatus: 'Unpaid', quantity: 1, orderCategory: 'Refill',
        });
      });
      await assertSucceeds(
        updateDoc(doc(env.authenticatedContext(staffUid).firestore(), 'orders', orderId), {
          status: 'Cancelled', cancelledBy: staffUid, cancelledByRole: 'staff',
          cancelReason: reason, cancelledAt: serverTimestamp(),
          updatedAt: serverTimestamp(), 'statusHistory.Cancelled': serverTimestamp(),
        }),
      );
    });
  }

  // ─── Staff cancel — In Transit × all 4 reasons (includes inventory restore) ─

  for (const [label, reason] of REASONS) {
    it(`allow: staff cancels In Transit order — "${label}"`, async () => {
      const orderId = `ord-staff-intransit-${label.replace(/\s+/g, '-').toLowerCase()}`;
      const invId   = `inv-staff-${label.replace(/\s+/g, '-').toLowerCase()}`;
      await env.withSecurityRulesDisabled(async (ctx) => {
        const db = ctx.firestore();
        await setDoc(doc(db, 'orders', orderId), {
          customerId: custUid, status: 'In Transit', isHistorical: false,
          paymentStatus: 'Unpaid', quantity: 1, orderCategory: 'New Gallon',
        });
        await setDoc(doc(db, 'inventory', invId), {
          name: '5-Gallon Container', available: 9, outInUse: 5,
        });
      });
      const staffDb = env.authenticatedContext(staffUid).firestore();
      const b = writeBatch(staffDb);
      b.update(doc(staffDb, 'orders', orderId), {
        status: 'Cancelled', cancelledBy: staffUid, cancelledByRole: 'staff',
        cancelReason: reason, cancelledAt: serverTimestamp(),
        updatedAt: serverTimestamp(), 'statusHistory.Cancelled': serverTimestamp(),
      });
      b.update(doc(staffDb, 'inventory', invId), {
        available: 10, outInUse: 4, updatedAt: serverTimestamp(),
      });
      await assertSucceeds(b.commit());
    });
  }
});

// ══ unpaid balance / credit limit ════════════════════════════════════════════

describe('unpaid balance — CF-only fields blocked', () => {
  beforeEach(seed);

  it('deny: customer cannot write unpaidCount to own doc', async () => {
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'customers', UID.cust), {
        unpaidCount: 5,
      }),
    );
  });

  it('deny: customer cannot write unpaidBalance to own doc', async () => {
    await assertFails(
      updateDoc(doc(asCust().firestore(), 'customers', UID.cust), {
        unpaidBalance: 200.0,
      }),
    );
  });

  it('deny: staff cannot write unpaidCount from client', async () => {
    await assertFails(
      updateDoc(doc(asStaff().firestore(), 'customers', UID.cust), {
        unpaidCount: 3,
      }),
    );
  });

  it('deny: admin cannot write unpaidBalance from client', async () => {
    await assertFails(
      updateDoc(doc(asAdmin().firestore(), 'customers', UID.cust), {
        unpaidBalance: 999.0,
      }),
    );
  });
});

describe('credit limit — customer order denied when at limit', () => {
  const custUid  = 'cust-credit-limit-test';
  const staffUid = 'staff-credit-limit-test';

  function orderPayload() {
    return {
      customerId:    custUid,
      customerName:  'Credit Limit Customer',
      customerContact: '+639171234567',
      address:       '123 Test St',
      quantity:      1,
      amount:        250.0,
      orderCategory: 'New Gallon',
      type:          'Delivery',
      paymentMethod: 'Cash',
      paymentStatus: 'Unpaid',
      status:        'Pending',
      notes:         '',
      inventoryItemName: '5-Gallon Container',
      cashTendered:  250,
      isHistorical:  false,
      createdAt:     serverTimestamp(),
    };
  }

  beforeEach(async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await setDoc(doc(db, 'users', custUid),  { role: 'customer' });
      await setDoc(doc(db, 'users', staffUid), { role: 'staff', active: true });
      // Seed config/credit with the limit switched on.
      await setDoc(doc(db, 'config', 'credit'), {
        enabled: true, maxUnpaidOrders: 2, maxUnpaidAmount: 500.0,
      });
      // Seed config/pricing so price-check rule passes.
      await setDoc(doc(db, 'config', 'pricing'), {
        refillPrice: 35.0, halfRefillPrice: 20.0,
        newGallonPrice: 250.0, largeBottlePrice: 17.0, smallBottlePrice: 12.0,
        updatedAt: serverTimestamp(), updatedBy: custUid, updatedByName: 'Admin',
      });
    });
  });

  it('allow: customer below credit limit can place order', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'customers', custUid), {
        fullName: 'Credit Limit Customer', contact: '+639171234567',
        verified: true, points: 0, type: 'Regular',
        termsAcceptedAt: Timestamp.now(), termsVersion: '1.0',
        unpaidCount: 1, unpaidBalance: 35.0,
      });
    });
    await assertSucceeds(
      addDoc(collection(env.authenticatedContext(custUid).firestore(), 'orders'),
        orderPayload()),
    );
  });

  it('deny: customer AT unpaid order limit cannot place order', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'customers', custUid), {
        fullName: 'Credit Limit Customer', contact: '+639171234567',
        verified: true, points: 0, type: 'Regular',
        termsAcceptedAt: Timestamp.now(), termsVersion: '1.0',
        unpaidCount: 2, unpaidBalance: 70.0,   // at maxUnpaidOrders = 2
      });
    });
    await assertFails(
      addDoc(collection(env.authenticatedContext(custUid).firestore(), 'orders'),
        orderPayload()),
    );
  });

  it('deny: customer over unpaid amount limit cannot place order', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'customers', custUid), {
        fullName: 'Credit Limit Customer', contact: '+639171234567',
        verified: true, points: 0, type: 'Regular',
        termsAcceptedAt: Timestamp.now(), termsVersion: '1.0',
        unpaidCount: 1, unpaidBalance: 500.0,  // at maxUnpaidAmount = 500
      });
    });
    await assertFails(
      addDoc(collection(env.authenticatedContext(custUid).firestore(), 'orders'),
        orderPayload()),
    );
  });
});

describe('collect payment — staff marks order paid with collectedLater', () => {
  const custUid  = 'cust-collect-pay-test';
  const staffUid = 'staff-collect-pay-test';

  beforeEach(async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await setDoc(doc(db, 'users', staffUid), { role: 'staff', active: true });
      await setDoc(doc(db, 'users', custUid),  { role: 'customer' });
      await setDoc(doc(db, 'orders', 'ord-collect-1'), {
        customerId: custUid, status: 'Delivered',
        paymentStatus: 'Unpaid', isHistorical: false,
        quantity: 2, amount: 70.0,
      });
    });
  });

  it('allow: staff marks Delivered+Unpaid order as Paid with collectedLater', async () => {
    await assertSucceeds(
      updateDoc(
        doc(env.authenticatedContext(staffUid).firestore(), 'orders', 'ord-collect-1'),
        {
          paymentStatus:  'Paid',
          collectedLater: true,
          paidAt:         serverTimestamp(),
          paidBy:         staffUid,
          paidByName:     'Staff User',
          updatedAt:      serverTimestamp(),
        },
      ),
    );
  });

  it('deny: customer cannot mark own order as collectedLater', async () => {
    await assertFails(
      updateDoc(
        doc(env.authenticatedContext(custUid).firestore(), 'orders', 'ord-collect-1'),
        {
          paymentStatus:  'Paid',
          collectedLater: true,
          paidAt:         serverTimestamp(),
        },
      ),
    );
  });
});

// ══ orders — handledBy concurrency field ══════════════════════════════════════

describe('orders — handledBy concurrency field', () => {
  const staffUid  = 'handled-staff-uid';
  const staff2Uid = 'handled-staff2-uid';
  const custUid   = 'handled-cust-uid';

  beforeEach(async () => {
    await seed();
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await setDoc(doc(db, 'users', staffUid),  { role: 'staff',    active: true });
      await setDoc(doc(db, 'users', staff2Uid), { role: 'staff',    active: true });
      await setDoc(doc(db, 'users', custUid),   { role: 'customer' });
      await setDoc(doc(db, 'customers', custUid), {
        fullName: 'Handled Customer', contact: '+639171111111',
        verified: true, points: 0, type: 'Regular',
        termsAcceptedAt: Timestamp.now(), termsVersion: '1.0',
      });
      await setDoc(doc(db, 'orders', 'ord-handled-1'), {
        customerId: custUid, customerName: 'Handled Customer',
        customerContact: '+639171111111',
        address: '1 Test St', quantity: 2, amount: 70,
        orderCategory: 'Refill', type: 'Delivery',
        paymentMethod: 'Cash', paymentStatus: 'Unpaid',
        status: 'Confirmed',
        notes: '', isHistorical: false,
        createdAt: serverTimestamp(),
      });
    });
  });

  it('allow: staff writes handledBy == own uid', async () => {
    await assertSucceeds(
      updateDoc(
        doc(env.authenticatedContext(staffUid).firestore(), 'orders', 'ord-handled-1'),
        {
          status:        'On the Way to Pick Up',
          handledBy:     staffUid,
          handledByName: 'Staff Member',
          updatedAt:     serverTimestamp(),
        },
      ),
    );
  });

  it('deny: staff writes handledBy == another uid', async () => {
    await assertFails(
      updateDoc(
        doc(env.authenticatedContext(staffUid).firestore(), 'orders', 'ord-handled-1'),
        {
          status:        'On the Way to Pick Up',
          handledBy:     staff2Uid,
          handledByName: 'Other Staff',
          updatedAt:     serverTimestamp(),
        },
      ),
    );
  });

  it('deny: customer cannot write handledBy on own order', async () => {
    await assertFails(
      updateDoc(
        doc(env.authenticatedContext(custUid).firestore(), 'orders', 'ord-handled-1'),
        {
          handledBy:     custUid,
          handledByName: 'Customer',
          updatedAt:     serverTimestamp(),
        },
      ),
    );
  });

  it('allow: status update without touching handledBy is unaffected', async () => {
    await assertSucceeds(
      updateDoc(
        doc(env.authenticatedContext(staffUid).firestore(), 'orders', 'ord-handled-1'),
        {
          status:    'On the Way to Pick Up',
          updatedAt: serverTimestamp(),
        },
      ),
    );
  });
});

// ══ orders — customer feedback ════════════════════════════════════════════════

describe('orders — customer feedback', () => {
  const custUid   = 'fb-cust-uid';
  const otherUid  = 'fb-other-uid';
  const staffUid  = 'fb-staff-uid';

  beforeEach(async () => {
    await seed();
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await setDoc(doc(db, 'users', custUid),   { role: 'customer' });
      await setDoc(doc(db, 'users', otherUid),  { role: 'customer' });
      await setDoc(doc(db, 'users', staffUid),  { role: 'staff', active: true });
      await setDoc(doc(db, 'customers', custUid), {
        fullName: 'Feedback Customer', contact: '+639172222222',
        verified: true, points: 0, type: 'Regular',
        termsAcceptedAt: Timestamp.now(), termsVersion: '1.0',
      });
      // Delivered order — no feedback yet
      await setDoc(doc(db, 'orders', 'ord-fb-1'), {
        customerId: custUid, customerName: 'Feedback Customer',
        customerContact: '+639172222222',
        address: '1 Test St', quantity: 1, amount: 35,
        orderCategory: 'Refill', type: 'Delivery',
        paymentMethod: 'Cash', paymentStatus: 'Paid',
        status: 'Delivered',
        notes: '', isHistorical: false,
        createdAt: serverTimestamp(),
      });
      // Order that already has feedback
      await setDoc(doc(db, 'orders', 'ord-fb-already'), {
        customerId: custUid, customerName: 'Feedback Customer',
        customerContact: '+639172222222',
        address: '1 Test St', quantity: 1, amount: 35,
        orderCategory: 'Refill', type: 'Delivery',
        paymentMethod: 'Cash', paymentStatus: 'Paid',
        status: 'Delivered',
        notes: '', isHistorical: false,
        createdAt: serverTimestamp(),
        feedback: { rating: 5, comment: 'Great!', createdAt: serverTimestamp() },
      });
      // Order that already has feedbackSkipped
      await setDoc(doc(db, 'orders', 'ord-fb-skipped'), {
        customerId: custUid, customerName: 'Feedback Customer',
        customerContact: '+639172222222',
        address: '1 Test St', quantity: 1, amount: 35,
        orderCategory: 'Refill', type: 'Delivery',
        paymentMethod: 'Cash', paymentStatus: 'Paid',
        status: 'Delivered',
        notes: '', isHistorical: false,
        createdAt: serverTimestamp(),
        feedbackSkipped: true,
      });
      // Pending order — feedback should not be allowed
      await setDoc(doc(db, 'orders', 'ord-fb-pending'), {
        customerId: custUid, customerName: 'Feedback Customer',
        customerContact: '+639172222222',
        address: '1 Test St', quantity: 1, amount: 35,
        orderCategory: 'Refill', type: 'Delivery',
        paymentMethod: 'Cash', paymentStatus: 'Unpaid',
        status: 'Pending',
        notes: '', isHistorical: false,
        createdAt: serverTimestamp(),
      });
    });
  });

  it('allow: customer submits valid feedback on own delivered order', async () => {
    await assertSucceeds(
      updateDoc(
        doc(env.authenticatedContext(custUid).firestore(), 'orders', 'ord-fb-1'),
        {
          feedback: { rating: 4, comment: 'Good service', createdAt: serverTimestamp() },
          updatedAt: serverTimestamp(),
        },
      ),
    );
  });

  it('deny: customer submits feedback on order that already has feedback', async () => {
    await assertFails(
      updateDoc(
        doc(env.authenticatedContext(custUid).firestore(), 'orders', 'ord-fb-already'),
        {
          feedback: { rating: 3, comment: 'Changed mind', createdAt: serverTimestamp() },
          updatedAt: serverTimestamp(),
        },
      ),
    );
  });

  it('deny: staff cannot write feedback on an order', async () => {
    await assertFails(
      updateDoc(
        doc(env.authenticatedContext(staffUid).firestore(), 'orders', 'ord-fb-1'),
        {
          feedback: { rating: 5, comment: 'Added by staff', createdAt: serverTimestamp() },
          updatedAt: serverTimestamp(),
        },
      ),
    );
  });

  it('deny: wrong customer cannot submit feedback on another customer order', async () => {
    await assertFails(
      updateDoc(
        doc(env.authenticatedContext(otherUid).firestore(), 'orders', 'ord-fb-1'),
        {
          feedback: { rating: 2, comment: 'Not my order', createdAt: serverTimestamp() },
          updatedAt: serverTimestamp(),
        },
      ),
    );
  });

  it('deny: customer submits feedback with out-of-range rating (0)', async () => {
    await assertFails(
      updateDoc(
        doc(env.authenticatedContext(custUid).firestore(), 'orders', 'ord-fb-1'),
        {
          feedback: { rating: 0, comment: 'Zero stars', createdAt: serverTimestamp() },
          updatedAt: serverTimestamp(),
        },
      ),
    );
  });

  it('deny: customer submits feedback with out-of-range rating (6)', async () => {
    await assertFails(
      updateDoc(
        doc(env.authenticatedContext(custUid).firestore(), 'orders', 'ord-fb-1'),
        {
          feedback: { rating: 6, comment: 'Six stars', createdAt: serverTimestamp() },
          updatedAt: serverTimestamp(),
        },
      ),
    );
  });

  it('deny: customer submits feedback with comment over 300 chars', async () => {
    await assertFails(
      updateDoc(
        doc(env.authenticatedContext(custUid).firestore(), 'orders', 'ord-fb-1'),
        {
          feedback: { rating: 5, comment: 'x'.repeat(301), createdAt: serverTimestamp() },
          updatedAt: serverTimestamp(),
        },
      ),
    );
  });

  it('deny: customer submits feedback on a Pending order', async () => {
    await assertFails(
      updateDoc(
        doc(env.authenticatedContext(custUid).firestore(), 'orders', 'ord-fb-pending'),
        {
          feedback: { rating: 5, comment: 'Too early', createdAt: serverTimestamp() },
          updatedAt: serverTimestamp(),
        },
      ),
    );
  });

  it('allow: customer skips feedback on own delivered order', async () => {
    await assertSucceeds(
      updateDoc(
        doc(env.authenticatedContext(custUid).firestore(), 'orders', 'ord-fb-1'),
        {
          feedbackSkipped: true,
          updatedAt: serverTimestamp(),
        },
      ),
    );
  });

  it('deny: customer cannot skip feedback a second time', async () => {
    await assertFails(
      updateDoc(
        doc(env.authenticatedContext(custUid).firestore(), 'orders', 'ord-fb-skipped'),
        {
          feedbackSkipped: true,
          updatedAt: serverTimestamp(),
        },
      ),
    );
  });
});

// ══ households ════════════════════════════════════════════════════════════════

describe('households', () => {
  const ownerUid  = 'hh-owner-uid';
  const memberUid = 'hh-member-uid';
  const outsiderUid = 'hh-outsider-uid';
  const HID = 'test-household-id';

  beforeEach(async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      // Users
      await setDoc(doc(db, 'users', ownerUid),    { role: 'customer' });
      await setDoc(doc(db, 'users', memberUid),   { role: 'customer' });
      await setDoc(doc(db, 'users', outsiderUid), { role: 'customer' });
      // Customers — owner and member belong to HID, outsider does not
      await setDoc(doc(db, 'customers', ownerUid),  {
        fullName: 'HH Owner', contact: '+639170000001',
        householdId: HID, householdRole: 'owner',
        termsAcceptedAt: Timestamp.now(), termsVersion: '1.0',
      });
      await setDoc(doc(db, 'customers', memberUid), {
        fullName: 'HH Member', contact: '+639170000002',
        householdId: HID, householdRole: 'member',
        termsAcceptedAt: Timestamp.now(), termsVersion: '1.0',
      });
      await setDoc(doc(db, 'customers', outsiderUid), {
        fullName: 'Outsider', contact: '+639170000003',
        termsAcceptedAt: Timestamp.now(), termsVersion: '1.0',
      });
      // Household doc
      await setDoc(doc(db, 'households', HID), {
        name: 'Test Family',
        ownerUid,
        memberUids: [ownerUid, memberUid],
        address: '1 Test St',
        createdAt: Timestamp.now(),
      });
      // Household order
      await setDoc(doc(db, 'orders', 'hh-order-1'), {
        customerId:      ownerUid,
        customerName:    'HH Owner',
        customerContact: '+639170000001',
        address:         '1 Test St',
        quantity:        1,
        amount:          35,
        orderCategory:   'Refill',
        type:            'Delivery',
        paymentMethod:   'Cash',
        paymentStatus:   'Unpaid',
        status:          'Pending',
        notes:           '',
        householdId:     HID,
        isHistorical:    false,
      });
      // Invite token
      await setDoc(doc(db, 'inviteTokens', 'test-token'), {
        householdId:   HID,
        householdName: 'Test Family',
        revoked:       false,
        expiresAt:     Timestamp.fromDate(new Date(Date.now() + 48 * 3600 * 1000)),
      });
    });
  });

  // ── inviteTokens — public read ───────────────────────────────────────────────
  it('allow: anyone can read an invite token (public join page)', async () => {
    await assertSucceeds(
      getDoc(doc(anon().firestore(), 'inviteTokens', 'test-token')),
    );
  });

  it('deny: nobody can write an invite token directly', async () => {
    await assertFails(
      setDoc(doc(anon().firestore(), 'inviteTokens', 'new-token'), {
        householdId: HID, householdName: 'Test Family',
        revoked: false, expiresAt: Timestamp.now(),
      }),
    );
  });

  // ── households — read ────────────────────────────────────────────────────────
  it('allow: owner can read their household', async () => {
    await assertSucceeds(
      getDoc(doc(env.authenticatedContext(ownerUid).firestore(), 'households', HID)),
    );
  });

  it('allow: member can read their household', async () => {
    await assertSucceeds(
      getDoc(doc(env.authenticatedContext(memberUid).firestore(), 'households', HID)),
    );
  });

  it('deny: non-member cannot read household', async () => {
    await assertFails(
      getDoc(doc(env.authenticatedContext(outsiderUid).firestore(), 'households', HID)),
    );
  });

  it('deny: unauthenticated user cannot read household', async () => {
    await assertFails(
      getDoc(doc(anon().firestore(), 'households', HID)),
    );
  });

  // ── households — write (must always fail — CF-only) ──────────────────────────
  it('deny: owner cannot write household directly', async () => {
    await assertFails(
      setDoc(doc(env.authenticatedContext(ownerUid).firestore(), 'households', HID), {
        name: 'Renamed', ownerUid, memberUids: [ownerUid],
        address: '1 Test St', createdAt: Timestamp.now(),
      }),
    );
  });

  it('deny: admin cannot write household directly', async () => {
    await assertFails(
      setDoc(doc(asAdmin().firestore(), 'households', HID), {
        name: 'Admin Override', ownerUid, memberUids: [ownerUid],
        address: '1 Test St', createdAt: Timestamp.now(),
      }),
    );
  });

  // ── orders — household member can read household orders ───────────────────────
  it('allow: household member can read an order that carries householdId', async () => {
    await assertSucceeds(
      getDoc(doc(env.authenticatedContext(memberUid).firestore(), 'orders', 'hh-order-1')),
    );
  });

  it('deny: outsider cannot read a household order', async () => {
    await assertFails(
      getDoc(doc(env.authenticatedContext(outsiderUid).firestore(), 'orders', 'hh-order-1')),
    );
  });

  // ── orders — customer cannot spoof householdId ────────────────────────────────
  it('deny: customer cannot create order with a spoofed householdId', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await setDoc(doc(db, 'config', 'pricing'), {
        refillPrice: 35.0, newGallonPrice: 250.0,
        updatedAt: Timestamp.now(), updatedBy: 'admin', updatedByName: 'Admin',
      });
    });
    await assertFails(
      addDoc(
        collection(env.authenticatedContext(outsiderUid).firestore(), 'orders'),
        {
          customerId:      outsiderUid,
          customerName:    'Outsider',
          customerContact: '+639170000003',
          address:         '1 Test St',
          quantity:        1,
          amount:          35,
          orderCategory:   'Refill',
          type:            'Delivery',
          paymentMethod:   'Cash',
          paymentStatus:   'Unpaid',
          status:          'Pending',
          notes:           '',
          isHistorical:    false,
          householdId:     HID, // spoofed — outsider doesn't belong to HID
        },
      ),
    );
  });

  // ── orders — CF-only conflict fields blocked on customer create ───────────
  it('deny: customer cannot set gallonConflict on order create', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'config', 'pricing'), {
        refillPrice: 35.0, newGallonPrice: 250.0,
        updatedAt: Timestamp.now(), updatedBy: 'admin', updatedByName: 'Admin',
      });
    });
    await assertFails(
      addDoc(collection(env.authenticatedContext(ownerUid).firestore(), 'orders'), {
        customerId:      ownerUid,
        customerName:    'HH Owner',
        customerContact: '+639170000001',
        address:         '1 Test St',
        quantity:        1,
        amount:          35,
        orderCategory:   'Refill',
        type:            'Delivery',
        paymentMethod:   'Cash',
        paymentStatus:   'Unpaid',
        status:          'Pending',
        notes:           '',
        isHistorical:    false,
        householdId:     HID,
        gallonConflict:  true, // CF-only — must be denied
      }),
    );
  });

  it('deny: customer cannot set conflictGallons on order create', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'config', 'pricing'), {
        refillPrice: 35.0, newGallonPrice: 250.0,
        updatedAt: Timestamp.now(), updatedBy: 'admin', updatedByName: 'Admin',
      });
    });
    await assertFails(
      addDoc(collection(env.authenticatedContext(ownerUid).firestore(), 'orders'), {
        customerId:      ownerUid,
        customerName:    'HH Owner',
        customerContact: '+639170000001',
        address:         '1 Test St',
        quantity:        1,
        amount:          35,
        orderCategory:   'Refill',
        type:            'Delivery',
        paymentMethod:   'Cash',
        paymentStatus:   'Unpaid',
        status:          'Pending',
        notes:           '',
        isHistorical:    false,
        householdId:     HID,
        conflictGallons: ['gal-abc'], // CF-only — must be denied
        conflictWith:    ['ord-xyz'],
      }),
    );
  });
});

// ══ households/{hid}/requests subcollection ════════════════════════════════════

describe('households/{hid}/requests subcollection', () => {
  const ownerUid     = 'req-owner-uid';
  const memberUid    = 'req-member-uid';
  const requesterUid = 'req-requester-uid';
  const outsiderUid  = 'req-outsider-uid';
  const HID          = 'req-household-id';
  const REQUEST_UID  = requesterUid; // request doc id == requester uid

  beforeEach(async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await setDoc(doc(db, 'users', ownerUid),     { role: 'customer' });
      await setDoc(doc(db, 'users', memberUid),    { role: 'customer' });
      await setDoc(doc(db, 'users', requesterUid), { role: 'customer' });
      await setDoc(doc(db, 'users', outsiderUid),  { role: 'customer' });
      await setDoc(doc(db, 'customers', ownerUid),  {
        fullName: 'Req Owner', contact: '+639170000010',
        householdId: HID, householdRole: 'owner',
        termsAcceptedAt: Timestamp.now(), termsVersion: '1.0',
      });
      await setDoc(doc(db, 'customers', memberUid), {
        fullName: 'Req Member', contact: '+639170000011',
        householdId: HID, householdRole: 'member',
        termsAcceptedAt: Timestamp.now(), termsVersion: '1.0',
      });
      await setDoc(doc(db, 'customers', requesterUid), {
        fullName: 'Req Requester', contact: '+639170000012',
        termsAcceptedAt: Timestamp.now(), termsVersion: '1.0',
      });
      await setDoc(doc(db, 'customers', outsiderUid), {
        fullName: 'Req Outsider', contact: '+639170000013',
        termsAcceptedAt: Timestamp.now(), termsVersion: '1.0',
      });
      await setDoc(doc(db, 'households', HID), {
        name: 'Req Family', ownerUid,
        memberUids: [ownerUid, memberUid],
        address: '2 Test St', createdAt: Timestamp.now(),
      });
      await setDoc(
        doc(db, 'households', HID, 'requests', REQUEST_UID),
        { uid: requesterUid, name: 'Req Requester', contact: '+639170000012',
          status: 'pending', createdAt: Timestamp.now() },
      );
    });
  });

  it('allow: owner can read a pending request', async () => {
    await assertSucceeds(
      getDoc(doc(
        env.authenticatedContext(ownerUid).firestore(),
        'households', HID, 'requests', REQUEST_UID,
      )),
    );
  });

  it('allow: requester can read their own request', async () => {
    await assertSucceeds(
      getDoc(doc(
        env.authenticatedContext(requesterUid).firestore(),
        'households', HID, 'requests', REQUEST_UID,
      )),
    );
  });

  it('deny: member (non-owner) cannot read requests', async () => {
    await assertFails(
      getDoc(doc(
        env.authenticatedContext(memberUid).firestore(),
        'households', HID, 'requests', REQUEST_UID,
      )),
    );
  });

  it('deny: outsider cannot read requests', async () => {
    await assertFails(
      getDoc(doc(
        env.authenticatedContext(outsiderUid).firestore(),
        'households', HID, 'requests', REQUEST_UID,
      )),
    );
  });

  it('deny: owner cannot write to requests directly', async () => {
    await assertFails(
      setDoc(
        doc(env.authenticatedContext(ownerUid).firestore(),
          'households', HID, 'requests', 'new-req'),
        { uid: 'some-uid', name: 'New', contact: '+63917x',
          status: 'pending', createdAt: Timestamp.now() },
      ),
    );
  });

  it('deny: requester cannot write their own request directly', async () => {
    await assertFails(
      setDoc(
        doc(env.authenticatedContext(requesterUid).firestore(),
          'households', HID, 'requests', REQUEST_UID),
        { uid: requesterUid, name: 'Hacked', contact: '+63917x',
          status: 'approved', createdAt: Timestamp.now() },
      ),
    );
  });
});

// ══ gallons — CF-only field protection ════════════════════════════════════════

describe('gallons — CF-only field protection (activeOrderId / location / householdId)', () => {
  beforeEach(seed);

  it('deny: staff cannot create gallon with activeOrderId', async () => {
    await assertFails(
      setDoc(doc(asStaff().firestore(), 'gallons', 'gal-cf1'), {
        qrCode: 'AQUALINK:GAL-CF0001-01:x',
        activeOrderId: 'some-order-id',
      }),
    );
  });

  it('deny: staff cannot create gallon with location', async () => {
    await assertFails(
      setDoc(doc(asStaff().firestore(), 'gallons', 'gal-cf2'), {
        qrCode: 'AQUALINK:GAL-CF0002-01:x',
        location: 'At station',
      }),
    );
  });

  it('deny: staff cannot create gallon with householdId', async () => {
    await assertFails(
      setDoc(doc(asStaff().firestore(), 'gallons', 'gal-cf3'), {
        qrCode: 'AQUALINK:GAL-CF0003-01:x',
        householdId: 'some-household-id',
      }),
    );
  });

  it('allow: staff can create gallon without CF-only fields', async () => {
    await assertSucceeds(
      setDoc(doc(asStaff().firestore(), 'gallons', 'gal-cf4'), {
        qrCode:     'AQUALINK:GAL-CF0004-01:x',
        customerId: UID.cust,
        status:     'Available',
      }),
    );
  });

  it('deny: staff cannot update gallon to set activeOrderId', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'gallons', 'gal-cf5'), {
        qrCode: 'AQUALINK:GAL-CF0005-01:x', customerId: UID.cust,
      });
    });
    await assertFails(
      updateDoc(doc(asStaff().firestore(), 'gallons', 'gal-cf5'), {
        activeOrderId: 'order-123',
      }),
    );
  });

  it('deny: staff cannot update gallon to set location', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'gallons', 'gal-cf6'), {
        qrCode: 'AQUALINK:GAL-CF0006-01:x', customerId: UID.cust,
      });
    });
    await assertFails(
      updateDoc(doc(asStaff().firestore(), 'gallons', 'gal-cf6'), {
        location: 'In transit',
      }),
    );
  });

  it('deny: admin cannot update gallon to set householdId', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'gallons', 'gal-cf7'), {
        qrCode: 'AQUALINK:GAL-CF0007-01:x', customerId: UID.cust,
      });
    });
    await assertFails(
      updateDoc(doc(asAdmin().firestore(), 'gallons', 'gal-cf7'), {
        householdId: 'household-abc',
      }),
    );
  });

  it('allow: staff can update gallon without touching CF-only fields', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'gallons', 'gal-cf8'), {
        qrCode: 'AQUALINK:GAL-CF0008-01:x', customerId: UID.cust, status: 'Available',
      });
    });
    await assertSucceeds(
      updateDoc(doc(asStaff().firestore(), 'gallons', 'gal-cf8'), {
        status: 'Retired',
      }),
    );
  });
});

// ══ orders — CF-only conflict fields blocked on staff update ══════════════════

describe('orders — CF-only conflict fields blocked on staff update', () => {
  const staffUid = 'cf-staff-uid';
  const custUid  = 'cf-cust-uid';

  beforeEach(async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await setDoc(doc(db, 'users',     staffUid), { role: 'staff', active: true });
      await setDoc(doc(db, 'users',     custUid),  { role: 'customer' });
      await setDoc(doc(db, 'customers', custUid),  {
        fullName: 'CF Cust', contact: '+639170000099',
        termsAcceptedAt: Timestamp.now(), termsVersion: '1.0',
      });
      await setDoc(doc(db, 'config', 'pricing'), {
        refillPrice: 35.0, newGallonPrice: 250.0,
        updatedAt: Timestamp.now(), updatedBy: staffUid, updatedByName: 'Staff',
      });
      await setDoc(doc(db, 'orders', 'cf-order-1'), {
        customerId: custUid, customerName: 'CF Cust',
        customerContact: '+639170000099', address: '3 Test St',
        quantity: 1, amount: 35,
        orderCategory: 'Refill', type: 'Delivery',
        paymentMethod: 'Cash', paymentStatus: 'Unpaid',
        status: 'Pending', notes: '', isHistorical: false,
      });
    });
  });

  it('deny: staff cannot set gallonConflict on order update', async () => {
    await assertFails(
      updateDoc(
        doc(env.authenticatedContext(staffUid).firestore(), 'orders', 'cf-order-1'),
        { gallonConflict: true },
      ),
    );
  });

  it('deny: staff cannot set conflictGallons on order update', async () => {
    await assertFails(
      updateDoc(
        doc(env.authenticatedContext(staffUid).firestore(), 'orders', 'cf-order-1'),
        { conflictGallons: ['gal-x'] },
      ),
    );
  });

  it('deny: staff cannot set conflictWith on order update', async () => {
    await assertFails(
      updateDoc(
        doc(env.authenticatedContext(staffUid).firestore(), 'orders', 'cf-order-1'),
        { conflictWith: ['ord-x'] },
      ),
    );
  });

  it('allow: staff can update order status without conflict fields', async () => {
    await assertSucceeds(
      updateDoc(
        doc(env.authenticatedContext(staffUid).firestore(), 'orders', 'cf-order-1'),
        { status: 'Confirmed', updatedAt: serverTimestamp() },
      ),
    );
  });
});

// ══ customer cancel / place — exact app payloads (households, gallon locks) ══
//
// Mirrors FirestoreService.cancelOrderByCustomer: a transaction that reads the
// order, then updates ONLY the order with the fields below. Inventory restore
// (New Gallon) and gallon release (Refill) are server-side
// (restoreInventoryOnCustomerCancel / syncGallonLocations).
// Placement mirrors customer_order_screen.dart _placeOrder():
// New Gallon → deductInventoryAndAddOrder (tx: read inventory, update it,
// set order); Refill → addOrder.

describe('customer cancel / place — exact app payloads', () => {
  const HID      = 'fixc-household';
  const ownerUid = 'fixc-owner';
  const memberUid = 'fixc-member';
  const soloUid  = 'fixc-solo';
  const INV_ID   = 'fixc-inv';

  /// Exact fields cancelOrderByCustomer writes.
  function appCancelFields(uid: string, reason: string) {
    return {
      status:                    'Cancelled',
      cancelledBy:               uid,
      cancelledByRole:           'customer',
      cancelReason:              reason,
      cancelledAt:               serverTimestamp(),
      updatedAt:                 serverTimestamp(),
      'statusHistory.Cancelled': serverTimestamp(),
    };
  }

  /// Exact order payload from _placeOrder() (+ addOrder's isHistorical/createdAt).
  function appOrder(uid: string, opts: {
    category: 'Refill' | 'New Gallon';
    type: 'Delivery' | 'Pick-up';
    householdId?: string;
    gallonIds?: string[];
  }) {
    const isRefill = opts.category === 'Refill';
    return {
      customerId:      uid,
      customerName:    'Fix C Customer',
      customerContact: '+639170000010',
      address:         opts.type === 'Delivery' ? '1 Test St' : 'Pick-up — Station',
      quantity:        1,
      amount:          isRefill ? 35 : 250,
      orderCategory:   opts.category,
      type:            opts.type,
      paymentMethod:   'Cash',
      paymentStatus:   'Unpaid',
      status:          'Pending',
      notes:           '',
      ...(isRefill && opts.gallonIds ? { gallonIds: opts.gallonIds } : {}),
      ...(!isRefill ? { inventoryItemName: '5-Gallon Container' } : {}),
      ...(opts.type === 'Delivery' ? { cashTendered: isRefill ? 35 : 250 } : {}),
      ...(opts.householdId ? { householdId: opts.householdId } : {}),
      isHistorical:    false,
      createdAt:       serverTimestamp(),
    };
  }

  beforeEach(async () => {
    await seed(); // pricing config
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      for (const [uid, extra] of [
        [ownerUid,  { householdId: HID, householdRole: 'owner' }],
        [memberUid, { householdId: HID, householdRole: 'member' }],
        [soloUid,   {}],
      ] as [string, Record<string, unknown>][]) {
        await setDoc(doc(db, 'users', uid), { role: 'customer', active: true });
        await setDoc(doc(db, 'customers', uid), {
          fullName: 'Fix C Customer', contact: '+639170000010',
          termsAcceptedAt: Timestamp.now(), termsVersion: '1.0',
          stamps: 27, unpaidCount: 0, unpaidBalance: 0,
          ...extra,
        });
      }
      await setDoc(doc(db, 'households', HID), {
        name: 'Albino Family', ownerUid, memberUids: [ownerUid, memberUid],
        address: '1 Test St', unpaidCount: 0, unpaidBalance: 0,
        createdAt: Timestamp.now(),
      });
      await setDoc(doc(db, 'inventory', INV_ID), {
        name: '5-Gallon Container', total: 50, available: 20, outInUse: 0,
      });
      // Gallons locked by syncGallonLocations (CF-only fields present).
      await setDoc(doc(db, 'gallons', 'fixc-gal-1'), {
        gallonCode: 'GAL-AAAAAA-01', customerId: ownerUid, householdId: HID,
        status: 'In Use', activeOrderId: 'fixc-refill-locked',
        location: 'With customer',
      });
    });
  });

  async function seedOrder(id: string, data: Record<string, unknown>) {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'orders', id), {
        ...data, createdAt: Timestamp.now(),
      });
    });
  }

  /// Runs the app's cancel transaction as [uid].
  function appCancel(uid: string, orderId: string, reason = 'Changed my mind') {
    const db = env.authenticatedContext(uid).firestore();
    return runTransaction(db, async (tx) => {
      const ref  = doc(db, 'orders', orderId);
      const snap = await tx.get(ref);
      if (snap.data()?.['status'] !== 'Pending') throw new Error('not pending');
      tx.update(ref, appCancelFields(uid, reason));
    });
  }

  // ── a) household customer cancels own Pending New Gallon delivery ────────────
  it('allow: household owner cancels own New Gallon delivery (with householdId)', async () => {
    await seedOrder('fixc-ng-hh', appOrder(ownerUid,
      { category: 'New Gallon', type: 'Delivery', householdId: HID }));
    await assertSucceeds(appCancel(ownerUid, 'fixc-ng-hh'));
  });

  it('allow: household owner cancels own New Gallon delivery (no householdId — pre-join)', async () => {
    await seedOrder('fixc-ng-nohh', appOrder(ownerUid,
      { category: 'New Gallon', type: 'Delivery' }));
    await assertSucceeds(appCancel(ownerUid, 'fixc-ng-nohh'));
  });

  it('allow: all 4 app reasons on a household New Gallon order', async () => {
    const reasons = ['Changed my mind', 'Ordered by mistake',
      'Wrong address or details', 'My delivery address changed unexpectedly'];
    for (const [i, r] of reasons.entries()) {
      await seedOrder(`fixc-ng-r${i}`, appOrder(ownerUid,
        { category: 'New Gallon', type: 'Delivery', householdId: HID }));
      await assertSucceeds(appCancel(ownerUid, `fixc-ng-r${i}`, r));
    }
  });

  it('deny: old client path — order write then inventory write with clamped outInUse', async () => {
    // Pre-fix client restored inventory itself and clamped outInUse at 0,
    // breaking the conservation rule whenever outInUse < quantity.
    await seedOrder('fixc-ng-old', appOrder(ownerUid,
      { category: 'New Gallon', type: 'Delivery', householdId: HID }));
    const db = env.authenticatedContext(ownerUid).firestore();
    const b = writeBatch(db);
    b.update(doc(db, 'orders', 'fixc-ng-old'), appCancelFields(ownerUid, 'Changed my mind'));
    b.update(doc(db, 'inventory', INV_ID), {
      available: 21, outInUse: 0, cancelOrderId: 'fixc-ng-old', updatedAt: serverTimestamp(),
    });
    await assertFails(b.commit());
  });

  // ── b) household customer cancels own Pending Refill with selected gallons ───
  it('allow: household member cancels own Refill with gallons', async () => {
    await seedOrder('fixc-refill-hh', appOrder(memberUid,
      { category: 'Refill', type: 'Delivery', householdId: HID, gallonIds: ['fixc-gal-1'] }));
    await assertSucceeds(appCancel(memberUid, 'fixc-refill-hh'));
  });

  it("deny: household member cancels the owner's order", async () => {
    await seedOrder('fixc-owner-order', appOrder(ownerUid,
      { category: 'Refill', type: 'Delivery', householdId: HID }));
    await assertFails(appCancel(memberUid, 'fixc-owner-order'));
  });

  // ── c) customer NOT in a household × each order type ─────────────────────────
  for (const category of ['Refill', 'New Gallon'] as const) {
    for (const type of ['Delivery', 'Pick-up'] as const) {
      it(`allow: solo customer cancels ${category} ${type}`, async () => {
        const id = `fixc-solo-${category}-${type}`.replace(/\s+/g, '');
        await seedOrder(id, appOrder(soloUid, {
          category, type,
          ...(category === 'Refill' ? { gallonIds: ['g-solo-1'] } : {}),
        }));
        await assertSucceeds(appCancel(soloUid, id));
      });
    }
  }

  // ── d) owner and member place New Gallon + Refill (householdId stamped) ──────
  for (const uid of [ownerUid, memberUid]) {
    it(`allow: ${uid} places a New Gallon order (inventory tx + householdId)`, async () => {
      const db = env.authenticatedContext(uid).firestore();
      const orderRef = doc(collection(db, 'orders'));
      await assertSucceeds(runTransaction(db, async (tx) => {
        const invRef = doc(db, 'inventory', INV_ID);
        const inv    = await tx.get(invRef);
        const available = (inv.data()?.['available'] as number) ?? 0;
        const outInUse  = (inv.data()?.['outInUse']  as number) ?? 0;
        tx.update(invRef, {
          available: available - 1, outInUse: outInUse + 1, updatedAt: serverTimestamp(),
        });
        tx.set(orderRef, appOrder(uid,
          { category: 'New Gallon', type: 'Delivery', householdId: HID }));
      }));
    });

    it(`deny: ${uid} creates a Refill order directly (placeRefillOrder only)`, async () => {
      const db = env.authenticatedContext(uid).firestore();
      await assertFails(addDoc(collection(db, 'orders'), appOrder(uid,
        { category: 'Refill', type: 'Pick-up', householdId: HID, gallonIds: ['fixc-gal-1'] })));
    });
  }

  it('deny: solo customer stamps a householdId that is not theirs', async () => {
    const db = env.authenticatedContext(soloUid).firestore();
    await assertFails(addDoc(collection(db, 'orders'), appOrder(soloUid,
      { category: 'Refill', type: 'Delivery', householdId: HID })));
  });

  // ── e) cancel after gallon locking wrote activeOrderId / conflict fields ─────
  it('allow: cancel Refill whose gallons are locked and order has gallonConflict fields', async () => {
    await seedOrder('fixc-refill-locked', {
      ...appOrder(ownerUid,
        { category: 'Refill', type: 'Delivery', householdId: HID, gallonIds: ['fixc-gal-1'] }),
      gallonConflict: true, conflictGallons: ['fixc-gal-1'], conflictWith: ['other-order'],
    });
    await assertSucceeds(appCancel(ownerUid, 'fixc-refill-locked'));
  });

  it('deny: customer cannot release a locked gallon themselves', async () => {
    const db = env.authenticatedContext(ownerUid).firestore();
    await assertFails(updateDoc(doc(db, 'gallons', 'fixc-gal-1'), {
      activeOrderId: deleteField(), location: 'With customer',
    }));
  });

  // ── server-only order field ─────────────────────────────────────────────────
  it('deny: staff sets inventoryRestored (CF-only)', async () => {
    await seedOrder('fixc-ng-staff', appOrder(ownerUid,
      { category: 'New Gallon', type: 'Delivery', householdId: HID }));
    await assertFails(updateDoc(doc(asStaff().firestore(), 'orders', 'fixc-ng-staff'), {
      inventoryRestored: true,
    }));
  });

  it('deny: customer sets inventoryRestored alongside the cancel', async () => {
    await seedOrder('fixc-ng-flag', appOrder(ownerUid,
      { category: 'New Gallon', type: 'Delivery', householdId: HID }));
    await assertFails(updateDoc(
      doc(env.authenticatedContext(ownerUid).firestore(), 'orders', 'fixc-ng-flag'),
      { ...appCancelFields(ownerUid, 'Changed my mind'), inventoryRestored: true }));
  });
});

// ══ optional credit limit (config/credit.enabled) ═════════════════════════════

describe('credit limit — optional (config/credit.enabled)', () => {
  const custUid = 'cust-optional-credit';

  function orderPayload() {
    return {
      customerId:      custUid,
      customerName:    'Optional Credit Customer',
      customerContact: '+639171234567',
      address:         '123 Test St',
      quantity:        1,
      amount:          250.0,
      orderCategory:   'New Gallon',
      type:            'Delivery',
      paymentMethod:   'Cash',
      paymentStatus:   'Unpaid',
      status:          'Pending',
      notes:           '',
      inventoryItemName: '5-Gallon Container',
      cashTendered:    250,
      isHistorical:    false,
      createdAt:       serverTimestamp(),
    };
  }

  async function seedCustomer(unpaidCount: number, unpaidBalance: number,
      credit: Record<string, unknown> | null) {
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await setDoc(doc(db, 'users', custUid), { role: 'customer' });
      await setDoc(doc(db, 'customers', custUid), {
        fullName: 'Optional Credit Customer', contact: '+639171234567',
        termsAcceptedAt: Timestamp.now(), termsVersion: '1.0',
        unpaidCount, unpaidBalance,
      });
      await setDoc(doc(db, 'config', 'pricing'), {
        refillPrice: 35.0, newGallonPrice: 250.0,
      });
      if (credit) await setDoc(doc(db, 'config', 'credit'), credit);
    });
  }

  const place = () => addDoc(
    collection(env.authenticatedContext(custUid).firestore(), 'orders'),
    orderPayload());

  it('allow: config/credit missing (no limit) even with many unpaid orders', async () => {
    await seedCustomer(9, 4000, null);
    await assertSucceeds(place());
  });

  it('allow: enabled false even when over the configured limits', async () => {
    await seedCustomer(5, 900, { enabled: false, maxUnpaidOrders: 2, maxUnpaidAmount: 500 });
    await assertSucceeds(place());
  });

  it('allow: config without "enabled" (legacy doc) does not block', async () => {
    await seedCustomer(5, 900, { maxUnpaidOrders: 2, maxUnpaidAmount: 500 });
    await assertSucceeds(place());
  });

  it('deny: enabled true and unpaid count at the limit', async () => {
    await seedCustomer(2, 70, { enabled: true, maxUnpaidOrders: 2, maxUnpaidAmount: 500 });
    await assertFails(place());
  });

  it('deny: enabled true and unpaid balance at the limit', async () => {
    await seedCustomer(1, 500, { enabled: true, maxUnpaidOrders: 2, maxUnpaidAmount: 500 });
    await assertFails(place());
  });

  it('allow: enabled true and under both limits', async () => {
    await seedCustomer(1, 35, { enabled: true, maxUnpaidOrders: 2, maxUnpaidAmount: 500 });
    await assertSucceeds(place());
  });

  it('allow: enabled true with limits missing (no limit, never 0)', async () => {
    await seedCustomer(7, 3000, { enabled: true });
    await assertSucceeds(place());
  });
});

// ══ household request states (requester / member / owner reads) ═════════════
//
// What the app reads in each state (HouseholdService + join page):
//   owner     → households/{hid} + requests where status == 'pending'
//   member    → households/{hid} only (listing requests is denied — the old
//               profile listener did that and showed "Could not load join
//               requests")
//   requester → own customers/{uid}.joinRequest; may read its own request doc
// None of these may fail with a permission error in any state.

describe('household request states', () => {
  const HID      = 'states-hh';
  const ownerUid = 'states-owner';
  const memberUid = 'states-member';
  const reqUid   = 'states-requester';

  async function seedStates(opts: {
    household?: boolean;
    request?: 'pending' | 'approved' | 'declined' | null;
    requesterIsMember?: boolean;
  }) {
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      for (const uid of [ownerUid, memberUid, reqUid]) {
        await setDoc(doc(db, 'users', uid), { role: 'customer', active: true });
      }
      await setDoc(doc(db, 'customers', ownerUid), {
        fullName: 'Albino', householdId: HID, householdRole: 'owner' });
      await setDoc(doc(db, 'customers', memberUid), {
        fullName: 'Member', householdId: HID, householdRole: 'member' });
      await setDoc(doc(db, 'customers', reqUid), {
        fullName: 'Kenzo Austria',
        ...(opts.requesterIsMember ? { householdId: HID, householdRole: 'member' } : {}),
        ...(opts.request ? { joinRequest: {
          householdId: HID, householdName: 'Albino House', status: opts.request,
          updatedAt: Timestamp.now() } } : {}),
      });
      if (opts.household !== false) {
        const memberUids = [ownerUid, memberUid,
          ...(opts.requesterIsMember ? [reqUid] : [])];
        await setDoc(doc(db, 'households', HID), {
          name: 'Albino House', ownerUid, memberUids,
          members: Object.fromEntries(memberUids.map((u) => [u,
            { name: u, role: u === ownerUid ? 'owner' : 'member', joinedAt: Timestamp.now() }])),
          createdAt: Timestamp.now(),
        });
      }
      if (opts.request) {
        await setDoc(doc(db, 'households', HID, 'requests', reqUid), {
          name: 'Kenzo Austria', contact: '+639170000099',
          status: opts.request, createdAt: Timestamp.now(), updatedAt: Timestamp.now(),
        });
      }
    });
  }

  const db = (uid: string) => env.authenticatedContext(uid).firestore();
  const pendingQuery = (uid: string) => getDocs(query(
    collection(db(uid), 'households', HID, 'requests'),
    where('status', '==', 'pending')));

  // ── pending ──
  it('pending: owner lists pending requests', async () => {
    await seedStates({ request: 'pending' });
    await assertSucceeds(pendingQuery(ownerUid));
  });
  it('pending: requester reads own request doc and own joinRequest', async () => {
    await seedStates({ request: 'pending' });
    await assertSucceeds(getDoc(doc(db(reqUid), 'households', HID, 'requests', reqUid)));
    await assertSucceeds(getDoc(doc(db(reqUid), 'customers', reqUid)));
  });
  it('pending: requester (not yet a member) cannot read the household doc', async () => {
    await seedStates({ request: 'pending' });
    await assertFails(getDoc(doc(db(reqUid), 'households', HID)));
  });
  it('member cannot list requests (root cause of the red error) — app no longer does', async () => {
    await seedStates({ request: 'pending' });
    await assertFails(pendingQuery(memberUid));
  });

  // ── approved (now a member) ──
  it('approved: new member reads household doc incl. members map', async () => {
    await seedStates({ request: 'approved', requesterIsMember: true });
    await assertSucceeds(getDoc(doc(db(reqUid), 'households', HID)));
  });
  it('approved: new member reads own (approved) request doc', async () => {
    await seedStates({ request: 'approved', requesterIsMember: true });
    await assertSucceeds(getDoc(doc(db(reqUid), 'households', HID, 'requests', reqUid)));
  });
  it('approved: owner pending list still works (approved request filtered out)', async () => {
    await seedStates({ request: 'approved', requesterIsMember: true });
    await assertSucceeds(pendingQuery(ownerUid));
  });

  // ── declined ──
  it('declined: requester reads own request doc and joinRequest', async () => {
    await seedStates({ request: 'declined' });
    await assertSucceeds(getDoc(doc(db(reqUid), 'households', HID, 'requests', reqUid)));
    await assertSucceeds(getDoc(doc(db(reqUid), 'customers', reqUid)));
  });

  // ── request deleted ──
  it('deleted: requester reading a missing request doc is allowed (no error)', async () => {
    await seedStates({ request: null });
    const snap = await assertSucceeds(
      getDoc(doc(db(reqUid), 'households', HID, 'requests', reqUid)));
    if (snap.exists()) throw new Error('expected missing doc');
  });

  // ── household dissolved ──
  it('dissolved: requester reads own request doc after the household is gone', async () => {
    await seedStates({ household: false, request: 'pending' });
    await assertSucceeds(getDoc(doc(db(reqUid), 'households', HID, 'requests', reqUid)));
  });
  it('dissolved: invite token lookup stays public (join page shows "no longer valid")', async () => {
    await seedStates({ household: false, request: null });
    await assertSucceeds(getDoc(doc(anon().firestore(), 'inviteTokens', 'gone-token')));
  });

  // ── server-managed customer fields ──
  it('deny: customer sets their own householdId (would grant household reads)', async () => {
    await seedStates({ request: null });
    await assertFails(updateDoc(doc(db(reqUid), 'customers', reqUid),
      { householdId: HID, householdRole: 'member' }));
  });
  it('deny: customer edits their own joinRequest', async () => {
    await seedStates({ request: 'declined' });
    await assertFails(updateDoc(doc(db(reqUid), 'customers', reqUid),
      { 'joinRequest.status': 'approved' }));
  });
  it('allow: customer still updates their address', async () => {
    await seedStates({ request: null });
    await assertSucceeds(updateDoc(doc(db(reqUid), 'customers', reqUid),
      { address: '2 New St' }));
  });
  it('deny: customer creates their own doc with a householdId', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'users', 'states-new'), { role: 'customer' });
    });
    await assertFails(setDoc(doc(db('states-new'), 'customers', 'states-new'), {
      fullName: 'New', termsAcceptedAt: serverTimestamp(), termsVersion: '1.0',
      householdId: HID,
    }));
  });
});

// ══ refill placement is server-only ══════════════════════════════════════════

describe('refill orders — server-only placement (placeRefillOrder)', () => {
  beforeEach(seed);

  it('deny: customer creates a Refill order directly', async () => {
    await assertFails(addDoc(collection(asCust().firestore(), 'orders'),
      validCustomerOrder(UID.cust)));
  });

  it('allow: customer still creates a New Gallon order directly', async () => {
    await assertSucceeds(addDoc(collection(asCust().firestore(), 'orders'),
      validNewGallonOrder(UID.cust)));
  });

  it('allow: staff creates a Refill order for a customer (counter path)', async () => {
    await assertSucceeds(addDoc(collection(asStaff().firestore(), 'orders'),
      validCustomerOrder(UID.cust)));
  });

  it('deny: customer reads or writes orderRequests (idempotency keys)', async () => {
    const db = asCust().firestore();
    await assertFails(getDoc(doc(db, 'orderRequests', `${UID.cust}_abc12345`)));
    await assertFails(setDoc(doc(db, 'orderRequests', `${UID.cust}_abc12345`),
      { orderId: 'x' }));
  });

  it('deny: clients read or write paymentRequests (server idempotency keys)', async () => {
    const customerDb = asCust().firestore();
    const staffDb = asStaff().firestore();
    for (const db of [customerDb, staffDb]) {
      const paymentRef = doc(db, 'paymentRequests', 'staff_request-001');
      await assertFails(getDoc(paymentRef));
      await assertFails(setDoc(paymentRef, { amountReceived: 100 }));
    }
  });

  it('deny: customer sets activeOrderId on their gallon', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'gallons', 'g-lock'), {
        customerId: UID.cust, gallonCode: 'GAL-AAAAAA-01', status: 'In Use' });
    });
    await assertFails(updateDoc(doc(asCust().firestore(), 'gallons', 'g-lock'),
      { activeOrderId: 'ord-x' }));
  });
});

// ══ audit fixes (system verification) ════════════════════════════════════════

describe('audit: expenses edit + inventory without outInUse', () => {
  beforeEach(seed);

  it('allow: admin edits an expense (updateExpense was always denied)', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'expenses', 'exp-1'), {
        amount: 100, category: 'Supplies', description: 'x', date: Timestamp.now(), createdBy: UID.admin,
      });
    });
    await assertSucceeds(updateDoc(doc(asAdmin().firestore(), 'expenses', 'exp-1'), {
      amount: 120, description: 'corrected',
    }));
  });

  it('deny: staff and customers cannot edit expenses', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'expenses', 'exp-2'), {
        amount: 100, category: 'Supplies', description: 'x', date: Timestamp.now(), createdBy: UID.admin,
      });
    });
    await assertFails(updateDoc(doc(asStaff().firestore(), 'expenses', 'exp-2'), { amount: 1 }));
    await assertFails(updateDoc(doc(asCust().firestore(), 'expenses', 'exp-2'), { amount: 1 }));
  });

  it('allow: customer New Gallon deduct on an inventory doc that has no outInUse yet', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'inventory', 'inv-old'), {
        name: '5-Gallon Container', total: 20, available: 10,
      });
    });
    await assertSucceeds(updateDoc(doc(asCust().firestore(), 'inventory', 'inv-old'), {
      available: 9, outInUse: 1, updatedAt: serverTimestamp(),
    }));
  });

  it('deny: the conservation rule still holds without outInUse (no free stock)', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'inventory', 'inv-old2'), {
        name: '5-Gallon Container', total: 20, available: 10,
      });
    });
    await assertFails(updateDoc(doc(asCust().firestore(), 'inventory', 'inv-old2'), {
      available: 9, outInUse: 0, updatedAt: serverTimestamp(),
    }));
  });
});

// ══ reward orders ════════════════════════════════════════════════════════════

describe('reward orders — server-only', () => {
  beforeEach(seed);

  it('deny: customer creates an orderCategory "Reward" order directly', async () => {
    await assertFails(addDoc(collection(asCust().firestore(), 'orders'), {
      ...validNewGallonOrder(UID.cust), orderCategory: 'Reward', amount: 0,
      rewardItem: 'Small Bottle 500ml', isRewardRedemption: true,
    }));
  });

  it('deny: staff sets stampsRefunded or inventoryDeducted (CF-only)', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'orders', 'rw-1'), {
        customerId: UID.cust, orderCategory: 'Reward', isRewardRedemption: true,
        status: 'Cancelled', paymentStatus: 'Paid', amount: 0, isHistorical: false,
      });
    });
    const db = asStaff().firestore();
    await assertFails(updateDoc(doc(db, 'orders', 'rw-1'), { stampsRefunded: true }));
    await assertFails(updateDoc(doc(db, 'orders', 'rw-1'), { inventoryDeducted: true }));
  });
});

describe('partial payments — amountPaid / payments[]', () => {
  beforeEach(async () => {
    await seed();
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'orders', 'pp-1'), {
        customerId: UID.cust, orderCategory: 'New Gallon', status: 'Delivered',
        paymentStatus: 'Unpaid', paymentMethod: 'Cash', amount: 250, quantity: 1,
        isHistorical: false,
      });
    });
  });
  const ref = () => doc(asStaff().firestore(), 'orders', 'pp-1');
  const entry = (amount: number) => ({
    amount, method: 'Cash', kind: 'payment', at: Timestamp.now(), by: UID.staff, byName: 'Staff',
  });

  it('allow: staff records ₱100 of ₱250 — order stays Unpaid', async () => {
    await assertSucceeds(updateDoc(ref(), { amountPaid: 100, payments: arrayUnion(entry(100)) }));
  });
  it('deny: staff marks Paid while amountPaid < amount', async () => {
    await assertFails(updateDoc(ref(), {
      amountPaid: 100, payments: arrayUnion(entry(100)), paymentStatus: 'Paid' }));
  });
  it('allow: staff pays the remainder and marks Paid', async () => {
    await updateDoc(ref(), { amountPaid: 100, payments: arrayUnion(entry(100)) });
    await assertSucceeds(updateDoc(ref(), {
      amountPaid: 250, payments: arrayUnion(entry(150)), paymentStatus: 'Paid' }));
  });
  it('deny: amountPaid above the amount or negative or non-number', async () => {
    await assertFails(updateDoc(ref(), { amountPaid: 300 }));
    await assertFails(updateDoc(ref(), { amountPaid: -1 }));
    await assertFails(updateDoc(ref(), { amountPaid: '100' }));
  });
  it('deny: removing or rewriting earlier payment entries (append-only)', async () => {
    await updateDoc(ref(), { amountPaid: 100, payments: arrayUnion(entry(100)) });
    await assertFails(updateDoc(ref(), { payments: [] }));
    await assertFails(updateDoc(ref(), { payments: [entry(1)] }));
  });
  it('deny: customer creates an order with amountPaid / payments / paidAt', async () => {
    const db = asCust().firestore();
    await assertFails(addDoc(collection(db, 'orders'), { ...validNewGallonOrder(UID.cust), amountPaid: 250 }));
    await assertFails(addDoc(collection(db, 'orders'), { ...validNewGallonOrder(UID.cust), payments: [entry(250)] }));
    await assertFails(addDoc(collection(db, 'orders'), { ...validNewGallonOrder(UID.cust), paidAt: Timestamp.now() }));
  });
});

describe('GCash amount sent, overpayment and refunds', () => {
  beforeEach(seed);
  const gcash = (extra: Record<string, unknown> = {}) => {
    const { cashTendered: _c, ...o } = validNewGallonOrder(UID.cust);
    return { ...o, paymentMethod: 'GCash', gcashRefNumber: '1234567890', ...extra };
  };
  const place = (extra: Record<string, unknown> = {}) =>
    addDoc(collection(asCust().firestore(), 'orders'), gcash(extra));

  it('deny: GCash checkout without amountSent', async () => {
    await assertFails(place());
  });
  it('deny: amountSent below the total', async () => {
    await assertFails(place({ amountSent: 200 }));
  });
  it('allow: exact amount (no overpaid flag)', async () => {
    await assertSucceeds(place({ amountSent: 250 }));
  });
  it('allow: overpaid ₱300 with overpaid:true and changeDue 50', async () => {
    await assertSucceeds(place({ amountSent: 300, overpaid: true, changeDue: 50 }));
  });
  it('deny: overpaid without the flag, or a wrong changeDue', async () => {
    await assertFails(place({ amountSent: 300 }));
    await assertFails(place({ amountSent: 300, overpaid: true, changeDue: 10 }));
  });
  it('deny: amountSent above total + change cap', async () => {
    await assertFails(place({ amountSent: 751, overpaid: true, changeDue: 501 }));
  });
  it('deny: customer sets overpaymentStatus / refundStatus / changeGiven at checkout', async () => {
    await assertFails(place({ amountSent: 300, overpaid: true, changeDue: 50, overpaymentStatus: 'Confirmed' }));
    await assertFails(place({ amountSent: 250, refundStatus: 'Refunded' }));
    await assertFails(place({ amountSent: 300, overpaid: true, changeDue: 50, changeGiven: { amount: 50 } }));
  });

  describe('staff adjustments', () => {
    beforeEach(async () => {
      await env.withSecurityRulesDisabled(async (ctx) => {
        await setDoc(doc(ctx.firestore(), 'orders', 'gc-1'), {
          ...gcash({ amountSent: 300, overpaid: true, changeDue: 50 }),
          status: 'Confirmed', createdAt: Timestamp.now(),
        });
        await setDoc(doc(ctx.firestore(), 'orders', 'gc-2'), {
          ...gcash({ amountSent: 250 }), status: 'Cancelled', paymentStatus: 'Paid',
          refundStatus: 'Pending', createdAt: Timestamp.now(),
        });
      });
    });
    const ref = (id: string) => doc(asStaff().firestore(), 'orders', id);
    const pay = (amount: number, method = 'GCash', kind = 'payment') =>
      ({ amount, method, kind, at: Timestamp.now(), by: UID.staff, byName: 'Staff' });

    it('allow: Confirm overpayment → Paid with +₱300 GCash entry', async () => {
      await assertSucceeds(updateDoc(ref('gc-1'), {
        overpaymentStatus: 'Confirmed', paymentStatus: 'Paid', amountPaid: 250,
        payments: arrayUnion(pay(300)) }));
    });
    it('allow: Change given ₱50 after confirm; deny a different amount', async () => {
      await updateDoc(ref('gc-1'), { overpaymentStatus: 'Confirmed', paymentStatus: 'Paid',
        amountPaid: 250, payments: arrayUnion(pay(300)) });
      await assertFails(updateDoc(ref('gc-1'), { overpaymentStatus: 'Change given',
        changeGiven: { amount: 40, by: UID.staff, byName: 'Staff', at: Timestamp.now() } }));
      await assertSucceeds(updateDoc(ref('gc-1'), { overpaymentStatus: 'Change given',
        changeGiven: { amount: 50, by: UID.staff, byName: 'Staff', at: Timestamp.now() },
        payments: arrayUnion(pay(-50, 'Cash', 'change')) }));
    });
    it('deny: staff edits amountSent / changeDue, or sets overpaymentStatus on a non-overpaid order', async () => {
      await assertFails(updateDoc(ref('gc-1'), { changeDue: 0 }));
      await assertFails(updateDoc(ref('gc-1'), { amountSent: 250 }));
      await assertFails(updateDoc(ref('gc-2'), { overpaymentStatus: 'Confirmed' }));
    });
    it('allow: Mark refunded with GCash ref; deny without a valid ref or bad method', async () => {
      const at = Timestamp.now();
      await assertFails(updateDoc(ref('gc-2'), { refundStatus: 'Refunded',
        refund: { amount: 250, method: 'GCash', ref: '12', by: UID.staff, byName: 'Staff', at } }));
      await assertFails(updateDoc(ref('gc-2'), { refundStatus: 'Refunded',
        refund: { amount: 250, method: 'Bank', by: UID.staff, byName: 'Staff', at } }));
      await assertSucceeds(updateDoc(ref('gc-2'), { refundStatus: 'Refunded',
        refund: { amount: 250, method: 'GCash', ref: '9876543210', by: UID.staff, byName: 'Staff', at },
        payments: arrayUnion(pay(-250, 'GCash', 'refund')) }));
    });
    it('deny: a recorded refund cannot be changed; refund only on cancelled orders', async () => {
      const at = Timestamp.now();
      await updateDoc(ref('gc-2'), { refundStatus: 'Refunded',
        refund: { amount: 250, method: 'Cash', by: UID.staff, byName: 'Staff', at } });
      await assertFails(updateDoc(ref('gc-2'), { refundStatus: 'Pending' }));
      await assertFails(updateDoc(ref('gc-2'), {
        refund: { amount: 1, method: 'Cash', by: UID.staff, byName: 'Staff', at } }));
      await assertFails(updateDoc(ref('gc-1'), { refundStatus: 'Pending' }));
    });
  });
});

describe('customer cancel — paid GCash orders go through the station', () => {
  beforeEach(seed);
  const cancelPayload = () => ({
    status: 'Cancelled', cancelledBy: UID.cust, cancelledByRole: 'customer',
    cancelReason: 'Changed my mind', cancelledAt: serverTimestamp(), updatedAt: serverTimestamp(),
  });
  async function seedOrder(id: string, pay: string) {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'orders', id), {
        customerId: UID.cust, orderCategory: 'Refill', status: 'Pending', type: 'Pick-up',
        paymentMethod: 'GCash', paymentStatus: pay, amount: 35, quantity: 1, isHistorical: false,
      });
    });
  }
  it('deny: customer cancels a Pending GCash order already marked Paid', async () => {
    await seedOrder('gcx-paid', 'Paid');
    await assertFails(updateDoc(doc(asCust().firestore(), 'orders', 'gcx-paid'), cancelPayload()));
  });
  it('allow: customer cancels a Pending unpaid GCash order', async () => {
    await seedOrder('gcx-unpaid', 'Unpaid');
    await assertSucceeds(updateDoc(doc(asCust().firestore(), 'orders', 'gcx-unpaid'), cancelPayload()));
  });
});

// ══ Recycle bin + audit log ═══════════════════════════════════════════════════

describe('archive — no client hard deletes', () => {
  beforeEach(async () => {
    await seed();
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await setDoc(doc(db, 'orders', 'ar-o1'), { customerId: UID.cust, status: 'Pending',
        amount: 35, quantity: 1, isHistorical: false });
      await setDoc(doc(db, 'gallons', 'ar-g1'), { customerId: UID.cust, gallonCode: 'GAL-AR' });
      await setDoc(doc(db, 'expenses', 'ar-e1'), { amount: 100, category: 'Fuel' });
      await setDoc(doc(db, 'archive', 'orders__x'), { type: 'order', label: 'x', archived: true });
    });
  });
  for (const [who, ctx] of [['staff', () => asStaff()], ['admin', () => asAdmin()]] as const) {
    it(`deny: ${who} deletes an order, customer, gallon or expense`, async () => {
      const db = ctx().firestore();
      await assertFails(deleteDoc(doc(db, 'orders', 'ar-o1')));
      await assertFails(deleteDoc(doc(db, 'customers', UID.cust)));
      await assertFails(deleteDoc(doc(db, 'gallons', 'ar-g1')));
      await assertFails(deleteDoc(doc(db, 'expenses', 'ar-e1')));
    });
  }
  it('archive: only admin reads; nobody writes from the client', async () => {
    await assertSucceeds(getDoc(doc(asAdmin().firestore(), 'archive', 'orders__x')));
    await assertFails(getDoc(doc(asStaff().firestore(), 'archive', 'orders__x')));
    await assertFails(getDoc(doc(asCust().firestore(), 'archive', 'orders__x')));
    await assertFails(setDoc(doc(asAdmin().firestore(), 'archive', 'orders__y'), { type: 'order' }));
    await assertFails(deleteDoc(doc(asAdmin().firestore(), 'archive', 'orders__x')));
  });
});

describe('auditLog — append-only', () => {
  beforeEach(seed);
  const entry = (uid: string, role: string, extra: Record<string, unknown> = {}) => ({
    at: serverTimestamp(), actorUid: uid, actorName: 'X', actorRole: role,
    action: 'price_change', targetType: 'config', targetId: 'pricing',
    targetLabel: '', summary: 'Changed prices', before: 'refillPrice: 35',
    after: 'refillPrice: 40', source: 'client', ...extra,
  });
  it('allow: admin and staff add an entry naming themselves, real role, server time', async () => {
    await assertSucceeds(addDoc(collection(asAdmin().firestore(), 'auditLog'), entry(UID.admin, 'admin')));
    await assertSucceeds(addDoc(collection(asStaff().firestore(), 'auditLog'),
      entry(UID.staff, 'staff', { action: 'payment_edit' })));
  });
  it('deny: forged actor, forged role, client time, unknown action, server-only action, extra field', async () => {
    const db = asStaff().firestore();
    const add = (e: Record<string, unknown>) => addDoc(collection(db, 'auditLog'), e);
    await assertFails(add(entry(UID.admin, 'admin')));
    await assertFails(add(entry(UID.staff, 'admin')));
    await assertFails(add(entry(UID.staff, 'staff', { at: Timestamp.now() })));
    await assertFails(add(entry(UID.staff, 'staff', { action: 'whatever' })));
    await assertFails(add(entry(UID.staff, 'staff', { action: 'archive' })));
    await assertFails(add(entry(UID.staff, 'staff', { source: 'server' })));
    await assertFails(add(entry(UID.staff, 'staff', { hacked: true })));
  });
  it('deny: customers write; anyone edits or deletes; staff reads', async () => {
    await assertFails(addDoc(collection(asCust().firestore(), 'auditLog'), entry(UID.cust, 'customer')));
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'auditLog', 'a1'), { summary: 's', action: 'refund' });
    });
    await assertFails(updateDoc(doc(asAdmin().firestore(), 'auditLog', 'a1'), { summary: 'x' }));
    await assertFails(deleteDoc(doc(asAdmin().firestore(), 'auditLog', 'a1')));
    await assertFails(getDoc(doc(asStaff().firestore(), 'auditLog', 'a1')));
    await assertSucceeds(getDoc(doc(asAdmin().firestore(), 'auditLog', 'a1')));
  });
});

// ══ Staff roles ═══════════════════════════════════════════════════════════════

describe('staff roles — key boundaries', () => {
  const R = { cashier: 'sr-cashier', rider: 'sr-rider', refiller: 'sr-refiller', all: 'sr-all' };
  const as = (uid: string) => env.authenticatedContext(uid, {}).firestore();
  beforeEach(async () => {
    await seed();
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await setDoc(doc(db, 'users', R.cashier),  { role: 'staff', active: true, staffRole: 'Cashier' });
      await setDoc(doc(db, 'users', R.rider),    { role: 'staff', active: true, staffRole: 'Rider' });
      await setDoc(doc(db, 'users', R.refiller), { role: 'staff', active: true, staffRole: 'Refiller' });
      await setDoc(doc(db, 'users', R.all),      { role: 'staff', active: true, staffRole: 'Staff (all)' });
      await setDoc(doc(db, 'orders', 'sr-o1'), { customerId: UID.cust, status: 'Refilling',
        type: 'Delivery', paymentStatus: 'Unpaid', paymentMethod: 'Cash', amount: 35,
        quantity: 1, isHistorical: false });
      await setDoc(doc(db, 'inventory', 'sr-inv'), { name: '5-Gallon Container', total: 100,
        available: 50, outInUse: 10, damaged: 0 });
      await setDoc(doc(db, 'expenses', 'sr-e1'), { amount: 10, category: 'Fuel' });
    });
  });
  const walkIn = () => ({ customerId: '', customerName: 'Walk-in', status: 'Completed',
    type: 'Walk-in', paymentStatus: 'Paid', amount: 35, quantity: 1, isHistorical: false,
    orderCategory: 'Refill', createdAt: serverTimestamp() });

  it('Quick Sale: cashier and all-access staff yes; rider and refiller no', async () => {
    await assertSucceeds(addDoc(collection(as(R.cashier), 'orders'), walkIn()));
    await assertSucceeds(addDoc(collection(as(R.all), 'orders'), walkIn()));
    await assertSucceeds(addDoc(collection(as(UID.staff), 'orders'), walkIn())); // no staffRole = all
    await assertFails(addDoc(collection(as(R.rider), 'orders'), walkIn()));
    await assertFails(addDoc(collection(as(R.refiller), 'orders'), walkIn()));
  });
  it('payments: rider collects at delivery; refiller cannot touch payment fields', async () => {
    await assertFails(updateDoc(doc(as(R.refiller), 'orders', 'sr-o1'), { paymentStatus: 'Paid' }));
    await assertFails(addDoc(collection(as(R.refiller), 'orders', 'sr-o1', 'paymentLog'), { status: 'Paid' }));
    await assertSucceeds(updateDoc(doc(as(R.rider), 'orders', 'sr-o1'),
      { status: 'In Transit' }));
    await assertSucceeds(updateDoc(doc(as(R.rider), 'orders', 'sr-o1'),
      { paymentStatus: 'Paid' }));
    await assertFails(updateDoc(doc(as(R.rider), 'orders', 'sr-o1'),
      { status: 'Delivered' }));
  });
  it('status steps per role', async () => {
    await assertSucceeds(updateDoc(doc(as(R.refiller), 'orders', 'sr-o1'), { status: 'Ready for Pickup' }));
    await assertFails(updateDoc(doc(as(R.refiller), 'orders', 'sr-o1'), { status: 'Delivered' }));
    await assertFails(updateDoc(doc(as(R.rider), 'orders', 'sr-o1'), { status: 'Cancelled' }));
    await assertFails(updateDoc(doc(as(R.cashier), 'orders', 'sr-o1'), { status: 'Refilling' }));
    await assertSucceeds(updateDoc(doc(as(R.cashier), 'orders', 'sr-o1'), { status: 'Cancelled' }));
  });
  it('inventory totals: refiller yes', async () => {
    await assertSucceeds(updateDoc(doc(as(R.refiller), 'inventory', 'sr-inv'), { total: 120, available: 70 }));
  });
  it('inventory totals: rider and cashier only zero-sum moves', async () => {
    await assertFails(updateDoc(doc(as(R.rider), 'inventory', 'sr-inv'), { total: 999 }));
    await assertFails(updateDoc(doc(as(R.cashier), 'inventory', 'sr-inv'), { available: 99 }));
    await assertSucceeds(updateDoc(doc(as(R.cashier), 'inventory', 'sr-inv'),
      { available: 49, outInUse: 11 }));
    await assertFails(deleteDoc(doc(as(R.rider), 'inventory', 'sr-inv')));
  });
  it('prices/settings, expenses and audit stay admin-only for every staff role', async () => {
    for (const uid of Object.values(R)) {
      await assertFails(setDoc(doc(as(uid), 'config', 'pricing'), { refillPrice: 1 }));
      await assertFails(getDoc(doc(as(uid), 'expenses', 'sr-e1')));
      await assertFails(getDocs(collection(as(uid), 'auditLog')));
    }
  });
  it('customers: rider may only verify/block; refiller may not edit', async () => {
    await assertSucceeds(updateDoc(doc(as(R.rider), 'customers', UID.cust), { verified: true }));
    await assertFails(updateDoc(doc(as(R.rider), 'customers', UID.cust), { address: 'x' }));
    await assertFails(updateDoc(doc(as(R.refiller), 'customers', UID.cust), { verified: false }));
    await assertSucceeds(updateDoc(doc(as(R.cashier), 'customers', UID.cust), { address: 'New St' }));
  });
});

// ══ Sessions — newest login wins ══════════════════════════════════════════════

describe('sessions — stale device writes are rejected', () => {
  beforeEach(async () => {
    await seed();
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await updateDoc(doc(db, 'users', UID.cust), { activeSessionId: 'sess-B' });
      await updateDoc(doc(db, 'users', UID.staff), { activeSessionId: 'staff-B' });
      await setDoc(doc(db, 'orders', 'ss-o1'), { customerId: UID.cust, status: 'Pending',
        type: 'Pick-up', paymentStatus: 'Unpaid', paymentMethod: 'Cash', amount: 35,
        quantity: 1, isHistorical: false });
    });
  });
  const cancel = (sessionId?: string) => ({
    status: 'Cancelled', cancelledBy: UID.cust, cancelledByRole: 'customer',
    cancelReason: 'Changed my mind', cancelledAt: serverTimestamp(), updatedAt: serverTimestamp(),
    ...(sessionId ? { sessionId } : {}),
  });
  it('customer create: current session allowed; old session or none denied', async () => {
    const db = asCust().firestore();
    await assertSucceeds(addDoc(collection(db, 'orders'), { ...validNewGallonOrder(UID.cust), sessionId: 'sess-B' }));
    await assertFails(addDoc(collection(db, 'orders'), { ...validNewGallonOrder(UID.cust), sessionId: 'sess-A' }));
    await assertFails(addDoc(collection(db, 'orders'), validNewGallonOrder(UID.cust)));
  });
  it('customer cancel from the replaced device is denied; from the current one allowed', async () => {
    const ref = doc(asCust().firestore(), 'orders', 'ss-o1');
    await assertFails(updateDoc(ref, cancel('sess-A')));
    await assertSucceeds(updateDoc(ref, cancel('sess-B')));
  });
  it('staff status/payment update needs the current session', async () => {
    const ref = doc(asStaff().firestore(), 'orders', 'ss-o1');
    await assertFails(updateDoc(ref, { status: 'Confirmed', sessionId: 'staff-A' }));
    await assertFails(updateDoc(ref, { paymentStatus: 'Paid' }));
    await assertSucceeds(updateDoc(ref, { status: 'Confirmed', sessionId: 'staff-B' }));
  });
  it('accounts without an activeSessionId (older app) are not blocked', async () => {
    await assertSucceeds(addDoc(collection(asCust(UID.cust2).firestore(), 'orders'),
      validNewGallonOrder(UID.cust2)));
  });
  it('[admin-security] own activeSessionId remains allowed but privileged edits are denied', async () => {
    await assertSucceeds(updateDoc(doc(asCust().firestore(), 'users', UID.cust),
      { activeSessionId: 'sess-C', sessionDevice: 'Chrome on Windows', lastActiveAt: serverTimestamp() }));
    await assertFails(updateDoc(doc(asStaff().firestore(), 'users', UID.staff), { staffRole: 'Staff (all)' }));
    await assertFails(updateDoc(doc(asCust().firestore(), 'users', UID.staff), { activeSessionId: 'x' }));
    await assertFails(updateDoc(doc(asAdmin().firestore(), 'users', UID.staff),
      { activeSessionId: 'revoked-123' }));
  });
});

// Trusted pickup verification is server-managed. Existing client status
// permissions remain in place except for the atomic Gallons Collected step.
describe('trusted pickup verification rules', () => {
  const rider = 'pickup-rider';
  const refiller = 'pickup-refiller';
  const cashier = 'pickup-cashier';
  const orderId = 'pickup-order';
  const client = (uid: string) => env.authenticatedContext(uid).firestore();

  beforeEach(async () => {
    await seed();
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await setDoc(doc(db, 'users', rider), {
        role: 'staff', active: true, staffRole: 'Rider',
      });
      await setDoc(doc(db, 'users', refiller), {
        role: 'staff', active: true, staffRole: 'Refiller',
      });
      await setDoc(doc(db, 'users', cashier), {
        role: 'staff', active: true, staffRole: 'Cashier',
      });
      await setDoc(doc(db, 'orders', orderId), {
        customerId: UID.cust,
        customerName: 'Pickup Customer',
        orderCategory: 'Refill',
        type: 'Delivery',
        status: 'On the Way to Pick Up',
        paymentStatus: 'Unpaid',
        paymentMethod: 'Cash',
        amount: 35,
        quantity: 1,
        gallonIds: ['pickup-gallon'],
        isHistorical: false,
      });
    });
  });

  it('denies forged pickup evidence on create for admin, staff and customer', async () => {
    const forged = {
      customerId: UID.cust,
      customerName: 'Pickup Customer',
      orderCategory: 'New Gallon',
      type: 'Delivery',
      address: '1 Test St',
      status: 'Pending',
      paymentStatus: 'Unpaid',
      paymentMethod: 'Cash',
      amount: 250,
      quantity: 1,
      isHistorical: false,
      pickupVerification: { state: 'finalized' },
    };
    await assertFails(addDoc(collection(asAdmin().firestore(), 'orders'), forged));
    await assertFails(addDoc(collection(asStaff().firestore(), 'orders'), forged));
    await assertFails(addDoc(collection(asCust().firestore(), 'orders'), forged));
  });

  it('denies client creation, editing and deletion of pickup evidence', async () => {
    const ref = doc(client(rider), 'orders', orderId);
    await assertFails(updateDoc(ref, { pickupVerification: { state: 'draft' } }));
    await env.withSecurityRulesDisabled(async (ctx) => {
      await updateDoc(doc(ctx.firestore(), 'orders', orderId), {
        pickupVerification: { schemaVersion: 1, state: 'draft' },
      });
    });
    await assertFails(updateDoc(ref, { pickupVerification: deleteField() }));
  });

  it('denies direct Gallons Collected for every previously authorized client role', async () => {
    for (const db of [asAdmin().firestore(), asStaff().firestore(), client(rider), client(refiller)]) {
      await assertFails(updateDoc(doc(db, 'orders', orderId), {
        status: 'Gallons Collected',
      }));
    }
  });

  it('requires live Refill Delivery orders to be created at Pending', async () => {
    const liveRefillDelivery = {
      customerId: UID.cust,
      customerName: 'Pickup Customer',
      orderCategory: 'Refill',
      type: 'Delivery',
      address: '1 Test St',
      paymentStatus: 'Unpaid',
      paymentMethod: 'Cash',
      amount: 35,
      quantity: 1,
      gallonIds: ['pickup-gallon'],
      isHistorical: false,
    };

    for (const db of [asAdmin().firestore(), asStaff().firestore()]) {
      await assertSucceeds(addDoc(collection(db, 'orders'), {
        ...liveRefillDelivery,
        status: 'Pending',
      }));
      await assertFails(addDoc(collection(db, 'orders'), {
        ...liveRefillDelivery,
        status: 'Gallons Collected',
      }));
      await assertFails(addDoc(collection(db, 'orders'), {
        ...liveRefillDelivery,
        status: 'Refilling',
      }));
    }

    await assertSucceeds(addDoc(collection(asAdmin().firestore(), 'orders'), {
      ...liveRefillDelivery,
      status: 'Delivered',
      isHistorical: true,
    }));
  });

  it('keeps unrelated allowed status transitions intact', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await updateDoc(doc(ctx.firestore(), 'orders', orderId), { status: 'Confirmed' });
    });
    await assertSucceeds(updateDoc(doc(client(rider), 'orders', orderId), {
      status: 'On the Way to Pick Up',
    }));
    await env.withSecurityRulesDisabled(async (ctx) => {
      await updateDoc(doc(ctx.firestore(), 'orders', orderId), { status: 'Gallons Collected' });
    });
    await assertSucceeds(updateDoc(doc(client(refiller), 'orders', orderId), {
      status: 'Refilling',
    }));
  });

  it('does not broaden cashier status permissions', async () => {
    await assertFails(updateDoc(doc(client(cashier), 'orders', orderId), {
      status: 'Refilling',
    }));
  });
});

// Trusted final delivery is server-managed. Clients retain their existing
// intermediate status, payment, customer-confirmation and archive access, but
// cannot manufacture the terminal transition or its idempotency evidence.
describe('trusted final delivery rules', () => {
  const rider = 'delivery-rider';
  const refiller = 'delivery-refiller';
  const cashier = 'delivery-cashier';
  const orderId = 'delivery-order';
  const finalizedOrderId = 'delivery-finalized';
  const client = (uid: string) => env.authenticatedContext(uid).firestore();
  const marker = {
    schemaVersion: 1,
    state: 'finalized',
    requestId: 'delivery-request-1',
    actorUid: UID.staff,
  };

  beforeEach(async () => {
    await seed();
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await setDoc(doc(db, 'users', rider), {
        role: 'staff', active: true, staffRole: 'Rider',
      });
      await setDoc(doc(db, 'users', refiller), {
        role: 'staff', active: true, staffRole: 'Refiller',
      });
      await setDoc(doc(db, 'users', cashier), {
        role: 'staff', active: true, staffRole: 'Cashier',
      });
      const base = {
        customerId: UID.cust,
        customerName: 'Delivery Customer',
        customerContact: '+639171234567',
        address: '1 Test St',
        orderCategory: 'Refill',
        type: 'Delivery',
        status: 'In Transit',
        paymentStatus: 'Unpaid',
        paymentMethod: 'Cash',
        amount: 35,
        amountPaid: 0,
        quantity: 1,
        gallonIds: ['delivery-gallon'],
        isHistorical: false,
      };
      await setDoc(doc(db, 'orders', orderId), base);
      await setDoc(doc(db, 'orders', finalizedOrderId), {
        ...base,
        status: 'Delivered',
        deliveryFinalization: marker,
      });
      await setDoc(doc(db, 'archive', 'orders__delivery'), {
        type: 'order', label: 'Delivered order', archived: true,
      });
    });
  });

  it('denies direct Delivered writes by Admin, Staff (all), and Rider', async () => {
    for (const db of [asAdmin().firestore(), asStaff().firestore(), client(rider)]) {
      await assertFails(updateDoc(doc(db, 'orders', orderId), {
        status: 'Delivered',
      }));
    }
  });

  it('denies creating, forging, editing, or removing delivery finalization evidence', async () => {
    const forgedHistorical = {
      customerId: UID.cust,
      customerName: 'Historical Delivery',
      address: '1 Test St',
      orderCategory: 'New Gallon',
      type: 'Delivery',
      status: 'Delivered',
      paymentStatus: 'Paid',
      paymentMethod: 'Cash',
      amount: 250,
      quantity: 1,
      isHistorical: true,
      deliveryFinalization: marker,
    };
    await assertFails(addDoc(collection(asAdmin().firestore(), 'orders'), forgedHistorical));
    await assertFails(updateDoc(doc(asAdmin().firestore(), 'orders', orderId), {
      deliveryFinalization: marker,
    }));
    await assertFails(updateDoc(doc(asStaff().firestore(), 'orders', finalizedOrderId), {
      deliveryFinalization: { ...marker, state: 'tampered' },
    }));
    await assertFails(updateDoc(doc(client(rider), 'orders', finalizedOrderId), {
      deliveryFinalization: deleteField(),
    }));
  });

  it('denies manufacturing a live Delivered order through create or history conversion', async () => {
    const delivered = {
      customerId: UID.cust,
      customerName: 'Forged Delivery',
      address: '1 Test St',
      orderCategory: 'New Gallon',
      type: 'Delivery',
      status: 'Delivered',
      paymentStatus: 'Paid',
      paymentMethod: 'Cash',
      amount: 250,
      quantity: 1,
    };
    await assertFails(addDoc(collection(asAdmin().firestore(), 'orders'), {
      ...delivered,
      isHistorical: false,
    }));
    const historical = await addDoc(collection(asAdmin().firestore(), 'orders'), {
      ...delivered,
      isHistorical: true,
    });
    await assertFails(updateDoc(historical, { isHistorical: false }));
  });

  it('keeps authorized intermediate transitions and verified-pickup boundary intact', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await updateDoc(doc(ctx.firestore(), 'orders', orderId), { status: 'Confirmed' });
    });
    await assertSucceeds(updateDoc(doc(client(rider), 'orders', orderId), {
      status: 'On the Way to Pick Up',
    }));
    await assertFails(updateDoc(doc(client(rider), 'orders', orderId), {
      status: 'Gallons Collected',
    }));
    await env.withSecurityRulesDisabled(async (ctx) => {
      await updateDoc(doc(ctx.firestore(), 'orders', orderId), { status: 'Gallons Collected' });
    });
    await assertSucceeds(updateDoc(doc(client(refiller), 'orders', orderId), {
      status: 'Refilling',
    }));
  });

  it('preserves customer confirmation on callable-finalized orders', async () => {
    await assertSucceeds(updateDoc(
      doc(asCust().firestore(), 'orders', finalizedOrderId),
      { customerConfirmedAt: serverTimestamp(), updatedAt: serverTimestamp() },
    ));
  });

  it('preserves payment permissions without broadening Refiller access', async () => {
    for (const db of [asAdmin().firestore(), asStaff().firestore(), client(rider), client(cashier)]) {
      await assertSucceeds(updateDoc(doc(db, 'orders', orderId), {
        paymentStatus: 'Paid', amountPaid: 35,
      }));
      await env.withSecurityRulesDisabled(async (ctx) => {
        await updateDoc(doc(ctx.firestore(), 'orders', orderId), {
          paymentStatus: 'Unpaid', amountPaid: 0,
        });
      });
    }
    await assertFails(updateDoc(doc(client(refiller), 'orders', orderId), {
      paymentStatus: 'Paid', amountPaid: 35,
    }));
  });

  it('preserves historical creation and existing archive access', async () => {
    await assertSucceeds(addDoc(collection(asAdmin().firestore(), 'orders'), {
      customerId: UID.cust,
      customerName: 'Historical Delivery',
      address: '1 Test St',
      orderCategory: 'New Gallon',
      type: 'Delivery',
      status: 'Delivered',
      paymentStatus: 'Paid',
      paymentMethod: 'Cash',
      amount: 250,
      quantity: 1,
      isHistorical: true,
    }));
    await assertSucceeds(getDoc(doc(asAdmin().firestore(), 'archive', 'orders__delivery')));
    await assertFails(getDoc(doc(asStaff().firestore(), 'archive', 'orders__delivery')));
  });
});
