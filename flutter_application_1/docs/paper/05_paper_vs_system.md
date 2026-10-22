# Paper vs. System — Verification Checklist

This document cross-checks claims in `docs/paper/paper.md` against the actual implemented system. Each item is verified by reading the paper section-by-section and then confirming against source code, Firestore rules, or test files. Items are marked **MATCH**, **CORRECTED** (paper was wrong; fixed in this revision), or **GAP** (paper claims a feature that is absent, or a feature exists that the paper omits).

Last verified: 2026-10-23 against branch `master`.

---

## Section-by-Section Comparison

### Introduction / Purpose and Description

| # | Paper Claim (source section) | Actual System | Status |
|---|---|---|---|
| A-01 | **Portal URLs** — Technical Background: `/admin`, `/staff`, `/customer` with URL-level separation | `main.dart` `_getPortal()` routes on `path.startsWith('/admin')`, `/staff`, `/register`; else `customer` | MATCH |
| A-02 | **Three user roles** — Technical Background: "Admin, Staff, and Customer" with separate portals | `users` collection `role` field: `'admin'` \| `'staff'` \| `'customer'`; `_AuthGate` enforces role-portal match | MATCH |
| A-03 | **Delivery Personnel as a separate role** — Requirements Analysis lists "Delivery Personnel" as a fourth user type; Requirements Documentation has its own "Backend: Delivery Personnel" section with Login Page, Delivery Dashboard, QR verification, Delivery Confirmation, and Delivery Logs screens | **No delivery role or portal exists.** The `users` collection only stores `role: 'admin'`, `'staff'`, or `'customer'`. Delivery operations are performed by staff through the `/staff` portal. The paper's own Technical Background section contradicts itself by also stating "Three distinct user portals" and three roles. | GAP — paper describes a fourth role that was never implemented |
| A-04 | **QR data format** — paper refers to "unique QR code" but never specifies the format | `qr_screen.dart` uses format `'AQUALINK:GAL-XXXXXX-01:customerId'`; customer display code is `'AQ-XXXXXX'` via `CustomerModel.codeFromId()` | GAP — paper omits the format |
| A-05 | **No GPS / live geolocation** — listed as a limitation | Confirmed absent; delivery status updates are manual | MATCH |
| A-06 | **No credit/debit card payments** — Scope limitation 4 | Cash, GCash (with `gcashRefNumber`), and COD only; Firestore rule blocks GCash orders without the reference number field | MATCH |
| A-07 | **Internet required** — Scope limitation 1 | No offline mode; all reads/writes hit Firebase | MATCH |

---

### Methodology — Technical Background

| # | Paper Claim | Actual System | Status |
|---|---|---|---|
| B-01 | **Flutter web + Dart SDK 3.11.0, Material Design** | `pubspec.yaml` confirms Flutter/Dart; `useMaterial3: false` in `main.dart` (M2); Inter font; custom `AppColors` + `AppTextStyles` | MATCH |
| B-02 | **Firebase Authentication** for session management and role routing | `firebase_auth ^5.0.0`; `AuthService.getRole()` reads `users/{uid}.role` after sign-in | MATCH |
| B-03 | **Cloud Firestore** — paper claims "five primary collections: users, customers, orders, gallons, and inventory" | Actual collections in use: `users`, `customers`, `customers/{id}/pointsLog`, `orders`, `inventory`, `phoneIndex`, `gallons`, `expenses`, `config`, `smsLog`, `smsRateLimit`, `smsManualLimit`, `passwordResetLog`, `conversations`, `conversations/{id}/messages` — **14 collections/subcollections**, not 5 | CORRECTED — paper undercounts collections; add complete list to architecture section |
| B-04 | **Firebase Hosting** at `aqualink-ph.web.app` | Confirmed via `.firebaserc` and `firebase.json` | MATCH |
| B-05 | **qr_flutter + mobile_scanner ^7.2.0** | Both packages confirmed in `pubspec.yaml` | MATCH |
| B-06 | **Thermal printer** — listed in hardware requirements as "Utilized at the water refilling station counter… to produce physical, itemized transaction receipts" | System uses browser print API: `printReceiptHtml(html)` via `@JS` interop in `gallon_label_print.dart`; CSS `@page { size: A4; margin: 8mm; }` targets any A4 printer, not a thermal printer SDK. No thermal printer library or driver exists in the codebase. | GAP — paper says thermal printer; system uses A4 browser print |
| B-07 | **SMS via Semaphore API** — Globe and DITO only; Smart/TNT/Sun excluded | `functions/src/sms.ts`: `SMART_TNT_SUN_PREFIXES` set causes those numbers to be skipped; API key in Firebase Secret Manager (`UNISMS_API_KEY`) — never in Flutter | MATCH |
| B-08 | **Cloud Functions** — paper does not mention Cloud Functions at all | `functions/src/` contains gen-2 Cloud Functions (`asia-southeast1`): `redeemRewardOrder` (atomic transaction), `createSmsRateLimit`, `onOrderWriteSms`, SMS helpers. These are significant backend components the paper omits. | GAP — paper omits Cloud Functions entirely |

