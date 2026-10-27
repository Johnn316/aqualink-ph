/**
 * Firestore security-rules tests.
 * Run: cd functions && npm run test:rules
 *
 * Covers the profile-save flows that were causing permission-denied on
 * legacy accounts, plus phoneIndex ownership checks.
 */

import {
  RulesTestEnvironment,
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import { readFileSync } from 'fs';
import { fileURLToPath } from 'url';
import { dirname, resolve } from 'path';
import {
  doc,
  setDoc,
  updateDoc,
  deleteDoc,
  serverTimestamp,
} from 'firebase/firestore';

const __filename = fileURLToPath(import.meta.url);
const __dirname  = dirname(__filename);

let testEnv: RulesTestEnvironment;

// ── Global setup / teardown ──────────────────────────────────────────────────

before(async () => {
  testEnv = await initializeTestEnvironment({
    projectId: 'demo-aqualink',
    firestore: {
      rules: readFileSync(resolve(__dirname, '../../firestore.rules'), 'utf8'),
    },
  });
});

after(async () => {
  await testEnv.cleanup();
});

afterEach(async () => {
  await testEnv.clearFirestore();
});

// ── Helpers ──────────────────────────────────────────────────────────────────

/**
 * Seed a customer account (users + customers docs) bypassing rules.
 * @param contact  E.164 without spaces, e.g. '+639170000001'
 */
async function seedCustomer(
  uid: string,
  opts: { contact?: string; active?: boolean } = {},
) {
  const contact = opts.contact ?? '+639170000000';
  const active  = opts.active  ?? true;
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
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

async function seedPhoneIndex(number: string, uid: string, legacy = false) {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const data: Record<string, unknown> = { createdAt: new Date() };
    if (!legacy) data['uid'] = uid;           // legacy = no uid field
    await setDoc(doc(ctx.firestore(), 'phoneIndex', number), data);
  });
}

// ── Customers profile update ─────────────────────────────────────────────────

describe('customers — profile update', () => {
  const uid = 'cust-profile';

  beforeEach(() => seedCustomer(uid));

  it('name + address update (no contact field) → ALLOW', async () => {
    const db = testEnv.authenticatedContext(uid).firestore();
    await assertSucceeds(
      updateDoc(doc(db, 'customers', uid), {
        fullName: 'New Name', firstName: 'New', lastName: 'Name',
        address: '123 Test St', updatedAt: serverTimestamp(),
      }),
    );
  });

  it('address-only update → ALLOW', async () => {
    const db = testEnv.authenticatedContext(uid).firestore();
    await assertSucceeds(
      updateDoc(doc(db, 'customers', uid), {
        address: 'New Address', updatedAt: serverTimestamp(),
      }),
    );
  });

  it('contact update with normalized E.164 (13 chars) → ALLOW', async () => {
    const db = testEnv.authenticatedContext(uid).firestore();
    await assertSucceeds(
      updateDoc(doc(db, 'customers', uid), {
        contact: '+639991234567', updatedAt: serverTimestamp(),
      }),
    );
  });

  it('contact with spaces (16 chars) → DENY (size > 15)', async () => {
    const db = testEnv.authenticatedContext(uid).firestore();
    // "+63 999 123 4567" = 16 chars — violates size ≤ 15 rule
    await assertFails(
      updateDoc(doc(db, 'customers', uid), {
        contact: '+63 999 123 4567', updatedAt: serverTimestamp(),
      }),
    );
  });

  it('cannot self-set verified → DENY', async () => {
    const db = testEnv.authenticatedContext(uid).firestore();
    await assertFails(
      updateDoc(doc(db, 'customers', uid), {
        verified: true, updatedAt: serverTimestamp(),
      }),
    );
  });

  it('cannot self-set type → DENY', async () => {
    const db = testEnv.authenticatedContext(uid).firestore();
    await assertFails(
      updateDoc(doc(db, 'customers', uid), {
        type: 'Regular', updatedAt: serverTimestamp(),
      }),
    );
  });
});

// ── Users profile update ─────────────────────────────────────────────────────

describe('users — profile update', () => {
  const uid = 'cust-users';

  beforeEach(() => seedCustomer(uid));

  it('name-only update → ALLOW', async () => {
    const db = testEnv.authenticatedContext(uid).firestore();
    await assertSucceeds(
      updateDoc(doc(db, 'users', uid), {
        name: 'New Name', updatedAt: serverTimestamp(),
      }),
    );
  });

  it('name + contact (E.164, 13 chars) update → ALLOW', async () => {
    const db = testEnv.authenticatedContext(uid).firestore();
    await assertSucceeds(
      updateDoc(doc(db, 'users', uid), {
        name: 'New Name', contact: '+639991234567', updatedAt: serverTimestamp(),
      }),
    );
  });

  it('contact with spaces (16 chars) → DENY (size > 15)', async () => {
    const db = testEnv.authenticatedContext(uid).firestore();
    await assertFails(
      updateDoc(doc(db, 'users', uid), {
        name: 'New Name', contact: '+63 999 123 4567', updatedAt: serverTimestamp(),
      }),
    );
  });

  it('cannot self-change role → DENY', async () => {
    const db = testEnv.authenticatedContext(uid).firestore();
    await assertFails(
      updateDoc(doc(db, 'users', uid), {
        role: 'admin', name: 'New Name', updatedAt: serverTimestamp(),
      }),
    );
  });
});

// ── Phone index ──────────────────────────────────────────────────────────────

