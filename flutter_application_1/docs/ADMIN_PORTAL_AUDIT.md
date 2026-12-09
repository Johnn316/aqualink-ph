# AquaLink PH — Admin Portal Pre-Defense Audit

Audit date: 2026-10-30. Scope: read-only source audit of Admin and Super Admin behavior. No production data, messages, tests, migrations, deployment, or push were used. Exact observed production totals and the outcome of historical operations are marked **UNVERIFIED** where source alone cannot prove them.

## Implementation update — 2026-10-30

The security and Inbox findings below have been fixed and focused-tested locally; deployment remains owner-only and pending.

- Temporary-password reset: recent Firebase reauthentication plus server `auth_time`, session and active-Admin checks; mandatory customer-verification flags; cryptographic 12-character credential; forced password change; server reset/audit evidence.
- Staff privilege/status/session changes: recent-auth audited callable with self, Super Admin and last-active-admin protections; corresponding direct Firestore changes denied.
- Destructive archive controls: recent auth for individual purge; Super Admin for Empty Archive, auto-purge settings and archived Admin-account purge; accurate Firestore-versus-Auth wording.
- Branding: recent-auth Super Admin callable; direct branding writes denied.
- Inbox: correct Admin/Staff sender roles, commit-before-clear, retained failed drafts, friendly error feedback, duplicate-send guard, and explicit “Insert quick reply” behavior.

Verified focused results: Flutter unit tests 6 passed; Admin Functions-core tests 12 passed; Firestore authorization tests 8 passed; TypeScript build passed; Flutter analysis 0 issues. Analytics findings remain intentionally unchanged for a later batch.

The executive table below preserves the original pre-implementation evidence and rationale.

## Executive findings

