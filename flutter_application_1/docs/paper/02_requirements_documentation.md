# Chapter 3 — Requirements Documentation

## 3.4 Permissions Matrix

The table below summarises which roles can perform each operation. **Admin** inherits all Staff permissions. **Customer** is restricted to their own data only.

| Operation | Customer | Staff | Admin |
|---|:---:|:---:|:---:|
| Register account | ✓ | — | — |
| Login / logout | ✓ | ✓ | ✓ |
| Place order | ✓ | ✓ | ✓ |
| Cancel own Pending order | ✓ | — | — |
| Cancel any order | — | ✓ | ✓ |
| View own order history | ✓ | — | — |
| View all orders | — | ✓ | ✓ |
| Confirm / dispatch / complete order | — | ✓ | ✓ |
| View own gallons | ✓ | — | — |
| Register / manage gallons (QR) | — | ✓ | ✓ |
| Print QR labels | — | ✓ | ✓ |
| View inventory | — | ✓ | ✓ |
| Update inventory levels | — | ✓ | ✓ |
| View customers list | — | ✓ | ✓ |
| Block / unblock customer | — | ✓ | ✓ |
| Delete customer | — | — | ✓ |
| View loyalty points (own) | ✓ | — | — |
| Redeem rewards | ✓ | — | — |
| Send message to staff | ✓ | — | — |
| Send message to customer | — | ✓ | ✓ |
| Send manual SMS notification | — | ✓ | ✓ |
| View SMS log | — | ✓ | ✓ |
| Configure SMS settings | — | — | ✓ |
| View Dashboard KPIs | — | ✓ | ✓ |
| View Analytics / Forecast | — | — | ✓ |
| Manage expenses | — | — | ✓ |
| View logbook | — | — | ✓ |
| Add / deactivate staff accounts | — | — | ✓ |
| Set temporary customer password | — | — | ✓ |
| Update own profile | ✓ | — | — |
| Force password change (on next login) | — | — | ✓ (sets flag via CF) |

---

## 3.5 Functional Requirements

### Customer Portal (FR-C)

| ID | Requirement |
|---|---|
| FR-C01 | The system shall allow an unauthenticated user to register a new customer account by providing first name, last name, email address, password, phone number, delivery address, and accepting the Terms and Conditions. |
| FR-C02 | The system shall authenticate a customer using email and password via Firebase Authentication and redirect them to the Customer Portal upon success. |
| FR-C03 | The system shall allow a logged-in customer to place an order for water, specifying: order category (New Gallon or Refill), quantity (1–50), order type (Walk-in, Delivery, Pick-up), and payment method (Cash, GCash, COD). |
| FR-C04 | The system shall require a GCash reference number when the selected payment method is GCash. |
| FR-C05 | The system shall allow a customer to cancel an order that is in Pending status, with a cancellation reason. |
| FR-C06 | The system shall display a customer's full order history, sorted by most recent, with order status, amount, and order type. |
| FR-C07 | The system shall display the current status of each active order on the Track screen, showing the status timeline (Pending → Confirmed → In Transit / Ready for Pickup → Delivered / Picked Up → Completed). |
| FR-C08 | The system shall display a list of all 5-gallon containers assigned to the customer's account, with the gallon code, QR code, condition, fill count, and current status. |
| FR-C09 | The system shall display the customer's current loyalty point balance and a log of points earned and redeemed. |
| FR-C10 | The system shall allow a verified customer to redeem loyalty points for rewards by calling a Cloud Function that atomically deducts points and creates a reward order. |
| FR-C11 | The system shall allow a customer to send and receive messages with station staff via the Messages screen. |
| FR-C12 | The system shall allow a customer to update their name, phone number, and delivery address on the My Profile screen. |
| FR-C13 | The system shall intercept the Customer Portal and redirect to the Force Password Change screen if the customer's `mustChangePassword` flag is `true`, preventing access to any other screen until the password is changed. |

### Staff Portal (FR-S)

