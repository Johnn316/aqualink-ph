# AquaLink PH — Handover Document

> Last updated: 2026-10-29. See `AGENTS.md` for build/deploy rules and architecture constraints.

---

## Feature list by portal

### Customer portal (`/`)

| Screen | Features |
|--------|----------|
| **Home** | Greeting, queue-ahead count, next-delivery ETA, Water Quality card (non-empty `config/trust` fields only), store hours / closure banner, household banner, reward stamp progress, busiest-times advisory |
| **Order** | Gallon picker with live busy-state, "Select all available" button, household merge (own + household gallons), delivery address with geolocation ("Use my current location"), Landmark field, payment method selector (cash/GCash), GCash QR dialog, order note, store-hours gate (banner when closed), daily-capacity gate, `placeRefillOrder` callable, credit-limit check |
| **My Gallons** | Owned gallons list with status chips, "X still at home" count, gallon code (AQ-XXXXXX format), return status |
| **History** | Past orders paginated, order detail, receipt view |
| **Track** | Live order status with queue number chip, delivery stage progress |
| **Rewards** | Stamp card, reward balance, redemption history |
| **Messages** | Inbox thread list, read/reply to messages from staff, welcome message from AquaLink on first login |
| **Profile** | Edit name/address/phone, geolocation button, Landmark field, privacy notice, household link/join |
| **First-open** | Welcome popup ("I understand") — shown once, stored in `localStorage` |
| **Help/FAQ** | Reads `config/faq`; shows non-empty fields with labels; "FAQ coming soon" if empty |

### Staff portal (`/staff`)

Sub-roles: **Cashier** (orders, delivery, customers, messages), **Rider** (delivery, customers), **Refiller** (inventory, QR tracking), **Staff** (all screens). Admin sees all.

| Screen | Features |
|--------|----------|
| **Dashboard** | KPI cards (orders today, revenue, gallons out, outstanding balance), queue counter, daily capacity progress, store-hours / closure status card, busiest-times chart |
| **Orders** | Paginated order list with gallon chips (GAL-01·GAL-03), filter/search toolbar, order detail, collect payment dialog, GCash adjustments, mark delivered, archive, print label (single or batch A4 3×4 grid), same-day same-address stop grouping |
| **Delivery** | Delivery queue grouped by same-day household/address stops, delivery detail, payment collection, "Open in Google Maps" (uses lat/lng when present), print batch labels |
| **Customers** | Search, customer profile, order history per customer, household view, masked phone, AQ-XXXXXX code, "Open in Google Maps" for customer address |
| **Inventory** | Gallon list with status, QR label print, mark Damaged (reason dialog → replacement issued, audit log, inventory counts adjusted), archive |
| **QR Tracking** | QR scanner, gallon lookup, status update |
| **Analytics** | Monthly sales charts, WMA forecast, MAPE, month picker with year-grouped sections |
| **Logbook** | Transaction log, month picker with year-grouped section headers |
| **Expenses** | Log and view operational expenses |
| **SMS** | Compose and send bulk SMS via Semaphore (dry-run in emulator) |
| **Messages (inbox)** | Staff ↔ customer message threads |
| **Archive** | Soft-deleted records |
| **Audit Log** | Admin-only; all sensitive action records |

### Admin portal (`/admin`)

All staff screens plus:

| Screen | Features |
|--------|----------|
| **Manage Staff** | Add/edit staff accounts, assign sub-roles |
| **Password Resets** | Initiate forced password reset for a customer or staff |
| **Payment Settings** | GCash number, payment methods enabled/disabled, credit limit defaults |
| **FAQ Editor** | Edit `config/faq` fields (prices, hours, delivery area, GCash steps, refund policy, rewards, households) |
| **Water Quality & Permits** | Edit `config/trust` (water test date/result, lab, filter/UV maintenance, sanitary permit, business permit, DTI/BIR, optional permit photos); customer Home shows only non-empty fields |
| **Closure Announcement** | Set store closed with message + optional auto-reopen datetime; sends SMS blast |
| **Branding** | Edit `config/branding` (app name, business name, tagline, primary color) |

Navigation is grouped into collapsible **Daily** and **Business** sections on desktop. Admin-only tools are consolidated under **Settings**, with URL-addressable sections for Store & Payments, Branding, Quality & Permits, FAQ, Staff, and Records. On phones, four role-relevant primary destinations plus **More** are shown in the bottom bar.

