# AquaLink PH — Objectives Traceability Matrix

Audit date: 2026-10-30. Manuscript authority: `docs/Aqua Link PH_Group.pdf`. Page references give the printed manuscript page first and the PDF page in parentheses. Implementation conclusions come from current source and local emulator/test evidence; none is a claim that the production deployment was observed.

## Exact manuscript objectives

### General Objective — manuscript page 9 (PDF page 26)

> To design and develop “Aqua Link PH”: A web-based water station management system with QR-based gallon inventory, delivery tracking, and sales analytics for Edelycalie Water Refilling Station.

The manuscript continues: “This study aims to develop a centralized digital platform that addresses the operational inaccuracies, delivery inefficiencies, and financial risks caused by manual transaction management at Edelycalie Water Refilling Station. The system will replace handwritten records and informal coordination with structured digital processes to improve transaction accuracy, accountability, and financial transparency.”

### Specific Objective 1 — manuscript page 9 (PDF page 26)

> To implement a QR-based gallon inventory and identification system to resolve ownership, delivery, and transaction uncertainties.

The manuscript says each gallon receives a unique QR code; scanning should reveal ownership, delivery address, transaction/payment state, and movement during delivery, return, and refill.

### Specific Objective 2 — manuscript page 10 (PDF page 27)

> To develop an integrated delivery tracking and transaction management system to eliminate operational inefficiencies and payment verification issues.

The manuscript specifies centralized orders, QR ownership checks, realtime delivery-status updates, customer status/SMS notices, GCash reference capture with manual station verification, and partial payment of unpaid balances. It explicitly says the system is not connected to GCash or another payment gateway.

### Specific Objective 3 — manuscript pages 10–12 (PDF pages 27–29)

> To integrate an automated sales recording and business analytics module to strengthen financial stability and decision-making.

The manuscript describes digital transaction recording, income/sales/customer reports, and a three-month WMA forecast using 0.5/0.3/0.2 weights, rescaled to 0.625/0.375 with two qualifying months. It describes MAPE backtesting over up to six completed months, excludes months below half the busiest month's order count, and requires at least two qualifying months.

## Objective-to-feature matrix

| Objective | Intended business problem | Implemented workflows and authoritative records | Observable evidence and source | Automated evidence | Required manual acceptance | Result | Defense explanation and limitation |
|---|---|---|---|---|---|---|---|
| General Objective, p. 9 (PDF 26) | Paper logs and informal coordination fragment ownership, delivery, and financial information. | Customer places orders; Staff processes delivery/collection/refill/payment; Admin manages records and analytics. Authoritative records include `orders`, `gallons`, `customers`, `inventory`, `expenses`, order `paymentLog`, and `auditLog`. | Customer order/history/track, shared Staff/Admin Dashboard, Orders, Delivery, QR, Logbook and Analytics. Key sources: `customer_order_screen.dart`, `orders_screen.dart`, `delivery_screen.dart`, `qr_screen.dart`, `logbook_screen.dart`, `analytics_screen.dart`. | Flutter, rules, refill and E2E suites cover the principal workflows. | Execute one New Gallon and one Refill from customer through Staff completion, then reconcile Customer, Staff, Admin, Logbook and Analytics in the deployed site. | **PARTIAL** | The integrated platform exists and is locally testable, but “addresses” operational/financial outcomes cannot be proven solely by source or emulator tests. Production acceptance and sustained station use remain unverified. |
| Specific Objective 1, p. 9 (PDF 26) | Misplaced gallons, disputed ownership, wrong delivery, and uncertain payment. | `gallons/{id}` stores code, QR payload, owner/household, condition, current operational status/location, active order and fill count. QR lookup joins the current customer and latest active order/payment context. Refill orders snapshot gallon IDs/codes. | `GallonModel`; `QrScreen._handleQrData`, `_fetchCustomerDetails`, `_buildGallonCard`; `placeRefillOrderCore`; `syncGallonLocations`; Customer My Gallons. | Refill E2E verifies ownership/locks and full status/location cycle; rules restrict writes; QR/inventory tests cover registration and replacement. | Scan labels at pickup, station receipt, dispatch and handoff; compare owner/address/payment/order in Staff QR, Orders and Customer My Gallons. Test mixed-stage multi-gallon orders. | **PARTIAL** | QR identity and current projections are implemented, but the manuscript says “every gallon movement” is recorded. The schema retains current gallon state plus order history, not an append-only physical scan event for every handoff. Scans are lookups unless staff also performs a status action. |
| Specific Objective 2, p. 10 (PDF 27) | Missed/poorly coordinated deliveries and inconsistent cash/GCash records. | `orders/{id}` is shared across portals; status history and listeners update Customer Track and Staff/Admin views. Delivery/pickup paths differ correctly. GCash references are manually verified; trusted `collectPayment` supports partial/full payments and idempotency. SMS is triggered for supported statuses/networks. | `OrderFlow`; `updateOrderStatusTx`; `DeliveryScreen`; `customer_track_screen.dart`; `collectPayment`; `sms.ts`; `LedgerCalc`. | Refill, payment, status, SMS, permissions, debt and cross-portal E2E coverage. | On two devices, process delivery and pickup; verify status latency, manual GCash evidence, partial then full payment, SMS result/log, and no duplicate charge/submission. | **VERIFIED** locally; production **UNVERIFIED** | The implemented business workflow matches the exact objective. “Realtime tracking” means realtime status synchronization, not live rider GPS or route optimization. GCash remains manual verification, as the manuscript states. |
| Specific Objective 3, pp. 10–12 (PDF 27–29) | Missing logbook entries, unclear collections/expenses, and weak planning evidence. | Live orders and manual `isHistorical` entries feed Logbook/Analytics. `LedgerCalc` defines Sales, Collected, Outstanding, Expenses and Net cash result. `AnalyticsMetrics` derives operational metrics. `ForecastEngine` implements WMA/MAPE. CSV uses the selected range and the same ledger definitions. | `ledger_calc.dart`, `analytics_metrics.dart`, `forecast.dart`, `analytics_screen.dart`, `logbook_screen.dart`, `csv.dart`. | Ledger, analytics, forecast, date-range and CSV unit/widget tests; payment and E2E tests validate movements. | Reconcile a selected period against actual order/payment/expense documents and exported CSV; confirm forecast sample/caveat with representative data. | **PARTIAL** | Recording and decision-support calculations are implemented. The system cannot guarantee elimination of missing entries/revenue leakage or “financial stability”; correctness still depends on complete staff entry and valid source data. WMA is statistical forecasting, not AI. |

## Coverage summary

- VERIFIED: **1**
- PARTIAL: **3**
- NOT IMPLEMENTED: **0**
- UNVERIFIED as an objective result: **0**

All four objectives still have production acceptance items. “VERIFIED” above means the implemented local workflow and automated evidence match the objective; it does not mean the live deployment or real-world business outcome was independently observed in this audit.

## Evidence rules for presenters

- A visible screen proves presentation only; demonstrate the mutation and the cross-portal result.
- Firestore realtime listeners mean status/data synchronization, not GPS tracking or OS push notifications.
- A QR scan identifies a record; it does not by itself prove a physical handoff unless staff completes the corresponding workflow action.
- “Net cash result” is collections minus expenses, not accrual-accounting profit.
- Forecast results are WMA estimates with historical backtest evidence, not learned AI predictions or guarantees.
- Water-quality/permit fields publish administrator-entered evidence; the software does not certify compliance.
