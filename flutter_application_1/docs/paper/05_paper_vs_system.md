# Paper vs. System — Verification Checklist

This document cross-checks claims in the capstone paper against the actual implemented system. Each item is verified by reading the source code, test files, or Firestore rules directly. Items are marked **MATCH**, **CORRECTED** (fixed in this revision), or **GAP** (documented as a limitation or delimitation).

Last verified: 2026-10-23 against branch `master`.

---

## Checklist

| # | Item | Paper Claim | Actual System | Status |
|---|---|---|---|---|
| a | **Delivery personnel role** | No separate delivery role described | No separate `delivery` role exists; all delivery operations are performed by `staff` role users | MATCH |
| b | **Promotions / discounts** | Not mentioned in scope | No promotions or discount system is implemented | MATCH (out of scope) |
| c | **Transaction rollback** | Reward redemption uses atomic Firestore transaction (FR-SY04) | `redeemRewardOrder` Cloud Function uses `runTransaction()` to atomically deduct points and create the reward order; client-side `deductInventoryAndAddOrder` uses `writeBatch()` for inventory+order atomicity | MATCH |
| d | **GPS / live delivery tracking** | Listed as limitation (no real-time geolocation) | Confirmed absent; status updates are manual | MATCH |
| e | **Thermal printer support** | Not mentioned; hardware table lists "any A4 printer" | No thermal printer support; receipt and QR labels use browser print API (`printReceiptHtml`) with CSS `@page { size: A4 }` | MATCH |
| f | **Loyalty rules** | Points earned per transaction; redeemable via CF (FR-C10) | Points earned/redeemed via `redeemRewardOrder` CF; `pointsLog` subcollection tracks each event; Firestore rules block client-side `pointsLog` writes and block setting `isRewardRedemption: true` on orders | MATCH |
| g | **Portal URLs** | Table lists `/` (customer), `/staff`, `/admin`, `/register` | Confirmed in `main.dart` `_getPortal()`: `path.startsWith('/admin')`, `/staff`, `/register`, else `customer` | MATCH |
| h | **Registration fields** | Paper previously listed "minimum 6 characters" for password | Customer registration requires: First name, Last name, Email, Password (**minimum 8 characters** — enforced in `register_screen.dart:323`), Confirm password, Phone number, Delivery address, Terms acceptance, and a Team Access Code (`AQUALINK2026` gate in `register_screen.dart:24`). Staff account creation (admin) uses Firebase Auth minimum of 6 characters. | CORRECTED |
| i | **Payment methods** | Cash, GCash (with reference number), COD listed | Customer order screen supports Cash, GCash (requires `gcashRefNumber` field; Firestore rule blocks GCash orders without it), and COD. Walk-in POS orders placed by staff support same payment methods | MATCH |
| j | **Sales reports / analytics export** | Analytics screen described; no export mentioned | No CSV/PDF export of sales data is implemented; analytics are view-only on screen | MATCH (out of scope) |
| k | **Staff analytics access** | Permissions matrix shows Analytics / Forecast = Admin only | Confirmed: `MainLayout` (staff/admin shell) conditionally renders the Analytics nav item only for `role == 'admin'` | MATCH |
| l | **Gallon location tracking** | QR gallon tracking shows gallons assigned to customer account | `gallons` collection stores `customerId` and gallon metadata; no physical GPS location; "tracking" means knowing which customer holds a gallon, not geographic location | MATCH (clarification) |
| m | **Firestore collections** | Not explicitly listed in paper | Collections in use: `users`, `customers`, `customers/{id}/pointsLog`, `orders`, `inventory`, `phoneIndex`, `gallons`, `expenses`, `config`, `smsLog`, `smsRateLimit`, `smsManualLimit`, `passwordResetLog`, `conversations`, `conversations/{id}/messages` | GAP (add to architecture section if needed) |
| n | **SMS provider** | UniSMS (unismsapi.com); Unisoft Sender ID; Globe and DITO only | Confirmed in `functions/src/sms.ts`; `SMART_TNT_SUN_PREFIXES` set skips Smart/TNT/Sun numbers; API key in Firebase Secret Manager (`UNISMS_API_KEY`) | MATCH |
| o | **Load testing** | Not performed; NFR-17 defers to Firebase default quotas | No load testing was conducted; system relies on Firebase's scalability guarantees. A single-station deployment is not expected to approach Firebase quota limits under normal operations. | GAP (acknowledged limitation) |
| p | **Walk-in / offline records** | Paper previously described Logbook as "audit trail of system events" | Logbook is for manually entering **historical offline sales records** (`isHistorical: true` orders). It has a date picker, customer fields, order type/category/payment fields, and month-navigation. It is NOT an event audit trail. | CORRECTED |
| q | **Inbox / messaging real-time** | FR-S14, FR-C11 describe in-app messaging | `conversations/{customerId}/messages` subcollection; Flutter `StreamBuilder` on Firestore snapshots gives real-time updates; Firestore rules block senderRole impersonation (customer cannot claim `senderRole: 'staff'`) | MATCH |
| r | **Theme toggle** | FR-SY06 states theme is restored on page load | `themeNotifier` (`ValueNotifier<ThemeMode>`) in `main.dart`; `AppColors.loadSavedTheme()` reads from `localStorage` before first frame; toggle available from the user avatar menu in each portal's AppBar | MATCH |

---

## Summary

| Status | Count |
|---|:---:|
| MATCH — paper and system agree | 13 |
| CORRECTED — paper was wrong; fixed in this revision | 3 (items h, o partially, p) |
| GAP — feature absent or out of scope; documented | 2 (items o, m) |

Items h and p required corrections to `02_requirements_documentation.md`, `03_test_cases_qa.md`, and `04_user_guide.md` as documented in `00_discrepancies.md` (D-06 and related fixes).

---

## Test Suite Totals (corrected)

| Suite | Count |
|---|:---:|
| Dart unit tests (`flutter_test`) | 32 |
| Firestore rules integration tests (`mocha` + emulator) | 130 |
| Manual functional tests | 42 |
| **Grand total** | **204** |
