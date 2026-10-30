# AquaLink PH — Group Defense Operations Guide

This is the presenter-facing source of truth for the October 31 defense. It consolidates the useful operational material in `GROUP_GUIDE.md`, `DEFENSE_CHEAT_SHEET.md`, and `FEATURE_VERIFICATION_MATRIX.md` while correcting claims against the latest manuscript and code. Use those files for additional drill questions, but resolve contradictions in favor of this guide and `OBJECTIVES_TRACEABILITY_MATRIX.md`.

## The one-minute explanation

AquaLink PH replaces disconnected paper notes and informal chat coordination with one shared order record. Customers create and track orders; Staff processes gallons, delivery and payment; Admin manages business settings, records, staff and analytics. QR codes identify individual gallon records. Firebase listeners synchronize saved status changes between portals. Cloud Functions protect refill placement, sensitive account actions, payment collection, counters, rewards and notifications.

The system does **not** provide live rider GPS, AI route optimization, an automated GCash gateway, OS push notifications, BIR receipts, guaranteed water-quality compliance, or guaranteed financial results.

## How to connect each module to the objectives

| Module | Why it exists | Daily use | Main record | Objective link |
|---|---|---|---|---|
| Customer Order | Replace informal order messages | Build, review and submit Refill/New Gallon delivery or pickup | `orders` | Delivery/transaction management |
| QR / My Gallons | Resolve container identity and ownership | Scan or look up gallon; check owner/current state | `gallons` | QR inventory/identification |
| Orders / Delivery | Coordinate one status workflow | Confirm, collect, refill, dispatch, deliver/pickup | `orders.status`, status history | Delivery tracking |
| Payments / balances | Make Cash/GCash and debt evidence consistent | Verify reference, record partial/full collection | order payments, paymentLog, auditLog | Transaction management |
| Inventory | Reconcile containers/supplies | Deduct, restock, damage, replace | `inventory`, `gallons` | Loss reduction/operational control |
| Logbook / Expenses | Replace or encode business records | Review system sales, add historical sale, enter expense | `orders`, `expenses` | Automated recording |
| Analytics / CSV | Turn saved records into decision evidence | Select period, compare metrics, inspect forecast/export | Derived from orders/payments/expenses | Analytics/decision support |
| FAQ / Quality | Publish station-controlled information | Admin edits; Customer reads | `config/faq`, `config/trust` | Service transparency, not a core objective |
| Messaging / SMS | Coordinate exceptions and updates | In-app conversation; status/manual SMS | conversations, smsLog | Delivery communication |
| Security / Audit | Protect roles and accountability | Sessions, reauth, role changes, audit review | users/session/auditLog | Accountability |

## Customer operations

### Registration and onboarding

1. Customer registers with identity/contact and accepts the terms.
2. The system creates an incomplete customer profile; it does not ask for address twice.
3. Onboarding collects delivery address and optional landmark. There is no GPS capture.
4. Delivery checkout requires an address; pickup does not.

Say: “Email verification proves control of email. The station `verified` flag is a separate identity/business decision.” Do not say the proposed verified-customer order limit is active.

### Refill order

1. Choose Refill and open Choose Gallons.
2. The modal shows five per page; Busy gallons stay visible but disabled.
3. Selection persists across pages, up to ten distinct gallons. Confirm applies the draft; Cancel discards it.
4. Choose Delivery or Pickup, Cash or GCash, optional notes, then Review and Place Order.
5. The trusted callable rechecks ownership/household eligibility, locks, price, store hours, capacity and credit before writing the order.

Explain “Busy”: the gallon has an active order lock. Client visibility is convenience; the server rechecks it to prevent races.

### New Gallon order

This is a different creation path. It checks/deducts available inventory in a transaction and creates the shared order. On delivery/pickup completion, owned gallon records are registered. Do not describe it as the same callable as Refill.

### Address and order snapshots

The profile contains the current default address/landmark. A delivery order stores its own snapshot. Editing the profile later does not rewrite an already placed order, so Staff retains the correct address for that transaction. Pickup uses station semantics and does not require a delivery address.

### Tracking, cancellation and history

Customer Track listens to the saved order status. This is realtime status synchronization—not live driver location. A customer can cancel only while Pending and subject to payment rules; after staff confirmation, the customer contacts the station. History shows the stored transaction and operational receipt.

