# Chapter 4 — Test Cases and QA

## 4.1 Testing Approach

AquaLink PH uses a three-tier testing strategy:

1. **Automated unit tests** (Dart `flutter_test`) for algorithmic business logic in the analytics forecast module.
2. **Automated integration tests** (Node.js `mocha` + `@firebase/rules-unit-testing`) for Firestore Security Rules, executed against the Firebase Local Emulator Suite.
3. **Manual functional testing** executed against the live Firebase-backed development environment for all UI flows, role-based access control, Cloud Function behaviour, and cross-portal interactions.

Static analysis is enforced on every code change via `flutter analyze`; the build is not considered complete until zero errors or warnings are reported.

---

## 4.2 Automated Test Suites

### 4.2.1 Analytics Forecast Unit Tests

**File:** `test/analytics_forecast_test.dart`  
**Module under test:** `lib/core/analytics/forecast.dart`  
**Runner:** `flutter test test/analytics_forecast_test.dart`  
**Total test cases:** 32

### filterSparseMonths — 6 tests

| # | Test Name | Input | Expected |
|---|---|---|---|
| AT-01 | Zeros months below 50 % of peak count | peak=1000; Aug count=300 (<500 threshold) | Aug revenue → 0.0; Oct/Nov unchanged |
| AT-02 | Keeps all months when none are sparse | Two months both ≥ 500 | All revenues unchanged |
| AT-03 | Peak-based threshold immune to dilution | 2 full months (1000/900) + 4 pilot months (50/60/45/40) | Full months kept; pilot months zeroed |
| AT-04 | Empty countMap returns copy of revenueMap | revenueMap={Oct:40000}, countMap={} | Returns {Oct:40000} unchanged |
| AT-05 | Custom fraction parameter works | fraction=0.8; peak=1000; Nov count=850 (≥800) | Nov revenue kept |
| AT-06 | Does not mutate original revenueMap | Original map has Aug=5000 | Original map Aug still 5000 after call |

### forecastYm — 2 tests

| # | Test Name | Input | Expected |
|---|---|---|---|
| AT-07 | Pads single-digit month | (2025, 3) | '2025-03' |
| AT-08 | Double-digit month unchanged | (2025, 11) | '2025-11' |

### collectPriorMonths — 5 tests

| # | Test Name | Input | Expected |
|---|---|---|---|
| AT-09 | Returns up to 3 non-zero months in recency order | Map with Oct=1000, Sep=800, Aug=600, Jul=400; ref Nov | [1000, 800, 600] |
| AT-10 | Skips zero/missing months | Map with Oct=1000, Aug=600 (Sep absent), Jul=400; ref Nov | [1000, 600, 400] |
| AT-11 | Handles year boundary (January reference) | Map with Dec-2024=500, Nov-2024=400; ref Jan-2025 | [500, 400] |
| AT-12 | Returns fewer than maxN when not enough history | Map with Oct=1000 only; ref Nov | [1000] |
| AT-13 | Returns empty list when no history | Empty map; ref Nov | [] |

### wma (Weighted Moving Average) — 4 tests

| # | Test Name | Input | Expected |
|---|---|---|---|
| AT-14 | 3 months: weights 0.5/0.3/0.2 | [10000, 8000, 6000] | 8600 ± 0.01 |
| AT-15 | 2 months: renormalised weights | [10000, 8000] | 9250 ± 0.01 |
| AT-16 | Fewer than 2 months → 0 | [10000] or [] | 0.0 |
| AT-17 | Identical values return that value | [5000, 5000, 5000] | 5000 ± 0.01 |

### ForecastEngine.forecast — 8 tests

