# SECURITY_AUDIT.md — AquaLink PH
**Date:** 2026-10-20  
**Scope:** Firestore rules · Cloud Functions · Firebase Auth · Hosting headers · Secrets · Dependencies · Abuse/cost  
**Status:** Phase 2 complete — fixes committed. See table below for per-finding status.

---

## Phase 2 Fix Status

| Finding | Status | Notes |
|---|---|---|
| C-1 | ✅ Fixed | `redeemRewardOrder` CF; rules no longer allow `paymentStatus:'Paid'` from client |
| H-1 | ✅ Fixed | `active` added to self-update block list; `isActive()` gate on self-update |
| H-2 | ✅ Fixed | `allow get` vs `allow list` split on `phoneIndex` |
| H-3 | ✅ Fixed | `type`, `createdAt` added to customer self-update block list |
| H-4 | ✅ Fixed | `quantity 1–50`, `amount 0–100000`, address ≤300, customerName ≤100 |
| M-1 | ✅ Fixed | Security headers added to `firebase.json` |
| M-2 | 🔮 Future | App Check — see future work section |
| M-3 | 🛠 Manual | Console steps below |
| M-4 | 🛠 Manual | Console steps below |
| M-5 | 🔮 Future | Registration CAPTCHA — see future work section |
| M-6 | ✅ Fixed | `maxInstances: 5–10`, `timeoutSeconds: 30` on all functions |
| L-1 | ✅ Fixed | `.gitignore` updated with secret file patterns |
| L-2 | ✅ Fixed | Per-staff 30/day manual SMS limit via `smsManualLimit` collection |
| L-3 | ✅ Fixed | email `.*@.*` + contact ≤15 chars in both `users` and `customers` self-update rules |
| L-4 | ✅ Fixed | Register screen min 8; Firebase console password policy steps below |
| L-5 | 🔮 Future | `smsTotal`/`smsSent` field lock — see future work section |

---

## Manual console steps

### M-3 — Enable email enumeration protection
1. Open Firebase console → **Authentication** → **Settings** tab.
2. Under **User actions**, find **Email enumeration protection**.
3. Toggle it **on** and click **Save**.
4. Verify: attempt sign-in with an unknown email and confirm the error returned is `auth/invalid-credential` (not `auth/user-not-found`). The Flutter `signIn` handler already maps both codes to the same "Invalid email or password" message — no code change needed.

### M-4 — Enable Firestore PITR and scheduled backup
1. **Point-in-time recovery:**  
   Firebase console → **Firestore** → **Backups** tab → click **Set up Point-in-time recovery** → set retention to **7 days** → Save.
2. **Scheduled export:**  
   a. In GCP console, create a Cloud Storage bucket (e.g. `aqualink-backups`) in `asia-southeast1`.  
   b. Firestore → **Backups** tab → **Schedule a backup** → select the bucket, set frequency to **Daily**, retention **30 days** → Save.  
   c. Grant the Firestore service account `roles/storage.objectAdmin` on the bucket (IAM tab).

### L-4 — Firebase Auth password policy
1. Firebase console → **Authentication** → **Settings** → **Password policy**.
2. Set **Minimum password length** to **8**.
3. Click **Save**. (Existing user passwords are unaffected; the new policy applies on next password set/reset.)

---

## Future work (not in Phase 2 scope)

---

## Summary

| Sev | # | Area |
|---|---|---|
| Critical | 1 | Firestore rules — reward-order bypass |
| High | 4 | Firestore rules — active escalation, phone enumeration, type escalation, inventory DoS |
| Medium | 6 | Security headers, App Check, email enumeration, PITR, reg spam, CF resource limits |
| Low | 5 | .gitignore, SMS rate limit, self-update validation, password policy, smsTotal write |

---

## Findings

### CRITICAL

---

#### C-1 · Customer creates a "Paid" reward order without spending points
**File:** `firestore.rules:120-134`  
**Severity:** Critical

Rule as written — the `isRewardRedemption` branch puts no constraint on `paymentStatus`:

```
(request.resource.data.paymentStatus == 'Unpaid' ||
 request.resource.data.isRewardRedemption == true)
```

