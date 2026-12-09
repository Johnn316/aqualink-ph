# AquaLink PH Group Defense Guide

_Prepared from the repository state on October 29, 2026 for the October 31, 2026 capstone defense._

## Evidence labels used in this guide

- **Implemented and verified** means the behavior exists in source and has relevant automated evidence in the final system report.
- **Implemented, limited verification** means the behavior exists, but the available automated tests do not prove the complete browser or real-service experience.
- **External/manual** means part of the behavior depends on Firebase Console, Semaphore/UniSMS, a browser, a device, or the deployed environment.
- **Not verified as deployed** means the local repository contains the feature, but repository evidence does not prove that the same commit is live in production.

## 1. Introduction to AquaLink PH

AquaLink PH is a web-based ordering and operations system for Edelycalie Water Refilling Station. It was developed to replace scattered paper records and manual follow-up with one shared source for customers, orders, gallons, payments, delivery, inventory, messages, rewards, and management reports.

The intended operational problems are delayed or unclear order updates, difficult tracking of customer gallons, duplicated records, manual balance calculations, limited visibility into stock and expenses, and slow preparation of business reports. AquaLink PH addresses these by giving customers a self-service portal and giving station personnel role-appropriate operational screens backed by a common Firestore database.

Beneficiaries include customers, cashiers, riders, refillers, general staff, administrators, and the station owner/super administrator. The system covers a single water-refilling station. It is not a multi-branch ERP, payroll system, supplier procurement system, real-time driver tracker, or automatic payment gateway.

Its main objectives are to:

1. make ordering and order tracking clearer for customers;
2. maintain a traceable lifecycle for gallons, inventory, payment, and delivery;
3. give each employee only the pages and actions needed for the role;
4. automate selected validations, notifications, counters, and reports; and
5. provide management with consistent operational and financial summaries.

## 2. System architecture

### Main technologies

| Layer | Technology | Responsibility |
|---|---|---|
| Browser application | Flutter Web and Dart | Responsive customer, staff, and admin interfaces |
| Identity | Firebase Authentication | Email/password sign-in and account identity |
| Database | Cloud Firestore | Operational documents, live streams, configuration, logs, and indexes |
| Trusted backend | Cloud Functions Gen 2, TypeScript, Node 22 | Order placement, rewards, household mutations, sessions, SMS, archive, counters, and scheduled work |
| Hosting | Firebase Hosting | Serves the compiled web application and security headers |
| External service | Semaphore/UniSMS-compatible SMS wrapper | Sends supported-network SMS; emulator mode is dry-run |
| Browser integrations | Geolocation, Google Maps links, print API, local/session storage | Address assistance, directions, labels/receipts, and local UI state |

Cloud Functions use region `asia-southeast1` and global `maxInstances: 3`. This is a configured resource limit, not proof of unlimited performance or scalability.

### Typical customer-to-backend workflow

1. The customer signs in through Firebase Authentication.
2. Flutter reads the customer's profile and configuration from Firestore.
3. The customer selects eligible gallons or a new-gallon quantity, fulfillment, address, and payment method.
4. A refill request goes to the callable `placeRefillOrder`; the backend rechecks identity, ownership, gallon locks, pricing, store hours, closure, daily capacity, and credit limits.
5. The backend writes the order and server-owned fields. Firestore triggers assign queue/busy-time data, synchronize gallon state, update balances, and send eligible SMS messages.
6. Staff update the status and payment through their portal. Customers see the resulting Firestore state through live screens.

Frontend validation improves usability, but trusted business decisions belong to Firestore rules or Cloud Functions. The local code does not prove that the current commit is deployed.

## 3. User roles and permissions

### Role comparison

| Role | Main purpose | Visible areas | Important restrictions |
|---|---|---|---|
| Customer | Order and manage personal/household water service | Home, Order, My Gallons, History, Track, Rewards, Messages, Profile, FAQ | Own/authorized household data only; cannot write server-owned order fields or staff configuration |
| Cashier | Front-desk orders and customer communication | Orders, Customers, Inbox | No delivery, QR, inventory, analytics, expenses, logbook, SMS console, or settings |
| Rider | Delivery and gallon scanning | Delivery, QR Tracking | No customer list, orders administration, inventory, analytics, or settings |
| Refiller | Prepare orders and manage container stock | Orders, Inventory, QR Tracking | Status actions limited to refilling-related steps; no admin settings |
| Staff (all) | General station operations | Dashboard, Orders, Delivery, QR, Customers, Inbox, Inventory, SMS | No admin-only analytics, expenses, logbook, or settings |
| Admin | Business and personnel administration | All operational pages; Analytics, Expenses, Logbook; Settings hub | Cannot edit Branding unless also super admin; cannot view permanent passwords |
| Super admin | Highest configuration authority | Admin portal plus Branding | Still subject to backend rules and authenticated workflows |

Staff status transitions are further restricted by sub-role in `StaffRole`: cashiers handle confirmation/collection/end states, riders handle pickup/transit/delivery states, and refillers handle collected/refilling/ready/transit states. Firestore rules remain the final client-write boundary.