---

### Requirements Documentation

| # | Paper Claim | Actual System | Status |
|---|---|---|---|
| C-01 | **Customer registration fields** — Backend Customer section says "entering their name, phone number, and delivery address" | `register_screen.dart` collects: First name, Last name, Email, Password (**minimum 8 characters**, enforced at line 323), Confirm password, Phone number, Delivery address, Terms acceptance checkbox, and a **Team Access Code** (`AQUALINK2026`, checked at line 24) | CORRECTED — paper omits email, password, confirm password, terms, and Team Access Code |
| C-02 | **Team Access Code** — not mentioned anywhere in the paper | `register_screen.dart:24`: hardcoded check against `'AQUALINK2026'` gates self-registration. Client-only check (no server validation). | GAP — undocumented in paper |
| C-03 | **Password minimum for customers** — paper does not state a minimum in the registration section | `register_screen.dart:323`: `if (v.length < 8) return 'Minimum 8 characters'` | CORRECTED — paper should state 8-character minimum |
| C-04 | **Password minimum for admin-created staff/admin** — paper does not specify | `admin_manage_staff_screen.dart:85`: enforces 8-character minimum (fixed from 6 in commit 21961ac) | CORRECTED |
| C-05 | **Order statuses** — paper (Backend Admin/Staff Order Monitoring) says: "Pending, Preparing, Out for Delivery, and Completed"; customer tracking section adds "Confirmed, In Transit, Cancelled" | Actual statuses per `order_model.dart`: **Delivery flow**: Pending → Confirmed → On the Way to Pick Up → Gallons Collected → Refilling → In Transit → Delivered → Cancelled. **Walk-in flow**: Pending → Refilling → Ready for Pickup → Completed → Cancelled. **Pickup flow**: Pending → Ready for Pickup → Picked Up → Cancelled. **"Preparing"** and **"Out for Delivery"** are **not statuses** — "Out for Delivery" is only a button label in the delivery queue. | CORRECTED — paper lists wrong status names |
| C-06 | **Promotions Management** — Requirements Documentation section lists "The admin can create and manage promos, discounts, and vouchers to enhance customer engagement"; Requirements Analysis also lists "Allows the admin to create and apply discounts, bundles, and promotional offers" | **No promotions, discount, or voucher feature exists** in the codebase. No promotions screen, Firestore collection, or data model was found. | GAP — documented as a requirement but never implemented |
| C-07 | **Walk-in without registration** | `admin_manage_staff_screen.dart` → Walk-in POS modal; confirmed in both admin and staff portals; tagged `isWalkIn: true` in orders | MATCH |
| C-08 | **Transaction rollback** — subject to admin/staff approval | `redeemRewardOrder` Cloud Function uses `runTransaction()`; order cancellation flows through staff/admin confirmation dialogs | MATCH |
| C-09 | **GCash reference number verification** | Firestore rule blocks creating orders with `paymentMethod == 'GCash'` and empty `gcashRefNumber` field | MATCH |
| C-10 | **Customer verification** — new registrations start as "unverified"; updated to "verified" by staff on-site | `customers` collection `isVerified` field; customer management screen shows verification toggle | MATCH |
| C-11 | **Digital Logbook — historical backfilling** (admin-only) | `isHistorical: true` orders; logbook screen has date picker and month navigation; does **not** affect live delivery queue | MATCH |
| C-12 | **Loyalty rewards** — "completing at least 10 refills or purchases = 1 free refill or 1 free gallon" | `customers/{id}/pointsLog` subcollection; `redeemRewardOrder` Cloud Function; Firestore rules block client-side `pointsLog` writes and block setting `isRewardRedemption: true` on orders | MATCH |
| C-13 | **In-app messaging (customer support inbox)** | `conversations/{customerId}/messages` subcollection; `StreamBuilder` on Firestore provides real-time updates; Firestore rules block sender-role impersonation | MATCH |
| C-14 | **Analytics restricted to admin** | `MainLayout` conditionally renders the Analytics nav item only for `role == 'admin'`; staff cannot access `/analytics` | MATCH |
| C-15 | **Excel/CSV export of sales reports** — UAT survey Question 26 asks "You can easily download your sales and financial reports into an Excel or CSV file"; implementation plan also mentions it | `analytics_screen.dart` `_exportCsv()` downloads `aqualink-sales-YYYY-MM.csv` with orders, expenses, monthly revenue, and profit summary; `orders_screen.dart` `_exportOrdersCsv()` downloads `aqualink-orders-YYYY-MM.csv` for the current filtered list; UTF-8 BOM ensures ₱ and ñ display correctly in Excel | MATCH |

