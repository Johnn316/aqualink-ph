# AquaLink PH — Final Cross-Portal Operational Audit

Audit date: 2026-10-30. Scope: current local source, local tests/reports, and emulator-safe verification. Production data was not read or changed. Status terms: **Implemented** = source has a real operation; **Automated** = covered locally; **Production** = requires live acceptance unless explicitly known.

## Priority findings

| Priority | Finding | Status / safe action |
|---|---|---|
| P0 | Customer My Gallons could show stored `At Station` beside projected `Out for delivery`. The station-receipt client updated `gallons.status`, while `syncGallonLocations` later updated only `location`. | **Fixed locally.** The trigger now synchronizes operational status and location; Customer My Gallons derives the active display state from location for already-stale records. Focused Dart and E2E coverage added. No production records were rewritten. |
| P1 | The proposed one-active-order/two-gallon verified-customer policy is deferred. Refill and New Gallon use separate creation paths, and stamp awarding does not check verification. | **Known/deferred.** Do not claim verification-gated ordering or stamp earning. Redemption already requires verification. See `HANDOVER.md`. |
| P1 | QR records current gallon state and order history, but not an immutable event for every physical scan/handoff. | Explain accurately; add an append-only scan/handoff ledger only after defense if the business requires that claim. |
| P1 | Production acceptance is not established by local tests. | Run the manual matrix below on the deployed owner-approved build. |
| P2 | UniSMS default sender coverage is Globe/DITO only; Smart/TNT/Sun are skipped/logged. | Demonstrate portal tracking as the universal fallback and never promise all-network delivery. |
| P2 | Customer/Admin paged customer views can require Refresh; balance/reward projections are trigger-maintained and may converge asynchronously. | Demonstrate refresh and bounded waiting; do not call a stale projection the transaction source of truth. |
| P3 | Historical records can be incomplete and legacy records can lack optional evidence/timestamps. | Disclose sample counts and coverage; never infer completeness. |

## Customer portal

| Screen/workflow | UI | Real operation / record | Cross-portal result | Automated evidence | Production |
|---|---|---|---|---|---|
| Registration | Present in Login, in-store Register, and household invite paths | Auth account plus `users`, identity-only `customers`, phone index; `onboardingComplete:false` | Admin Customers sees it after refresh | Registration/rules tests | Unverified |
| Onboarding | Address and landmark only; no repeated GPS | Updates customer profile and completion state; address required for delivery use | Staff/Admin Customers reads current profile | Customer onboarding/rules tests | Unverified |
| Existing login/profile | Name/contact/address/landmark edit; email immutable | Customer and user identity synchronized; active-order contact patch; unrelated fields preserved | Staff sees current profile; placed order keeps address snapshot | Profile/location/state tests | Unverified |
| Verification | Email verification and station `verified` flag are separate | Staff identity flag controls reward redemption/household creation where coded | Admin/Staff customer record | Rules/E2E cover existing paths | Policy migration deferred |
| Session/password | Reset email, forced temporary-password change, inactivity warning, one active session | Auth plus audited/session callables | All portals share guard behavior | Focused auth/session tests | Unverified |
| Home | Queue, ETA, closure/hours, trust information, stamps, activity advice | Reads shared services/config and customer/order projections | Same store config as Admin | Widget/state tests | Unverified |
| Refill checkout | Popup gallon picker, five/page, up to 10 distinct eligible gallons; delivery/pickup, Cash/GCash, notes, review/confirm | Trusted `placeRefillOrder`; locks owned/household gallons and snapshots address/coordinates if present | Staff/Admin Orders/Delivery receives same order | Refill + checkout tests | Unverified |
| New Gallon checkout | Quantity and inventory-aware order path | Separate Firestore transaction deducts inventory and creates `orders` | Inventory/Orders update | E2E/rules coverage | Unverified |
| Address behavior | Saved compact address; safe change/order-specific override; pickup needs no delivery address | Order snapshots address/landmark/coordinates; profile changes do not rewrite old orders | Staff map/address uses the order snapshot | Address/checkout tests | Unverified |
| Payment choice | Cash/GCash, tender/reference/evidence validation | Order begins with payment metadata; trusted staff collection later records movements | Orders, Customers, Logbook and Analytics share movements | Payment/refill/E2E tests | Unverified |
| Track/history/cancel | Live status timeline, paged history, Pending-only customer cancellation | Updates the same order; cancellation side effects restore locks/stock/rewards where applicable | Staff/Admin sees cancellation and reporting exclusion | E2E/rules | Unverified |
| Outstanding/payment history | Displays eligible own/household debt and confirmed movements | Order balances are authoritative; customer/household aggregates are projections | Shared collection dialog and ledger | Payment/ledger/E2E | Unverified |
| My Gallons/QR | Code, condition, state/location, fill count | Reads `gallons`; active state derives from order projection | QR/Inventory reads same record | Refill lifecycle E2E; new state tests | Fixed build pending deployment |
| Rewards | Personal stamps, catalog, redemption history | Server award/refund/redeem; redemption verified and idempotent | Staff/Admin sees projection/logs | E2E/rules | Award verification gap deferred |
| Household | Invite/request/approval, up to configured behavior, shared gallons/orders/balance; stamps remain personal | `households`, membership fields, shared visibility | Customer/Staff/Admin read same household identity | Household E2E/rules | Unverified |
| Messages/FAQ | Realtime conversation and visible expandable FAQ sheet | Append-only messages/unread metadata; FAQ reads shared `config/faq` | Admin edits same FAQ source | Messaging/rules/FAQ tests | Unverified |
| Quality & permits | Non-empty published fields on Home | Reads `config/trust` | Admin edits same document | Rules/E2E | Values/compliance unverified |
| Theme/responsive | Light/dark persisted; mobile navigation/layout | Local preference, no business mutation | Independent of role data | Theme/layout tests | 320–430 px browser check required |