When `isRewardRedemption == true` the `paymentStatus` field is unconstrained. The
points conservation check on `customers/{id}` only prevents *increasing* points; it
does not require that a point deduction and an order creation happen in the same
transaction, nor does it verify the customer has a sufficient balance.

**Attack scenario:**
1. Customer with 0 points calls the Firestore SDK directly:
   `db.collection('orders').add({ …, isRewardRedemption:true, paymentStatus:'Paid' })`
2. The rule allows it (isRewardRedemption == true satisfies the OR condition).
3. Staff portal shows a paid "Reward" order and delivers water without collecting payment.
4. The customer's points balance is never decremented.
5. Customer repeats this indefinitely — free water every order.

**Root cause:** Firestore rules cannot enforce cross-document atomicity for writes.
The order-create rule allows `paymentStatus:'Paid'` whenever `isRewardRedemption:true`
with no matching guard on the customers document.

**Recommended fix:** Move reward redemptions to a Cloud Function (`redeemRewardOrder`).
The CF runs a Firestore transaction that (a) checks `customers/{uid}.points >= cost`,
(b) decrements points and creates the order atomically, (c) writes the pointsLog entry.
Change the customer order-create rule to `request.resource.data.paymentStatus == 'Unpaid'`
unconditionally — removing the isRewardRedemption bypass. Only the CF (Admin SDK)
creates Paid reward orders.

---

### HIGH

---

#### H-1 · Deactivated staff/admin can self-reactivate their account
**File:** `firestore.rules:44-55`  
**Severity:** High

```
allow update: if isAdmin() ||
  (isSignedIn() && request.auth.uid == uid &&
   !request.resource.data.diff(resource.data)
     .affectedKeys().hasAny(['role', 'verified']));
```

The `active` field is not in the block list. A deactivated user with an active browser
session can call `db.collection('users').doc(uid).update({ active:true })`. Because
`isAdmin()` / `isStaff()` read `active` from Firestore at rule evaluation time, this
write re-enables the account immediately.

**Attack scenario:**
1. Admin deactivates a rogue staff member by setting `users/{staffUid}.active:false`.
2. Staff browser session is still live.
3. Staff writes `{ active:true }` to their own users doc — allowed by the self-update rule.
4. Staff account is fully reactivated; they regain access to orders, customers, SMS logs.

**Recommended fix:** Add `'active'` to the blocked field list:
```
.hasAny(['role', 'verified', 'active'])
```
Also add `'email'` to prevent silent email reassignment on the users doc.

---

#### H-2 · Any authenticated user can enumerate all registered phone numbers
**File:** `firestore.rules:209-219`  
**Severity:** High

```
match /phoneIndex/{phone} {
  allow read: if isSignedIn();
```

`isSignedIn()` does not distinguish role. Any customer can call
`db.collection('phoneIndex').get()` and download every registered phone number
and its corresponding account UID.

**Attack scenario:**
1. Attacker registers a free customer account.
2. Calls `db.collection('phoneIndex').get()` — receives all phone→uid mappings.
3. Cross-references with public customer codes to identify specific individuals.
4. Uses the harvested phone numbers for social engineering or SIM-swap attempts.

**Recommended fix:** Restrict to admin/staff — customers have no legitimate need to
query this collection:
```
allow read: if isAdminOrStaff();
```
The registration duplicate-phone check uses a `set()` that fails with permission-denied
if the document already exists, so no read is needed for that path.

---

#### H-3 · Customer can self-promote their account type (New → Regular → VIP)
**File:** `firestore.rules:73-91`  
**Severity:** High

The customers self-update rule blocks `verified`, `termsAcceptedAt`, and `termsVersion`
but does NOT block `type`. A customer can directly write
`db.collection('customers').doc(uid).update({ type:'VIP' })` to gain VIP-tier service
(priority handling, potential discounts) without earning the status.

**Attack scenario:**
1. Customer calls SDK: `customers/{uid}.update({ type:'VIP' })`.
2. Staff portal shows the customer as VIP; they receive VIP treatment.

**Recommended fix:** Add `'type'` to the self-update block list:
```
.hasAny(['verified', 'termsAcceptedAt', 'termsVersion', 'type'])
```