### Super Admin

- Flag: `isSuperAdmin: true` on user document (writable only by existing super admins or Admin SDK).
- Extra section in Admin settings: manage `config/branding` writes (enforced by Firestore rules).

---

## Cloud Functions (gen2, `asia-southeast1`, `maxInstances: 3`)

| Function | Trigger | Purpose |
|----------|---------|---------|
| `placeRefillOrder` | `onCall` | Validates, creates order, checks store hours + daily capacity, sends SMS |
| `assignQueueNumber` | `onDocumentCreated('orders/{id}')` | Atomic queue counter increment |
| `updateBusyTimes` | `onDocumentCreated('orders/{id}')` | Increments `stats/busyTimes.byHour[hour]` |
| `checkDailyCapacity` | (helper called by `placeRefillOrder`) | Reads/increments `stats/dailyCapacity_DATE` |
| `setClosureStatus` | `onCall` | Writes `settings/closure`, optional SMS blast, audit log |
| `checkAutoReopen` | Scheduled | Auto-reopens store if `reopenAt` has passed |
| `sendWelcomeMessage` | `onDocumentCreated('users/{uid}')` | Creates welcome inbox message for new customer |
| `archiveOrder` | `onCall` | Moves order to archive subcollection |
| `customerSearch` | `onCall` | Server-side customer search |
| `updateSessionId` | `onCall` | Writes new `sessionId` on login; used by `SessionGuard` |
| `replaceDamagedGallon` | `onCall` | Issues a server-owned replacement gallon, updates inventory and writes an audit record |

---

## Test counts (current)

| Suite | Count | Command |
|-------|-------|---------|
| `flutter test` | **232** | `flutter test` |
| `test:rules` | **399** | `cd functions && npm run test:rules` |
| `test:refill` | **13** | `cd functions && npm run test:refill` |
| `test:e2e` | **66** | `cd functions && npm run test:e2e` |
| `test:payment` (focused) | **10** | `cd functions && npm run test:payment` |
| **Required-suite total** | **710** | Focused payment tests listed separately. |

---

## Resolved bugs

### BUG 1 — FIXED: Firestore SDK random crash on single device

Fixed by commits `32941dd`, `d53e42b`, and `75c2075`. Firestore web settings, guarded recovery, listener lifecycle auditing and centralized config streams are in place.

<details>
<summary>Original report and remediation checklist</summary>

**Symptom:** `"INTERNAL ASSERTION FAILED: Unexpected state (ID: ca9)"` then `"(ID: b815)"` in the Chrome/Safari console. Occurs when placing an order on the customer Order screen, or when rapidly tapping between bottom-nav tabs. After the crash the Firestore client is dead: all screens show empty data or endless loading; raw SDK error text may appear in the UI. A page refresh fixes it.

`0d8ce86` partially fixed listener churn (streams created inside `build()` and session teardown order), but the crash still occurs.

**Fix in this order (commit each part separately):**

**PART B — Firestore web settings** (in `main.dart`, before any Firestore use):
```dart
FirebaseFirestore.instance.settings = const Settings(
  persistenceEnabled: false,
  webExperimentalAutoDetectLongPolling: true,
);
```
`persistenceEnabled: false` disables the IndexedDB cache that the JS SDK must sync across tabs — the main source of the assertion. `webExperimentalAutoDetectLongPolling: true` avoids WebChannel failures on mobile Safari.

**PART C — Safety net** (global error hooks):
- `FlutterError.onError` and `PlatformDispatcher.instance.onError` in `main.dart`
- JS `window.addEventListener('error', ...)` and `window.addEventListener('unhandledrejection', ...)` in `web/index.html`
- Detection: message contains `"INTERNAL ASSERTION FAILED"` or `"Firestore"` + `"terminated"`
- Response: show full-screen "Reconnecting…" overlay → `window.location.reload()` once per 30 s (`sessionStorage` guard key `al_reload_guard`)
- The user stays signed in and returns to the same URL.
- `friendlyError` must map these to `"Something went wrong. Please refresh and try again."` (never show raw SDK text).