### Typical workflows

- A **customer** registers, completes onboarding, adds an address, places an order, tracks it, pays, and later earns/redeems stamps.
- A **cashier** finds or creates the customer/order, records payment, and messages the customer.
- A **rider** opens the delivery queue, follows the route link, collects payment when applicable, and advances delivery status.
- A **refiller** checks orders and inventory, scans gallons, and advances preparation states.
- **Staff (all)** covers cross-functional daily work.
- An **admin** reviews analytics, expenses, logbook, staff, payment/store settings, records, permits, FAQ, and closure information.
- A **super admin** additionally changes business branding.

## 4. Complete features by portal

### Authentication and shared behavior

- Customer self-registration is protected by a station-provided access code in the client. Firebase Auth creates the identity and registration creates the user/customer records. New customers complete a three-step onboarding flow.
- Staff/admin log in through their portal. A temporary-password workflow can force a customer or staff member to choose a new password.
- A new login receives a server-written session ID. A session mismatch signs the older device out after listeners are cancelled.
- Inactivity timeout is admin-configurable; code defaults are 30 minutes for customers and 15 minutes for staff/admin, with a one-minute warning. Therefore, the requested “60-minute policy” is **not confirmed**.
- User-facing Firebase failures pass through `friendlyError`; internal SDK text should not be displayed.
- Staff/admin desktop navigation is grouped into collapsible Daily and Business groups. Settings is a single hub. At widths of 1024 pixels or below, the bottom navigation shows four role-relevant destinations plus More.

### Customer portal

| Feature | How it works and important rules | Status/limitations |
|---|---|---|
| Home | Greeting, active orders, queue, ETA, store status, household banner, stamps, trust/quality information, and busy-time guidance | Live data depends on correct configuration and history |
| Order | Refill/New Gallon selection, up to 10 gallons online, Delivery/Pick-up/Walk-in choices where presented, Cash/GCash workflow, address/landmark/location, notes, closure/hours/capacity/credit checks | GCash is manually verified; no payment gateway; refill placement is server-only |
| My Gallons | Shows owned and household-visible gallons, codes, condition/location, and whether a gallon is locked in an active order | QR format is application-specific |
| History/receipt | Paginated past orders, details, and printable order receipt/invoice | Not an official BIR sales invoice or official receipt claim |
| Track | Queue number and status lifecycle | No live rider GPS map |
| Rewards | Personal stamp balance, stamp log, catalog, and redemption | Stamps are not shared with household members; stock and verification can block redemption |
| Messages | Customer/staff conversation and welcome inbox message | In-app only; not email |
| Profile | Name, normalized PH mobile, address, landmark, location, legal links, household management | Phone format is `+639XXXXXXXXX`; geolocation requires browser permission |
| Household | Create/rename, invite, request approval, approve/decline, remove, leave | Owner approval, 48-hour invite, maximum six members |
| FAQ/quality | Reads admin-managed FAQ and non-empty trust/permit fields | Content quality depends on admin entry |

### Daily staff operations

| Feature | Purpose and behavior | Restrictions/limitations |
|---|---|---|
| Dashboard | Today KPIs, queue/capacity/store state, trend and operational insight | Accuracy depends on complete timestamps/payment records |
| Orders | Active/history pages, search/filter, Quick Sale, staff-created order, status transitions, payment, GCash adjustments, cancellation/archive, CSV, receipts and labels | Actions depend on role; concurrent writes can still require refresh/retry |
| Delivery | Five-item pages, same-day household/address stop grouping, details, collection, status, maps and labels | Grouping is operational assistance, not route optimization; no live tracking |
| QR Tracking | Scan/lookup/register gallons, update status, group and print labels | Browser camera permission required; proprietary code format |
| Customers | Search/list, profile/order/household context, normalized/masked phone and map link | Customer password is never visible |
| Inbox | Staff-to-customer conversations, templates and unread counts | Not a general external chat platform |

### Business and admin operations

| Feature | Purpose and behavior | Restrictions/limitations |
|---|---|---|
| Inventory | Quantity/condition overview, restock, damage reason, replacement gallon, reorder state, audit | Counts are bounded; damaged replacement is server-derived and audited |
| Expenses | Add/view/filter/export operational expenses and comparisons | Does not replace accounting software |
| Logbook | Enter/search historical or offline transaction records | Historical records do not run the live operational workflow or earn stamps |
| Analytics | KPI comparisons, breakdowns, top customers, peak hours, WMA forecast, MAPE/backtest, insights/recommendations and test-data exclusion | See Section 8; incomplete source data produces incomplete metrics |
| SMS | Configuration, logs, credits and manual/automatic messages | Unsupported Smart/TNT/Sun prefixes are skipped by current provider logic; emulator is dry-run |
| Store & Payments | Prices, GCash QR/number, enabled methods, store hours, capacity, credit limits, closure and security/reconciliation tools | GCash reference is not independently verified by a gateway |
| Quality & Permits | Water-test/maintenance/permit text and optional images shown to customers when non-empty | The app stores/displays declarations; it does not certify authenticity |
| FAQ | Admin-managed questions and answers | `docs/FAQ_SEED.md` requested by the task is absent |
| Staff | Manage staff/sub-roles and initiate password resets | Temporary-password flow relies on the corresponding profile document |
| Records | Archive/restore and audit log | Archive is the normal deletion path; permanent archive maintenance is a privileged callable |
| Branding | App/business name, tagline and primary color | Super admin only |