describe('phoneIndex — ownership checks', () => {
  const uid      = 'cust-phone';
  const otherUid = 'cust-phone-other';
  const myNumber    = '+639170000001';
  const otherNumber = '+639170000002';

  beforeEach(async () => {
    await seedCustomer(uid,      { contact: myNumber });
    await seedCustomer(otherUid, { contact: otherNumber });
    await seedPhoneIndex(myNumber,    uid);
    await seedPhoneIndex(otherNumber, otherUid);
  });

  it('own number swap — delete old entry → ALLOW', async () => {
    const db = testEnv.authenticatedContext(uid).firestore();
    await assertSucceeds(deleteDoc(doc(db, 'phoneIndex', myNumber)));
  });

  it('own number swap — create new entry with own uid → ALLOW', async () => {
    const newNumber = '+639170000099';
    const db = testEnv.authenticatedContext(uid).firestore();
    await assertSucceeds(
      setDoc(doc(db, 'phoneIndex', newNumber), {
        uid, createdAt: serverTimestamp(),
      }),
    );
  });

  it('overwrite another uid\'s entry → DENY (update is admin-only)', async () => {
    // The other number's doc exists; any non-admin write is an update → DENY.
    const db = testEnv.authenticatedContext(uid).firestore();
    await assertFails(
      setDoc(doc(db, 'phoneIndex', otherNumber), {
        uid, createdAt: serverTimestamp(),
      }),
    );
  });

  it('delete entry that belongs to another user → DENY', async () => {
    const db = testEnv.authenticatedContext(uid).firestore();
    await assertFails(deleteDoc(doc(db, 'phoneIndex', otherNumber)));
  });

  // ── Legacy account scenarios ─────────────────────────────────────────────

  it('legacy: phoneIndex missing for old number → new create still succeeds', async () => {
    // Remove the old entry to simulate a legacy account with no phoneIndex row.
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      await deleteDoc(doc(ctx.firestore(), 'phoneIndex', myNumber));
    });
    const newNumber = '+639990000099';
    const db = testEnv.authenticatedContext(uid).firestore();
    // Flutter skips the delete when the doc is missing — only creates new entry.
    await assertSucceeds(
      setDoc(doc(db, 'phoneIndex', newNumber), {
        uid, createdAt: serverTimestamp(),
      }),
    );
  });

  it('legacy: phoneIndex has no uid field → Flutter skips delete; new create succeeds', async () => {
    // Overwrite old entry without a uid field (legacy format).
    await seedPhoneIndex(myNumber, uid, /* legacy = */ true);
    const newNumber = '+639990000088';
    const db = testEnv.authenticatedContext(uid).firestore();

    // Flutter code checks `oldIndexUid == user.uid` and skips the delete when
    // uid is absent — confirm the delete would be denied by rules too.
    await assertFails(deleteDoc(doc(db, 'phoneIndex', myNumber)));

    // Creating the new entry (Flutter's actual next step) still succeeds.
    await assertSucceeds(
      setDoc(doc(db, 'phoneIndex', newNumber), {
        uid, createdAt: serverTimestamp(),
      }),
    );
  });
});

// ── Staff Add-Customer: phoneIndex create permission ─────────────────────────

describe('phoneIndex — staff create for customer uid', () => {
  const staffUid    = 'staff-add-cust';
  const customerUid = 'new-cust-added-by-staff';
  const newPhone    = '+639181234567';

  beforeEach(async () => {
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await setDoc(doc(db, 'users', staffUid), {
        role: 'staff', name: 'Staff User', active: true,
      });
    });
  });

  it('staff creating phoneIndex for a different (customer) uid → ALLOW', async () => {
    const db = testEnv.authenticatedContext(staffUid).firestore();
    await assertSucceeds(
      setDoc(doc(db, 'phoneIndex', newPhone), {
        uid: customerUid,   // staff's uid ≠ customerUid
        createdAt: serverTimestamp(),
      }),
    );
  });

  it('customer creating phoneIndex for a different uid → DENY', async () => {
    // Seed a regular customer account.
    await seedCustomer('cust-dupe-deny');
    const db = testEnv.authenticatedContext('cust-dupe-deny').firestore();
    await assertFails(
      setDoc(doc(db, 'phoneIndex', '+639189999999'), {
        uid: customerUid,   // different from auth.uid → still denied for customers
        createdAt: serverTimestamp(),
      }),
    );
  });
});

// ── Order quantity limits ─────────────────────────────────────────────────────

describe('orders — customer quantity limit (max 10)', () => {
  const customerUid = 'order-qty-cust';
  const staffUid    = 'order-qty-staff';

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
    createdAt:     serverTimestamp(),
  });

  beforeEach(async () => {
    await seedCustomer(customerUid);
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'users', staffUid), {
        role: 'staff', name: 'Staff User', active: true,
      });
    });
  });

  it('customer qty 10 → ALLOW', async () => {
    const db = testEnv.authenticatedContext(customerUid).firestore();
    await assertSucceeds(
      setDoc(doc(db, 'orders', 'ord-qty-10'), validOrder(10)),
    );
  });

  it('customer qty 11 → DENY', async () => {
    const db = testEnv.authenticatedContext(customerUid).firestore();
    await assertFails(
      setDoc(doc(db, 'orders', 'ord-qty-11'), validOrder(11)),
    );
  });

  it('customer qty 0 → DENY', async () => {
    const db = testEnv.authenticatedContext(customerUid).firestore();
    await assertFails(
      setDoc(doc(db, 'orders', 'ord-qty-0'), validOrder(0)),
    );
  });

  it('staff qty 20 → ALLOW (no quantity cap for staff)', async () => {
    const db = testEnv.authenticatedContext(staffUid).firestore();
    await assertSucceeds(
      setDoc(doc(db, 'orders', 'ord-staff-20'), {
        isHistorical: false,
        quantity:     20,
        createdAt:    serverTimestamp(),
      }),
    );
  });
});
