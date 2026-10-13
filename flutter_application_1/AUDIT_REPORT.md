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

## Section 1 — Button / Tap-Target Inventory

*Compiled 2026-10-14. No TODO/FIXME/HACK/XXX comments found anywhere in the Dart source.
No stub, do-nothing, or snackbar-only buttons were found — every tap target either
performs a real Firestore write, opens a dialog/sheet, changes local form state, or
triggers navigation.*

### Admin/Staff: Orders Screen (`orders_screen.dart`)

| Target | Action |
|--------|--------|
| "Quick Sale" GestureDetector | Opens `_QuickSaleDialog` |
| "New Order" GestureDetector | Opens `_NewOrderDialog` |
| Tab filter chips (All / Active / Pending / Finished / Cancelled) | Local filter state only |
| Search field clear IconButton | Clears `_searchQuery` state |
| "Load older finished orders" OutlinedButton | `_loadOlderFinished()` — paginated Firestore fetch |
| Order row ID/customer cell GestureDetector | `_showOrderDetail` dialog |
| Advance-status action chip | `_advanceWithScanCheck()` → `FirestoreService.updateOrderStatus` |
| "Mark Paid" action chip | `confirmPaymentToggle` → `FirestoreService.updateOrderPayment` |
| Cancel IconButton (table row) | `_confirmCancel` → `cancelOrderAndRestoreInventory` (atomic) |
| View-details IconButton | `_showOrderDetail` dialog |
| SMS Notify IconButton | `_notifyCustomer` → `FirestoreService.notifyCustomerSms` |
| Receipt IconButton | Opens `ReceiptDialog` |
| Delete IconButton | `_confirmDelete` → `orders.doc(id).delete()` |
| Mobile card advance button | Same as advance-status chip |
| Mobile card "Mark Paid" | `confirmPaymentToggle` → `FirestoreService.updateOrderPayment` |
| Mobile card "Details" | Opens `_OrderDetailDialog` |
| Mobile card "Notify" | `_notifyCustomer` → `FirestoreService.notifyCustomerSms` |
| Mobile card "Cancel" | `_confirmCancel` → `cancelOrderAndRestoreInventory` |
| Mobile card "Receipt" | Opens `ReceiptDialog` |
| Mobile card ⋮ "Delete" item | `_confirmDelete` → `orders.doc(id).delete()` |
| **`_OrderDetailDialog`** "Mark as Paid/Unpaid" | `confirmPaymentToggle` → `FirestoreService.updateOrderPayment` |
| "Payment Received — Paid + Delivered" ElevatedButton | Status + payment + gallon registration writes |
| "Deliver — Keep Payment Pending" OutlinedButton | `FirestoreService.updateOrderStatus('Delivered')` + `logPendingDelivery` |
| Advance-status ElevatedButton (non-payment-gate) | `FirestoreService.updateOrderStatus` + gallon ops |
| "Notify Customer via SMS" | `FirestoreService.notifyCustomerSms` |
| "Cancel Order" (detail dialog) | `cancelOrderAndRestoreInventory` (atomic) |
| "Print Receipt / Invoice" | Opens `ReceiptDialog` |
| **`_NewOrderDialog`** form inputs GestureDetectors | Local state only |
| `_NewOrderDialog` "Create Order" | `_submit()` → `FirestoreService.deductInventoryByName` + `addOrder` |
| **`_QuickSaleDialog`** qty / denomination controls | Local state only |
| `_QuickSaleDialog` "Complete Sale" | `_completeSale()` → deduct inventory + `addOrder` + `awardPointsForOrder` |

---

### Admin/Staff: Delivery Screen (`delivery_screen.dart`)

| Target | Action |
|--------|--------|
| Status advance ElevatedButton (each card variant) | `_confirmAction` → `FirestoreService.updateOrderStatus` (+ gallon ops at Delivered) |
| "Mark as Delivered" (unpaid order) | `_confirmDeliveryWithPayment` dialog |
| "Mark Paid" OutlinedButton (inline) | `confirmPaymentToggle` → `FirestoreService.updateOrderPayment` |
| "Print Receipt" OutlinedButton | Opens `ReceiptDialog` |
| "Unblock Account" button | `_confirmUnblock` → `FirestoreService.unblockCustomer` |
| "Verify Customer" button | `_confirmVerify` → `FirestoreService.verifyCustomer(..., verified: true)` |
| "Flag as Fake" button | `_confirmFlagFake` → `FirestoreService.blockCustomer` |
| **Payment dialog** "Paid + Delivered" | Status write + payment write + gallon register |
| Payment dialog "Keep Payment Pending" | `FirestoreService.updateOrderStatus('Delivered')` only |
| Payment dialog "Back" | `Navigator.pop` |

