# AquaLink PH — Full System Audit Report
**Date:** 2026-10-13  
**Auditor:** Claude Sonnet 4.6 (automated, commit-per-fix)

---

## (a) Fixed

### Fix 1 — `dart:html` deprecated import in analytics CSV export
**File:** `lib/features/analytics/screens/analytics_screen.dart`  
**Commit:** `2840457`

`dart:html` (`Blob`, `Url.createObjectUrlFromBlob`, `AnchorElement`) is deprecated
in Flutter web 3.22+ and triggers a lint warning on every build. Replaced with
`package:web/web.dart` equivalents (`web.Blob`, `web.URL.createObjectURL`,
`web.HTMLAnchorElement`). Logic unchanged; `revokeObjectURL` preserved.

---

## (b) Needs Your Decision

### D1 — `debugPrint` of Firebase UIDs in `_AuthGate.build()`
**File:** `lib/main.dart:236`  
**Risk:** Low — browser console only, no server log.

`_AuthGate.build()` prints `uid=`, `role=`, and `portal=` on every auth-state
rebuild. UIDs are not PII by law, but exposing them in DevTools in a production
deployment is unnecessary.

**Recommendation:** Wrap in `if (kDebugMode)` or remove. The auth logic is stable
enough that ongoing console logging has no debugging value.

---

### D2 — `debugPrint` in `analytics_screen._initEarliestMonth()`
**File:** `lib/features/analytics/screens/analytics_screen.dart:103–116`  
**Risk:** None (console only).

Five `debugPrint` calls fire on every Analytics screen open, including full
Firestore document keys and `createdAt` values. These were likely diagnostic
during development.

**Recommendation:** Remove all five; the method itself handles its error cases
silently with `catch (e, st)`.

---

### D3 — Admin self-deactivation not blocked
**File:** `lib/features/admin/screens/admin_manage_staff_screen.dart:166`

`_setActive()` has no guard for `uid == currentUser.uid`, so an admin can
deactivate their own account. `active` is checked in `AuthService.signIn()` AND
`AuthService.getRole()`, so on the *next* page load or session refresh they would
be kicked out with no way to re-enable themselves without another admin.

**Recommendation:** Add at the top of `_setActive`:
```dart
if (uid == FirebaseAuth.instance.currentUser?.uid) {
  _snack('You cannot deactivate your own account.', AppColors.warn);
  return;
}
```
This mirrors the existing self-role-change guard at line 144.

---

### D4 — Order cancellation is non-atomic
**File:** `lib/features/orders/screens/orders_screen.dart:2166–2180`

`_confirmCancel` calls `cancelOrder(id)` then `restoreInventoryByName(...)` as
two separate Firestore writes. If the second call fails (network drop, concurrent
stock update), the order is cancelled but inventory is not restored, leaving stock
permanently under-counted.

**Recommendation:** Merge into a single `FirestoreService.cancelOrderAndRestoreInventory()`
transaction. Until then, add `try/catch` around the restore call so the error is
surfaced in a SnackBar rather than silently swallowed.

---

### D5 — Order cancellation button has no loading guard
**File:** `lib/features/orders/screens/orders_screen.dart:2163`

The "Cancel Order" `ElevatedButton.onPressed` is an async closure with no
in-flight guard. Rapid double-taps fire two concurrent `cancelOrder` calls.
This is the same double-submit risk as the advance-status button.

**Recommendation:** Add a `bool _cancelling` state flag (mirroring `_updatingStatus`
in `_OrderDetailDialogState`) and set `onPressed: _cancelling ? null : () async { … }`.

---

### D6 — QR screen loads all customers without pagination
**File:** `lib/features/qr_tracking/screens/qr_screen.dart:72`

`_loadCustomers()` fetches the entire `customers` collection with
`Source.server` and no limit. At current scale (small station) this is fine,
but at ~500+ customers it risks Firestore read-quota usage and slow initial paint.

**Recommendation:** No change needed now. Revisit when the customer count passes
a few hundred. A lazy-lookup (fetch-by-id on scan result) would be the clean fix.

---

## (c) Flows Verified OK

### Authentication
| Flow | Status |
|------|--------|
| Sign-in (email + password) | ✓ Returns role, checks `active` field |
| Sign-in with inactive account | ✓ Signs out + throws "Account deactivated" |
| Sign-in with missing users doc | ✓ Signs out + sets pendingRegistrationError |
| Customer self-registration | ✓ phoneIndex dedup, atomic cleanup on write failure |
| Auth-gate routing (admin/staff/customer/register portals) | ✓ Role checked, wrong-portal error shown |
| HTML splash handoff | ✓ Fades only when real screen paints; 15s safety timeout |
| Registration splash → portal | ✓ Continuous "signing you in…" message across stream lag |