## Staff portal

| Module | Real daily operation and records | Authorization/cross-portal behavior | Evidence / remaining acceptance |
|---|---|---|---|
| Login/session | Active staff role/session is checked; replacement login revokes old session | Shared `SessionGuard`, inactivity service and callables | Automated auth/session evidence; manual tablet refresh/sign-out check |
| Dashboard | Live operational KPIs, queue/capacity, recent orders, closure/hours | Reads shared orders/config; not a second ledger | Widget/ledger tests; reconcile representative day manually |
| New-order alert | One service-level listener and tablet-visible alert across navigation | Stops at sign-out and reinitializes after sign-in | Focused tests/commit `2cfb82a`; manual browser notification behavior |
| Orders | Confirm, collect, refill/prepare, dispatch, deliver/pickup, cancel/archive; labels/receipt | Mutates shared order with optimistic status checks and role rules | Extensive rules/E2E; scan mixed-stage orders manually |
| Delivery | Batches/groups stops, assignment/dispatch, map link, payment collection | Uses order address snapshot; no AI route optimization or live rider location | E2E/status/payment; manually validate map/address |
| QR Tracking | Scan/lookup owner, contact, current address, payment context, status/location; register/print/damage/replace | Reads/writes `gallons`; replacement callable and audit | Rules/E2E; physical camera/label acceptance required |
| Inventory | Counts, restock, damage, replacement, low-stock display | Shared inventory transactions and audit | Rules/E2E; reconcile physical stock manually |
| Customers | Search/detail, history, household, balance, collect payment, account actions by role | Current profile plus shared orders; paged/refresh based | Payment/rules tests; refresh behavior manual |
| Payments | Partial/full, Cash/GCash evidence, stale-balance rejection, idempotency | Trusted `collectPayment`; order paymentLog + server auditLog | Payment suite/E2E; manual dialog/receipt acceptance |
| Expenses | Add/edit/archive operational expenses | `expenses` feeds Analytics | Rules/ledger tests; source-document reconciliation manual |
| Inbox | Realtime conversations, editable quick replies | Correct role, commit-before-clear, unread updates | Focused Admin/Inbox tests; failure-state browser check |
| Logbook | Monthly combined ledger: live system orders plus manual `isHistorical` records | Historical records inform reporting but not live workflow/debt | Ledger/E2E; manual month/source filter/CSV reconciliation |
| SMS | Manual and automated status messages with limits/log | Cloud Function/UniSMS; emulator dry-run only | Emulator tests; real provider delivery intentionally not run |
| Role-specific UI | Cashier/Rider/Refiller/Staff visibility and status permissions | Role guard plus Firestore/callable authorization | Role/routing/rules tests; tablet widths manual |

## Admin and Super Admin