## 5. Step-by-step user manual

### A. Register a customer

1. **Start:** Customer Register page. **Role:** New customer.
2. Enter the station access code, name, PH mobile number, email, password, address, and required consent.
3. Submit, then complete Welcome → Address/location → Ordering explanation.
4. **Expected:** Firebase account and customer profile are created; Home opens.
5. **Errors:** Duplicate email/phone, invalid `+63 9XXXXXXXXX`, weak password, wrong access code, or network failure.
6. **Recovery:** Correct highlighted fields; sign in if the account already exists; ask staff to verify duplicate-profile cases.

### B. Place and track a refill order

1. **Start:** Customer Order. **Role:** Verified customer with eligible gallon(s).
2. Select gallons, fulfillment, address/landmark, payment method, and note; confirm GCash instructions if selected.
3. Submit once and wait for the result; open Track.
4. **Expected:** A Pending order with queue number appears and selected gallons are locked.
5. **Errors:** Store closed/outside hours, capacity reached, active gallon lock, credit limit, missing address/reference, or stale stock.
6. **Recovery:** Do not double-submit; refresh, change the invalid choice, settle debt, or contact staff. More than 10 gallons requires station contact.

### C. Process an order as staff

1. **Start:** Orders. **Role:** Appropriate staff sub-role/admin.
2. Open the order, verify type/payment, then use the permitted next-status action.
3. Record payment through the payment dialog; print a label/receipt if needed.
4. **Expected:** Status history, gallon state, balance, and customer tracking update.
5. **Errors:** Role restriction, another staff member changed the record, invalid transition, missing payment detail.
6. **Recovery:** Refresh the order; do not force a later status; ask the role responsible for the next step.

### D. Complete a delivery

1. **Start:** Delivery. **Role:** Rider, Staff (all), or admin.
2. Select a stop, open Maps if coordinates/address are available, review payment, collect/record payment, and mark the correct delivery state.
3. **Expected:** Customer sees Delivered; gallon locks clear; a paid eligible order can earn stamps.
4. **Errors:** Location missing, payment mismatch, concurrent update, or map permission/application issue.
5. **Recovery:** Use the text address, re-open the latest record, and escalate payment disputes to cashier/admin.

### E. Create a Quick Sale or walk-in/new order

1. **Start:** Orders → Quick Sale/New Order. **Role:** Cashier, Staff (all), or admin as permitted.
2. Select/create customer details, items/quantity, payment and fulfillment; verify tender/change.
3. **Expected:** The order and payment record are stored and inventory is adjusted for applicable stock.
4. **Errors:** Invalid phone/quantity, insufficient stock, tender beyond configured change cap.
5. **Recovery:** Correct the inline value, reduce quantity, restock, or choose the correct payment flow.

### F. Redeem a reward

1. **Start:** Customer Rewards. **Role:** Verified customer.
2. Choose an item with enough personal stamps and confirm.
3. **Expected:** A server transaction deducts the configured stamp cost, decrements relevant stock, writes a stamp log, and creates a zero-value Reward order.
4. **Errors:** Insufficient stamps, unverified account, out of stock, or repeated submission.
5. **Recovery:** Wait for more stamps/stock, ask staff to verify the account, and refresh before retrying.

### G. Create or join a household

1. **Start:** Profile/household or invite link. **Role:** Customer.
2. Owner creates a household and invite. Joiner authenticates/registers, opens the unexpired link, and submits a request. Owner approves it.
3. **Expected:** Shared household visibility is stamped onto relevant records; stamps remain personal.
4. **Errors:** Expired/revoked token, six-member limit, already in another non-solo household, or owner has not approved.
5. **Recovery:** Request a new link, leave/dissolve the old eligible household, or ask the owner to review the banner.

### H. Mark a gallon damaged

1. **Start:** Inventory/QR gallon detail. **Role:** Authorized refiller/general staff/admin.
2. Select Mark Damaged, enter a reason, and confirm replacement.
3. **Expected:** The backend re-reads the original gallon, creates the replacement, adjusts inventory, and writes an audit record.
4. **Errors:** Unauthorized role, already damaged/replaced, or changed record.
5. **Recovery:** Refresh and inspect the audit/inventory state before retrying.

### I. Record GCash/payment

1. **Start:** Order detail/payment dialog. **Role:** Cashier/general staff/admin.
2. Compare the customer's reference/amount with external GCash evidence, then record payment, partial payment, overpayment/change, or refund status.
3. **Expected:** Ledger movements and balance update consistently across Orders, Dashboard, Logbook, Analytics and CSV.
4. **Errors:** Missing reference, invalid amount, excessive tender/change, or duplicate payment.
5. **Recovery:** Verify externally and refresh movement history; never describe the app as automatic GCash verification.