| Priority | Screen/Feature | Confirmed issue | Root cause/evidence | Proposed fix | Files |
|---|---|---|---|---|---|
| **P0** | Customer temporary password | A valid active Admin session can invoke the reset without recent reauthentication; the backend records the three verification booleans but does not require them to be true. The temporary password uses `Math.random()`, which is not a cryptographic generator. | `setTemporaryPassword` checks session, active Admin role, target customer, and rate limits, but `verificationChecks` are only copied into the log. Password characters are chosen with `Math.random()`. | Add a reusable Re-enter Admin Password gate using Firebase email/password reauthentication, force-refresh the ID token, and require a recent `auth_time` in the callable. Require all declared verification checks server-side and use Node `crypto.randomInt`. Keep role/session/rate-limit checks. | `functions/src/index.ts` — `setTemporaryPassword`; `customers_screen.dart` — `_handleSetTempPassword`; `firestore_service.dart` — `setTemporaryPassword` |
| **P0** | Archive / permanent deletion | “Permanently delete” removes the archive record and original subcollections but leaves the disabled Firebase Auth account behind. Destructive archive purge is available to any Admin session without recent reauthentication. | `purgeOne()` recursively deletes Firestore data only; it never calls `getAuth().deleteUser()`. `deleteArchivedCore()` and `emptyArchiveCore()` require Admin role and write an audit record, but have no recent-auth requirement. | Decide the intended lifecycle explicitly. Either relabel as “Purge Firestore record; Auth login remains disabled,” or delete the Auth user server-side. Require recent reauthentication; consider Super Admin for account deletion and empty-archive operations. | `functions/src/archive.ts` — `purgeOne`, `deleteArchivedCore`, `emptyArchiveCore`; `archive_screen.dart`; `archive_dialog.dart` |
| **P1** | Admin Inbox | Admin messages cannot pass current Firestore rules. | `_StaffChatPanel._send()` always writes `senderRole: 'staff'`; rules require an Admin caller to write `senderRole: 'admin'`. The composer is cleared before the batch and `_send()` has no `catch`, so failure is not explained and the draft is lost. | Send the authenticated portal role (`admin` or `staff`), retain text until commit succeeds, catch with `friendlyError`, show an inline/SnackBar failure, and keep the send button state accurate. | `staff_conversations_screen.dart` — `_send`, `_fillQuickReply`; `firestore_service.dart` — `sendMessage`; `firestore.rules` — `/conversations/{customerId}/messages` |
| **P1** | Analytics — delivery time | “Average delivery time” is materially vulnerable to legacy timestamps/outliers and can credibly produce the reported ~743 hours. | `AnalyticsMetrics.calculate()` uses an arithmetic mean of completion minus creation, includes historical records, has no upper validity bound, and falls back to `customerConfirmedAt`. | Show median delivery time for live Delivery orders with valid status-history completion timestamps. Exclude negative, historical, test, missing, and defensibly impossible durations; show excluded sample count and sample size. | `analytics_metrics.dart` — `calculate`, `_completionTime`; `analytics_screen.dart` — `_analyticsSummary` |
| **P1** | Analytics — gallons/customer | The numerator and denominator describe different populations. | `totals.gallonsSold` includes all non-cancelled sales, including walk-ins/blank customer IDs; denominator is only distinct nonblank `customerId` values in `byCustomer`. | For “Gallons per registered customer,” sum only orders with a nonblank customer ID and divide by those distinct IDs. Alternatively relabel and define a walk-in identity denominator. | `analytics_metrics.dart` — `calculate`; `ledger_calc.dart` — `gallonsOf` |
| **P1** | Analytics — collection rate | The displayed percentage mixes different cohorts and clamps the result, so the label can be misleading. | `totals.collected` is money received during the selected period, including old debt; `totals.sales` is orders created during the period. Their ratio is clamped to 0–100%. | Choose one defensible definition: cohort collection (`amount paid / sales` for orders created in the period) or a clearly labelled “Cash collections ÷ new sales” flow ratio without silently clamping. | `analytics_metrics.dart` — `collectionRate`; `ledger_calc.dart` — `compute`, `movementsOf` |
| **P1** | Analytics — Sales Breakdown | Type percentages are all-time while Collected, Expenses, Net, and Orders are selected-period values in the same card. | `active` is built from every loaded order before `walkinPct`/`deliveryPct`; `_breakdownCard()` combines those percentages with `grossRevenue`, `transactions`, and `periodExpenses`. | Derive type shares from `thisPeriod` with the same sale/cancel/test/history policy as the card’s period totals. | `analytics_screen.dart` — build block around `active`, `walkinPct`, `_breakdownCard` |
| **P1** | Analytics — expenses | The exact ₱131,715 vs ₱51,715 discrepancy is **UNVERIFIED**, but “Exclude test data” definitely does not filter expenses. | The toggle filters `OrderModel.isTestData` only. Every expense document is converted to `ExpenseModel`; the model has no test flag. `LedgerCalc.sumExpenses` sums each in-range document once, so source shows no intrinsic double-count loop. | Reconcile the two totals by document ID/date/category in emulator or an owner-provided export. Add an explicit expense test marker/filter if test expenses exist; show the expense count and drill-down used by the total. | `analytics_screen.dart` lines around `_excludeTestData`/`expenseModels`; `expense_model.dart`; `ledger_calc.dart` — `sumExpenses`; `expenses_screen.dart` |
| **P2** | Analytics — Peak Hours | Empty Peak Hours is expected when `stats/busyTimes` is absent/empty; the card provides no tracking-start context and cannot reconstruct older orders. | `updateBusyTimes` increments only newly created non-historical orders after the trigger is deployed. UI reads the one aggregate document and silently converts listener errors to an empty map. | For defense, derive selected-period peak hours from loaded order `createdAt` values, or clearly label the aggregate’s tracking start. Any backfill must be a separate owner-approved dry-run task. Expose load/error state instead of treating errors as empty. | `functions/src/index.ts` — `updateBusyTimes`; `firestore_service.dart` — `initBusyTimes`; `analytics_metrics.dart` — `peakHours`; `analytics_screen.dart` — Peak Hours card |
| **P2** | Analytics — historical wording | “Logbook data gap” overstates what is known. | The query proves only the earliest stored historical record, not that all earlier real records are missing or that later coverage is complete. | Use: “Historical logbook records in the system begin YYYY-MM; earlier business records are not represented here.” | `analytics_screen.dart` — `_initEarliestMonth`, forecast/logbook caption |
| **P2** | Customers / registrations / rewards freshness | Admin Customers is intentionally refresh-based, not realtime. Current profile edits, new registrations, projected balances, and reward stamps can remain stale until Refresh/page reload. | `CustomersScreen` uses cursor-based `PagedQuery.get()`; only orders/inventory/inbox and selected config documents use streams. Server-maintained unpaid and reward projections are asynchronous. | Keep the bounded paging design, but make Refresh prominent after mutations, refresh the current customer after Admin actions, and label projection latency. Do not add per-row listeners. | `customers_screen.dart`; `paged_query.dart`; `functions/src/index.ts` — balance and stamp triggers |
| **P1** | Staff roles and status | Role, staff-role, active-state, and session-revoke changes are direct client batches. Rules restrict them to Admin, but recent authentication and audit pairing are not server-enforced. | Firestore rules allow Admin updates to `users`; UI adds an audit entry in the same batch, but a modified client can omit that audit write. UI-only checks prevent self/last-admin changes. | Move sensitive account mutations to callables that re-read caller/target, enforce recent auth, protect self/last active Admin/Super Admin, and always write the audit record server-side. | `admin_manage_staff_screen.dart` — `_changeRole`, `_setStaffRole`, `_setActive`, `_signOutEverywhere`; `firestore.rules` — `/users/{uid}`; `audit_service.dart` |

