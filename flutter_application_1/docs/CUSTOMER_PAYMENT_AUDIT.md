# Customer Payment and Settlement Audit

Scope: read-only architecture review for a possible future customer-initiated settlement flow. This document does not authorize payment writes, production data changes, or a payment-gateway integration.

## A. Existing behavior

- Orders store the charged `amount`, cumulative confirmed `amountPaid`, `paymentStatus` (`Unpaid` or `Paid`), dated `payments[]` movements, payment method, staff identity, timestamps, and optional GCash reference. `OrderModel.balanceDue` is `max(0, amount - amountPaid)` until the order is Paid.
- Debt is narrower than “an unpaid order”: only non-historical orders in Delivered, Picked Up, or Completed status count. Pending/in-progress orders are “pay on delivery,” cancelled orders are not charged, and logbook history is excluded. The same rule exists in `order_debt.dart`, `LedgerCalc`, and `functions/src/index.ts`.
- Staff can collect one or several unpaid handed-over orders from Customers and Orders. `CollectPaymentDialog` supports Cash or GCash and full or partial collection. A partial amount is applied oldest-order-first; an order stays Unpaid until its remainder is covered.
- `FirestoreService.collectPayment` calls the trusted `collectPayment` Cloud Function. Its transaction re-reads every selected order, verifies the current remainder, reserves a deterministic idempotency request, updates `amountPaid` and `payments[]`, writes an `orders/{id}/paymentLog` entry, and adds a server audit entry. A full settlement also sets Paid metadata. Firestore rules restrict money-field changes to roles allowed to take payments and validate amount bounds and Paid consistency.
- GCash entered while placing an order is a declared reference/amount, not automatic gateway confirmation. Staff can confirm qualifying payments and separately reconcile overpayment change or refunds. No external GCash verification API exists.
- `recomputeUnpaidBalance` runs after status, payment-status, or `amountPaid` changes. It recomputes customer and household aggregates from orders rather than incrementing cached balances. Credit-limit checks use those stored aggregates.
- Customers can read their own orders and shared household orders, including order-level payment fields. Profile provides a remaining-balance order breakdown; History displays payment state and receipts. Customers cannot read `paymentLog` and cannot change payment fields.
- Reporting uses dated `payments[]` movements through `LedgerCalc`; this supports payments collected on a later date, partial payments, change, and refunds. The current printable receipt shows total and Paid/Unpaid state, but does not clearly show a partial amount paid and remaining balance.

## B. Missing customer functionality

The portal has no customer settlement-request object, upload/proof flow, review status, rejection reason, or customer-readable immutable transaction ledger. A complete future feature needs:

- an unpaid-order view that clearly separates order total, previously confirmed payments, and remaining balance;
- a way to select eligible debt orders and propose a full or partial amount without editing the order itself;
- Cash-at-station/request instructions and a GCash submission flow that labels a reference as pending until staff verification;
- customer-visible Pending, Confirmed, Rejected, Expired, and Superseded states plus a safe transaction history;
- updated receipts that distinguish partial payment from fully Paid and show paid-to-date and remaining;
- accessible errors and retry behavior, without showing zero while financial data is unresolved.

## C. Proposed workflow

1. The customer reads eligible handed-over debt orders and chooses one or more orders. The server recalculates the payable remainder; the client display is not trusted.
2. The customer submits a settlement request containing selected order IDs, requested allocation/amount, method, an idempotency key, and (for GCash) a normalized reference plus optional proof metadata. This creates a Pending request only; it does not change order money fields.
3. A callable validates authentication, household access, order eligibility, current remainders, credit/payment limits, and duplicate keys/references, then creates the request with server timestamps.
4. Staff with payment permission review the request against the actual funds received. Approval runs one server transaction that re-reads the request and orders, records the confirmed allocation oldest-first or explicitly per order, appends ledger entries, and marks the request Confirmed. Rejection records a reason but makes no order change.
5. Admin sees all requests, exceptions, duplicates, adjustments, refunds, and the audit trail. Corrections are compensating movements, never edits or deletion of confirmed ledger history.

Cash should normally remain a staff-recorded collection rather than a customer-confirmed payment. GCash remains manually verified unless a real provider integration is separately designed, secured, and tested.

## D. Data integrity

- Keep `orders.amount` immutable after fulfilment. Treat `payments[]` (or a future dedicated immutable movements collection) as the dated movement ledger, `amountPaid` as its confirmed-payment aggregate, and `balanceDue` as a derived value.
- Only confirmed positive payment movements reduce debt. Refunds/change are separate negative movement kinds for reporting; their effect on order settlement must be explicitly defined rather than inferred from arbitrary array contents.
- Approval must atomically verify `0 < allocation <= current balanceDue`, append movement(s), set `amountPaid`, and set Paid only when the amount is covered within the existing currency tolerance.
- Use server timestamps and server-resolved actor identity. Never accept customer-supplied confirmation time, staff identity, total, prior paid amount, or balance.
- Preserve order/customer snapshots for historical receipts. Current profile changes must not rewrite completed order identity/contact snapshots.
- Cached `customers.unpaidBalance` and `households.unpaidBalance` remain server-maintained projections. The order ledger remains the source for reconciliation.