### J. Configure closure, hours and capacity

1. **Start:** Admin Settings → Store & Payments. **Role:** Admin.
2. Set valid 24-hour times, enabled days/capacity/credit controls, or closure message and optional reopen time.
3. **Expected:** Customer ordering gates and banners use the configuration; closure may initiate an SMS blast.
4. **Errors:** Invalid/equal times, invalid numeric bounds, or SMS-provider limitation.
5. **Recovery:** Correct the field; verify the saved document/banner; use in-app messaging when SMS is unsupported.

### K. Review analytics

1. **Start:** Analytics. **Role:** Admin.
2. Select the period, decide whether historical/test data belongs, and review captions before interpreting a chart.
3. **Expected:** KPIs, comparisons, breakdowns, forecast/backtest, peak hours, insights and recommendations update.
4. **Errors:** N/A forecast, zero delivery time, or gaps caused by missing timestamps/logbook records.
5. **Recovery:** Explain the missing-data limitation; do not invent a value or treat a forecast as a guarantee.

## 6. Business rules

### Registration and contact

- Registration requires the implemented client access code and required legal/profile fields. Firebase Auth manages credentials.
- Mobile input is ten digits after fixed `+63`, beginning with 9, and is stored as `+639XXXXXXXXX`.
- The backend uses `phoneIndex` for one-account-per-phone behavior. Client validation alone is not a security control.
- Customers cannot make themselves verified, staff, admin, or super admin.

### Orders, quantity and status

- Customer refill creation must use `placeRefillOrder`; direct client creation is denied.
- Customer online quantity is 1–10. The manuscript's 1–50 statement is outdated.
- Refill delivery sequence: Pending → Confirmed → On the Way to Pick Up → Gallons Collected → Refilling → In Transit → Delivered.
- New-gallon delivery: Pending → Confirmed → Refilling/displayed as Preparing → In Transit → Delivered.
- Pick-up: Pending → Confirmed → Refilling/Preparing → Ready for Pickup → Picked Up.
- Walk-in is completed directly in staff workflows. Cancelled is terminal. Lock-released states include Delivered, Picked Up, Completed, and Cancelled.
- Customer cancellation is limited by rules/workflow; staff cancellation captures reason/actor fields. Cancelled reward orders refund stamps and stock once.
- Queue, creation timestamps, session IDs, capacity counters, busy times, welcome flags, and other server fields are backend-owned.

### Pricing, payment and debt

- Prices and cash-change caps come from configuration with application defaults. The backend re-reads trusted price configuration.
- Cash and GCash are recorded; “COD” is operationally cash collected at delivery, not a separate gateway.
- GCash QR/reference recording is manual. The system does not query GCash to validate a transfer.
- Shared ledger logic uses net payment movements, including refunds and change. Debt means an unpaid order already handed over (Delivered/Picked Up/Completed), not an order merely awaiting delivery.
- Credit limits may constrain household-level unpaid order count and/or balance.

### Rewards

- One stamp per gallon is awarded once for eligible paid, completed Refill/New Gallon sales. Logbook/historical and reward orders earn zero.
- Default costs are Small Bottle 500 ml: 15; Large Bottle 1 L: 25; Half Refill: 30; Refill: 50; New Gallon: 350. Admin configuration can change these values, so the current Firestore configuration should be checked before a live demo.
- Redemption is a Cloud Function transaction that uses server-read cost and stock. Stamps are personal, not household-shared.

### Households

- Relevant address/context, gallons, orders and debt visibility can be shared within a household; rewards remain individual.
- Invite tokens expire after 48 hours and may be revoked.
- Joining creates a pending request; the owner approves or declines it.
- Maximum membership is six. Only owners rename, invite, approve/decline, remove others, or dissolve a solo household. Owners must remove other members before leaving.

### Inventory and records

- Quantity fields are whole, non-negative, bounded values; rules validate inventory quantities in 0–500.
- Counters use transactions/atomic increments. New-gallon and reward stock deductions are protected against concurrent depletion.
- Damage replacement is backend-owned and audited.
- Normal deletion uses ArchiveService/soft archive. Sensitive actions produce audit records.

## 7. Database and security

### Important Firestore data

| Collection/document family | Purpose and relationship |
|---|---|
| `users/{uid}` | Role, staff sub-role, session and super-admin identity metadata |
| `customers/{uid}` | Customer profile, household link, balance summaries and stamps; UID aligns with Auth |
| `customers/{uid}/stampLog` | Stamp awards, redemptions and refunds |
| `orders/{id}` | Customer/order/payment/status/household and analytics fields |
| `gallons/{id}` | Unique gallon ownership, status, condition, active order and household stamp |
| `inventory/{id}` | Item stock quantities and reorder data |
| `households/{id}` | Owner, members and household name; invite/request collections support joining |
| `conversations/{id}/messages/{id}` | Customer/staff inbox threads |
| `expenses/{id}` | Admin operational expenses |
| `archive/...` | Soft-archived records |
| `logs/audit/...` | Sensitive-action history |
| `config/*`, `settings/*` | Pricing, credit, rewards, SMS, branding, FAQ, trust, hours, closure and security settings |
| `stats/*` | Queue, busy times and dated capacity counters |
| `smsLog`, rate-limit documents | SMS outcomes and throttling |
| `phoneIndex/{normalizedPhone}` | Phone uniqueness lookup |