---

#### H-4 · Unbounded order quantity enables inventory denial-of-service
**File:** `firestore.rules:120-134` (order create), `firestore.rules:173-199` (inventory update)  
**Severity:** High

The order create rule has no `quantity` upper bound. The inventory deduction rule only
checks conservation (`available + outInUse` stays constant) and `available >= 0`.
A large-quantity order can move all available stock to `outInUse`, blocking legitimate
orders until the attacker cancels (which restores inventory — and they can repeat).

**Attack scenario:**
1. Station has 50 gallons available.
2. Attacker creates order: `{ quantity:49, … }` and a matching inventory deduction.
3. `available` drops to 1 — no other customer can place a multi-gallon order.
4. Attacker cancels (customer cancel restores inventory) and repeats in a loop.

**Recommended fix:** Add a quantity bound in the order create rule:
```
request.resource.data.quantity is int &&
request.resource.data.quantity >= 1 &&
request.resource.data.quantity <= 5
```
Adjust the max to the real business limit (typical water station: 1–5 gallons per
order). Mirror the same bound in the inventory deduction conservation check.

---

### MEDIUM

---

#### M-1 · No HTTP security headers — clickjacking, MIME sniffing, info disclosure
**File:** `firebase.json:17-33`  
**Severity:** Medium

`firebase.json` sets only `Cache-Control`. No security-relevant headers are present.

| Missing header | Risk |
|---|---|
| `X-Frame-Options: DENY` | The app can be embedded in an attacker-controlled iframe (clickjacking) |
| `X-Content-Type-Options: nosniff` | Browser may execute JS served with wrong MIME type |
| `Referrer-Policy: strict-origin-when-cross-origin` | URL paths leaked in Referer to third-party requests |
| `Permissions-Policy: camera=(), microphone=(), geolocation=()` | Disables unused powerful browser features |
| `Strict-Transport-Security` | Forces HTTPS on repeat visits; prevents SSL stripping |

A full `Content-Security-Policy` with `script-src` is impractical for Flutter Web
(`'unsafe-eval'` + `'unsafe-inline'` are required, nullifying XSS protection).
However `frame-ancestors 'none'` (a CSP directive that replaces X-Frame-Options)
and all headers above are safe and have no Flutter compatibility concerns.

**Recommended fix** — add to `firebase.json` before the file-specific entries:
```json
{
  "source": "**",
  "headers": [
    { "key": "X-Frame-Options",           "value": "DENY" },
    { "key": "X-Content-Type-Options",    "value": "nosniff" },
    { "key": "Referrer-Policy",           "value": "strict-origin-when-cross-origin" },
    { "key": "Permissions-Policy",        "value": "camera=(), microphone=(), geolocation=()" },
    { "key": "Strict-Transport-Security", "value": "max-age=31536000; includeSubDomains" },
    { "key": "Content-Security-Policy",   "value": "frame-ancestors 'none'" }
  ]
}
```

---

#### M-2 · No Firebase App Check — direct SDK access bypasses all UI-level controls
**Severity:** Medium

App Check is not configured in the Flutter app or in the Firebase console. Anyone who
copies the `firebaseConfig` object (public by design) can instantiate a Firestore or
Functions client and interact with the backend directly — bypassing all client-side
validation (quantity limits, form constraints, CAPTCHA, etc.) and amplifying every
Firestore rule finding above.

**Recommended fix:**
1. Add `firebase_app_check` to `pubspec.yaml`.
2. Initialize with `ReCaptchaEnterpriseProvider` in `main.dart` (web).
3. In the Firebase console, enable App Check enforcement in **monitor mode** for
   Firestore and Cloud Functions for 1–2 weeks, then switch to **enforce** mode after
   verifying no legitimate traffic is blocked.

---

#### M-3 · Email enumeration protection not confirmed enabled
**Severity:** Medium

Firebase Auth's default behavior returns `auth/wrong-password` for a known email and
`auth/user-not-found` for an unknown one — allowing an attacker to probe which email
addresses are registered. Firebase introduced "Email enumeration protection" (returns a
generic `auth/invalid-credential` for both cases) in the console under
Authentication → Settings → User actions. It is off by default on older projects.