**PART A — Root cause audit** (most thorough fix):
- Audit every screen and service for: streams created in `build()`/getters, listeners re-subscribed on `setState`/route/URL changes, duplicate listeners on the same query, listeners not cancelled in `dispose()`, teardown/recreate on Order→Track navigation.
- Keep main tab screens alive with `IndexedStack` (already done in layouts) — verify screens are not remounted on tab switch.
- Move config-doc listeners (`settings/storeHours`, `settings/closure`, `config/branding`, `config/trust`, `config/faq`, `stats/queueCounter`) into app-wide singletons — never one per screen.
- In debug builds: log a warning when the same Firestore query gets a second active listener.
- Test: switch tabs 50× quickly (customer and staff layouts) with no assertion. Place 10 orders in a row navigating Order→Track→Order with no assertion.

</details>

### BUG 4 — FIXED: Raw SDK errors shown to users

Fixed by commit `d53e42b`.

`friendlyError` must map `"INTERNAL ASSERTION FAILED"`, `"FIRESTORE"`, and unknown Firestore internal errors to `"Something went wrong. Please refresh and try again."` and `debugPrint` the original message. No raw SDK text should ever reach a `SnackBar` or error widget.

### BUG 5 — FIXED: No onboarding after registration

Fixed by commit `28f6261`.

A new customer who registers has no guided onboarding: the app jumps straight to Home. Expected: a 3-step flow (Welcome → Add address/location → How ordering works → Home).

### BUG 6 — FIXED: Welcome popup may not show for a new account

Fixed by commit `65fd6bb`.

The first-open welcome popup (`localStorage` key `aqualink_welcome_seen`) may not appear for a newly registered account if the key is read before the customer layout mounts. Verify the load order and ensure the popup always shows once.

### BUG 7 — FIXED: Analytics incomplete

Fixed by commit `9234d27`.

Only WMA/MAPE unit tests exist. Missing features:
- ▲/▼ comparisons vs previous period on KPI cards
- KPIs: average order value, repeat rate, cancellation rate + top reasons, average delivery time, gallons per customer, collection rate, outstanding trend, rewards redeemed
- Sales breakdown by type and payment method
- Top 10 customers chart
- Peak hours chart (from `stats/busyTimes`)
- Forecast-vs-actual chart with MAPE + "How the forecast works" expandable panel
- Rule-based insight generator (3–5 sentences, unit-tested, no AI) at the top of Analytics and a short version on Dashboard
- Recommendation cards
- "What this shows / how calculated / date range" caption on every chart
- "Exclude test data" toggle
- Label for logbook data gap

### BUG 8 — FIXED: inconsistent phone and numeric inputs

All editable mobile/contact fields now use the shared `PhoneField`: a fixed `+63` prefix, digits-only 10-digit suffix beginning with 9, inline validation, and normalized `+639XXXXXXXXX` storage. This covers registration, profile, customer add/edit, household join, staff creation, Logbook, Quick Sale, and GCash/station contact settings; order and SMS actions use the normalized customer record rather than a separate manual phone input.

The numeric audit also added or confirmed bounds and formatters for Logbook quantity/amount, staff order quantities, Quick Sale quantities/tender, inventory counts/restock/damage/unit cost, expenses, pricing, store hours, daily capacity, credit limits, stamp costs, inactivity timeouts, SMS limits, GCash references and payment amounts.

---

## Prompt 5 — COMPLETE: final verification

- Added rules and end-to-end coverage for location, batching, FAQ, trust, damaged-gallon replacement, branding and super-admin authorization.
- Verified Dashboard, Orders, Logbook, Analytics and CSV financial values use the shared `LedgerCalc` definitions.
- Removed stale instrumentation, redundant replacement parameters and successful-operation debug prints; `flutter analyze` is clean.
- Rewrote `docs/system-test-report.md` as the final capstone verification report.

---

## Customer portal final polishing — COMPLETE