| Module | Operational meaning | Trusted boundary / evidence | Production |
|---|---|---|---|
| Shared operations | Same Dashboard, Orders, Delivery, Customers, Inventory, QR, Expenses, Inbox and payments as Staff | One shared implementation avoids calculation forks | Unverified acceptance |
| Analytics/export | Selected-period ledger, operational metrics, WMA/MAPE, CSV | `LedgerCalc`, `AnalyticsMetrics`, `ForecastEngine`; tests cover formulas | Reconcile live representative period |
| Logbook | System/manual monthly business record, not audit log | Reads orders including historical; source filters | Unverified acceptance |
| Audit/payment logs | Sensitive actor/action evidence and per-order payment evidence | Append-only/rule-protected; trusted callables write sensitive actions | Inspect emulator and one authorized live operation after deployment |
| Staff accounts | Add/edit role/sub-role/active/session; archive | Recent reauth + trusted audited callable; self/last-admin protections | Focused callable/rules evidence; live reauth unverified |
| Temporary password | Customer-only, three identity checks, generated once, forced change | Recent auth, active session/Admin and rate limits; password not stored | Focused tests; live email/password Admin acceptance |
| Settings | Pricing, GCash, hours, capacity, credit, closure, FAQ, trust, records | Admin authorization; sensitive actions callables | Validate every Save and direct URL manually |
| Branding | Super Admin-only | Recent auth callable plus direct-write denial | Focused E2E/rules; live Super Admin unverified |
| Archive/dry runs | Preview/read-only reports, restore, purge/empty/auto-purge controls | Recent auth/Super Admin as applicable; preview must not mutate | Emulator evidence only; never demonstrate destructive live purge |
| Quality/permits | Publishes entered water/permit information | Admin-managed config; blank fields hidden | Content authenticity is owner responsibility |

## Twelve emulator walkthroughs

| # | Preconditions/actions | Documents/fields expected | Final outcome and evidence | Manual requirement / issue |
|---:|---|---|---|---|
| 1 | New account → onboarding → New Gallon delivery → Staff confirm/prepare/dispatch/deliver | Auth, `users`, `customers`, `orders`, inventory decrement, delivered gallon registration, status history | E2E covers order/inventory/registration | Browser onboarding, alert, receipt and responsive flow |
| 2 | Eligible owned gallons → Refill delivery → collect/receive/refill/dispatch/deliver | Refill order, active locks, gallon status/location cycle, fill count, lock release | Refill E2E; fixed state assertions | Physical QR scan and customer card |
| 3 | Pickup order | `type=Pick-up`, station address semantics, Ready for Pickup/Picked Up | E2E status paths | Confirm no delivery-address validation/map assumption |
| 4 | Handed-over debt → partial payment → remainder | Payments, amount paid/balance, paymentLog/auditLog, aggregate convergence | Payment/E2E/ledger coverage | Reconcile every portal plus Logbook/Analytics |
| 5 | Cancel Pending/customer and active/staff scenarios | Cancel metadata, inventory/lock/reward restoration, excluded reporting | E2E/rules | Confirm UI reason/refund wording |
| 6 | Household owner/member orders | Household IDs, shared visibility/balance; personal stamps | Household/refill/payment tests | Verify identity boundaries with two browsers |
| 7 | Complete paid eligible order and redeem | `stampsAwarded`, stamp log, reward order, idempotency | E2E | State clearly: earning is not verification-gated; redemption is |
| 8 | New order while staff signed in, after navigation, then sign-out/in | Orders plus local notification service lifecycle | Focused alert tests | Tablet audio/browser permission and no post-signout alert |
| 9 | Admin publishes FAQ/trust | `config/faq`, `config/trust`; customer shared streams | Rules/FAQ/trust tests | Confirm only published/non-empty legitimate fields appear |
| 10 | Same period across Orders/Expenses/Logbook/Analytics/export | Shared orders/payments/expenses and identical range | Ledger/CSV tests | Manual document-by-document reconciliation |
| 11 | Sensitive Admin action and inactivity warning | Reauth token/session/audit; sign-out or renewed timer | Auth/Admin focused tests | Test cancel, wrong password, expired/revoked session, all portals |
| 12 | Day/week/month/year/custom range and CSV | Inclusive UI selection mapped to `[start,end)` | Date-range/analytics/CSV tests | Check timezone boundary and exported range in Chrome |

## Deployment dependencies for the confirmed P0 fix

The gallon-state correction requires coordinated deployment of **Cloud Functions and web** by the owner. Firestore rules and indexes are unchanged by this fix. Deploy Functions before or with web so new transitions converge at the data layer; the web fallback immediately presents already-stale active records consistently. No migration or production rewrite is required.

## Fresh local verification

- `flutter analyze`: 0 issues.
- `flutter test`: 293/293 passed.
- `npm run build`: passed.
- `npm run test:rules`: 410/410 passed.
- `npm run test:refill`: 13/13 passed.
- `npm run test:e2e`: 66/66 passed, including the Refill state/location lifecycle assertions.
- Required-suite total: **782 passing tests**.

The Functions emulator used host Node 24 while deployment remains configured for Node 22. Java 21 was used for Firebase emulator suites. No real SMS, production write, migration, deployment or push occurred.