| ID | Requirement |
|---|---|
| FR-S01 | The system shall display a Dashboard with four KPI cards (Today's Orders with gallons-sold sub-label, Revenue Today with unpaid-amount sub-label, Needs Action showing Pending order count, Out for Delivery showing In-Transit delivery count), a low-stock banner when any inventory item is at or below its reorder level, a Weekly Gallons Sold bar chart, and a recent-orders list sized to fill the viewport. |
| FR-S02 | The system shall display a live-updating orders list, filterable by status, with an order detail dialog showing full order information, status timeline, and action buttons appropriate to the current status. |
| FR-S03 | The system shall allow staff to advance an order through its status lifecycle: Pending → Confirmed → (In Transit | Ready for Pickup) → (Delivered | Picked Up) → Completed. |
| FR-S04 | The system shall allow staff to cancel an order at any pre-completion status, recording the cancellation reason, cancelled-by name, and timestamp. |
| FR-S05 | The system shall display all registered gallon containers with their QR codes, customer assignment, fill count, condition, and status. |
| FR-S06 | The system shall allow staff to register a new gallon container by scanning or entering a gallon code, assigning it to a customer, and saving the QR data (`AQUALINK:GAL-XXXXXX-01:customerId`). |
| FR-S07 | The system shall allow staff to print a sheet of QR labels (A4, 3 × 4 grid, ~5 × 5 cm per label) for one or multiple gallons. |
| FR-S08 | The system shall display inventory items with their total, available, in-use, damaged counts, and a status badge (OK / Low / Out) based on comparison to the reorder level. |
| FR-S09 | The system shall allow staff to update inventory item quantities (adjust total, available, in-use, damaged) and set reorder thresholds. |
| FR-S10 | The system shall display a customer list with search and filter capabilities, showing name, contact, account type, verified status, and blocked status. |
| FR-S11 | The system shall allow staff to block or unblock a customer account, preventing blocked customers from placing new orders. |
| FR-S12 | The system shall allow staff to send a manual SMS notification to a customer for their current order status, subject to a 30-message-per-staff-per-day limit. |
| FR-S13 | The system shall display an SMS log showing all sent/failed SMS messages with order ID, phone number, content, trigger type (auto/manual), and outcome. |
| FR-S14 | The system shall allow staff to send and receive in-app messages with customers. |

### Admin Portal (FR-A)

| ID | Requirement |
|---|---|
| FR-A01 | The system shall display an Analytics screen showing monthly revenue, order volume, expense breakdown by category, net profit, and a WMA-based revenue forecast for the upcoming month with confidence range and backtest accuracy percentage. |
| FR-A02 | The system shall allow admin to add, edit, and delete expense entries with fields: amount, category, description, and date. |
| FR-A03 | The system shall provide a Logbook screen that allows admin to manually enter historical offline sales records (customer name, contact, address, date, quantity, amount, order type, category, payment method, payment status, notes) and view those records paginated by month with month-navigation controls. All logbook entries are stored as `isHistorical: true` orders and are excluded from the operational order workflow. |
| FR-A04 | The system shall allow admin to configure SMS settings: enable/disable SMS, set a custom Sender ID, edit message templates per status type, toggle tracking link inclusion, and set the station website URL. |
| FR-A05 | The system shall allow admin to create new staff or admin accounts by providing first name, last name, email, password (minimum 6 characters), and contact number, selecting either the `staff` or `admin` role. Account creation uses a secondary Firebase App instance so the creating admin remains signed in on the primary session. |
| FR-A06 | The system shall allow admin to deactivate (soft-delete) a staff account, preventing login while retaining their historical records. |
| FR-A07 | The system shall allow admin to initiate a temporary password reset for a customer account: recording identity verification checks (phone, address, order history), calling the `setTemporaryPassword` Cloud Function, and displaying the generated temporary password for verbal communication to the customer. |
| FR-A08 | The system shall display a Password Resets log showing all reset events with target customer name, resetting admin, timestamp, and verification checks performed. |

### System Requirements (FR-SY)

| ID | Requirement |
|---|---|
| FR-SY01 | The system shall automatically trigger an SMS notification via Cloud Function when an order's status field changes to: "On the Way to Pick Up", "In Transit", "Ready for Pickup", or "Delivered", using category-aware template selection. |
| FR-SY02 | The system shall enforce the following SMS rate limits: (a) at most 5 SMS per phone number per calendar day; (b) at most 2 SMS per order (auto + manual combined); (c) at most 30 manual sends per staff member per day. |
| FR-SY03 | The system shall enforce one-account-per-phone via a `phoneIndex` Firestore collection; a registration attempt using an already-indexed phone number shall fail with a user-friendly error. |
| FR-SY04 | The system shall create reward orders exclusively server-side (Cloud Function), performing the points deduction and order creation atomically in a Firestore transaction. The Firestore rules shall reject any client-submitted order with `isRewardRedemption: true` or `paymentStatus: 'Paid'`. |
| FR-SY05 | The system shall allow printing of order receipts and QR label sheets via the browser print API using the `printReceiptHtml()` JavaScript function declared in `web/index.html`. |
| FR-SY06 | The system shall restore the previously saved light/dark theme on every page load before the first frame renders. |

**Total Functional Requirements: 13 (Customer) + 14 (Staff) + 8 (Admin) + 6 (System) = 41**

---

## 3.6 Non-Functional Requirements

| ID | Category | Requirement |
|---|---|---|
| NFR-01 | Usability | The system shall support three responsive breakpoints: phone (< 600 px), tablet (600–1024 px), and desktop (> 1024 px). Phone layouts shall replace data tables with expandable cards with a minimum tap target of 44 px. |
| NFR-02 | Usability | No UI text element shall render below 12 px font size. Labels on stat cards shall never be ellipsized. |
| NFR-03 | Performance | Critical asset files (`index.html`, `main.dart.js`, `flutter_bootstrap.js`, `flutter_service_worker.js`) shall be served with `Cache-Control: no-cache` to ensure users always receive the latest build on deploy. |
| NFR-04 | Security | The application shall include the following HTTP security headers: `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Strict-Transport-Security: max-age=31536000`, `Referrer-Policy: strict-origin-when-cross-origin`, `Content-Security-Policy-Report-Only`, and `Permissions-Policy: camera=self`. |
| NFR-05 | Security | All data access permissions shall be enforced by Firestore Security Rules on the server. Client-side role checks are supplementary only. |
| NFR-06 | Security | The UniSMS API key shall never appear in the Flutter client bundle. It shall be stored exclusively in Firebase Secret Manager and accessed only by Cloud Functions at runtime. |
| NFR-07 | Security | Temporary passwords generated by Cloud Functions shall not be stored in Firestore, logs, or returned in Cloud Function logs. The password is returned only in the callable response to the requesting admin's session. |
| NFR-08 | Security | Customer self-registration shall write `role: 'customer'` unconditionally; the Firestore rule rejects any self-registration with a different role. Role elevation to `admin` or `staff` requires an existing admin. |
| NFR-09 | Reliability | Cloud Functions shall be deployed to `asia-southeast1` (Singapore) to minimise latency for Philippine users. |
| NFR-10 | Reliability | The SMS sending pipeline shall be idempotent for automatic triggers: a `smsSent` map on each order document prevents duplicate sends for the same status transition. |
| NFR-11 | Compliance | SMS messages shall not exceed 154 GSM-7 characters (one SMS credit), verified for worst-case name length (15 chars) plus amount suffix. |
| NFR-12 | Compliance | Links in SMS messages shall only be enabled when a registered Sender ID is configured. The default `Unisoft` Sender ID shall force the no-link reminder text. |
| NFR-13 | Maintainability | `flutter analyze` shall produce zero errors or warnings after every code change. |
| NFR-14 | Maintainability | The string `'5-Gallon Container'` shall remain unchanged across all code, as it is used as the primary inventory item key. |
| NFR-15 | Interoperability | The QR data format shall be `AQUALINK:GAL-XXXXXX-01:customerId`. Customer display codes shall be generated by `CustomerModel.codeFromId()` using a deterministic FNV-1a 32-bit hash → 6-digit base-36 → `AQ-XXXXXX` format. |
| NFR-16 | Accessibility | All interactive elements shall meet WCAG AA colour contrast (4.5:1) in both light and dark themes. No enabled button shall appear visually disabled. |
| NFR-17 | Scalability | The Firebase project shall be hosted under `aqualink-ph` with Firestore, Auth, Hosting, and Cloud Functions services. The system shall support concurrent users up to Firebase's default quotas. |

**Total Non-Functional Requirements: 17**

---

## 3.7 Hardware Requirements

| Component | Minimum | Recommended |
|---|---|---|
| **Staff / Admin device** | Tablet with keyboard or desktop PC | Desktop PC, 1920 × 1080 display or higher |
| **Customer device** | Smartphone with web browser (Android 8+ or iOS 13+) | Any device with a modern browser |
| **QR scanning (staff)** | Device with camera accessible by browser (`getUserMedia`) | Tablet or phone used alongside the desktop station |
| **Printer (QR labels)** | Any A4 printer connected to the staff computer | A4 inkjet or laser printer |
| **Internet connection** | Stable broadband or mobile data (≥ 5 Mbps) | Fibre broadband ≥ 25 Mbps |

No server hardware is required by the station; all backend infrastructure is managed by Google Firebase (cloud-hosted).

---

## 3.8 Software Requirements

| Component | Requirement |
|---|---|
| **Web browser (client)** | Google Chrome 100+, Mozilla Firefox 100+, Apple Safari 15+, or Microsoft Edge 100+ (WebAssembly + WebGL support required for Flutter Web) |
| **Operating system** | Any OS supporting the above browsers (Windows 10+, macOS 11+, Android 8+, iOS 13+) |
| **Firebase services** | Firebase Authentication, Cloud Firestore, Firebase Hosting, Cloud Functions (Gen 2, Node.js 20) |
| **Flutter SDK** | Flutter ^3.11.0, Dart SDK ^3.11.0 (build-time only; not required on end-user devices) |
| **Cloud Function runtime** | Node.js 20, TypeScript compiled via `tsc`, `axios` HTTP client |
| **SMS provider** | UniSMS account with a valid API key stored in Firebase Secret Manager |
| **Domain / Hosting** | Firebase Hosting project `aqualink-ph`; custom domain optional |

---

## 3.9 System Architecture

```
┌─────────────────────────────────────────────────────────────────────┐
│                        Client (Web Browser)                         │
│                                                                     │
│  ┌──────────────┐  ┌──────────────────┐  ┌──────────────────────┐  │
│  │ Admin Portal │  │   Staff Portal   │  │  Customer Portal     │  │
│  │  /admin      │  │   /staff         │  │  / (root)            │  │
│  └──────┬───────┘  └────────┬─────────┘  └──────────┬───────────┘  │
│         └──────────────────┼────────────────────────┘              │
│                    Flutter Web SPA (_AuthGate routing)              │
└────────────────────────────┼────────────────────────────────────────┘
                             │  HTTPS
┌────────────────────────────▼────────────────────────────────────────┐
│                       Google Firebase                               │
│                                                                     │
│  ┌──────────────────┐   ┌──────────────────┐  ┌──────────────────┐ │
│  │  Firebase Auth   │   │  Cloud Firestore  │  │ Firebase Hosting │ │
│  │  email+password  │   │  Collections:     │  │ aqualink-ph      │ │
│  │  role in users/  │   │  users            │  │ SPA rewrite      │ │
│  └──────────────────┘   │  customers        │  │ Security headers │ │
│                         │  orders           │  └──────────────────┘ │
│  ┌──────────────────┐   │  gallons          │                       │
│  │  Cloud Functions │   │  inventory        │  ┌──────────────────┐ │
│  │  (Gen 2, Node 20 │   │  expenses         │  │  Secret Manager  │ │
│  │  asia-southeast1)│   │  conversations    │  │  UniSMS API key  │ │
│  │                  │   │  smsLog           │  └──────────────────┘ │
│  │  onOrderStatus   │   │  smsRateLimit     │                       │
│  │  Write (trigger) │   │  smsManualLimit   │                       │
│  │  notifyCustomer  │   │  passwordResetLog │                       │
│  │  Sms (callable)  │   │  phoneIndex       │                       │
│  │  setTemporary    │   │  config           │                       │
│  │  Password        │   └──────────────────┘                       │
│  │  redeemReward    │                                               │
│  │  Order           │                                               │
│  └────────┬─────────┘                                               │
└───────────┼─────────────────────────────────────────────────────────┘
            │  HTTPS POST
┌───────────▼──────────────────┐
│   UniSMS API                 │
│   unismsapi.com/api/sms      │
│   (Globe / DITO networks)    │
└──────────────────────────────┘
```

### Data Flow — Order Status → SMS

1. Staff updates order status in the Flutter app → Firestore write to `orders/{orderId}`
2. `onOrderStatusWrite` Cloud Function triggers (Firestore trigger)
3. Function reads `config/sms` for enabled flag and templates
4. Function checks idempotency (`smsSent` map), per-phone rate limit, per-order cap
5. Function calls UniSMS REST API with the constructed message
6. Function writes an audit entry to `smsLog` and increments counters