- Customer authentication/profile resolution now gates the portal through explicit loading, error, missing-profile, password-change, onboarding, and dashboard-ready states. A missing legacy `onboardingComplete` field is treated as an existing account; only an explicit `false` starts onboarding.
- Dashboard totals and rewards stay in a consistent loading state until the essential customer and order sources resolve, so unknown values are never rendered as zero. The redundant delivery-address reminder and the independent first-open dashboard welcome dialog were removed.
- Onboarding and Profile location actions now obtain one browser position only after a user tap, persist it to the existing customer schema, read it back, and show success only after verification. Written addresses remain separate and editable; permission, HTTPS, timeout, save, and read-back failures remain actionable.
- The Order screen waits for profile, gallon, and inventory readiness before showing the form; it preloads the saved profile location, preserves order-specific overrides, and uses a stable narrow/wide product-card layout from the first visible form frame.
- Staff Orders and Delivery continue to open the order's stored address/coordinates through the existing map-link workflow; no staff/admin UI or authorization path was changed.
- Verification: `flutter analyze` — 0 issues; focused customer/routing tests — 36 passed, including 15 new account-gate, dashboard-state, location-persistence, order-readiness, and 390 px/1366 px layout tests. The full project suites were intentionally not rerun for this customer-only polishing batch.

---

## Staff portal payment reconciliation — COMPLETE

- Fixed the confirmed partial-payment display defect: the Orders balance breakdown now sums current `balanceDue`, not original order amounts. For ₱4,385 original less ₱2,000 confirmed, all staff views reopen at ₱2,385 outstanding.
- Moved staff collection to the trusted `collectPayment` callable. It validates the active session/role, re-reads selected debt orders, rejects stale/invalid/overpayments, allocates oldest-first, separates cash tender/change, and reserves an actor/request idempotency key in the same transaction.
- Collect Payment now distinguishes original, previously paid, current outstanding, amount to record, and remaining after payment. Stale failures reload current order balances.
- Added server-side Orders filtering for Partially paid, retained the existing Customers Has balance query, and added a Customers Refresh fallback compatible with cursor pagination.
- Expanded order/customer payment visibility and payment-log evidence without fabricating missing fields on legacy records.
- Added callable, rules, E2E, accounting/deduplication, permissions, and responsive widget coverage. Chrome widget execution remains a manual acceptance item on this workstation because both the new test and an existing browser test stalled before execution.
- Deployment is owner-only and must coordinate Functions, rules, indexes, and web. No migration is required. See `docs/STAFF_PORTAL_AUDIT.md` for invariants, known risks, and smoke steps.

## Staff portal final payment workflow polish — COMPLETE

- Fixed the Staff Orders red-screen `RangeError`: the collection dialog used `Random.secure().nextInt(1 << 32)`, whose web boundary can be coerced to zero. Request IDs now use four web-safe 16-bit random segments while retaining one stable idempotency key per dialog.
- Custom date ranges now retain Flutter's Material picker with a safe full-screen phone layout and a centered 560×640 desktop frame.
- Orders row actions, order details, Delivery and Customers now open the same callable-backed Collect Payment dialog. Legacy direct `Mark Paid` is no longer the Orders debt-settlement action.
- Customer details show authoritative eligible own/household orders, current remaining balances and stored confirmed payment movements. Own/household reads are bounded, historical records are excluded and duplicate order IDs are removed.
- Successful Orders collection refreshes history, totals and KPIs. Successful Customers collection refreshes its cursor page, KPIs, detail debt and recent-order data.
- Focused verification: Flutter payment/filter/layout/authorization tests 52 passed; `test:payment` 10 passed; `flutter analyze` 0 issues. The Chrome-only Collect Payment presentation suite again stalled while loading on this workstation, so its 390 px/1366 px browser acceptance remains manual. Full regression suites remain owner-run per the final-polish instructions.

## Admin security hardening and Inbox reliability — COMPLETE LOCALLY

- Sensitive Admin actions now use a reusable email/password reauthentication dialog, force-refresh the Firebase ID token, and are independently protected by a five-minute `auth_time`, active-role and active-session check in trusted callables.
- Customer temporary-password resets require all three identity checks on the server, retain the existing customer-only and rate-limit policies, generate 12-character credentials with Node cryptographic randomness, set `mustChangePassword`, and create server-side reset and audit records without persisting the credential.
- Staff role, staff-role, active-status and session-revocation changes use the audited `manageStaffAccount` callable. Direct Firestore privilege changes are denied. Self-mutation, ordinary-Admin changes to Super Admin, and last-active Admin/Super Admin removal are blocked.
- Branding changes use a recent-auth, Super Admin-only callable; direct branding writes are denied.
- Archive record purge requires recent auth. Empty Archive and auto-purge configuration require Super Admin. Archived Admin/Super Admin records have self/last-admin protections. Purge labels accurately state that account Auth records remain disabled rather than being deleted.
- Admin Inbox now writes `senderRole: admin`; Staff continues to write `senderRole: staff`. The composer clears only after commit, retains drafts on failure, displays `friendlyError`, prevents duplicate submission, and labels templates as editable quick-reply insertion.
- Focused verification: Admin/Inbox Flutter unit tests 6 passed; Admin Functions-core emulator tests 12 passed; focused rules tests 8 passed; TypeScript build passed; Flutter analysis reported 0 issues. Complete project regression suites remain owner-run per this batch's focused-test instruction.
- Deployment is owner-only and must coordinate **Functions + Firestore rules + web**. Until all three are deployed together, the callable-backed UI and direct-write denials must not be released independently.