### Gallons

The gallon `status` is the container's operational state; `location` is the active refill projection. The fixed state machine is:

| Order stage | Gallon state | Location | Lock |
|---|---|---|---|
| Pending / Confirmed / rider heading to pickup | In Use | With customer | Active |
| Gallons Collected / Refilling / Ready for Pickup | At Station | At station · Refilling | Active |
| In Transit | In Transit | Out for delivery | Active |
| Delivered / Picked Up / Completed | In Use | With customer | Released |
| Cancelled | In Use unless separately damaged/voided | With customer | Released |

The current record is not an immutable scan-event history. Order status history provides the transaction timeline.

### Balances, rewards and households

- Debt is based on handed-over eligible orders and confirmed payment movements.
- Partial payment reduces the authoritative order balance; aggregate customer/household fields may update shortly afterward through triggers.
- Stamps are personal. Household members can share permitted gallon/order/balance visibility, not stamps.
- Reward redemption requires the station verification flag and is transactionally protected.
- Stamp awarding currently does **not** check verification. Say this limitation plainly.

### Help and trust information

Messages is an in-app conversation. FAQs are published from `config/faq` and open in an expandable sheet. Quality/permit values are administrator-entered claims; the app displays evidence but does not test water or certify compliance.

## Staff operations

### Start of shift

1. Sign in with the assigned role.
2. Confirm the correct account, active session, date, closure/hours and capacity.
3. Check Dashboard, new-order alert and Orders.
4. Refiller checks Inventory/QR; Rider checks Delivery; Cashier checks Orders/Customers/Inbox.

### Order lifecycle

- Refill delivery: Pending → Confirmed → On the Way to Pick Up → Gallons Collected → Refilling → In Transit → Delivered.
- New Gallon delivery: Pending → Confirmed → Refilling/Preparing → In Transit → Delivered.
- Pickup: Pending → Confirmed → Refilling/Preparing → Ready for Pickup → Picked Up.

Each transition is role-checked and written to the same order. Realtime listeners update other portals. A stale transition is rejected instead of overwriting another staff member's action.

### Delivery

Delivery groups same-day/same-address stops and opens the stored order address in maps. It does not calculate an optimal route or track the rider. Staff selects and executes the operational sequence.

### QR and inventory

Scan or type the gallon code to retrieve its owner, contact/current address, current payment context, condition, state/location and active order. Register and print labels, mark damage with a reason, and use the trusted replacement flow. Always reconcile the digital count against physical stock; software cannot detect an unrecorded physical movement.

### Payment collection

The collection dialog shows original charge, prior confirmed payment, current outstanding, amount being recorded and remaining balance. The server re-reads eligible orders, allocates oldest-first, rejects stale/overpayment cases, and uses one idempotency key. Cash tender/change and GCash evidence remain distinct. The printed document is an operational receipt, not a BIR invoice/official receipt.

### Logbook, expenses and communication

- Logbook combines live system orders and manual historical records. It is not the audit log.
- Expenses are separate documents and feed Net cash result.
- Inbox is realtime in-app messaging; quick replies insert editable text.
- SMS is Cloud Function mediated and emulator tests are dry-run. Default live sender coverage is Globe/DITO only.

## Admin and Super Admin operations

Admin shares operational screens with Staff, then manages settings, records, staff accounts and Analytics. Sensitive actions require recent password reauthentication and trusted callables. Ordinary Admin cannot change Branding; Super Admin can. Never demonstrate live purge/empty archive during defense—show a preview/dry run and explain authorization.

Recommended settings order: Store & Payments → FAQ → Quality & Permits → Staff → Records. A setting is not proven merely because its form is visible; Save it in the emulator and show the consuming portal.

## Analytics: exact business meanings

All date ranges use an inclusive user selection converted internally to `[start, next-day/end)`.

