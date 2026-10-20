# AUTH_RECOVERY_DESIGN.md
## AquaLink PH — Authentication & Password Recovery Design Review

**Status:** Phase 1 implemented (2026-10-20). Phase 2 marked as future enhancement — see §4.
**Date:** 2026-10-20

---

## 1. Current Implementation Audit

### What exists today

| Piece | Location | Notes |
|---|---|---|
| Registration | `login_screen.dart` + `register_screen.dart` | Email **required** (non-empty, must contain `@`), phone optional |
| Login | `login_screen.dart` → `AuthService.signIn()` | Email + password only; `signInWithEmailAndPassword` |
| Phone dedup | `phoneIndex/{normalizedPhone} → {uid}` | Prevents duplicate registrations; **not used at login** |
| Self-service reset | Forgot-password dialog | `sendPasswordResetEmail`; non-revealing "if account exists" message |
| Admin reset | `setTemporaryPassword` CF | Generates 8-char temp, sets `mustChangePassword = true`, audit-logs |
| Force-change gate | `CustomerLayout` StreamBuilder | Shows `ForcePasswordChangeScreen` while flag is true |
| Audit log | `passwordResetLog/{id}` | Records `resetBy`, `targetUid`, `targetName`, type, `createdAt` |
| Rules | `firestore.rules` | Customer may only **clear** `mustChangePassword`; admin CF sets it via Admin SDK |

### The gap this review addresses