## 1. Cross-portal consistency

Admin and Staff use the same `MainLayout` screens for Dashboard, Orders, Delivery, Customers, Inventory, Expenses, Analytics, Inbox, and the shared Collect Payment dialog. This prevents a separate Admin calculation fork, but it does not make every view realtime.

| Data/action | Admin behavior | Assessment |
|---|---|---|
| Customer name and phone | Current Customers records read `customers/{uid}`. Customer Profile updates both `customers` and `users`; active orders receive a nonblocking contact patch. Existing completed order names/phones remain order snapshots. | **Correct with intentional snapshots.** Refresh Customers to see paged changes. |
| Address and GPS | Customer profile fields are field-limited and preserve unrelated data. Customers shows current profile location; an order retains its own address/coordinates. | **Correct and intentional.** Updating profile location must not rewrite an already placed order’s map location. |
| New registration | Creates Auth, `users`, `customers`, and phone index. Admin Customers is not realtime. | **Correct but refresh-based.** |
| Orders/status, Refill/New Gallon | Admin and Staff share `OrderModel`, status services, and cached realtime orders stream. | **Consistent.** Historical order customer/address fields are intentionally immutable snapshots. |
| Cash/GCash, full/partial payments | Shared callable-backed collection re-reads authoritative orders. `LedgerCalc` reads confirmed payment movements; order/customer detail shows stored evidence. | **Consistent.** Existing GCash adjustment flows remain separate and should be regression-tested. |
| Outstanding balances | Collection uses authoritative order balances. Customer/household `unpaidBalance` fields are trigger-maintained projections. | **Normal asynchronous delay**, not a second source of truth. Do not add own and household projections together. |
| Payment history/audit | New collection writes payment logs and server audit entries. Legacy entries can lack optional evidence. | **Correct with legacy limitation.** |
| Inventory | Shared Inventory screen and Firestore streams are used by Admin/Staff. Order/inventory transaction rules remain shared. | **Consistent.** |
| Rewards/stamps | Awarding is server-triggered and atomic; Admin sees customer projection through the paged Customers view. | **Correct but potentially stale until Refresh.** |
| Staff customer actions | Shared Customers screen writes the same customer documents and invokes the same collection/reset services. | **Consistent**, subject to security findings above. |