**Recommended fix:** Enable "Email enumeration protection" in the Firebase console.
Verify that the Flutter `signIn` method handles `auth/invalid-credential` correctly
(it currently handles `auth/user-not-found` and `auth/wrong-password` separately —
the error message may need consolidation).

---

#### M-4 · No Firestore PITR or scheduled backup configured
**Severity:** Medium

No evidence of Point-In-Time Recovery or scheduled export configuration. A runaway
Cloud Function, a misconfigured admin operation, or accidental bulk-delete could cause
permanent data loss across orders, customer records, gallon inventory, and audit logs.

**Recommended fix:**
- Firestore console → Backups → enable **Point-in-time recovery** (7-day retention).
- Configure a **scheduled backup** to Cloud Storage (daily, 30-day retention).
Both are available on the current plan with minimal cost for a small database.

---

#### M-5 · Registration spam — no CAPTCHA or rate limiting
**File:** `lib/core/services/auth_service.dart:103`  
**Severity:** Medium

`registerUser()` calls `createUserWithEmailAndPassword` with no bot-detection gate.
An attacker can mass-register accounts to exhaust `phoneIndex` namespace for real
customers, inflate Firebase Auth user counts, or probe for registered email addresses.

**Recommended fix:** Enabling App Check (M-2) with reCAPTCHA Enterprise is the primary
mitigation — it blocks automated registrations. Firebase Auth also has its own IP-based
rate limiting, but it only throttles sustained high-volume attacks.

---

#### M-6 · Cloud Functions lack maxInstances, timeout, and memory constraints
**File:** `functions/src/index.ts:15`, `49`, `92`  
**Severity:** Medium

No function specifies `maxInstances`, `timeoutSeconds`, or `memory`. Under abnormal
load (rapid order status changes, a looping client, or a compromised staff account),
unlimited instances can spin up simultaneously and incur unexpected billing.

**Recommended fix:**
```typescript
// onOrderStatusWrite
{ maxInstances: 10, timeoutSeconds: 30, … }

// notifyCustomerSms + setTemporaryPassword
{ maxInstances: 5, timeoutSeconds: 30, … }
```
Also set a **GCP budget alert** (Billing → Budgets & alerts) with email notification
at a comfortable monthly threshold.

---

### LOW

---

#### L-1 · .gitignore does not cover common secret file patterns
**File:** `.gitignore`  
**Severity:** Low

The `.gitignore` covers Flutter/Dart artifacts but not common files a developer might
accidentally create locally: `.env`, `service-account.json`, `firebase-adminsdk*.json`,
`*.pem`, `*.key`. No secrets are currently committed (UniSMS key uses Secret Manager
correctly), but the omission is a latent risk.

**Recommended fix:** Add to `.gitignore`:
```
.env
.env.*
*.env
service-account.json
*-service-account.json
firebase-adminsdk*.json
*.pem
*.key
```
Consider also adding a pre-commit hook (e.g. `trufflesecurity/trufflehog` or
`git-secrets`) to the repository.

---

#### L-2 · `notifyCustomerSms` callable — no per-staff daily rate limit
**File:** `functions/src/index.ts:49-85`  
**Severity:** Low

`notifyCustomerSms` has no per-caller rate limit. The per-phone 5/day limit and
per-order 2-SMS cap in `sms.ts` provide partial mitigation, but a compromised staff
account could iterate over all orders and saturate the daily limit for every customer.

**Recommended fix:** Add a per-caller daily limit (e.g., 50 manual sends per staff
per day) using the same Firestore-query pattern used in `setTemporaryPassword`.

---

#### L-3 · Self-update rules allow unvalidated contact, email, and address changes
**File:** `firestore.rules:44-55`, `firestore.rules:73-91`  
**Severity:** Low

Customers can update their own `contact`, `email`, and `address` fields without format
validation — including setting them to empty strings or values that break SMS delivery.
The `email` in the users/customers docs can also diverge from the Firebase Auth email
without any reconciliation.

**Recommended fix:** Accept that self-editing is intentional, but add basic format
guards in the rule or route changes through a Cloud Function that validates input
and updates `phoneIndex` atomically when the phone number changes.

