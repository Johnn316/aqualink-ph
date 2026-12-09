# AquaLink PH Defense Cheat Sheet

_Quick review for the October 31, 2026 defense. Local implementation is not automatically proof of production deployment._

## 60-second introduction

AquaLink PH is a responsive Flutter Web and Firebase system built for Edelycalie Water Refilling Station. It gives customers a portal for registration, ordering, gallon tracking, messages, households and stamp rewards, while staff use role-specific tools for orders, delivery, QR tracking, customers, inventory and communication. Administrators also manage expenses, logbook records, analytics, staff, payment/store settings, quality information, FAQ, archives and audit logs. Trusted actions use Firestore rules and Cloud Functions rather than relying only on hidden buttons. The final local report records 676 passing automated tests and zero analyzer issues, but the repository does not prove which commit is deployed or that real SMS, GCash, devices and production data have been fully accepted.

## Objectives

- Centralize customer, order, gallon, delivery, inventory, payment and reporting data.
- Give customers clearer ordering and status visibility.
- Give each station role only the operations it needs.
- Protect trusted fields and multi-document workflows on the backend.
- Produce consistent operational and financial summaries.

## Technology stack

Flutter Web/Dart; Firebase Authentication; Cloud Firestore and composite indexes; Cloud Functions Gen 2 TypeScript on Node 22; Firebase Hosting; Semaphore/UniSMS-compatible backend SMS; browser geolocation, Maps links and printing.

## Roles

| Role | Summary |
|---|---|
| Customer | Home, order, gallons, history, track, rewards, messages, profile/household |
| Cashier | Orders, Customers, Inbox |
| Rider | Delivery, QR Tracking |
| Refiller | Orders, Inventory, QR Tracking |
| Staff (all) | Dashboard and all daily/general business operations except admin-only tools |
| Admin | All operations, analytics, expenses, logbook and Settings |
| Super admin | Admin plus Branding writes |

## Core features and rules

- Customer online orders: 1–10 gallons; larger requests contact the station.
- Refill placement goes through `placeRefillOrder`; it validates identity, ownership, locks, price, hours, capacity and credit.
- GCash is recorded and manually verified; there is no payment gateway.
- Eligible paid completed Refill/New Gallon orders earn one personal stamp per gallon once.
- Default redemptions: 15 small bottle, 25 large bottle, 30 half refill, 50 refill, 350 new gallon. Live config may override.
- Households share relevant address/service context, gallons, orders and debt visibility—not stamps. Invite: 48 hours; owner approval; max six.
- PH mobile storage: `+639XXXXXXXXX`.
- Normal deletion is soft archive; sensitive actions are audited.
- Current SMS logic skips Smart/TNT/Sun prefixes; emulator sends are dry-run.
- Inactivity defaults: customer 30 minutes, staff/admin 15 minutes, with warning; configurable.

## Five strongest capabilities

1. Backend-validated refill placement with gallon locking and idempotency.
2. Role/sub-role separation backed by Firestore rules and callable checks.
3. Traceable gallon, inventory, payment, reward and household workflows.
4. One shared ledger across Dashboard, Orders, Logbook, Analytics and CSV.
5. Emulator-backed tests across client logic, rules, callable and end-to-end workflows.

## Five honest limitations

1. Local commits and tests do not prove production deployment or unlimited scalability.
2. No automatic GCash verification and no official BIR receipt claim.
3. SMS network/provider coverage is limited; real sends are not tested in emulator.
4. No real-time rider GPS, route optimization, offline-first mode or multi-branch support.
5. Analytics depend on complete timestamps, payment entries, logbook/history and busy-time data.

## Testing evidence

`flutter test 201 ✓ · rules 398 ✓ · refill 13 ✓ · e2e 64 ✓` = **676**, plus `flutter analyze` with **0 issues** and documented TypeScript build success. Tests ran locally against `demo-aqualink`; they do not prove production, real SMS, all browsers/devices, scheduled execution or load capacity.

## Twenty likely questions

1. **Why this project?** To replace scattered/manual station operations with one traceable system.
2. **Why Flutter Web?** One responsive codebase for laptop and phone browsers; no native app claim.
3. **Why Firebase?** Integrated identity, live documents, serverless backend and hosting fit the single-station scope.
4. **How is security enforced?** Auth + UI permissions + Firestore rules + callable backend checks; hidden buttons alone are insufficient.
5. **Why server-only refill creation?** It prevents clients from forging ownership, price, locks and server fields.
6. **What is the online quantity limit?** 10, not the manuscript’s outdated 50.
7. **How is inventory safe?** Bounded rules, transactions/atomic increments and backend stock checks.
8. **Does it verify GCash?** No; staff verifies externally and records reference/payment movements.
9. **Is the receipt official BIR?** No supported claim; it is an operational order receipt/invoice.
10. **How are rewards earned?** One stamp per eligible gallon after paid completion, awarded once.
11. **Are household stamps shared?** No; rewards are personal.
12. **How does household joining work?** 48-hour invite, request, owner approval, six-member maximum.
13. **How is debt defined?** Unpaid balance after handover, not merely pay-on-delivery before delivery.
14. **What is average delivery time?** Creation to recorded handover timestamp for qualifying delivery sales; missing timestamps create gaps.
15. **How does forecast work?** 3-month 50/30/20 WMA with sparse-month filtering and MAPE backtest; it is not a guarantee.
16. **How many tests?** 201 + 398 + 13 + 64 = 676 locally, plus zero analyzer issues.
17. **Was load testing done?** No documented production load test; `maxInstances: 3` is configuration only.
18. **Does SMS reach every network?** No; current provider logic skips Smart/TNT/Sun and emulator is dry-run.
19. **Is this version deployed?** Not verifiable from Git alone; the owner must confirm the live release.
20. **Best next improvements?** Wider SMS, verified payments, route tracking, stronger browser/scheduled/security testing and production monitoring.

## Compact demo sequence

1. Explain roles/architecture from login.
2. Admin Dashboard → grouped navigation → Settings; show Branding only for super admin.
3. Customer profile/address → Order → submit → Track.
4. Refiller/QR/Inventory → Rider Delivery/Maps → Cashier payment.
5. Customer History/My Gallons/Rewards.
6. Household invite/approval explanation.
7. Expenses/Logbook/Analytics with captions and forecast caveat.
8. Close with 676 local tests and the deployment/SMS/GCash limitations.

If the network fails, stop submitting and use prepared screenshots. If SMS fails, show logs and provider limitation. If camera/location fails, use manual lookup/text address. If local and production differ, state it clearly.

## Manuscript corrections to remember

Node 22, not Node 20; 10 online gallons, not 50; stamps, not generic points; current final test counts, not 130 rules/manual-only; COD is operational cash-at-delivery, not a separate gateway; `docs/FAQ_SEED.md` is missing.