No separate Admin-only balance formula was found in Orders, Customers, Dashboard, or payment collection. The confirmed calculation inconsistencies are concentrated in Analytics.

## 2. Sensitive-operation security assessment

| Capability | Current behavior | Server restriction / exposure |
|---|---|---|
| Select customer | Available in shared Customers screen. | Firestore Admin/Staff read rules apply. |
| Set customer temporary password | Admin only in UI and callable; three verbal checks, 3/customer/day and 10/admin/day. | Callable verifies active Admin/session and customer target. It does **not** require recent auth or true verification flags; generator is non-cryptographic. |
| Force password change | `mustChangePassword: true` gates Customer portal; customer updates Auth password then clears the flag. | Correct forced-change behavior. |
| Reset staff password | No equivalent Admin workflow found. | **Not implemented.** Do not extend the customer callable to staff without a separate policy. |
| Change role/staff role/active status | Admin UI performs direct Firestore batch plus client audit. | Rules require Admin, but recent auth, last-admin protection, and audit pairing are not server-enforced. |
| Archive account | Server callable disables Auth and archives the Firestore record; self-archive blocked. | Admin restriction and server audit are present. |
| Permanently delete account | Archive purge deletes Firestore archive/subcollections only. | Disabled Auth user remains; recent auth/Super Admin not required. |
| Branding | Hidden from ordinary Admin and allowed only when `CurrentUser.isSuperAdmin`; Firestore rules independently require Super Admin. | **Correct defense in depth.** |

### Recommended reusable confirmation

Use a shared `ReenterAdminPasswordDialog` only for email/password Admin accounts:

1. Ask for the signed-in Admin’s current password; never store or log it.
2. Call `reauthenticateWithCredential(EmailAuthProvider.credential(current email, entered password))`.
3. Force-refresh the ID token.
4. Invoke a trusted callable.
5. The callable must still re-read active role/Super Admin policy, validate the target and operation, require the session ID, and reject tokens whose `auth_time` is older than a short window (for example five minutes).
6. Write the audit record inside the same trusted operation.

Frontend reauthentication is confirmation and token freshness; it is **not** backend authorization. Apply it to temporary-password reset, role/admin promotion, deactivate/archive account, permanent purge/empty archive, and branding changes. Ordinary low-risk settings may retain normal Admin authorization unless policy requires otherwise.

## 3. Inbox quick-reply diagnosis

Quick-reply chips are intentionally templates, not immediate-send buttons: `_fillQuickReply()` substitutes the first name and fills the composer. Staff must press Send. That behavior should be made explicit with “Insert reply” wording or helper text.

The reported Admin failure is nevertheless a real bug. `_send()` always passes `senderRole: 'staff'`. Firestore rules require the stored role to match the authenticated document role, so an Admin write is denied because Admin must write `senderRole: 'admin'`. The text is cleared before `batch.commit()`, and there is no error handler. Result: no message is stored, the conversation does not update, and the draft disappears without a trustworthy success state.

Minimal fix: pass `widget.role`, normalize to `admin`/`staff`, clear only after commit, catch/display `friendlyError`, and add a disabled/error state. Do not change the append-only message rules.

## 4. Analytics credibility audit