`firestore.indexes.json` supplies the composite indexes needed for paginated filtering/sorting. An index improves query execution; it does not grant access.

### Security layers

1. **Authentication:** Firebase Auth establishes UID.
2. **UI permissions:** menus and controls are hidden according to role/sub-role.
3. **Firestore rules:** validate authenticated ownership, role, fields, types, sizes, state changes, and server-only fields.
4. **Cloud Functions:** use Admin SDK for trusted multi-document transactions and secret-backed external calls.
5. **Audit/session controls:** sensitive operations are logged; session mismatch removes the older session; inactivity signs users out.

Frontend checks can be bypassed by a modified browser client, so backend enforcement is essential. Rules are extensively emulator-tested, but tests are not proof against every future attack or configuration error. Secrets are read in Cloud Functions and must never be placed in Flutter code. No IP addresses should be logged.

## 8. Analytics and reporting

| Metric | Calculation/source | Caveat |
|---|---|---|
| Sales | Amount of non-cancelled sale orders created in range | Historical/test toggles change inclusion |
| Collected | Net dated payment movements, split Cash/GCash | Legacy records may use an inferred full payment |
| Outstanding | Balance due on handed-over unpaid orders | Not the same as cash expected from in-progress delivery |
| Net | Collected minus recorded expenses | Not audited accounting profit |
| Average order value | Sales ÷ sale order count | Zero when no qualifying sales |
| Repeat rate | Customers with more than one qualifying sale ÷ customers with a sale | Identity/data merge quality matters |
| Cancellation rate | Cancelled ÷ (sales + cancelled) | Reasons may be “Not specified” |
| Average delivery time | Order creation to Delivered/Picked Up/Completed timestamp for delivery sales | Missing status history yields gaps; fallback can use customer confirmation |
| Gallons/customer | Qualifying gallons sold ÷ distinct qualifying customers | Period/filter dependent; household is not one customer |
| Collection rate | Collected ÷ sales, clamped to 0–100% | Timing differences can distort short periods |
| Outstanding trend | Current unpaid minus previous-period unpaid | Depends on comparable range and complete balances |
| Rewards redeemed | Non-cancelled Reward orders created in range | Counts redemptions, not stamps spent |
| Top customers | Up to ten, sorted by qualifying sales amount | Name/ID quality affects grouping |
| Peak hours | Counts from `stats/busyTimes` by Manila hour | Historical coverage starts when trigger data exists; not service duration |
| Forecast | Weighted moving average of up to three qualifying prior months, weights 0.5/0.3/0.2 | Needs at least two months; sparse months below 50% of peak order count are excluded |
| Forecast accuracy | `100 − MAPE`, clamped 0–100, with mean absolute peso error range | Backtest describes past fit, not a guarantee |

Previously reported analytics issues were addressed in local source: delivery time uses status timestamps, gallons/customer uses qualifying ledger totals and customer IDs, expenses flow through shared `LedgerCalc`, logbook/history inclusion is labeled, and Peak Hours reads application-wide busy-time statistics. Remaining data-quality limitations still apply: old/missing timestamps, sparse history, historical import provenance, incomplete logbook entry, and trigger coverage can leave gaps.

Dashboard, Orders, Logbook, Analytics and CSV were documented as sharing ledger definitions. This consistency is automated evidence about formulas, not a financial audit of production data.

## 9. Testing and quality assurance

The final documented local result is **676 automated tests passed** and **0 analyzer issues**:

| Suite | Count | What it supports | What it does not prove |
|---|---:|---|---|
| Flutter tests | 201 | Pure logic, formatters, ledger, analytics, routing, roles, responsive navigation, errors and selected widgets | Every browser interaction, camera, printing, accessibility, or device |
| Firestore rules | 398 | Authorized and denied reads/writes, field constraints and role boundaries | Production rules are deployed or every hostile input exists |
| Refill callable | 13 | Ownership, locks, pricing, inventory and idempotency | Every Cloud Function and external service |
| End-to-end emulator | 64 | Auth/rules/functions cross-feature workflows in `demo-aqualink` | Live Firebase, real SMS, scheduled execution timing, or real network behavior |
| Static analysis | 0 issues | Dart analyzer gate | Runtime correctness |

TypeScript compilation was also documented as passing. Emulator SMS is dry-run. The report notes that host Node 24 was used during emulator execution while deployment runtime is configured for Node 22. No repository evidence demonstrates production load testing or unlimited scale. Responsive navigation has automated checks at 1366 and 390 pixels, but final browser/device acceptance remains advisable.

## 10. Limitations and future improvements

### Current limitations