### Orders (Staff / Admin)
| Flow | Status |
|------|--------|
| New Gallon + Delivery: Pending → Confirmed → In Transit → Delivered | ✓ |
| New Gallon + Pickup: Pending → Ready for Pickup → Picked Up | ✓ |
| Refill + Delivery: Pending → Confirmed → On the Way → Collected → Refilling → In Transit → Delivered | ✓ |
| Refill + Pickup: Pending → Refilling → Ready for Pickup → Picked Up | ✓ |
| Payment gate: Unpaid at Delivered/Picked Up — blocks or prompts collection | ✓ |
| GCash order requires `gcashRefNumber` | ✓ (Firestore rule + UI validation) |
| Quick Sale walk-in POS + inventory deduction | ✓ |
| Quick Sale out-of-stock error surfaced via `friendlyError()` | ✓ |
| Order cancellation + inventory restore (non-atomic — see D4) | ✓ with caveats |
| Order delete (admin only) | ✓ |
| SMS notification trigger (Cloud Function) | ✓ (planned; inactive until CF deployed) |
| Points award — idempotent via `pointsAwarded` flag | ✓ |

### Delivery Screen (Staff)
| Flow | Status |
|------|--------|
| Active deliveries today list | ✓ |
| KPI cards: total, to-deliver, done, gallons-out | ✓ |
| Per-card status actions matching order workflow | ✓ |
| Customer blocked / unverified banners + actions | ✓ |
| isPaid → direct advance; Unpaid → prompt payment | ✓ |

### QR Tracking
| Flow | Status |
|------|--------|
| Camera scan → lookup → gallon + customer detail | ✓ |
| Manual code entry lookup | ✓ |
| Gallon registration dialog | ✓ |
| Label print (A4, 3×4 grid) via `printReceiptHtml` | ✓ |
| QR data format: `AQUALINK:GAL-XXXXXX-01:customerId` | ✓ |

### Customers (Admin / Staff)
| Flow | Status |
|------|--------|
| List + detail card (≥1100px content area) | ✓ |
| Phone card (< 600px window) | ✓ |
| Full phone tap-to-call in detail card | ✓ |
| Add/edit customer | ✓ |
| Gallon shortcut + Add Gallon inline | ✓ |
| Recent orders (last 3) loaded async, tappable | ✓ |
| Block / unblock customer | ✓ |
| Firestore rule: customer self-update cannot change `verified`, `termsAcceptedAt`, `termsVersion` | ✓ |
| Points can only decrease (rule-level) | ✓ |

### Customer Portal
| Flow | Status |
|------|--------|
| Place order: Refill or New Gallon, Delivery or Pickup | ✓ |
| New Gallon — stock check before submit | ✓ |
| Refill — select registered gallons | ✓ |
| GCash payment — requires ref number | ✓ |
| Track order — live status stepper per order type | ✓ |
| Order history | ✓ |
| My Gallons | ✓ |
| Messages (customer ↔ staff bidirectional) | ✓ |
| Rewards catalog | ✓ |
| Profile | ✓ |

### Admin
| Flow | Status |
|------|--------|
| Create staff/admin account (secondary Firebase app, keeps admin signed in) | ✓ |
| Change role (self-change blocked) | ✓ |
| Deactivate/reactivate account (self-deactivation NOT blocked — see D3) | ✗ gap |
| SMS settings — enable/disable, template edit, sender ID, log view | ✓ |
| Analytics — KPI cards, charts, period navigation, CSV export | ✓ |
| Logbook — historical data entry, month navigation, auto-default month | ✓ |
| Expenses — add, delete, category, stream | ✓ |

### Data & Indexes
| Item | Status |
|------|--------|
| `_activeStatusList` has 7 items (whereIn limit: 10) | ✓ safe |
| `streamActiveOrders` — `isHistorical+status` composite index | ✓ |
| `streamRecentFinishedOrders` — `isHistorical+status+createdAt` index | ✓ |
| `fetchOrderKpis` `isNotEqualTo` query — `isHistorical+paymentStatus+status` index | ✓ |
| `_initEarliestMonth` ascending scan — `isHistorical+createdAt DESC` index (reverse-scanned) | ✓ |
| Customer portal track query — `customerId+status+createdAt` index | ✓ |
| QR screen order lookup — `customerId` single-field + client-side sort | ✓ |
| `smsLog` — single-field `sentAt` (Firestore auto-index) | ✓ |
| `awardPointsForOrder` idempotent via `pointsAwarded` flag | ✓ |
| `deductInventoryAndAddOrder` — atomic transaction | ✓ |

### Security
| Item | Status |
|------|--------|
| Semaphore/UniSMS API key never in Flutter — Cloud Functions only | ✓ |
| `active` checked on every `signIn()` and `getRole()` | ✓ |
| Secondary Firebase app for staff provisioning | ✓ |
| `firestore.rules` — customer write restrictions | ✓ |
| `firestore.rules` — order customer-create validation | ✓ |
| `firestore.rules` — GCash ref required | ✓ |

---

*Run `flutter analyze` after applying any recommended fixes.*