| # | Test Name | Input | Expected |
|---|---|---|---|
| AT-18 | Normal 3-month history returns WMA value | Oct=10000, Sep=8000, Aug=6000; now=Nov-2025 | hasData=true; value≈8600 |
| AT-19 | Only 1 qualifying month → hasData false | Oct=10000; now=Nov-2025 | hasData=false; value=0.0 |
| AT-20 | Empty map → hasData false | {} | hasData=false |
| AT-21 | Exactly 2 qualifying months → hasData true | Oct=10000, Sep=8000 | hasData=true; value≈9250 |
| AT-22 | Skips gap months, uses qualifying ones | Oct=10000, Aug=8000, Jul=6000 (Sep absent) | value≈8600 |
| AT-23 | No arbitrary growth multiplier applied | Oct=Sep=Aug=10000 (equal values) | value≈10000 (no 1.1× bump) |
| AT-24 | rangeLow clamped to 0 | 10 months all value=100 | rangeLow ≥ 0.0 |
| AT-25 | Accuracy caption reflects backtest months | 4 months of data | backtestMonths > 0; caption contains 'backtest accuracy' |

### ForecastEngine.backtestPoints — 4 tests

| # | Test Name | Input | Expected |
|---|---|---|---|
| AT-26 | Returns chronological list skipping unforecastable months | Jul/Aug/Sep/Oct=6000/8000/10000/9000; now=Nov | 2 points: Sep (forecast≈7250, actual=10000), Oct (forecast≈8600, actual=9000) |
| AT-27 | Empty map returns empty list | {} | [] |
| AT-28 | Respects maxMonths cap | 20 months of data; maxMonths=4 | length ≤ 4 |
| AT-29 | Current incomplete month excluded | Nov=99999 (current); data for Oct/Sep/Aug | No point with label 'Nov' |

### MAPE Accuracy Computation — 3 tests

| # | Test Name | Input | Expected |
|---|---|---|---|
| AT-30 | Perfect forecast → 100 % accuracy | 4 months of identical values (5000) | accuracyPct ≈ 100.0 |
| AT-31 | accuracyPct never below 0 | 3 months at 1.0, then Oct=100000 (outlier) | accuracyPct ≥ 0.0 |
| AT-32 | avgAbsError is mean absolute ₱ error | Jul=6000, Aug=8000, Sep=10000, Oct=9000 | avgAbsError ≈ 1575 ± 1.0 |

---

### 4.2.2 Firestore Security Rules Tests

**File:** `functions/test/rules.test.ts`  
**Runner:** `npm run test:rules` (from `functions/` directory; requires Firebase Emulator)  
**Total test cases:** 130  
**Framework:** Node.js mocha + `@firebase/rules-unit-testing`

These tests verify that Firestore Security Rules correctly allow or deny reads and writes for every role (anonymous, customer, deactivated-staff, active-staff, deactivated-admin, active-admin) across all 11 collections. Each test calls `assertSucceeds()` or `assertFails()` against the emulated Firestore instance seeded with realistic documents matching the exact payloads the app writes.

**Distribution by collection:**

| Collection | Allow tests | Deny tests | Total |
|---|:---:|:---:|:---:|
| `users/{uid}` | 9 | 9 | 18 |
| `customers/{customerId}` | 8 | 11 | 19 |
| `customers/{id}/pointsLog/{entry}` | 2 | 2 | 4 |
| `orders/{orderId}` | 16 | 15 | 31 |
| `inventory/{itemId}` | 4 | 5 | 9 |
| `phoneIndex/{phone}` | 4 | 4 | 8 |
| `gallons/{gallonId}` | 2 | 2 | 4 |
| `expenses/{expenseId}` | 2 | 3 | 5 |
| `config/{doc}` | 2 | 2 | 4 |
| `smsLog / smsRateLimit / smsManualLimit / passwordResetLog` | 6 | 11 | 17 |
| `conversations/{id}` + `messages` subcollection | 5 | 6 | 11 |
| **Total** | **60** | **70** | **130** |

**Regression tags covered:**

| Tag | Description |
|---|---|
| H-1 | Customer / deactivated staff cannot self-activate or change own role/verified flag |
| H-2 | Customer may query a single `phoneIndex` doc (duplicate check) but cannot list the collection |
| H-3 | Customer cannot self-promote `type` or modify `createdAt` |
| H-4 | Order quantity/amount/address/customerName field-length bounds enforced at write |
| C-1 | Customer cannot set `paymentStatus=Paid` or `isRewardRedemption=true` on order creation; cannot write their own `pointsLog` |
| L-3 | Email must contain `@`; contact must be ≤ 15 characters |