## E. Security

- Customers may create and read only their own settlement requests (or requests explicitly tied to their household membership), and may cancel only a still-Pending request if product policy allows it.
- Customers must never update `orders.amount`, `amountPaid`, `paymentStatus`, `payments`, Paid metadata, `paymentLog`, reconciliation fields, or aggregate balances.
- Approval/rejection should be a callable or trusted server operation requiring an active session and a role with `canTakePayment`; do not rely only on a writable request status in client rules.
- Rules must validate ownership/household membership, fixed immutable fields after creation, bounded strings/amounts, allowed methods/statuses, and deny update/delete of confirmed records.
- Proof objects, if introduced, need private Storage rules, file-type/size limits, malware/content handling, retention policy, and signed access only for authorized reviewers.
- A customer-readable history should expose a deliberately limited projection; the existing staff-only `paymentLog` includes internal actor/audit information and should not simply be opened wholesale.

## F. Duplicate-payment prevention

- Generate a client request UUID and reserve it at a deterministic path such as `paymentRequests/{uid}_{requestId}` in the same server transaction. Retrying returns the existing result.
- Normalize GCash references and reserve a uniqueness key server-side. Define whether uniqueness is global or scoped to merchant account and settlement period; do not depend on a client query followed by a write.
- Store a hash/normalized reference, method, requested amount, selected order IDs, and request status. Approval must reject or safely return an already-processed request.
- Staff `collectPayment` now has server-enforced actor/request idempotency and stale-balance checks. A future customer workflow still needs a separate customer-owned Pending request and staff approval lifecycle; it must not expose the staff confirmation callable to customers.
- Use transactions for approval and immutable append-only entries. Alert staff when the current balance differs from the submitted snapshot instead of silently over-applying money.

## G. Household handling

- A household aggregate is a view of distinct orders whose `householdId` matches; it is not a second debt ledger. Deduplicate by order ID when own and household queries overlap.
- Each payment allocation must target concrete orders. Paying an aggregate without an allocation makes member ownership, receipts, refunds, and later household departure ambiguous.
- The server must re-check current household membership and access at request creation and approval. Define whether any member may settle any household order or only the order owner; the UI and rules must use the same policy.
- Pre-join orders without a household ID remain the customer’s own debt. Leaving/removal already triggers aggregate recomputation; pending settlement requests also need a clear invalidation policy when membership changes.

## H. Testing

- Unit: debt eligibility, amount/paid/remainder math, cents tolerance, oldest-first and explicit allocation, zero/full/partial/overpayment, refunds/change, deduplication, and household membership changes.
- Widget: loading/error/empty states, accessible order selection, partial amount validation, Pending/Confirmed/Rejected history, receipt paid-to-date/remainder, and responsive mobile/desktop layouts.
- Rules: customer can create/read only permitted requests; cannot confirm/reject or edit immutable fields; cross-customer/household denial; staff role matrix; proof access; payment-log privacy; duplicate and malformed data denial.
- Emulator/functions: idempotent retry, duplicate GCash reference, concurrent staff approvals, balance changed between submission and approval, partial payments across multiple orders, trigger-maintained customer/household balances, audit creation, and failed transaction rollback.
- End-to-end: customer submits, staff rejects/approves, realtime customer balance/history updates, reports reconcile to movements, receipt is correct, refunds/adjustments remain traceable, and household orders are never double-counted.

## I. Risk and deployment

This feature would require a reviewed settlement-request schema, new indexes, restrictive Firestore/Storage rules, server callables or triggers, staff/admin reconciliation UI, customer history UI, notification behavior, receipt/report changes, and an operational policy for GCash proof and disputes. Existing partial payment support lowers the accounting work but does not provide request idempotency, customer-visible review history, or automated GCash verification.

These changes can and should wait until after the defense. The safe defense scope is read-only visibility of already-confirmed balances. Before production, run the complete Flutter, rules, callable, and emulator suites; test concurrency and retries; document manual reconciliation; stage against emulator/test data; and deploy functions/rules/indexes/UI in a coordinated owner-approved release.

## Reviewed implementation paths

- `lib/core/orders/order_debt.dart`
- `lib/core/services/firestore_service.dart`
- `lib/core/services/ledger_calc.dart`
- `lib/core/widgets/collect_payment_dialog.dart`
- `lib/core/widgets/receipt_dialog.dart`
- `lib/core/widgets/thermal_print.dart`
- `lib/features/orders/models/order_model.dart`
- `lib/features/orders/screens/orders_screen.dart`
- `lib/features/customers/screens/customers_screen.dart`
- `lib/features/customer_portal/screens/customer_profile_screen.dart`
- `lib/features/customer_portal/screens/customer_history_screen.dart`
- `firestore.rules`
- `functions/src/index.ts`
- `functions/test/rules.test.ts`
- `functions/test/e2e.test.ts`