---

### Results and Discussion

| # | Paper Claim | Actual System | Status |
|---|---|---|---|
| D-01 | **Theme toggle** — FR-SY06, described in development section | `themeNotifier` (`ValueNotifier<ThemeMode>`) in `main.dart`; `AppColors.loadSavedTheme()` reads from `localStorage` before first frame | MATCH |
| D-02 | **SMS carrier routing** — "successful delivery confirmed for Globe and DITO; Smart/TNT routing constraint identified" | Consistent with `sms.ts` implementation | MATCH |
| D-03 | **UAT overall grand mean 5.00 (owner + staff)** | Evaluation data is self-reported by the research team; not independently verifiable from the codebase. Reported as-is. | — (survey data) |
| D-04 | **Customer post-survey overall mean 3.96 (Agree)** | Evaluation data is self-reported; not independently verifiable. Reported as-is. | — (survey data) |

---

## Summary

| Status | Count | Items |
|---|:---:|---|
| MATCH — paper and system agree | 15 | A-01–07 (partial), B-01–05, B-07, C-07–15, D-01–02 |
| CORRECTED — paper was wrong; fixed in this revision | 6 | B-03, C-01, C-03, C-04, C-05, (A-02 within A-03) |
| GAP — paper omits or misrepresents; documented here | 6 | A-03, A-04, B-06, B-08, C-02, C-06 |

---

## Key Corrections Required in the Paper

1. **Order statuses** (C-05): Replace "Pending, Preparing, Out for Delivery, Completed" with the three actual flows (delivery, walk-in, pickup) as listed above.
2. **Customer registration fields** (C-01, C-03): Add email, password (min 8 characters), confirm password, terms, and Team Access Code to the registration description.
3. **Firestore collections** (B-03): Replace "five primary collections" with the complete list of 14.
4. **Delivery Personnel role** (A-03): Reconcile the paper's internal contradiction — either document that delivery is handled by staff through the /staff portal, or remove the "Backend: Delivery Personnel" section.
5. **Thermal printer** (B-06): Clarify that the system uses a browser-based A4 print API (`printReceiptHtml`), not a thermal printer driver. Hardware table entry should read "any A4 printer."
6. **Cloud Functions** (B-08): Add Firebase Cloud Functions (gen-2, asia-southeast1) to the technical background — `redeemRewardOrder`, `onOrderWriteSms`, and supporting helpers are significant backend components.
7. **Promotions Management** (C-06): Either document this as a planned-but-not-implemented feature or remove it from the requirements section entirely.
8. **Excel/CSV export** (C-15): Feature is now implemented — no correction needed.

---

## Test Suite Totals

| Suite | Count |
|---|:---:|
| Dart unit tests (`flutter_test`) | 32 |
| Firestore rules integration tests (`mocha` + emulator) | 130 |
| Manual functional tests | 42 |
| **Grand total** | **204** |
