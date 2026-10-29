# Staff Portal Payment and Workflow Audit

Audit date: 2026-10-29. Scope: staff/admin payment reconciliation and a bounded health review of staff workflows. No production data, deployment, migration, or real SMS request was used.

## Final staff polish follow-up (2026-10-30)

### Staff Orders RangeError — fixed

The throwing expression was `_CollectPaymentContentState.initState()` calling `Random.secure().nextInt(1 << 32)`. In the web random implementation the unsigned 32-bit boundary can be coerced to `0`, producing `RangeError: max must be in range 0 < max ≤ 2^32, was 0` before the dialog renders. Request IDs now combine four `nextInt(1 << 16)` segments. Empty Orders pages and filter resets were separately verified and were not the source of this exception.

### Date range and payment entry points — fixed

- The Material date-range picker now uses zero dialog inset plus `SafeArea` on a 390 px phone and centered insets yielding a 560×640 dialog at 1366×768. Apply, Cancel, clear-filter and inclusive-date conversion remain unchanged.
- Delivery, Orders and Customers use `showCollectPaymentDialog` and the same `canCollectPayment` debt rule. Orders exposes collection in row menus, balance breakdown and eligible order details.
- Customers fetches only the selected customer's and household's eligible debt queries, excludes historical records and de-duplicates by order ID. The detail view lists current remainders and stored confirmed payment movements.
- A successful dialog returns an explicit result. Orders refreshes history/totals/KPIs; Customers refreshes its cursor page/KPIs and reloads open detail data.
- The callable, allocation formulas, audit evidence, idempotency and concurrency enforcement were not reimplemented or weakened.
- Focused Flutter tests passed 52/52 and focused emulator payment tests passed 10/10. The Chrome-only Collect Payment presentation test stalled at test loading on this workstation and remains part of the manual 390 px/1366 px checklist.

## Confirmed defects and fixes

### Partial-payment reconciliation — high severity, fixed

The old Collect Payment path was a Flutter client transaction. It persisted `amountPaid` correctly, but it had no durable idempotency reservation, and the Orders balance-breakdown dialog summed each order's original `amount` instead of `balanceDue`. A successful ₱2,000 partial payment could therefore be followed by a UI showing the original ₱4,385 even though the order ledger and trigger-maintained customer balance held ₱2,385. Retrying an uncertain partial request could also credit it twice.

Collection now goes through the `collectPayment` callable. In one Firestore transaction it:

- authenticates the active session and checks the staff payment role;
- reserves `paymentRequests/{actorUid}_{requestId}` and returns the saved result on retry;
- re-reads all selected orders and rejects stale, ineligible, malformed, settled, zero, negative, and over-limit requests;
- verifies the UI's expected outstanding amount against authoritative order data;
- allocates the received amount deterministically to the oldest selected order first, then document ID;
- never credits more than an order's current remainder or more than the received total;
- separates credited payment from cash tendered/change;
- writes a deterministic order payment-log entry and server audit entry per allocation.

The dialog and order/customer details now consistently show original amount, confirmed amount paid, and current outstanding amount. On a stale response the dialog reloads the selected orders and asks staff to review the refreshed amounts.

Example: original selected orders ₱35 + ₱4,350 = ₱4,385. A confirmed ₱2,000 payment allocates ₱35 to the oldest small order and ₱1,965 to the next order. The first order is fully settled; the second remains Unpaid with ₱2,385 outstanding. Reopening Collect Payment reads ₱2,385, not ₱4,385.

### Customer balance indicator interpretation — verified

The yellow indicator reads the selected customer's cached `unpaidCount` and `unpaidBalance`. Those fields are a server-maintained projection of all that customer's non-historical Delivered, Picked Up, or Completed orders that still have a balance; it is not necessarily a label for the currently visible order. A screenshot showing two orders and ₱385 cannot describe the stated ₱4,385 less ₱2,000 example, whose remainder is ₱2,385. It likely shows another customer/context or a projection awaiting its trigger update. Collection itself now verifies order documents directly and does not trust the cached projection.

### Staff customer synchronization — medium severity, bounded fallback implemented

Customers uses cursor-based `PagedQuery.get()` reads. Adding live listeners to every page would conflict with its paging/search abstraction and risk listener churn. A clear Refresh action now reloads the current query and KPIs. This is the approved safe fallback: profile changes do not appear automatically, but staff no longer need a full browser reload. Historical order snapshots remain unchanged.

## Payment invariants

- `remaining = max(0, order.amount - order.amountPaid)`, rounded to two decimal places.
- Debt includes only non-historical Delivered, Picked Up, or Completed orders with a positive remainder.
- `paymentStatus` stays `Unpaid` after a partial payment and becomes `Paid` only when the verified remainder reaches zero.
- Confirmed payment allocation is oldest order first, then order ID; allocations sum exactly to the amount received.
- Cash tendered and change are evidence fields and never increase the amount credited.
- A GCash reference recorded by staff collection is Confirmed evidence. A reference submitted during customer order placement remains unverified and must not be treated as confirmed revenue.
- Customer/household `unpaidBalance` fields are projections. Orders and their confirmed payment movements are the reconciliation source of truth.
- Household totals query distinct orders by `householdId`; own and household views must deduplicate by order ID and must not add the customer and household projections together.

