# Documentation Review — Discrepancies and Observations

This file records inconsistencies, gaps, and potential issues found while reading the codebase for capstone documentation purposes. All items are observations only; no app code was changed.

---

## D-01 — SMS Network Coverage Gap (Customer-Visible)

**Source:** `functions/src/sms.ts` lines 49–55  
**Observation:** The `SMART_TNT_SUN_PREFIXES` set contains all Smart, TNT, and Sun Cellular prefixes. Any customer whose registered phone number uses one of these prefixes will silently not receive any SMS notification — auto or manual. The `smsLog` records `reason: 'network_not_supported'` but the customer and staff see no real-time error in the UI when a manual send is skipped for this reason.  
**Impact:** Staff pressing "Notify" may believe an SMS was sent when it was silently dropped.  
**Recommendation:** Display the skip reason on the UI after a manual send attempt (e.g. "SMS not sent: network not supported — customer is on Smart/TNT/Sun").

---

## D-02 — Order Status "On the Way to Pick Up" Not in Staff Stepper Label

**Source:** `lib/features/orders/screens/orders_screen.dart` (stepper labels)  
**Observation:** The status string `'On the Way to Pick Up'` appears in `functions/src/sms.ts` as a valid status that triggers an SMS template (`onTheWayToPickUp`). However, the main status lifecycle documented in the order model (`order_model.dart` line 15) and the user-visible stepper labels in `orders_screen.dart` do not list this as a named step — the Refill flow uses it instead of "In Transit". This creates a slight discrepancy between the SMS documentation and what staff see in the UI step labels.  
**Impact:** Minor — functional but can confuse staff when reading the SMS log (`templateKey: 'onTheWayToPickUp'`).  
**Recommendation:** Clarify in the SMS Alerts template editor that "On the Way to Pick Up" applies to Refill-type orders.

---

## D-03 — Historical Orders JSON Not Documented

**Source:** `pubspec.yaml` (asset: `assets/historical_orders.json`); `lib/features/orders/models/order_model.dart` (`isHistorical` field)  
**Observation:** The `assets/historical_orders.json` file is referenced as a bundled asset, and `OrderModel` includes an `isHistorical` flag. However, there is no documented process (in CLAUDE.md or any README) for: how the JSON was generated, what date range it covers, which fields it contains, how it is seeded into Firestore, or when it should be replaced with real data.  
**Impact:** Future administrators will not know how to maintain or update the historical baseline for analytics forecasting.  
**Recommendation:** Add a brief README note in `assets/` explaining the JSON format, date range, and seeding procedure.

---

## D-04 — `mustChangePassword` Flag Set on `customers/` Doc, Not `users/` Doc

**Source:** `functions/src/index.ts` lines 180–183 (`setTemporaryPassword`); `lib/layout/customer_layout.dart` (`mustChangePassword` check)  
**Observation:** The `setTemporaryPassword` Cloud Function sets `mustChangePassword: true` on the `customers/{uid}` document. `CustomerLayout` reads this from the `customers` document to decide whether to show `ForcePasswordChangeScreen`. This is correct and intentional. However, the flag is not set on the `users/` document, so if the customer's `customers/` document is ever missing (e.g. an edge case in registration cleanup), the force-change intercept will not fire.  
**Impact:** Low risk in normal operation; an edge case during failed registration recovery.  
**Recommendation:** Note in the password reset flow documentation that a `customers/{uid}` document must exist for the force-change to function.

---

## D-05 — Points Awarded Flag Not Described in OrderModel

**Source:** `functions/src/index.ts` line 305 (`pointsAwarded: true` in `redeemRewardOrder`); `lib/features/orders/models/order_model.dart`  
**Observation:** The `redeemRewardOrder` Cloud Function sets a `pointsAwarded: true` field on the created order. This field is not in `OrderModel.fromMap()` or `OrderModel.toMap()`. The field exists in Firestore for reward orders but is invisible to the Flutter client and is not used in any screen logic.  
**Impact:** None functionally — the field is informational in Firestore. However, `OrderModel` silently drops it on reads.  
**Recommendation:** Document that `pointsAwarded` is a Cloud Function-only field and note it alongside the existing `smsTotal` comment pattern in `order_model.dart`.

---

## D-06 — Firestore Security Rules Test Suite Omitted From Initial Documentation