---

## 4.3 Manual Test Cases

### Authentication & Registration

| TC# | Test Case | Steps | Expected Result |
|---|---|---|---|
| MT-01 | Customer self-registration — happy path | Navigate to `/register`; fill all fields; accept terms; submit | Account created; redirected to Customer Portal Home screen |
| MT-02 | Registration with duplicate phone number | Register with a phone already in `phoneIndex` | Error: "This phone number is already registered — please sign in." |
| MT-03 | Registration with duplicate email | Register with an email already in Firebase Auth | Firebase Auth error shown; no partial account created |
| MT-04 | Admin portal login with customer account | Navigate to `/admin`; log in with customer credentials | Error: "Access denied. This portal is for Admin only." |
| MT-05 | Staff portal login with admin account | Navigate to `/staff`; log in with admin credentials | Error: "Access denied. This portal is for Staff only." |
| MT-06 | Login with deactivated account | Log in with an account where `users.active = false` | Signed out; error shown on login screen |
| MT-07 | Force password change intercept | Log in as customer with `mustChangePassword = true` | Redirected to Force Password Change screen; no other screen accessible |

### Order Management

| TC# | Test Case | Steps | Expected Result |
|---|---|---|---|
| MT-08 | Customer places a Delivery order with GCash | Select Delivery, quantity=2, GCash; enter reference number; submit | Order created with status=Pending, paymentMethod=GCash in Firestore |
| MT-09 | Customer places order without GCash ref number | Select GCash; leave reference field empty; submit | Form validation error; order not created |
| MT-10 | Staff confirms a Pending order | Open order; tap Confirm | Status changes to Confirmed |
| MT-11 | Staff dispatches a Delivery order | Open Confirmed Delivery order; tap Dispatch | Status → In Transit; SMS trigger fires (auto) |
| MT-12 | Staff marks order as Delivered | Open In Transit order; tap Delivered | Status → Delivered; SMS trigger fires |
| MT-13 | Staff completes a Walk-in order | Confirmed Walk-in order; tap Complete | Status → Completed |
| MT-14 | Customer cancels own Pending order | Customer portal; open Pending order; cancel with reason | Status → Cancelled; cancelledByRole='customer' |
| MT-15 | Staff cancels a Confirmed order | Open Confirmed order; cancel with reason | Status → Cancelled; cancelledByRole='staff' |
| MT-16 | Customer cannot cancel a Confirmed order | Customer portal; Confirmed order | Cancel button absent or disabled |

### QR / Gallon Tracking

| TC# | Test Case | Steps | Expected Result |
|---|---|---|---|
| MT-17 | Staff registers new gallon | Enter gallon code; assign to customer; save | Gallon document created; QR format = `AQUALINK:GAL-XXXXXX-01:customerId` |
| MT-18 | Print QR label sheet | Select gallons; tap Print Labels | Browser print dialog opens with A4 label sheet (3×4 grid) |
| MT-19 | Customer views assigned gallons | Customer Portal → My Gallons | All gallons assigned to their UID displayed |

### Inventory

| TC# | Test Case | Steps | Expected Result |
|---|---|---|---|
| MT-20 | Low stock alert displays | Set `available ≤ reorderLevel` for an item | Status badge shows "Low"; item highlighted in Dashboard |
| MT-21 | Out of stock shows correct badge | Set `available = 0` | Status badge shows "Out" |
| MT-22 | Update inventory quantity | Staff edits available count; saves | Firestore document updated; list refreshes |

### Customer Management

| TC# | Test Case | Steps | Expected Result |
|---|---|---|---|
| MT-23 | Block a customer | Staff opens customer profile; tap Block | `blocked = true` in Firestore; customer sees blocked message on next order attempt |
| MT-24 | Unblock a customer | Staff opens blocked customer; tap Unblock | `blocked = false`; customer can place orders again |
| MT-25 | Admin marks customer as verified | Admin toggles Verified on customer profile | `verified = true`; customer can now redeem rewards |