| Metric/label | Source and formula | Filters / reliability |
|---|---|---|
| Sales / Orders / Gallons | `LedgerCalc.compute`: non-cancelled, non-reward orders created in `[start,end)`; Analytics includes historical logbook orders. | Reliable when “Includes logbook history” is visible. Test orders are excluded by default. |
| Collected | Dated `payments[]` movements in period; legacy paid orders use `paidAt`, else `createdAt`. Refund/change are negative movements. | Defensible cash-basis number; can include collections on older orders. |
| Expenses | Every expense whose `date` (fallback `createdAt`) is in period. | Each document is counted once. Test toggle does not affect expenses. Exact reported mismatch is **UNVERIFIED** pending document reconciliation. |
| Net | Collected minus Expenses. | Correct cash-basis definition if expense source is clean. |
| Average order value | Period sales / period order count. | Formula matches label under the shared sale definition. |
| Repeat rate | Distinct identified period customers with >1 sale / distinct identified period customers. | Walk-ins excluded. Label should say “registered-customer repeat rate.” |
| Cancellation rate | Cancelled / (sales + cancelled) among period-created orders. | Reasonable; historical/test policy follows input list. |
| Average delivery time | Arithmetic mean of completion minus creation. | **Not defense-ready.** No outlier cap; historical records included; fallback can be unrelated to operational completion. Use median and validity filters. |
| Gallons/customer | All sold gallons / identified customer IDs. | **Incorrect population pairing** because walk-in gallons can be in numerator. |
| Collection rate | Cash received in period / sales created in period, clamped. | **Misleading cohort mix.** Redefine or relabel. |
| Outstanding | Remaining debt on handed-over orders created in period. | Correct, but label should clarify it is selected-period order debt, not all current debt. |
| Top customers | Period non-cancelled sales grouped by customer ID, ranked by original amount. | Reasonable; names are order snapshots. |
| Peak Hours | All-time `stats/busyTimes` aggregate from new nonhistorical order triggers. | Empty when aggregate absent; not period-specific and no historical backfill. |
| Forecast/MAPE | Sparse monthly revenue map and WMA/backtest helpers. | Existing formula is test-covered; presentation must retain sample/coverage caveat. |
| Historical gap | Earliest `isHistorical:true` created date. | Proves availability start only, not completeness. Reword. |

## 5. Minimum analytics UI simplification

Keep the period selector, Exclude test data default, and export. Above the fold show four primary KPIs only:

1. Collected
2. Net cash result
3. Outstanding selected-period debt
4. Orders (with gallons as secondary text)

Render insights as at most three bullets, not one dense paragraph. Show two or three recommendations only when their underlying metric is valid and has a sample. Keep one period revenue/collection chart and one operational chart (period order type or peak hour). Move AOV, registered-customer repeat rate, cancellation reasons, median delivery, gallons per registered customer, cohort collection, rewards, top customers, and forecast details into a collapsed **More metrics** section.

Comparisons should appear only for like-for-like day/week/month/year periods with sufficient prior data. All-time aggregates must not display a selected-period comparison or share a card with period totals. Empty/error/loading states should distinguish “no records,” “tracking not started,” and “load failed.” Existing breakpoint logic can be retained; this is hierarchy reduction, not a rewrite.

## 6. Targeted Admin health check

Features verified as structurally correct and needing no immediate change:

- Admin reuses the shared realtime Orders, Delivery, Dashboard, Inventory, and payment workflows.
- Settings sections have URL-addressable routes; Branding is hidden and rule-protected for Super Admin only.
- Account archiving is server-authorized, disables Auth, blocks self-archive, and writes a server audit event.
- Temporary credentials are returned only in the callable response and are not stored in Firestore or logged.
- Forced customer password change is enforced before the customer portal becomes usable.
- Payment collection remains server-authorized, stale-balance checked, and idempotent.
- Audit log records are append-only under rules; archive operations write them server-side.
- Navigation derives visibility from role/staff role and guards direct Branding URLs.

No evidence-based runtime exception or serious mobile overflow was confirmed in the bounded source review. Browser acceptance remains required for Settings inner tabs, long audit entries, archive confirmations, Analytics collapsed content after implementation, and Admin Inbox error states.

## 7. Minimal implementation batches for the next window

### Batch A — Admin security boundary (highest priority)