- Local features and passing tests are **not proof of production deployment**.
- Current SMS provider logic skips Smart/TNT/Sun prefixes and logs `network_not_supported`; manual UI feedback may not clearly disclose the skip.
- GCash is manually verified; there is no gateway, webhook, or automatic proof upload verification.
- No live rider GPS tracking or route optimization.
- Printed documents are operational order receipts/invoices, not claimed official BIR receipts.
- Single-station architecture; no branch tenancy, procurement, payroll, or accounting integration.
- Browser camera, location, printing and storage behavior varies by device/permission.
- Offline persistence is intentionally disabled for Firestore web stability; reliable operation requires connectivity.
- Scheduled functions are not directly exercised as scheduled by the documented emulator suite.
- Historical-order JSON provenance/maintenance is insufficiently documented.
- Terms acceptance timestamp immutability and missing-profile temporary-password edge cases deserve future hardening.
- Customer type `New` versus model fallback `Regular` has no documented transition rule.
- No aggregated SMS rate-limit dashboard and no Completed/Cancelled fallback SMS template.
- Inner Manage Staff/Password Resets and Archive/Audit tabs share their section URL; the six main Settings sections have distinct URLs.

### Reasonable future work

Provider-wide SMS support and visible delivery results; verified payment integration; real route tracking; stronger consent audit rules; formal historical-data import procedure; broader widget/browser/accessibility tests; scheduled-function harnesses; production monitoring; multi-branch design only if future scope requires it.

## 11. Defense questions and suggested answers

Each answer includes a plain-language version, evidence, and an admission where needed.

