# AquaLink PH — Final System Test Report

_Capstone verification report · October 29, 2026_

## 1. Executive summary

AquaLink PH was verified as an integrated Flutter Web and Firebase water-refill delivery system. The final scope covers customer onboarding and ordering, staff operations, inventory and gallon tracking, payments and debt, rewards, households, analytics, administration, security rules, and Cloud Functions.

All automated suites run against the local `demo-aqualink` Firebase emulator project. No production deployment or migration was performed, no production data was changed, and SMS remained in emulator dry-run mode.

Final automated result: **676 tests passed** with **0 Flutter analyzer issues**.

| Suite | Scope | Result |
|---|---|---:|
| Flutter tests | Models, calculators, widgets, routing, errors, CSV, forecast, analytics, phone validation and responsive navigation | **201 / 201 passed** |
| Firestore rules | Role and field-level authorization across all collections | **398 / 398 passed** |
| Refill callable | Refill ownership, locking, pricing, inventory and idempotency | **13 / 13 passed** |
| End-to-end emulator | Auth, rules, Functions and cross-feature workflows | **64 / 64 passed** |
| Static analysis | Dart source quality and dead-code checks | **0 issues** |

## 2. Test environment and method

- Flutter Web client with Firebase Auth and Cloud Firestore.
- Cloud Functions gen2 TypeScript, configured for Node 22 and `asia-southeast1`.
- Firebase Auth, Firestore and Functions emulators using project `demo-aqualink`.
- Java 21 for Firebase emulator execution.
- Test accounts for customers, household members, staff roles, admins and a super admin.

The end-to-end suite uses the same authentication, document shapes, transactions and callable endpoints as the application. Assertions inspect final Firestore state after background triggers settle. Expected denials are also asserted, so a rejected unauthorized write is a passing security result.

## 3. Functional verification

| Area | Verified behavior | Result |
|---|---|---|
| Registration | Account creation, required profile fields, terms metadata, three-step onboarding gate | Pass |
| First-open guidance | Per-account welcome acknowledgement appears once and cannot be dismissed accidentally | Pass |
| Refill ordering | Server-only placement, gallon ownership, active-order locking, idempotent checkout | Pass |
| New gallons | Inventory deduction, concurrent stock protection and customer gallon registration | Pass |
| Order flow | Confirm, prepare, dispatch, deliver, cancel and archive transitions | Pass |
| Delivery | Same-day same-address records remain available for stop batching; coordinates persist | Pass |
| Payments | Cash, GCash, partial payment, overpayment/change, refund and collection-later paths | Pass |
| Debt | Customer and household outstanding balances use paid/refunded movement totals | Pass |
| Rewards | Stamp award, redemption, cancellation refund and double-submit protection | Pass |
| Households | Create, invite, request, approve, remove, leave and shared visibility | Pass |
| Inventory | Atomic counters, damage marking, server-owned replacement and audit records | Pass |
| Messaging/SMS | Inbox flows and emulator-only dry-run SMS logging | Pass |
| Admin content | FAQ, trust and payment settings round-trip through Firestore | Pass |
| Super admin | Branding writes restricted to an existing super admin | Pass |
| Archive | Soft-delete, restore and authorized permanent archive maintenance | Pass |
| Analytics | KPI comparisons, operational metrics, breakdowns, forecast accuracy and insights | Pass |

## 4. Security verification

The rules suite verifies positive and negative access cases, including these final controls:

- Customers cannot create refill orders directly or modify server-owned fields.
- Coordinates and location accuracy are accepted only through the intended profile/order fields.
- FAQ and water-quality/trust configuration is admin-managed.
- Branding configuration is writable only by an existing super admin.
- Users cannot grant themselves `isSuperAdmin`; non-super admins cannot change the flag.
- Damaged-gallon and replacement audit actions are accepted only from authorized staff workflows.
- The replacement callable re-reads the original gallon and derives customer, household, code and location fields server-side.
- Inventory and reward counters use transactions or atomic increments.

## 5. Financial consistency audit

Dashboard, Orders, Logbook, Analytics and CSV export were traced to the shared ledger definitions in `LedgerCalc`. Revenue uses net paid movements; outstanding uses order total less net paid; partial payments and refunds use the same movement signs; cancelled orders and non-revenue records are excluded consistently.

Verification covers aggregate totals and serialized values; daily, weekly and monthly grouping; chart sums matching KPI totals; partial payments, overpayments, change and refunds; duplicated records and empty periods; and analytics/export totals receiving the same calculated ledger values. No independent screen-specific balance formula remains in the verified paths.

## 6. Analytics verification

The final analytics module includes current-versus-previous KPI comparisons, average order value, repeat and cancellation rates, top cancellation reasons, delivery time, gallons per customer, collection rate, outstanding trend, reward redemptions, order/payment breakdowns, top customers, peak hours, WMA forecast versus actual, MAPE, explanatory captions, a test-data exclusion option, recommendations and deterministic operational insights.

Forecast and rule-based insight logic is covered by unit tests. Analytics and Dashboard consume the same short insight result, while busy-time data is provided by the application-wide Firestore service.

## 7. Defects resolved in this verification cycle

| Defect | Root cause | Resolution |
|---|---|---|
| BUG 1 | Firestore web listener churn and SDK recovery gaps could leave the client unusable | Stabilized listeners, configured web transport/cache behavior and added guarded recovery hooks |
| BUG 4 | SDK/internal messages could reach user-facing widgets | Normalized Firestore failures through `friendlyError` |
| BUG 5 | Registration had no persisted onboarding state | Added a persisted three-step customer onboarding flow |
| BUG 6 | One global browser key suppressed welcome guidance for later accounts | Scoped acknowledgement to UID and saved it only on explicit confirmation |
| BUG 7 | Analytics exposed only limited sales/forecast output | Added operational KPIs, comparisons, charts, explanations and deterministic insights |

## 8. Dead-code and diagnostics audit

The final audit removed unused replacement-call parameters, stale delivery timing instrumentation, successful-operation debug prints and redundant local state. Necessary error diagnostics remain behind debug logging. `flutter analyze` is the final static gate.

## 9. Reproduction commands

```powershell
$env:Path = "C:\Program Files\Android\Android Studio\jbr\bin;" + $env:Path

flutter analyze
flutter test

cd functions
npm run build
npm run test:rules
npm run test:refill
npm run test:e2e
cd ..
```

## 10. Limitations and release responsibility

- Emulator tests do not replace a final browser/device acceptance pass on the target network.
- Scheduled Functions are not executed by the selected emulator suite; their underlying state transitions are tested where callable or directly triggerable.
- Firebase email templates and the Semaphore sender identity are managed outside the repository.
- The emulator used installed host Node 24 while the deployment runtime is configured for Node 22; TypeScript compilation and all emulator assertions still passed.
- Deployment, production migration and `git push` are outside this verification. The owner remains responsible for production release.