Customers who:
- Registered with a non-working or mistyped email (can't receive reset links)
- Forgot which email they used (common for older or infrequent users)
- Were registered by staff on their behalf (email may be blank or a placeholder)

Their only current recovery path is the admin "Set temporary password" button — which has no identity-verification gate, no rate limit, and gives the admin no structured way to confirm they're resetting the right person's account.

---

## 2. Option Analysis

### Option A — Phone-as-login-identifier (login with phone OR email)

**Mechanism:** Customer types their Philippine mobile number in a login toggle. A Cloud Function (`lookupEmailByPhone`) reads `phoneIndex/{normalizedPhone}` → `uid` → `users/{uid}.email` and returns the email to the client; the client then calls `signInWithEmailAndPassword` transparently.

**Pros:**
- Solves "forgot my email" elegantly — phone number is easier to remember than an email address customers may have invented.
- No schema migration needed — `phoneIndex` already stores the phone→uid mapping.
- Registration flow unchanged; customers who never had a phone registered simply can't use this path.
- Password reset via Firebase email still works once the correct email is known.

**Cons & risks:**
- **Phone enumeration:** Any unauthenticated caller can query the CF to find whether a phone number is registered, and learn the email address tied to it. For a small water station this is low risk but violates privacy best-practice.
  - Mitigation: rate-limit the CF by IP + phone (e.g. max 5 lookups/phone/hour via Firestore counter), return a generic error on failure (never confirm the phone is "not found").
- The CF must be **unauthenticated-callable** (since the user isn't signed in yet). This is a deliberate security trade-off.
- The returned email goes to the Flutter client — visible in network traffic. Acceptable for this context but not ideal.
- Customers with no phone registered cannot use this path and get no helpful message if they try.
- **Chapter 3 panelist risk:** "How do you prevent an attacker from brute-forcing phone numbers to harvest emails?" — the rate-limit answer must be solid.

**Effort:** Medium (1 new CF, 1 UI toggle, rate-limit logic, Firestore rules update for unauthenticated CF access).

**Migration:** Zero — all existing accounts work unchanged.

---

### Option B — Email optional; system-generated login identifier for phoneless customers

**Mechanism:** Make email optional at registration. Customers who leave it blank get a system-generated Firebase Auth email `{uid}@aqualink-noreply.internal` (or similar fake domain). The customer only ever sees their phone number as their login identifier; the fake email is hidden from them. Password recovery is **admin-only** (temp password path).

**Pros:**
- No real email required — addresses the root onboarding friction.
- Customers see a simple "phone + password" interface; the internal email is invisible.

**Cons & risks:**
- **Self-service reset is impossible** for these accounts — customers will always need an admin to reset. This is operationally demanding if the station has many customers.
- Firebase's email-verification and `sendPasswordResetEmail` stop working for generated addresses. The email recovery path must be explicitly hidden to avoid confusing customers.
- Code changes are significant: registration validation, `AuthService.registerUser`, login UI, all must handle the phone-as-identifier flow.
- The `customers` and `users` docs store a fake email — must be treated carefully (never displayed, never sent).
- **Chapter 3 panelist risk:** "What happens if a customer forgets their password and the owner is unreachable?" — acceptable for a small station but weak compared to self-service paths.
- **Migration:** Existing accounts are unaffected (they all have real emails). New phoneless accounts need the new path. This creates two account types to maintain.

**Effort:** High (registration, login, user display, rules, existing-account compatibility).

---

### Option C — Phone OTP reset via SMS (UniSMS)

**Mechanism:** Customer enters phone number on the "Forgot password?" screen. A CF generates a 6-digit OTP, stores it in Firestore with a 5-minute TTL and an attempt counter, and sends it via UniSMS. Customer enters the OTP; CF verifies it, generates a custom Firebase Auth token for the matching uid, and the client signs in with that token. Customer is then forced to `ForcePasswordChangeScreen`.

**Pros:**
- Fully self-service — customer can recover at any hour without staff involvement.
- OTP flow is the global norm for phone-based identity verification.
- No email address required for recovery.
- Pairs naturally with Option B if you want to go full phone-based.

**Cons & risks:**
- **UniSMS / Globe-DITO constraint:** UniSMS in the Philippines routes via Globe and DITO infrastructure. Smart and Sun subscribers may not reliably receive OTP messages, or may face delays. For a water station serving a general neighbourhood, a significant portion of customers may be on Smart — this is a real operational failure mode.
- **Cost:** Every OTP attempt costs ~₱1. Automated abuse (trigger OTPs for random phones) can inflate spend. Requires a hard rate limit (e.g. max 3 OTPs/phone/hour, max 10/day) plus Firestore-based counters.
- **OTP security:** 6-digit OTP over SMS is vulnerable to SIM-swapping and real-time phishing. For a water station this is an acceptable risk, but panelists will ask about it.
- **Implementation complexity:** CF needs to: generate OTP, store with TTL, send SMS, verify, issue custom token, enforce attempt limits, clean up expired tokens. This is the most complex of the four options.
- **Chapter 3 panelist risk:** "What if the customer's SIM card is lost or the number is deactivated?" — recovery then falls back to admin temp password anyway.

**Effort:** High (CF with OTP generation + custom token issuance + SMS integration + rate limiting, new screens).

**Migration:** Zero for existing accounts.

---

### Option D — Improve the Admin-Assisted Reset Flow

**Mechanism:** Keep the current `setTemporaryPassword` CF but add a structured identity-verification step in the admin UI:

1. Admin opens the customer detail card and sees a "Reset password" button — **disabled** by default.
2. Staff checks off a short verification checklist (in the UI, not in Firestore) before the button enables:
   - ☐ Customer confirmed registered phone number
   - ☐ Customer confirmed delivery address
   - ☐ Customer confirmed most recent order (order number or date)
3. Clicking "Set temporary password" calls the existing CF.
4. Admin audit log enhanced: add `verifiedPhone: true/false`, `verifiedAddress: true/false`, `verifiedOrder: true/false` fields to `passwordResetLog`.
5. Rate limit added to CF: max **3 temp-password resets per customer per 24 hours**; a 4th attempt throws `resource-exhausted`.

**Pros:**
- Minimal code change — no new CF architecture, no schema changes.
- **Closes the most realistic attack vector:** a fraudster pretending to be a customer in person. The checklist makes social engineering harder.
- Audit trail is already there; enriching it is straightforward.
- Rate limiting protects against insider abuse.
- No privacy risks (no new phone-lookup endpoints, no OTP infrastructure).
- **Chapter 3 panelist answer:** "What prevents staff from abusing the reset button?" → checklist + rate limit + audit log with staff identity.

**Cons & risks:**
- Staff can still check all boxes dishonestly — the checklist is an honor system reinforced by audit logging, not a technical enforcement.
- Self-service reset remains email-only; customers without a working email still need staff help.
- Does not solve the "forgot email" problem on its own.

**Effort:** Low (UI checklist, 1 CF rate-limit block, audit log enrichment).

**Migration:** Zero.

---

## 3. Cross-Cutting Concerns

### Identity verification before an admin reset

The most important gap in the current design. Any staff member can press "Set temporary password" today with no verification. An attacker who knows a customer's name can call the station and claim to be that customer.

**Minimum viable verification:** 2 of 3 match:
1. Registered mobile number (last 4 digits)
2. Delivery address (street or barangay)
3. Recent order (date or number)

This is the same "knowledge-based authentication" banks use over the phone. It is not perfect but it raises the bar significantly.

### Audit trail (current state)

`passwordResetLog` already captures `resetBy`, `resetByName`, `targetUid`, `targetName`, `type`, `createdAt`. Gaps:
- No `staffRole` field (admin only today, but should be recorded for future staff access)
- No `verificationMethod` field
- No IP address (not accessible to CF by default, but `request.rawRequest.ip` is)

### Rate limiting

| Attack | Current defense | Recommended |
|---|---|---|
| Repeated temp-password resets for same customer | None | 3 per customer per 24h in CF |
| Brute-force password guessing | Firebase Auth built-in (429) | No change needed |
| Phone enumeration (Option A) | None | 5 lookups/phone/hour in CF |
| OTP flood (Option C) | None | 3 OTPs/phone/hour, 10/day in CF |

### What panelists are likely to challenge

1. **"How do you verify the customer's identity before giving them a new password?"** → Checklist (Option D) or OTP (Option C)
2. **"What if a staff member abuses the reset button?"** → Rate limit + audit log tied to staff UID
3. **"How does a customer who has no email recover their account?"** → Option A (phone lookup), Option B (email-optional), or Option C (OTP) — currently they cannot self-serve
4. **"What prevents an attacker from flooding the OTP endpoint?"** → Rate limit + Firestore counter + Cloud Function guard
5. **"Why is Globe/DITO-only SMS acceptable?"** → Disclose the constraint explicitly in Chapter 3 limitations; offer admin-reset as fallback

### Migration of existing customers

All four options are backward-compatible with existing accounts:
- All existing customers have emails (registration requires it) — self-service reset works for them today
- The only migration risk is if we make email optional (Option B) — then we must ensure existing accounts remain in the email+password path without breaking their login

### Chapter 3 (Design) implications

| Option | Chapter 3 positioning |
|---|---|
| A | "The system resolves mobile number to account server-side, preventing the need for users to remember email addresses while protecting enumeration via rate limiting." |
| B | "Accounts are created with a phone-primary identifier; email is optional to lower registration friction for the target market (older residents without smartphones)." |
| C | "Self-service recovery uses one-time SMS verification, aligned with Philippine mobile-first usage patterns; the Globe/DITO network constraint is disclosed as a system limitation." |
| D | "Account recovery follows a staff-assisted model with a structured identity verification step, appropriate for the station's small, known customer base and the operators' direct customer relationships." |

---

## 4. Recommendation

**Primary: Option D + Option A (lite), phased.**

### Rationale

The station has a small, known customer base. Staff physically knows most customers. The most realistic threat is not a sophisticated remote attacker but a customer who forgets their login or whose registered email no longer works. The most realistic abuse vector is a dishonest reset by a staff member.

**Phase 1 (Option D — immediate, low effort):**
- Add a visual verification checklist before the "Set temporary password" button enables.
- Rate-limit the `setTemporaryPassword` CF: 3 resets per customer per 24 hours.
- Enrich the audit log with verification checkboxes and staff role.

**Phase 2 (Option A lite) — Future enhancement, not implemented:**
- Add "Don't know your email? Use your mobile number" link on the customer login screen.
- New CF callable `resolveEmailByPhone`: rate-limited (5/phone/hour), returns email to client, client calls `signInWithEmailAndPassword`.
- Generic error message regardless of whether phone is found.

> **Email-exposure risk:** returning the customer's email from `resolveEmailByPhone` to an
> unauthenticated client exposes PII to anyone who knows (or can guess) a registered phone
> number. A safer design uses a **server-side custom token**: the CF verifies the phone,
> signs in as the user via Admin SDK `auth.createCustomToken(uid)`, and returns only the
> opaque token — the email never crosses the wire. The client calls
> `signInWithCustomToken(token)`. This eliminates the enumeration risk while achieving the
> same "log in with phone number" UX. Recommended if Phase 2 is ever implemented.

**Deliberately not recommended:**
- Option B: adds two account types without a clear user benefit over Option A.
- Option C: cost, Globe/DITO dependency, and complexity are not warranted for a capstone prototype. Mention it in Chapter 3 as a future enhancement.

---

## 5. Implementation Plan (after approval)

### Phase 1 — Option D: guarded admin reset + rate limit + richer audit log

#### 5.1 `functions/src/index.ts` — `setTemporaryPassword`

1. Before generating the password, query `passwordResetLog` for resets of `targetUid` in the last 24 hours.
   ```
   db.collection('passwordResetLog')
     .where('targetUid', '==', targetUid)
     .where('createdAt', '>=', Timestamp.fromDate(new Date(Date.now() - 86_400_000)))
     .get()
   ```
2. If count ≥ 3 → throw `HttpsError('resource-exhausted', 'Max 3 resets per 24 hours reached.')`
3. Accept new optional `verificationChecks: {phone: bool, address: bool, order: bool}` from caller.
4. Add to the audit log: `verificationChecks`, `staffRole` (from `users/{callerUid}.role`), `ipAddress` (from `request.rawRequest.ip`).

#### 5.2 `lib/features/customers/screens/customers_screen.dart` — verification UI

1. In the customer detail card (wherever the "Set temporary password" button lives), add a `StatefulWidget` section with three `CheckboxListTile` items:
   - "Confirmed registered mobile number (last 4 digits)"
   - "Confirmed delivery address"
   - "Confirmed most recent order"
2. The "Set temporary password" button's `onPressed` remains `null` until all three are checked. No Firestore writes for the checkboxes — they are ephemeral UI state.
3. Pass `verificationChecks` to the existing `FirestoreService.setTemporaryPassword(uid)` call (needs signature update to include checks).

#### 5.3 `lib/core/services/firestore_service.dart` — update callable wrapper

Rename/update `setTemporaryPassword` to accept and forward `verificationChecks`:
```dart
static Future<Map<String, dynamic>> setTemporaryPassword(
  String uid, {
  required bool verifiedPhone,
  required bool verifiedAddress,
  required bool verifiedOrder,
}) async {
  final callable = FirebaseFunctions
      .instanceFor(region: 'asia-southeast1')
      .httpsCallable('setTemporaryPassword');
  final result = await callable.call({
    'uid': uid,
    'verificationChecks': {
      'phone':   verifiedPhone,
      'address': verifiedAddress,
      'order':   verifiedOrder,
    },
  });
  return Map<String, dynamic>.from(result.data as Map);
}
```

#### 5.4 `firestore.rules` — add read rule for `passwordResetLog`

The rate-limit checks are server-side (CF). The new "Password Resets" audit log screen needs
admin read access to `passwordResetLog`. Add:
```
match /passwordResetLog/{entryId} {
  allow read:  if isAdmin();
  allow write: if false;
}
```

#### 5.5 New screen — `lib/features/admin/screens/admin_password_resets_screen.dart`

Admin-only read-only list of `passwordResetLog` entries (streamed via
`FirestoreService.streamPasswordResetLog()`). Columns: customer name, reset-by admin,
date/time, verification check badges (Phone / Address / Order).

#### 5.6 `lib/layout/main_layout.dart` — add "Password Resets" nav item

Admin-only nav item (icon: `Icons.lock_reset_outlined`) after "Manage Staff".

---

### Phase 2 — Option A lite: phone-to-email login helper *(Future enhancement — not implemented)*

#### 5.5 `functions/src/index.ts` — new `resolveEmailByPhone` CF

```typescript
export const resolveEmailByPhone = onCall(
  { region: 'asia-southeast1' },
  async (request) => {
    const phone = (request.data?.['phone'] as string | undefined)?.trim();
    if (!phone) throw new HttpsError('invalid-argument', 'phone is required.');

    const db = getFirestore();

    // Rate limit: max 5 lookups per phone per hour
    const windowStart = new Date(Date.now() - 3_600_000);
    const attempts = await db.collection('phoneLoginAttempts')
      .where('phone', '==', phone)
      .where('at', '>=', Timestamp.fromDate(windowStart))
      .get();
    if (attempts.size >= 5) {
      throw new HttpsError('resource-exhausted',
        'Too many attempts. Please try again later.');
    }
    await db.collection('phoneLoginAttempts').add({
      phone, at: FieldValue.serverTimestamp(),
    });

    const indexSnap = await db.collection('phoneIndex').doc(phone).get();
    if (!indexSnap.exists) {
      // Do NOT confirm or deny — generic error
      throw new HttpsError('not-found',
        'No account found. Check the number or contact the station.');
    }
    const uid   = indexSnap.data()!['uid'] as string;
    const uSnap = await db.collection('users').doc(uid).get();
    const email = uSnap.data()?.['email'] as string | undefined;
    if (!email) {
      throw new HttpsError('internal', 'Account configuration error.');
    }
    return { email };
  },
);
```

**Note:** `phoneLoginAttempts` is a write-only CF collection. Add to rules: `allow read, write: if false;` (CF uses Admin SDK and bypasses rules).

TTL cleanup: add a scheduled function to delete `phoneLoginAttempts` older than 24 hours, or rely on automatic Firestore TTL policy.

#### 5.6 `lib/core/services/firestore_service.dart` — new callable

```dart
static Future<String> resolveEmailByPhone(String normalizedPhone) async {
  final callable = FirebaseFunctions
      .instanceFor(region: 'asia-southeast1')
      .httpsCallable('resolveEmailByPhone');
  final result = await callable.call({'phone': normalizedPhone});
  return (Map<String, dynamic>.from(result.data as Map))['email'] as String;
}
```

#### 5.7 `lib/features/auth/screens/login_screen.dart` — phone-login toggle

1. Add a `bool _usePhone` state toggle.
2. When `_usePhone` is true, show `PhoneField(controller: _phoneCtrl)` instead of email field.
3. In `_signIn()`: if `_usePhone`, call `FirestoreService.resolveEmailByPhone(normalizedPhone)` first, then sign in with the returned email + entered password.
4. Error message: if CF throws `not-found` or `resource-exhausted`, show the CF's message (already user-friendly). For `wrong-password` from Firebase Auth, show the same generic "Incorrect credentials" message as today.
5. Only show the toggle on the customer portal login (`widget.portal == 'customer'`).

#### 5.8 `firestore.rules` — phoneLoginAttempts

```
match /phoneLoginAttempts/{id} {
  allow read:  if false;
  allow write: if false;
}
```

---

## 6. Files Changed (summary)

| File | Phase 1 | Phase 2 |
|---|---|---|
| `functions/src/index.ts` | Rate limit + audit fields in `setTemporaryPassword` | New `resolveEmailByPhone` CF |
| `lib/features/customers/screens/customers_screen.dart` | Verification checklist UI | — |
| `lib/core/services/firestore_service.dart` | Update `setTemporaryPassword` signature | Add `resolveEmailByPhone` |
| `lib/features/auth/screens/login_screen.dart` | — | Phone-login toggle |
| `firestore.rules` | No change | Add `phoneLoginAttempts` deny rule |

---

## 7. Test Plan

### Phase 1 — guarded reset

| Test | Expected |
|---|---|
| Open customer card with 0 checkboxes checked | "Set temporary password" button disabled |
| Check all 3 boxes | Button enables |
| Click with all boxes checked → CF succeeds | Temp password shown once; `mustChangePassword` set; audit log has verification fields |
| Reset same customer 3× in 24h | 4th attempt → CF returns "Max 3 resets" error shown as snackbar |
| Reset same customer next day | Succeeds (window reset) |
| Non-admin calls CF directly | `permission-denied` |
| `passwordResetLog` entry | Contains `verificationChecks: {phone, address, order}`, `resetByRole` (no IP — not in Privacy Notice) |

### Phase 2 — phone login

| Test | Expected |
|---|---|
| Toggle "Use phone number", enter registered phone + correct password | Signed in successfully |
| Toggle "Use phone number", enter registered phone + wrong password | "Incorrect credentials" (same error as email path) |
| Toggle "Use phone number", enter unregistered phone | Generic "no account found" error |
| Registered phone, correct password, account inactive | "Account deactivated" |
| Same phone hit 5× in one hour | 6th attempt → "Too many attempts" |
| Customer with no phone registered tries phone login | "No account found" (phoneIndex has no entry) |
| Email login still works after change | Existing email+password path unaffected |

---

## 8. What is NOT in scope

- Firebase Phone Authentication (Firebase's own OTP flow) — requires a native Android/iOS build or `RecaptchaVerifier`; Flutter Web support is limited.
- Biometric / magic-link login — out of scope for capstone.
- Replacing passwords with phone-primary auth (Option B full) — not recommended; see analysis.

---

*Phase 1 implemented 2026-10-20. Phase 2 marked as future enhancement — see §4 for email-exposure risk and safer server-side custom-token design.*
