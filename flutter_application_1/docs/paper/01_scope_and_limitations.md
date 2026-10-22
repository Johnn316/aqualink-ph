# Chapter 3 — Scope, Limitations, and Delimitations

## 3.1 Scope of the Study

AquaLink PH is a web-based information system developed for **Edelycalie Water Refilling Station** to digitalise and centralise the station's core business operations. The system covers the following functional areas:

### Customer-Facing Operations
- Self-service customer registration (gated by a station-provided Team Access Code) and account management via a dedicated Customer Portal
- Online order placement for water refills and new gallon purchases (quantities 1–50 gallons per order)
- Support for three order fulfilment types: **Walk-in**, **Delivery**, and **Pick-up**
- Three payment modes: **Cash**, **GCash** (with reference number), and **Cash on Delivery (COD)**
- Real-time order status tracking from Pending through to Completed or Cancelled
- Gallon ownership tracking — customers can view all 5-gallon containers registered to their account via unique QR codes
- A loyalty points programme with points earned per transaction and redeemable for rewards

### Staff Operations
- A Staff Portal providing a live operations dashboard with key performance indicators (KPIs) and a 7-day sales trend chart
- Order management: accepting, confirming, dispatching, and completing orders with status transitions
- Delivery workflow management with driver dispatch and collection tracking
- Inventory management: tracking stock levels for gallon containers, supplies, and materials; reorder threshold alerts
- Customer profile management: viewing and blocking or unblocking accounts
- QR code scanning and gallon registration (print A4 label sheets with 12 labels per sheet)
- In-app messaging between staff and customers
- Manual SMS notifications to customers for order updates

### Admin Operations
All staff capabilities plus:
- Revenue and volume analytics with a Weighted Moving Average (WMA) revenue forecast and backtest accuracy display
- Expense tracking by category (Supplies, Utilities, Maintenance, Labor, Rent, Other)
- Historical sales logbook for entering offline/pre-system order records
- SMS system configuration (enable/disable, sender ID, message templates, tracking link toggle)
- Staff account management (add, deactivate staff)
- Customer password reset via server-generated temporary passwords with identity verification workflow and full audit logging

### System-Level Operations
- Automated SMS notifications on order status changes via UniSMS (Cloud Functions, `asia-southeast1`)
- Rate-limited SMS delivery: at most 5 messages per phone number per day, 2 per order, 30 manual sends per staff per day
- Atomic reward redemption: points deduction and order creation in a single Firestore transaction (server-side only)
- One-account-per-phone enforcement via a `phoneIndex` collection
- Receipt and QR label printing using the browser print API

### Technology Scope
- **Platform:** Flutter Web, compiled to static HTML/CSS/JS and hosted on Firebase Hosting
- **Database:** Cloud Firestore (NoSQL document database)
- **Authentication:** Firebase Authentication (email/password)
- **Cloud Functions:** Node.js 20 (Gen 2), deployed to `asia-southeast1` (Singapore)
- **SMS Provider:** UniSMS (unismsapi.com)
- **Secret Management:** Firebase Secret Manager (API key never in client bundle)

---

## 3.2 Limitations

The following are constraints inherent to the current implementation that may affect the system's completeness or coverage:

### SMS Coverage
SMS notifications are delivered via the UniSMS API using the **Unisoft** default Sender ID, which supports **Globe and DITO subscribers only**. Customers using Smart, TNT, or Sun networks will not receive automated or manual SMS notifications. The system detects the subscriber network from the Philippine mobile prefix and skips the send, logging the reason as `network_not_supported`. This limitation can be lifted by registering a custom Sender ID with UniSMS that supports all networks.

### Payment Gateway
No payment gateway integration is implemented. GCash payments are recorded by manually entering the reference number provided by the customer; no real-time payment verification occurs. The system relies on staff to verify GCash receipts before marking an order as Paid.

### Delivery Tracking
There is no real-time geolocation tracking for delivery drivers. Order status ("In Transit", "Delivered") is updated manually by staff through the system. Customers receive SMS notifications at key status changes but cannot view a map or live driver location.

### Analytics Data Requirements
The revenue forecast (WMA algorithm) requires a minimum of **2 qualifying months** of order history. Months with order counts below 50 % of the peak month are treated as sparse and excluded from the forecast calculation. Newly deployed stations or those with thin historical data will see "N/A — needs more history" until sufficient data accumulates.

### Historical Order Import
The system ships with a `assets/historical_orders.json` file for seeding historical sales data. These records are flagged as `isHistorical: true` and are excluded from the operational order workflow (no status transitions, no SMS). They exist solely to provide a baseline for analytics forecasting. Future real-order data will eventually supersede them.

### Single-Station Architecture
The system is designed for a single station (Edelycalie Water Refilling Station). There is no multi-branch or multi-tenant architecture. All Firestore collections are global to the single Firebase project.

### Web-Only Delivery
The system is delivered as a Progressive Web App (PWA) accessible via a web browser. There are no dedicated native iOS or Android applications, though the responsive design (phone breakpoint < 600 px) ensures usability on mobile browsers.

### QR Code Format Lock-in
Gallon QR codes use the proprietary format `AQUALINK:GAL-XXXXXX-01:customerId`. These codes are not interoperable with any third-party scanning system or industry standard.

### Offline Capability
Cloud Firestore's offline persistence is not explicitly configured. Users who lose internet connectivity during a session will see stale data or loading states until connectivity is restored.

---

## 3.3 Delimitations

The following areas are **outside the intended scope** of the system and were deliberately excluded to maintain focus on the station's core operational needs:

| Area | Reason for Exclusion |
|---|---|
| Supplier/procurement management | Inventory is managed by staff at the item level; purchase orders and supplier records are out of scope |
| Payroll and HR management | Labor costs are captured as expense entries; full payroll computation is not required |
| Accounting software integration | The system produces revenue and expense data; export to QuickBooks, Xero, or similar is not in scope |
| Multi-location / franchise management | Single-station deployment only |
| Native iOS / Android app | Flutter Web covers all required user cases; native builds add significant release overhead |
| Third-party logistics (3PL) integration | Delivery is handled directly by station staff |
| Customer-initiated payment proof upload | Customers provide GCash reference numbers; photo upload of receipts is not required |
| Email notification system | All transactional notifications use SMS; email is used only for authentication |
| Product catalogue beyond water products | The system manages water gallons and associated supplies only |
| Advanced CRM features (segmentation, campaigns) | Customer management covers account status and basic loyalty points only |