## Admin Analytics credibility and responsive date range — COMPLETE LOCALLY

- `Median delivery time` now uses the median of non-historical, non-cancelled, non-reward Delivery orders that have both `createdAt` and a real `statusHistory.Delivered` timestamp. Missing, inverted, confirmation-only, and historical records are omitted and counted. Durations over 24 hours remain in the robust median sample and are disclosed rather than silently deleted.
- `Gallons per identified customer` uses only eligible period sales with a non-empty customer ID in both numerator and denominator. Unidentified walk-ins, cancellations, and rewards are excluded; identified walk-ins remain part of the identified-customer population.
- `Order collection rate` is an as-of-now cohort metric: net payment/refund/change evidence associated with eligible orders created in the selected period divided by those orders' eligible charges. Older debt collected in the period does not enter this rate. Invalid negative or over-charge evidence is omitted from both sides and disclosed instead of clamped.
- The order-type composition uses the same selected-period, test-order, cancellation, reward, and historical policies as the period card. Sales, Collected, Expenses, and Net cash result retain the shared `LedgerCalc` definitions; the trend explicitly plots period-created sales against payment movements received in the period.
- The test toggle is now labelled `Exclude test orders`. Expenses remain included because existing expense documents have no reliable test marker. Analytics counts the included expense documents and accepts `date`, then `createdAt`, only when either is a stored timestamp; no expense data was rewritten or backfilled.
- Peak Hours is derived from eligible loaded orders in the selected period using order-creation time converted to Asia/Manila. It no longer depends on the all-time `stats/busyTimes` aggregate and makes no claim that unavailable historical orders are complete.
- The visible hierarchy is now Header/Filters → four primary period KPIs (Collected, Net cash result, Outstanding, Orders) → at most three insights/recommendations → sales-versus-collections trend and period composition → collapsed `More metrics` for customer, operational, forecast, and feedback details.
- Forecast presentation retains the existing WMA/MAPE math, displays the qualifying backtest sample, and states that historical accuracy is not a guarantee. Historical coverage wording now reports only the earliest stored logbook month and does not imply later completeness.
- Custom analytics ranges use the shared responsive picker and preserve inclusive selected dates for calculation and CSV export. Material's internal date-range dialog had been allowed to size against the full route; the shared wrapper now applies an actual centered 560×640 outer constraint at 768/1366 widths while retaining the safe full-screen mobile layout.
- Focused verification: analytics/ledger/forecast tests 85 passed; responsive-picker/staff-polish tests 15 passed; `flutter analyze` 0 issues. Manual browser acceptance is still required at 390, 768, and 1366 px with representative emulator data.
- Deployment is web-only for this batch. No Functions, rules, indexes, migration, backfill, or production-data change is required.

## Known limitations / things changed outside the app

- **Favicon / app icon:** set in `web/favicon.png` and `web/icons/`; not managed by Flutter build.
- **Firebase email templates:** customized in the Firebase Console (Auth → Templates); not in this repo.
- **UniSMS sender name:** configured in the Semaphore dashboard; the app only sends the API key (Cloud Function env) and message text.
- **Firebase Hosting CSP:** in `firebase.json` `headers` section; must be updated there, not in `web/index.html` meta tags.
- **FlutterFire versions:** `cloud_firestore: ^5.4.3`, `firebase_core: ^3.6.0`, `firebase_auth: ^5.3.2` — already at max compatible patch. Firebase JS SDK 11.9.1 (bundled by FlutterFire). No upgrade available without a major version bump.