1. **Why was AquaLink PH developed?** Suggested: To centralize customer ordering and station operations that were difficult to coordinate through paper/manual processes. Simple: one system replaces scattered records. Evidence: `docs/paper/01_scope_and_limitations.md`, portal screens. Limitation: the repository does not independently measure before/after business impact.
2. **Who benefits?** Suggested: Customers and all station roles, from cashier/rider/refiller to admin/owner. Simple: customers get visibility; staff get organized work. Evidence: `lib/layout/*`, `StaffRole`. Limitation: single station.
3. **What is the system scope?** Suggested: Web ordering, gallon/order/payment/delivery/inventory/customer operations, messaging, rewards, households, analytics and administration. Simple: customer service plus station operations. Evidence: HANDOVER and feature screens. Limitation: not payroll/procurement/accounting.
4. **Why Flutter Web?** Suggested: One Dart codebase provides responsive browser portals. Simple: one web app works on laptops and phones. Evidence: `pubspec.yaml`, `lib/`. Limitation: browser behavior differs and there are no native releases.
5. **Why Firebase?** Suggested: Auth, live document data, serverless functions and hosting fit the project’s real-time single-station scope. Simple: Firebase supplies login, database, backend and hosting. Evidence: `firebase.json`, FlutterFire use, functions. Limitation: vendor/platform dependence and deployment configuration still matter.
6. **How does an order become trusted?** Suggested: The client submits intent, while callable code rechecks auth, ownership, price, stock/locks, hours, capacity and credit. Simple: the server checks before saving. Evidence: `functions/src/refill.ts`. Limitation: staff-created order paths have different authorized workflows.
7. **Why not let the Flutter client write refill orders?** Suggested: A client can be modified; server-only placement prevents forged price, queue and ownership data. Simple: users should not decide trusted fields. Evidence: `firestore.rules`, `placeRefillOrder`. Limitation: backend security must remain correctly deployed.
8. **How are roles enforced?** Suggested: UI visibility, role models, Firestore rules and callable checks work together. Simple: hiding buttons is not enough; backend checks too. Evidence: `staff_role.dart`, rules, functions. Limitation: tests cannot prove every future change.
9. **What is the difference between admin and super admin?** Suggested: Admin manages operations/settings; only super admin can write Branding. Simple: super admin controls identity/appearance. Evidence: branding rules and settings hub. Limitation: the flag must be securely provisioned.
10. **How are sessions protected?** Suggested: Login receives a new session ID; mismatch signs out the older device after listener cleanup. Simple: the newest login wins. Evidence: session service/guard/function. Limitation: it is an application session control, not device management.
11. **How are phones validated?** Suggested: Shared input accepts ten digits after +63 starting with 9 and stores E.164. Simple: all numbers use one PH format. Evidence: `ph_phone.dart`, tests. Limitation: format validation does not prove ownership of the SIM.
12. **What is the order quantity limit?** Suggested: Current customer online flow and rules cap it at 10, despite old manuscript text saying 50. Simple: 10 online; larger orders contact the station. Evidence: order screen and rules. Limitation: staff tools can have different operational limits.
13. **What statuses exist?** Suggested: Status sequences vary by delivery/pick-up/category and include preparation, transit, handover, completion/cancellation. Simple: each fulfillment follows the appropriate steps. Evidence: `order_flow.dart`. Limitation: old model comments/manuscript may omit newer intermediate labels.
14. **How is double ordering prevented?** Suggested: The callable checks active gallon locks and uses idempotency/transactions. Simple: one gallon cannot be in two active orders. Evidence: refill callable tests. Limitation: users may still need refresh after a concurrent change.
15. **How is inventory protected?** Suggested: Bounded rules plus transactions/atomic increments and backend stock checks. Simple: stock cannot safely be reduced below available quantity through supported flows. Evidence: rules, functions, tests. Limitation: physical stock still needs accurate staff entry.
16. **What happens to a damaged gallon?** Suggested: Authorized flow records a reason, server-derives replacement details, adjusts counts and audits it. Simple: damage and replacement are traceable. Evidence: replacement callable and tests. Limitation: system records cannot inspect physical condition themselves.
17. **Does AquaLink accept GCash automatically?** Suggested: No. It displays configuration and records reference/payment movements; staff verifies externally. Simple: recordkeeping, not a payment gateway. Evidence: payment screens/model. Limitation: no automatic fraud/payment confirmation.
18. **Is the printed receipt BIR official?** Suggested: No claim should be made; it is an operational order receipt/invoice. Simple: proof of the app transaction, not certified tax issuance. Evidence: receipt/print widgets. Limitation: official invoicing needs separate compliance.
19. **How is debt calculated?** Suggested: A debt is an unpaid handed-over order; net payment/refund/change movements determine balance. Simple: in-progress COD is not yet overdue debt. Evidence: `LedgerCalc`, `order_debt.dart`. Limitation: correctness depends on complete payment entries.
20. **How do rewards work?** Suggested: Eligible paid completed refill/new-gallon orders award one personal stamp per gallon once. Redemption deducts configured stamps atomically. Simple: gallons earn stamps; rewards spend them. Evidence: `awardStampsForOrder`, `redeemRewardOrder`. Limitation: current config can differ from defaults.
21. **Are rewards shared by a household?** Suggested: No; stamps stay with the customer even when household resources/visibility are shared. Simple: family shares service data, not loyalty balance. Evidence: customer stamp fields and household logic. Limitation: explain this clearly during demo.
22. **How does a household join work?** Suggested: Owner creates a 48-hour invite, joiner requests, owner approves; maximum six. Simple: invitation plus owner approval. Evidence: household callables. Limitation: a user already in a non-solo household must resolve it first.
23. **What data do households share?** Suggested: Relevant address/service context, gallons, orders and balance visibility; not stamps. Simple: shared household service, individual rewards. Evidence: household stamping/queries and rules. Limitation: visibility is constrained by stamped IDs and rules.
24. **How does SMS work?** Suggested: Backend templates/status changes call a secret-backed provider wrapper, with logs and limits; emulator only dry-runs. Simple: backend sends without exposing the API key. Evidence: `sms.ts`, `secrets.ts`. Limitation: Smart/TNT/Sun are skipped by current prefix policy.
25. **What protects the SMS key?** Suggested: It is a Cloud Function secret, never Flutter configuration. Simple: browsers never receive it. Evidence: secrets source/AGENTS. Limitation: console IAM and secret rotation are external.
26. **How are records deleted?** Suggested: Normal workflows archive instead of hard-delete; privileged archive maintenance exists. Simple: records are recoverable through Archive. Evidence: ArchiveService and `archive.ts`. Limitation: privileged permanent deletion exists and requires care.
27. **What is audited?** Suggested: Sensitive actions such as damage/replacement and role/config changes write audit records. Simple: important changes leave a trail. Evidence: AuditService, functions, audit screen. Limitation: audit completeness depends on every sensitive path using it.
28. **What does average delivery time mean?** Suggested: Creation to delivery/pick-up/completion timestamp for qualifying delivery sales. Simple: how long a recorded delivery took. Evidence: `analytics_metrics.dart`. Limitation: missing timestamps create gaps.
29. **What does gallons per customer mean?** Suggested: Qualifying gallons divided by distinct qualifying customer IDs in the period. Simple: average volume per active customer. Evidence: analytics metrics. Limitation: not per household.
30. **How are expenses reconciled?** Suggested: Shared ledger totals subtract recorded period expenses from collected money for net. Simple: collected minus entered expenses. Evidence: `ledger_calc.dart`. Limitation: it is not audited accounting profit.
31. **How are peak hours calculated?** Suggested: Order-creation triggers increment Manila-hour counters; charts rank counts. Simple: hours with most recorded orders. Evidence: busy-time function/helper. Limitation: not customer wait time, and old gaps remain gaps.
32. **How does forecasting work?** Suggested: A 3-month WMA favors recent months 50/30/20 and excludes sparse months; backtesting reports MAPE-derived accuracy. Simple: recent history weighs more. Evidence: `forecast.dart`. Limitation: forecast is not a guarantee and needs history.
33. **Why exclude test data?** Suggested: Seed/demo records can distort operational KPIs, so analytics provides a filter. Simple: reports should reflect real operations. Evidence: analytics screen/report. Limitation: classification must be correct.
34. **How many tests passed?** Suggested: The final local report records 201 Flutter, 398 rules, 13 refill and 64 e2e: 676 total, plus zero analyzer issues. Simple: four automated suites passed locally. Evidence: `docs/system-test-report.md`. Limitation: not proof of production deployment or real SMS.
35. **What do rules tests prove?** Suggested: Known authorized and forbidden operations behave as asserted in the emulator. Simple: allowed users pass and forbidden writes fail. Evidence: `functions/test/rules.test.ts`. Limitation: tests are sampled cases, not a formal security proof.
36. **Was load testing performed?** Suggested: No documented production load-test evidence was found. `maxInstances: 3` is configuration, not a benchmark. Simple: function limits do not prove unlimited scale. Evidence: functions global options/report. Limitation: performance needs target-network testing.
37. **Is the current code deployed?** Suggested: Repository evidence cannot verify it; deployment belongs to the owner. Simple: local and live may differ. Evidence: AGENTS/HANDOVER. Limitation: confirm Firebase release/version manually.
38. **How is privacy addressed?** Suggested: Role/ownership rules, masked phone display, secret isolation, no IP logging, and privacy notice reduce exposure. Simple: users see only appropriate data. Evidence: rules, phone helper, legal text. Limitation: a full legal/privacy audit is outside automated tests.
39. **What happens without internet?** Suggested: Reliable live operation requires connectivity and Firestore web persistence is disabled for stability. Simple: reconnect/refresh when offline. Evidence: Firebase settings and HANDOVER. Limitation: this is not offline-first.
40. **What are the strongest future improvements?** Suggested: Wider SMS coverage, verified payments, route tracking, stronger consent auditing, scheduled/browser/accessibility tests and formal production monitoring. Simple: improve integrations and real-world validation. Evidence: current limitations. Limitation: these are proposals, not implemented features.