**Source:** `functions/test/rules.test.ts`; `functions/package.json` (`npm run test:rules`)  
**Observation:** The initial documentation draft incorrectly claimed there were no Firestore rule emulator tests. `functions/test/rules.test.ts` contains **130 automated tests** that run against the Firebase Firestore emulator using `@firebase/rules-unit-testing`. Tests cover 11 Firestore collections (`users`, `customers`, `customers/{id}/pointsLog`, `orders`, `inventory`, `phoneIndex`, `gallons`, `expenses`, `config`, `smsLog/smsRateLimit/smsManualLimit/passwordResetLog`, `conversations/{id}/messages`) and include specific regression tests tagged H-1, H-2, H-3, H-4, C-1, and L-3. Tests are run with `npm run test:rules` from the `functions/` directory (requires the Firebase Emulator).  
**Correction:** The capstone paper's test cases chapter has been updated to include a dedicated section documenting these 130 rules tests. The test summary table now reflects the corrected totals.  
**Remaining gap:** There are still no automated unit tests for Cloud Function business logic (reward redemption, SMS dispatch, password reset Cloud Functions), and no widget or integration tests for the Flutter UI. All UI and Cloud Function behaviour is verified by manual testing only.

---

## D-07 — SMS Template for "Completed" Status Not Defined

**Source:** `functions/src/sms.ts` `STATUS_KEY` map (lines 7–11) and `FALLBACK_TEMPLATES` (lines 30–45)  
**Observation:** The order statuses `'Confirmed'`, `'Completed'`, `'Cancelled'`, `'Picked Up'`, and `'Pending'` are not in the `STATUS_KEY` map and have no fallback template. This means no SMS is sent when an order reaches `Completed` or `Cancelled`. This is likely intentional (customers are notified at delivery/pickup, not at administrative completion), but it is not explicitly documented anywhere.  
**Impact:** Customers do not receive a "Your order has been completed" SMS. This may be a feature gap or intentional design.  
**Recommendation:** Explicitly note in the SMS Alerts configuration screen which statuses do and do not trigger SMS, so the admin does not assume coverage they do not have.

---

## D-08 — Customer Type Enum Values Inconsistent Between Registration and Model

**Source:** `lib/core/services/auth_service.dart` line 212 (`'type': 'New'`); `lib/features/customers/models/customer_model.dart` line 58 (`this.type = 'Regular'`)  
**Observation:** New customers are registered with `type: 'New'` in `auth_service.dart`. However, `CustomerModel`'s default constructor uses `type = 'Regular'` as the fallback. These are two different string values with no documented upgrade path — it is unclear when or how a customer transitions from 'New' to 'Regular', and whether these are the only two valid values.  
**Impact:** Low — cosmetic/reporting impact. The type field is shown on the customer profile and could confuse staff if the progression logic is not clear.  
**Recommendation:** Document the customer type lifecycle: 'New' on first registration; 'Regular' presumably set manually by staff or automatically after X orders. Add allowed values to the model's field comment.

---

## D-09 — `termAcceptedAt` Not Validated Server-Side for Updates

**Source:** `firestore.rules` (customers update rule)  
**Observation:** The Firestore rules for `customers` updates by the customer themselves disallow changing `verified`, `type`, `createdAt`. However, there is no server-side check preventing a customer from updating `termsAcceptedAt` to an arbitrary timestamp on subsequent profile updates. This is a low-impact issue since terms are primarily collected at registration, but it represents a gap in immutability guarantees for this field.  
**Impact:** Low — a customer could retroactively modify their terms acceptance timestamp, which has no business-critical effect but is an audit gap.  
**Recommendation:** Add `termsAcceptedAt` to the disallowed-update field list in Firestore rules if audit accuracy of terms acceptance time is required.

---

## D-10 — No Screen for Viewing SMS Rate Limit Status

**Source:** `functions/src/sms.ts` rate limit logic; no corresponding screen in `lib/features/`  
**Observation:** The SMS rate limits (`smsRateLimit` and `smsManualLimit` Firestore collections) are enforced by Cloud Functions but there is no admin screen to view current rate limit consumption (e.g. "Customer X has already received 4 SMS today"). Staff can infer this from the SMS Log, but there is no aggregated view.  
**Impact:** Staff cannot quickly determine how many more SMS a customer can receive today without manually counting the SMS Log.  
**Recommendation:** Consider adding a rate limit summary to the SMS Log screen or the customer detail dialog for future versions.
