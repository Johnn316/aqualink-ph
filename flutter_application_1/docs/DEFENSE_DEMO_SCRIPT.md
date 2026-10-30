# AquaLink PH — Defense Demo Script

Target length: 18–22 minutes. Use seeded/emulator or approved demonstration data. Never modify production data merely to make a result look complete.

## Before the panel enters

- Open Customer, Staff and Admin in separate browser profiles at known URLs.
- Confirm demo accounts, roles, active session, store open state, pricing, inventory and at least two eligible refill gallons.
- Prepare one Cash and one GCash example, one partial debt, one household, FAQ/trust content, and at least two qualifying forecast months.
- Keep a phone/tablet viewport available for Customer and Staff responsive views.
- Do not open secrets, raw credentials, production console, permanent purge, or a real SMS-send action.

## Presentation flow

### 1. Problem and objective (1 minute)

Say: “The station used manual records and informal coordination. AquaLink PH centralizes QR gallon identity, order/delivery status, payments and business reporting.” Show the objective slide and name the three specific objectives exactly. State that realtime means saved Firestore status synchronization, not live GPS.

### 2. Customer registration and onboarding (1 minute)

Show registration fields, then onboarding address/landmark. Explain that registration creates an incomplete identity record and onboarding is the single initial address step. Mention delivery requires an address while pickup does not. If time is limited, use an existing demo account rather than creating one.

### 3. Customer Refill checkout (2 minutes)

1. Open Order → Refill → Choose Gallons.
2. Show five-per-page pagination, Busy disabled state and selection persistence.
3. Confirm selection; show compact subtotal.
4. Select Delivery, saved address/order-specific change, notes and Cash/GCash.
5. Review Order, go Back to Edit once, then Place Order once.

Say: “The server rechecks ownership, household membership, locks, pricing, hours, capacity, credit and idempotency.”

### 4. Staff receives and processes it (3 minutes)

Show the new-order alert and Orders entry. Advance the Refill lifecycle:

Confirmed → On the Way to Pick Up → Gallons Collected → Refilling → In Transit.

At each meaningful stage, show Customer Track or My Gallons on the other window. At station, the gallon must show At Station/At station · Refilling. During dispatch it must show In Transit/Out for delivery. This directly demonstrates the final P0 correction.

### 5. QR identity and inventory (2 minutes)

Scan or manually enter the QR code. Show owner, address, active order/payment context, condition, fill count and location. Explain that this is current identity/state; physical scans are not automatically an immutable movement history. Show Inventory totals and the audited damaged-gallon replacement concept without changing a real record.

### 6. Delivery completion and payment (2 minutes)

Open Delivery/Order detail and collect a partial payment, then the remainder on the prepared debt example. Show:

- original charge;
- previously paid;
- current balance;
- new amount;
- remaining balance;
- payment evidence/history.

Complete delivery. Show Customer balance/history and released gallon location. Explain Cash versus manually verified GCash. Printed output is an operational receipt, not a BIR receipt.

### 7. Pickup and New Gallon distinction (1 minute)

Show a prepared Pickup order and its Ready for Pickup → Picked Up path. State that no delivery address is required. Show a New Gallon order and explain its separate inventory transaction and gallon registration on handoff; do not repeat a full checkout.

### 8. Household, rewards, messages and FAQ (2 minutes)

Show household sharing of permitted gallons/orders/balance and personal stamps. Redeem a prepared reward only with a verified demo customer. Say: “Redemption is verification-gated; earning currently is not.” Open Messages → FAQs and show an expandable answer, then Admin FAQ to establish the shared source.

### 9. Admin operational controls (2 minutes)

Show Settings hub: Store & Payments, Quality & Permits, FAQ, Staff and Records. Explain recent reauthentication and Super Admin Branding. Use a Dry Run/Preview only; never execute live purge. Explain that published quality/permit fields are station-entered evidence, not a software certification.

### 10. Logbook and Analytics (3 minutes)

Select the same period in Logbook and Analytics. Explain:

- Sales = eligible order value created in period.
- Collected = dated net payment movements received in period.
- Expenses = dated expense records.
- Net cash result = Collected minus Expenses, not accounting profit.
- Outstanding = remaining eligible debt under the displayed cohort/rules.

Open More metrics, then Forecast vs Actual. Say: “This is a three-month Weighted Moving Average with a MAPE backtest. It is not AI and needs enough qualifying history.” Export CSV and show that the selected range matches.

### 11. Security and resilience (1 minute)

Explain role visibility plus backend authorization, one active session, inactivity warning, stale order protection, idempotent order/payment requests and audit logs. Mention that local emulator tests do not prove the deployed production network and browser environment.

### 12. Close against objectives (1 minute)

- QR objective: identity/current state works; append-only every-scan history is a limitation.
- Delivery/payment objective: locally verified integrated status, manual GCash evidence and partial payments.
- Analytics objective: recording and decision support work; data quality and real-world financial outcomes still depend on station operations.

Finish: “AquaLink PH gives Edelycalie one accountable operational record across Customer, Staff and Admin, while keeping human verification explicit where automation would be misleading.”

## Recovery plan during the demo

| Failure | Safe response |
|---|---|
| Order already locked | Explain server concurrency protection; use the prepared second gallon/account |
| Trigger projection is delayed | Show authoritative order status, wait bounded time, refresh once; disclose latency rather than rewriting data |
| SMS unavailable/unsupported | Show smsLog and portal tracking; do not call a real provider during defense setup |
| Camera permission fails | Use manual gallon-code lookup and explain physical camera acceptance remains device-specific |
| Forecast says N/A | Explain minimum qualifying history and use the prepared period; do not seed production |
| Browser session expires | Demonstrate correct login/session behavior; do not bypass the guard |
| Analytics differs from expectations | Reconcile source orders/payments/expenses and filters; never edit totals for presentation |

## Evidence checklist

- One record shown in Customer, Staff and Admin.
- One QR lookup tied to the correct owner/order.
- One complete gallon state cycle.
- One partial and final payment with no double counting.
- One pickup path with no address requirement.
- One published FAQ/trust item from Admin to Customer.
- One selected-period Logbook/Analytics/CSV reconciliation.
- One honest limitation stated for QR history, SMS coverage, verification policy, forecast and production acceptance.