---

#### L-4 · Firebase Auth password minimum is 6 characters (platform default)
**Severity:** Low

Firebase Auth's default minimum password length is 6 characters. For a portal
containing customer PII (name, phone number, address, full order history), a minimum
of 8 or 12 characters is a reasonable baseline.

**Recommended fix:** Firebase console → Authentication → Settings → Password policy →
set minimum length to 8 (or 12). Does not retroactively invalidate existing passwords.

---

#### L-5 · `smsTotal` / `smsSent` fields writable by any admin or staff
**File:** `firestore.rules:135-156`  
**Severity:** Low

The orders update rule grants `isAdminOrStaff()` unrestricted field write access.
An admin or compromised staff account can zero `smsTotal` and clear `smsSent` entries
on any order, resetting the per-order SMS cap and triggering extra SMS sends to
customers. Impact is low (over-notification, not data breach).

**Recommended fix:** Low practical risk for a single water station. The SMS cap
enforcement already happens server-side in the Cloud Function. Optionally add an
explicit `allow update: if isAdmin()` rule that locks `smsTotal` / `smsSent` to
Admin SDK writes only (function already writes via Admin SDK, bypassing rules).

---

## Evidence-only observations (not ranked findings)

| Topic | Observation |
|---|---|
| Firebase web config | Not present in `web/index.html` — loaded separately by Flutter SDK. Public by design. Not a finding. |
| UniSMS API key | `functions/src/secrets.ts` uses `defineSecret('UNISMS_SECRET_KEY')`. Never in source code or Firestore. |
| Service account files | No `service-account.json` or `firebase-adminsdk-*.json` found in the working tree. |
| `.env` files | Only Flutter-generated native integration files — no secrets content. |
| CF region | All three functions declare `region:'asia-southeast1'`. |
| CF role check | All CFs read role from `users/{uid}` in Firestore — not from client-supplied JWT custom claims. |
| Rate limits | `setTemporaryPassword` has 3/customer/24h + 10/admin/24h limits (Phase 1). |
| Default deny | Collections without explicit rules default to DENY in Firestore. |
| `npm audit` | Shell unavailable during audit. Manually verify: `axios@^1.6.0` has known advisories in older 1.x versions. Run `npm audit` in `functions/` and update to latest `1.x`. |

---

### M-2 · Firebase App Check (future)
Enabling App Check with reCAPTCHA Enterprise would prevent direct SDK access from non-app clients. Planned for a future sprint. Steps when ready: add `firebase_app_check` to `pubspec.yaml`, initialize with `ReCaptchaEnterpriseProvider` in `main.dart`, enable in Firebase console in monitor mode for 1–2 weeks, then switch to enforce mode.

### M-5 · Registration CAPTCHA (future)
App Check (M-2) is the primary mitigation. A secondary in-app CAPTCHA can be added once App Check is live, using `flutter_recaptcha_v2` or the Firebase App Check reCAPTCHA flow.

### L-5 · Lock `smsTotal` / `smsSent` fields (future)
Low practical risk — the SMS cap is already enforced server-side in the CF. A future rules tightening could prevent admin/staff from writing these fields from the client, requiring the CF to be the sole writer via Admin SDK. Deferred due to low impact.

---

## Phase 2 fix priority (original)

| # | Finding | Effort |
|---|---|---|
| 1 | C-1 Reward redemption → Cloud Function | Medium |
| 2 | H-1 Block `active` in self-update | Trivial (1-line rules change) |
| 3 | H-2 Restrict phoneIndex to admin/staff | Trivial |
| 4 | H-3 Block `type` in customers self-update | Trivial |
| 5 | H-4 Add quantity bounds to order create | Small |
| 6 | M-1 Add security headers to firebase.json | Small |
| 7 | M-2 Enable App Check (monitor mode first) | Medium |
| 8 | M-3 Enable email enumeration protection | Trivial (console only) |
| 9 | M-4 Enable Firestore PITR | Trivial (console only) |
| 10 | M-6 Add maxInstances + budget alert | Small |
| 11 | L-1 Strengthen .gitignore | Trivial |
| 12 | Rules test suite | Medium |