- Add reusable Admin password reauthentication.
- Add backend recent-`auth_time` checks to sensitive callables.
- Harden temporary reset checks and use cryptographic password generation.
- Resolve permanent Auth-account deletion semantics.
- Move role/active/session mutations to audited callables, with self/last-admin/Super Admin protections.

Targeted tests: callable unauthenticated/non-Admin/inactive/stale-session/stale-auth cases; false verification checks; reset rate limits; crypto password format; customer-only target; self/last-admin protections; Auth disabled/deleted behavior; mandatory server audit creation; Firestore denial of direct privilege mutation where migrated.

### Batch B — Admin Inbox

- Correct sender role, preserve draft on failure, and expose send errors.
- Clarify that quick replies insert editable text.

Targeted tests: Admin and Staff message creation against emulator rules; customer spoof denial; quick-reply substitution; commit success clears composer; permission/network failure retains text and displays error; conversation header/unread update; realtime receipt.

### Batch C — Analytics credibility and hierarchy

- Implement median/valid delivery duration, correct customer population, defensible collection rate, period-consistent type shares, and expense test handling.
- Reword history/Peak Hours states and simplify the visible hierarchy.

Targeted tests: delivery outlier/negative/missing/historical/test fixtures; registered versus walk-in gallon denominator; old-debt collection versus new-sales cohort; expense inclusion/exclusion and fallback dates; period-only type percentages; absent/error/populated busy-time states; prior-period availability; responsive 390/768/1366 layouts.

### Batch D — Freshness polish (after defense-critical work)

- Refresh paged Customers after local mutations and explain aggregate latency.

Targeted tests: profile edit/new registration/manual Refresh; partial/full payment projection convergence; household de-duplication; reward update refresh; no duplicate listeners.

## Top three fixes after the usage window resets

1. Harden sensitive Admin operations, especially temporary-password reset and permanent account/archive deletion.
2. Fix Admin Inbox sender role and visible failure handling.
3. Correct the four defense-risk analytics formulas (delivery time, gallons/customer, collection rate, and period breakdown), then simplify the analytics hierarchy.

## 8. Batch B implementation verification (2026-10-30)

This section supersedes the unresolved Analytics findings and Batch C recommendation above. Commits `4ad4eec` and `a7b406b` implement the verified corrections without changing Firestore rules, backend transaction behavior, or production data.

| Area | Implemented definition / behavior | Remaining limitation |
|---|---|---|
| Median delivery time | Median of valid non-historical Delivery sales with `createdAt` and `statusHistory.Delivered`; negative, inverted, missing, confirmation-only, and historical evidence is omitted and counted. Values over 24 hours remain in the median sample and are separately disclosed. | Legacy records without comparable timestamps cannot contribute. The 24-hour flag is a review signal, not an automatic exclusion. |
| Gallons per identified customer | Eligible gallons for orders with non-empty customer IDs divided by distinct eligible IDs from the same period cohort. Cancelled/reward orders and unidentified walk-ins are excluded from both sides. | Historical identified sales remain included when the selected period includes logbook history. |
| Order collection rate | As-of-now net payment movements for eligible orders created in the selected period divided by their charges. Partial payments and signed change/refund adjustments are included; older-order collections are excluded. Invalid negative/over-charge records are omitted from numerator and denominator and counted. | It is not a period-end snapshot because the schema does not preserve historical balance snapshots. |
| Period composition | Delivery, Walk-in, and Pickup shares come from the same eligible period orders used for the card, after test-order, cancellation, and reward filtering. | Percentages are rounded for display. |
| Financial labels | Sales = eligible order value created in period; Collected = dated payment movements received in period; Expenses = reliably dated expense documents in period; Net cash result = Collected minus Expenses. | Expense documents have no reliable test marker, so `Exclude test orders` does not filter expenses. The reported ₱131,715/₱51,715 discrepancy remains unverified and no source document was changed. |
| Peak Hours | Derived from selected-period eligible loaded orders by creation hour in Asia/Manila. | Results cover only stored orders loaded by the existing stream; no backfill or completeness claim is made. |
| Forecast | Existing sparse-month WMA and MAPE backtesting retained; UI shows qualifying sample count and non-guarantee wording. | Sparse history can still make the forecast unavailable or weak. |
| Layout | Exactly four primary period KPIs, short evidence-based insights/recommendations, two primary period visuals, and a collapsed `More metrics` section. | Final visual acceptance with representative data remains manual. |
| Date range | One shared helper now constrains the actual Material dialog to 560×640 on laptop/desktop/tablet and keeps a safe adaptive full-screen phone picker. Analytics Custom range uses inclusive dates and the same range for calculations and CSV. | Browser focus/keyboard behavior should be smoke-tested in Chrome before deployment. |