---

### Admin/Staff: Customers Screen (`customers_screen.dart`)

| Target | Action |
|--------|--------|
| "Migrate Phones" OutlinedButton (Admin only) | Bulk-normalises phones in `customers` + `phoneIndex` |
| "Add Customer" ElevatedButton | `_showAddDialog` → `FirestoreService.addCustomer` |
| Verified badge GestureDetector | `_toggleVerify` → `FirestoreService.verifyCustomer` |
| Gallons IconButton | Opens `_GallonsDialog` |
| Edit IconButton | `_showEditDialog` → `customers.doc(id).update` + `users.doc(id).update` |
| Delete IconButton | `_confirmDelete` → `customers.doc(id).delete()` |
| Customer row InkWell (phone) | Opens detail bottom sheet |
| **Detail card** "Call" GestureDetector | Opens `tel:` browser link |
| Gallons count InkWell | Opens `_GallonsDialog` |
| "Add gallon" GestureDetector | `_showAddGallonDialog` → `FirestoreService.addGallonsForCustomer` |
| Order row InkWell | Opens read-only `_OrderMiniDialog` |
| Verify / Block / Edit / Delete action buttons | Respective confirm dialogs → Firestore writes |
| ⋮ "Delete" PopupMenuItem | `_confirmDelete` → `customers.doc(id).delete()` |
| **`_GallonsDialog`** per-gallon Print IconButton | `printGallonLabels([g])` |
| `_GallonsDialog` "Add Gallon" | `_showAddGallonDialog` → `FirestoreService.addGallonsForCustomer` |
| `_GallonsDialog` "Print All" / "Print Unprinted" | `printGallonLabels(list)` |

---

### Admin/Staff: QR Tracking Screen (`qr_screen.dart`)

| Target | Action |
|--------|--------|
| "Scan QR" ElevatedButton | Opens `_QrScannerDialog` |
| "Register Gallon" ElevatedButton | `_showRegisterDialog` → `FirestoreService.addGallon` |
| Scan-prompt banner GestureDetector | Opens `_QrScannerDialog` |
| "Search" ElevatedButton (manual lookup) | `_lookupGallon()` — Firestore query by code |
| "Mark Available / In Use / In Transit" buttons | `_updateStatus` → `FirestoreService.updateGallonStatus` |
| "Print Label" button (scan result card) | `printGallonLabels([g])` + snackbar |
| Registry row Print IconButton | `printGallonLabels([g])` + snackbar |
| Registry row View QR IconButton | Opens `_showQrDialog` |
| Registry row Delete IconButton | `_confirmDeleteGallon` → `gallons.doc(g.id).delete()` |
| Phone card ⋮ "Delete gallon" | `_confirmDeleteGallon` → `gallons.doc(g.id).delete()` |
| `_QrScannerDialog` Torch toggle | `_ctrl.toggleTorch()` |
| `_showQrDialog` "Print QR Label" | `printGallonLabels([g])` |
| `_showRegisterDialog` "Register" | `FirestoreService.addGallon` |

---

### Admin: Manage Staff Screen (`admin_manage_staff_screen.dart`)

| Target | Action |
|--------|--------|
| "Add Account" / "Cancel" toggle | Toggles `_formExpanded` — local state only |
| Password visibility IconButton | Toggles `_obscurePass` — local state only |
| "Staff" / "Admin" role chips | `setState(() => _newRole = …)` — local state only |
| "Create [Role] Account" ElevatedButton | `_createAccount()` → Firebase Auth `createUserWithEmailAndPassword` + `users.doc(uid).set(...)` |
| "→ Staff" / "→ Admin" per-row button | `_changeRole(uid, role)` → `users.doc(uid).update({'role': next})` |
| "Deactivate" / "Reactivate" per-row button | `_setActive(uid, name, !active)` → `users.doc(uid).update({'active': makeActive})` |

---

### Admin/Staff: Analytics Screen (`analytics_screen.dart`)