## 12. Live demonstration guide

### Preparation

1. Confirm whether the deployed site contains the local features; do not assume commit parity.
2. Use prepared customer, cashier/rider/refiller/general staff, admin and super-admin accounts. Never expose credentials on slides.
3. Pre-check inventory, customer verification, eligible gallons, GCash configuration, store hours/closure, capacity, and browser permissions.
4. Use one account per device. A newer login can invalidate an older session. The inactivity policy is configurable; defaults are 30 minutes customer and 15 minutes staff/admin, not 60.
5. Keep a non-sensitive screenshot/video backup and sample order IDs.

### Recommended 12–15 minute sequence

1. **Architecture/roles (1 min):** Show login portals and explain client → Auth/Firestore → Functions.
2. **Admin (2 min):** Dashboard, grouped navigation, Settings URLs, role visibility, prices/hours/closure, quality/FAQ; show Branding only on super admin.
3. **Customer (3 min):** Home, normalized profile/address, select an eligible gallon, submit a refill, then Track.
4. **Refiller/rider/cashier (3 min):** Advance preparation, show QR/inventory, open Delivery/Maps, record payment and delivery.
5. **Customer result (1 min):** Refresh/stream Track, History/receipt, My Gallons and stamps.
6. **Household/rewards (2 min):** Explain invite approval and personal stamps; redeem only if a safe seeded account has stock/stamps.
7. **Management (2 min):** Expenses/Logbook and Analytics captions, delivery-time caveat, peak hours and WMA backtest.
8. **Quality close (1 min):** Cite 676 local tests, no analyzer issues, and honestly state emulator/deployment/SMS/payment limitations.

### Contingencies

- **Network failure:** Stop submitting; use prepared screenshots and explain that live Firestore requires connectivity. Do not repeatedly click checkout.
- **Session mismatch:** Sign in again on the intended device and close the stale session.
- **Camera/location denied:** Search the gallon manually or use text address/Maps link.
- **SMS not received:** Show `smsLog`/dry-run evidence and explain supported-network/provider constraints; use in-app Inbox.
- **No forecast:** Explain the minimum history and sparse-month rule; do not fabricate results.
- **Order already locked/capacity reached:** Use a different seeded gallon/day or demonstrate the validation as a safety feature.
- **Production differs:** State that the local repository is newer/not verified deployed and continue with repository-backed evidence.

## Consistency review and unresolved items

1. `docs/FAQ_SEED.md` does not exist, so it could not be reviewed.
2. Manuscript says Node 20; `AGENTS.md`/functions configuration say Node 22.
3. Manuscript says customer quantity 1–50; UI/rules enforce 1–10 online.
4. Manuscript uses “points”; implementation uses personal stamps and `stampLog`.
5. Manuscript describes 130 rules tests and says Cloud Functions/UI are manual-only; the final report records 398 rules, 13 refill, 64 e2e and 201 Flutter tests.
6. Manuscript uses COD as a separate payment mode; implementation primarily records Cash/GCash, with cash-on-delivery represented by fulfillment/payment state.
7. Manuscript describes a PWA and phone breakpoint below 600; current staff navigation switches at 1024 and repository evidence should not be used to claim installability without manifest/service-worker acceptance.
8. HANDOVER’s older prose for staff sub-role access conflicts with `StaffRole`; this guide follows source code.
9. Default reward stamp costs match the supplied facts, but admin configuration can override them; live values require manual verification.
10. Production deployment version, live indexes/rules/functions, Firebase email templates, provider sender identity/credits, permit content authenticity, real network SMS, browser/device behavior, and current production data quality all require manual verification.