Focused verification completed: 85 analytics/ledger/forecast tests passed, 15 responsive-picker/staff-polish tests passed, and Flutter analysis reported zero issues. No backend TypeScript changed, so Functions tests were not required for this batch.

## 9. Deferred P0 verification policy decision (2026-10-30)

The owner deferred customer-verification migration and enforcement until after the October 31 defense. No production backfill, verification-status mutation, order-policy deployment, or application-code change is authorized for the defense build. In particular, the proposed two-gallon restriction and verification-gated stamp earning are **not implemented**.

### Current behavior and blocker

- Customer Refill orders use the trusted `placeRefillOrder` callable, which validates ownership, pricing, credit limits, idempotency, and gallon locks in a backend transaction.
- Customer New Gallon orders use a separate client Firestore transaction that deducts inventory and creates the order. A future verification policy must cover both paths, plus any staff-assisted customer order path, in trusted backend code so clients cannot bypass it and concurrent requests cannot exceed the policy.
- `redeemRewardOrder` already reads the caller's customer record in its backend transaction and rejects redemption unless `verified == true`.
- `awardStampsForOrder` is server-triggered and idempotent through `stampsAwarded`, but it does not currently check customer verification before awarding stamps on an eligible completed and paid order.
- Firebase email verification and the Firestore customer `verified` field are separate concepts. The latter is the current staff identity-verification flag; there is no explicit effective verification-policy eligibility field.
- Existing records cannot be safely classified from `verified`, `createdAt`, and customer type alone. A missing or false `verified` value does not reliably distinguish a legitimate legacy customer from a genuinely new pending customer. Restricting all such records could lock out legitimate customers, while grandfathering all of them would grant eligibility without defensible evidence.

### Required read-only classification audit

Before any migration, run a read-only report—without changing production records—that groups customers by explicit verification value, account creation date, completed/paid order history, active/cancelled-only history, no-order history, and household membership. Report aggregate counts and carefully anonymized examples. The owner must then approve the cutoff and evidence that qualify a legacy account for continued eligibility. Any later backfill requires a separate dry-run proposal, rollback plan, and explicit authorization.

### Planned post-defense workflow

1. Enroll only newly registered accounts in a versioned verification policy; do not reinterpret legacy records merely because a field is missing.
2. Keep email verification distinct from staff identity verification and from the derived effective eligibility state.
3. Replace direct verification writes with an authorized callable that re-reads the actor and target, prevents customer self-approval, records the verifier and time, and writes an append-only server audit entry.
4. Move every customer ordering path that is subject to the policy behind trusted, concurrency-safe backend transactions with one shared eligibility definition and one shared active-status definition.
5. Evaluate stamp eligibility at a documented order lifecycle event, preserve historical stamps, and record an idempotent outcome so later verification or trigger retries cannot retroactively or repeatedly award the same order.
6. Keep household eligibility account-specific: one member's verification must not confer eligibility on another member.
7. Add clear customer states—Verification required, Verification pending, and Verified—only when their backing fields and workflow are deployed consistently.

This section records a future design decision only. It does not claim that verification-based ordering or stamp-award restrictions are active.