| Target | Action |
|--------|--------|
| Period toggles (Week / Month / Year) | `setState(() => _selectedPeriod = …)` — local state only |
| "Export CSV" GestureDetector | Builds CSV in memory → `HTMLAnchorElement..click()` browser download |
| ← / → `_NavArrow` GestureDetectors | `_prevMonth/Week()` / `_nextMonth/Week()` — local state only |
| Month/date label GestureDetector | `_showMonthPicker` dialog |
| Month chip in picker | Sets `_viewMonth` + `Navigator.pop` |

---

### Admin/Staff: Inventory Screen (`inventory_screen.dart`)

| Target | Action |
|--------|--------|
| "Load Defaults" GestureDetector | `_seedDefaults()` → `FirestoreService.addInventoryItem` for missing defaults |
| "Add Item" GestureDetector | `_showAddDialog` → opens `_ItemDialog` (add mode) |
| Restock GestureDetector (per item) | `_showRestockDialog` → `FirestoreService.restockItem` + optional `addExpense` |
| Report Damaged GestureDetector | `_showDamagedDialog` → `FirestoreService.reportDamaged` |
| Edit GestureDetector | `_showEditDialog` → `FirestoreService.updateInventoryItem` |
| Delete GestureDetector | `_confirmDelete` → `FirestoreService.deleteInventoryItem` |
| `_ItemDialog` "Save Changes" / "Add Item" | `_save()` → `updateInventoryItem` or `addInventoryItem` |

---

### Admin/Staff: Logbook Screen (`logbook_screen.dart`)

| Target | Action |
|--------|--------|
| Date picker GestureDetector | `_pickDate()` → system date picker; sets `_date` state |
| Type / Category / Payment DropdownButtons | Local state only |
| "Add to Logbook" ElevatedButton | `_submit()` → `FirestoreService.addHistoricalOrder` (writes to `orders` with `isHistorical: true`) |
| ← / → month nav + month picker | Local `_logbookMonth` state + stream reset |

---

### Customer Portal: Order Screen (`customer_order_screen.dart`)

| Target | Action |
|--------|--------|
| Category / type / payment / gallon GestureDetectors | Local state only |
| Qty − / + GestureDetectors | Local `_quantity` state only |
| "Place Order" GestureDetector | `_placeOrder()` → `FirestoreService.deductInventoryAndAddOrder` or `addOrder` + saves address |
| "Track My Order" / "Back to Home" (confirmation) | Nav callbacks — no Firestore write |

---

### Customer Portal: Home Screen (`customer_home_screen.dart`)

| Target | Action |
|--------|--------|
| "Order Now" / "Place an Order" GestureDetectors | `widget.onPlaceOrder()` — nav callback |
| "Track My Order" / active-order "Track Order" GestureDetectors | `widget.onTrackOrder()` — nav callback |
| Points card GestureDetector | `widget.onRewards()` — nav callback |

---

### Customer Portal: Track Screen (`customer_track_screen.dart`)

Read-only — no tap targets.

---

### Customer Portal: History Screen (`customer_history_screen.dart`)

| Target | Action |
|--------|--------|
| Filter chips (All / Delivered / Picked Up / Cancelled) | Local filter state only |
| "Track My Order" banner GestureDetector (active order) | `widget.onTrackOrder()` — nav callback |
| "View Receipt" GestureDetector (finished orders) | Opens `ReceiptDialog` — read-only |

---

### Customer Portal: My Gallons Screen (`customer_my_gallons_screen.dart`)

Read-only — no tap targets.

---

### Customer Portal: Profile Screen (`customer_profile_screen.dart`)

| Target | Action |
|--------|--------|
| "Save Changes" GestureDetector | `_save()` → `customers/{uid}` + `users/{uid}` Firestore writes |
| "Terms and Conditions" GestureDetector | Opens read-only legal dialog |
| "Privacy Notice" GestureDetector | Opens read-only legal dialog |
| "Sign Out" GestureDetector | `_confirmLogout` confirm → `AuthService.signOut()` |

---

### Customer Portal: Rewards Screen (`customer_rewards_screen.dart`)

| Target | Action |
|--------|--------|
| "Redeem" ElevatedButton (per catalog item) | `_showRedeemSheet` → `_RedeemSheet` bottom sheet |
| `_RedeemSheet` Delivery / Pick-up toggles | Local state only |
| `_RedeemSheet` "Confirm Redemption" | `_confirm()` → `FirestoreService.redeemReward` — deducts points + creates fulfillment order |

---

*Run `flutter analyze` after applying any recommended fixes.*