### Rewards

| TC# | Test Case | Steps | Expected Result |
|---|---|---|---|
| MT-26 | Customer redeems reward (sufficient points) | Verified customer with ≥ required points; selects reward; confirms | CF creates order; points deducted; reward order appears in history |
| MT-27 | Customer redeems reward (insufficient points) | Verified customer with fewer points than required | CF returns error: "Not enough points"; no order created |
| MT-28 | Unverified customer attempts redemption | Unverified customer taps Redeem | CF returns error: "Account must be verified" |

### SMS

| TC# | Test Case | Steps | Expected Result |
|---|---|---|---|
| MT-29 | Auto SMS on status change (Globe number) | Advance order status to "In Transit" for a customer with a Globe number | SMS sent; `smsLog` entry created with `success=true` |
| MT-30 | Auto SMS skipped for Smart number | Advance order status for a customer with a Smart prefix | SMS skipped; `smsLog` entry with `errorMessage='network_not_supported'` |
| MT-31 | Manual SMS send (staff) | Staff taps Notify on order screen | SMS sent (if within limits); `manual=true` in smsLog |
| MT-32 | Per-order SMS cap (2 messages) | Send 2 SMS for one order; attempt third | Third attempt skipped with `per_order_limit_reached` |
| MT-33 | Staff daily manual limit (30) | Staff sends 30 manual SMS in one day; attempts 31st | CF returns `resource-exhausted` error |

### Admin — Password Reset

| TC# | Test Case | Steps | Expected Result |
|---|---|---|---|
| MT-34 | Admin resets customer password | Admin selects customer; checks verification items; confirms | CF generates 8-char temp password; `mustChangePassword=true` on customer doc; passwordResetLog entry created |
| MT-35 | Password reset rate limit per customer (3/24h) | Admin attempts 4th reset for same customer within 24h | CF returns `resource-exhausted` error |
| MT-36 | Password reset rate limit per admin (10/24h) | Admin performs 11th reset in 24h | CF returns `resource-exhausted` error |

### Analytics Forecast

| TC# | Test Case | Steps | Expected Result |
|---|---|---|---|
| MT-37 | Forecast displayed with ≥ 2 months of data | Station has 2+ qualifying months of orders | Forecast value, confidence range, and backtest accuracy displayed |
| MT-38 | Forecast shows N/A with < 2 months | New station with only 1 month of data | "N/A — needs more history" displayed |

### Responsive Design

| TC# | Test Case | Steps | Expected Result |
|---|---|---|---|
| MT-39 | Phone layout — Orders screen (390 px) | Open Orders at 390 px width | Expandable cards shown (no table); collapsed card shows customer name only |
| MT-40 | Phone layout — stat cards | Open Dashboard at 390 px | Stats in 2-column grid; full label visible, no ellipsis |
| MT-41 | Desktop layout — Orders table | Open Orders at 1366 px | Full table with all columns |
| MT-42 | Dark mode renders correctly | Toggle to dark mode | All screens use dark palette; no white flash |

---

## 4.4 Test Summary

| Category | Count | Runner |
|---|---|---|
| Automated unit tests (analytics forecast) | 32 | `flutter test test/analytics_forecast_test.dart` |
| Automated integration tests (Firestore rules) | 130 | `npm run test:rules` (in `functions/`) |
| Manual functional test cases | 42 (MT-01 to MT-42) | Manual, against live dev environment |
| **Total test cases documented** | **204** | |

### Automated Test Execution

**Analytics forecast unit tests** (from project root):

```bash
flutter test test/analytics_forecast_test.dart
```

All 32 tests are expected to pass.

**Firestore Security Rules tests** (from `functions/` directory; requires Firebase Emulator):

```bash
npm run test:rules
```

All 130 tests are expected to pass. A rules-test failure indicates a regression in `firestore.rules` and must be fixed before any rules deployment.

### flutter analyze

Run static analysis:

```bash
flutter analyze
```

Expected output: `No issues found!` Zero issues is a hard requirement.