| On-screen metric | Formula and source | What may differ / panel answer |
|---|---|---|
| Sales | Value of eligible non-cancelled, non-reward orders created in period | Can exceed Collected when payment is pending; can be below Collected when old debt is paid now |
| Collected | Net dated payment movements received in period; refunds/change reduce it | Cash-basis flow, not created-order value |
| Expenses | Reliably dated expense documents in period | Test-order toggle cannot reliably filter expenses because expense docs lack a test flag |
| Net cash result | Collected − Expenses | Not full accrual accounting profit; excludes non-recorded costs/assets/tax adjustments |
| Outstanding | Remaining debt on eligible handed-over orders in the selected cohort/rules shown | May differ from all-time customer projection |
| Orders / gallons | Eligible sale order count / summed quantity created in period | Cancelled and reward orders excluded |
| Average order value | Sales ÷ eligible orders | `₱7,000 ÷ 20 = ₱350` (illustrative only) |
| Repeat rate | Identified customers with more than one eligible order ÷ identified customers | Walk-ins without customer ID excluded |
| Cancellation rate/reasons | Cancelled ÷ (sales + cancelled), reasons ranked | Missing reasons weaken explanation |
| Median delivery time | Median Created→Delivered duration for valid nonhistorical Delivery orders | Missing/inverted timestamps excluded; >24h retained but disclosed; show sample/exclusion counts |
| Gallons per identified customer | Eligible gallons on identified orders ÷ distinct identified customers | Unidentified walk-ins excluded from numerator and denominator |
| Order collection rate | As-of-now net payments attached to selected-period eligible orders ÷ their eligible charges | Not “payments received this period ÷ sales this period”; invalid payment evidence excluded |
| Rewards redeemed | Reward orders created in period | Not revenue or gallons sold |
| Top customers | Eligible order value grouped by identified customer | Order name is a transaction snapshot |
| Peak Hours | Eligible selected-period order creation counts by Manila hour | Not rider GPS or an all-time trigger aggregate |
| Busiest Days | Eligible selected-period order count by weekday/day | Weak with small samples |
| Sales Mix | Eligible order category/type and Cash/GCash composition | Payment choice mix is not the same as actual collection timing |
| Forecast vs actual | WMA of qualifying completed monthly revenue; backtest compares forecast with actual | Needs ≥2 qualifying months; 50/30/20 or rescaled 62.5/37.5; not AI and not guaranteed |
| MAPE/accuracy | Mean absolute percentage error on qualifying backtests; shown accuracy is 100 − MAPE within display rules | Small/zero/sparse samples can make it unavailable or unreliable |
| Customer Feedback | Stored eligible ratings/comments and sample | No feedback means no conclusion, not perfect service |
| Previous period | Same-length prior day/week/month/year/custom comparison when available | “No baseline” is not zero performance |
| Historical coverage | Earliest stored historical record and available stored orders | Does not prove every later month is complete |
| CSV | Selected-period orders, expenses and metric summary using same calculations | Open file and reconcile range/totals before presenting |

Illustrative panel example: sales ₱10,000, collections ₱8,000, expenses ₱3,000 gives Net cash result ₱5,000. It does not mean accounting profit is ₱5,000; ₱2,000 of current sales may still be outstanding, and collections may include older debt.

## Situational questions

- **Internet fails?** No new cloud write can be promised. Record the exception safely, avoid duplicate submission, then reconcile when connectivity returns.
- **Two staff update one order?** The status transaction checks the expected prior status; stale action is rejected.
- **Customer edits address after ordering?** The placed order retains its snapshot.
- **GCash reference is entered?** Staff still compares it with station history; no gateway confirmation exists.
- **SMS is not received?** Check smsLog/network coverage and use portal tracking/in-app messaging.
- **Dashboard and customer balance briefly differ?** Confirm order/payment evidence first, then allow trigger projection to converge and Refresh bounded pages.
- **QR says owner but physical gallon differs?** Stop processing, compare label/record, and use audited damage/replacement/correction procedure; never fabricate a scan.
- **Forecast unavailable?** State that history/sample qualification is insufficient; do not invent a trend.

## Claims presenters must avoid

- “AI route optimization” or “live GPS tracking.”
- “Push notification” when describing in-app alerts or SMS.
- “Automatic GCash verification.”
- “Official/BIR receipt.”
- “Verified users are limited to two gallons” or “only verified users earn stamps.”
- “QR records every physical movement automatically.”
- “Net cash result is total profit.”
- “The water is guaranteed compliant because the card is visible.”
- “All automated tests prove production is working.”

## Final local test evidence

As of 2026-10-30: Flutter 293, Firestore rules 410, refill callable 13, and E2E 66 passed (782 required-suite tests total); `flutter analyze` reported 0 issues and TypeScript compiled. These are local emulator/source results, not proof that the same build is deployed or accepted on every target device/network.