## Staff workflows

1. Open Customers or Orders and choose an eligible customer/order with an outstanding balance.
2. Review original total, previously paid, and current outstanding amounts.
3. Select Cash or GCash. For Cash, enter tendered cash separately; for GCash, enter the 10–13 digit reference.
4. Choose full or partial settlement and review the proposed amount and remaining balance.
5. Confirm once. A retry with the same request ID returns the original result without another credit.
6. Reopen the order to inspect the payment history: amount, method, actor, partial/full settlement, remaining balance, reference, verification state, and timestamp are shown when present.
7. Use Orders → Payment → Partially paid for a server-side paged partial-debt query. Use Customers → Account → Has balance for the server-side customer projection query.

## General health findings

| Severity | Area | Finding / reproduction | Disposition |
|---|---|---|---|
| Fixed high | Orders balance dialog | Partially pay an order, then open its balance breakdown; the old UI summed original totals. | Uses `DebtSummary.remaining` and shows original minus paid. |
| Fixed high | Duplicate collection | Submit/retry the same partial payment after an uncertain network response. | Callable transaction plus deterministic request reservation prevents a second credit. |
| Fixed medium | Payment visibility | Order detail and customer mini-order detail did not clearly separate original, paid, and due. | All three values and an accurate payment label are shown. |
| Fixed medium | Payment filtering | There was no explicit partial-payment filter. | Added server-side `amountPaid > 0` query with required composite indexes. |
| Fixed medium | Customer freshness | Edit a customer profile while Customers is already open. | Manual Refresh safely reloads the cursor page and KPIs. |
| Remaining medium | Projection latency | Immediately after a payment, the customer/household yellow aggregate can lag until `recomputeUnpaidBalance` runs. | Collection uses authoritative orders; monitor trigger failures and use the existing recompute admin operation when needed. |
| Remaining medium | Legacy payment history | Older `paymentLog` entries may lack method, remaining, reference, or verification fields. | UI shows only fields actually stored; it does not fabricate history. |
| Remaining medium | Other payment mutation paths | Existing GCash confirmation/adjustment flows remain separate from the new collection callable. | Manually regression-test them; a future consolidation should preserve their current business rules. |
| Remaining low | Customer page realtime | Refresh is explicit rather than automatic. | Accepted bounded fallback for cursor pagination. |
| Remaining low | Orders customer-name cache | The Orders screen maintains an existing broad customer-name listener. | No new listener was added. Consider a bounded lookup/cache redesign after defense, not in this payment fix. |
| Environment | Browser widgets | Chrome-based Flutter tests stalled before test execution in this workstation; an existing unrelated Chrome test stalled the same way. | VM suites remain automated; complete the mobile/desktop browser checklist below. |

No directly related reproducible defect was found in Dashboard, delivery/pickup transitions, Quick Sale, Logbook, inventory, grouped navigation, notifications, or role visibility during this bounded source audit. This is not a substitute for the manual browser smoke test.

## Manual smoke-test checklist

- At 390 px and 1366 px, open Collect Payment and verify no clipping, horizontal overflow, hidden controls, or ambiguous totals.
- Partially pay ₱2,000 against ₱35 + ₱4,350; verify allocations ₱35 and ₱1,965, remaining ₱2,385, one payment movement per order, and one staff audit event per allocation.
- Close and reopen Collect Payment; verify the combined outstanding amount is ₱2,385.
- Double-click Confirm and retry after simulated network interruption; verify only one credit.
- In two staff sessions, attempt payment against the same balance; verify the stale session receives a refresh/review message.
- Verify full Cash, partial Cash, full GCash, and partial GCash; confirm cash tender/change is not credited as debt payment.
- Verify an order-placement GCash reference remains unconfirmed until the existing staff verification workflow completes.
- Verify Orders filters All, Unpaid/outstanding, Partially paid, Paid, and Pay on delivery with search, type, status, sorting, next/previous pages, and Reward orders.
- Verify Customers → Has balance, search/pagination, the outstanding indicator, Collect action, and Refresh after a customer profile edit.
- Verify customer and household projections converge after partial and full payment without adding the same order twice.
- Verify payment history and audit log show only real stored evidence, including legacy entries with missing optional fields.
- Exercise Dashboard, Delivery/Pick-up, Quick Sale, Logbook, Inventory, Inbox, notification badges, role restrictions, responsive navigation, loading/empty/error states, and logout/theme controls.

## Release requirements

The owner must deploy the new `collectPayment` Function, updated Firestore rules, composite indexes, and Flutter web build as one coordinated release after staging/manual acceptance. Indexes must finish building before enabling the new partial filter. No schema migration is required; new evidence fields are additive, and legacy payment records remain readable.
