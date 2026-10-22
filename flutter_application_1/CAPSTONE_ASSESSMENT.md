# AquaLink PH — Capstone Assessment
**Evaluator:** Claude Sonnet 4.6 | **Date:** 2026-10-19 | **Read-only — no code was changed**

> **Tone notice:** This is an honest, critical assessment. Strengths are real; weaknesses are real.
> Every claim cites a file and line number.

---

## Part 1 — Production-Readiness Scorecard

### 1. Security — 8 / 10
**Strengths**
- Firestore rules use `get()` lookups to enforce role isolation; customers cannot read other customers' data (`firestore.rules:35-60`).
- `getAfter()` is used in the cancel-order rule to verify the post-transaction inventory restore atomically — a non-trivial technique that prevents split-write exploits (`firestore.rules:140-165`).
- `pointsLog` subcollection is append-only (`allow write: if request.resource.data.keys().hasAll([...])` with `allow update/delete: if false`) — points cannot be silently altered.
- `smsLog` and `smsRateLimit` are `allow write: if false` — only the Cloud Functions Admin SDK can touch them (`firestore.rules:220-230`).
- Customer self-update explicitly blocks `role`, `verified`, and any increase to `points` — downward adjustments only (`firestore.rules:70-90`).
- Cloud Function `notifyCustomerSms` re-validates role server-side (`functions/src/index.ts:50-54`); client-side gating alone would be bypassable.
- UniSMS API key lives in Cloud Function secrets only; Flutter never sees it (`CLAUDE.md` constraint, enforced in `functions/src/secrets.ts`).

**Weaknesses**
- `sms.ts:117` has an inline comment: *"VERIFY field names at https://unismsapi.com/docs before going live. 'sender' field name unverified."* This means the SMS sender-ID feature is shipped with an unverified API contract — it may silently fail or send without a sender ID in production.
- No rate-limit on order creation from the customer side. A customer could programmatically POST hundreds of orders before any business logic catches it.

---

### 2. Data Integrity — 9 / 10
**Strengths**
- `deductInventoryAndAddOrder` runs as a single Firestore transaction: inventory is decremented and the order document is created atomically (`lib/core/services/firestore_service.dart` — transaction block, confirmed in session summary). No two-step window where inventory is reduced but the order fails.
- `cancelOrderByCustomer` reads current status inside the transaction and throws if it is not `'Pending'` — prevents double-cancel (`firestore_service.dart`, `cancelOrderByCustomer`).
- `awardPointsForOrder` has an idempotency guard: checks `pointsAwarded` flag before writing, and is called from both `updateOrderStatus` AND `updateOrderPayment` so no code path can double-award.
- `redeemReward` is a full atomic transaction: balance check → deduct → log → create ₱0 order, all or nothing.
- Phone deduplication via `phoneIndex/{normalizedPhone}` prevents two accounts sharing a phone number, with `normalizePhone()` mirrored between `auth_service.dart` and `functions/src/sms.ts` (comment in sms.ts explicitly notes this contract).
- 5-step registration has a rollback path: on any failure after `createUserWithEmailAndPassword`, it `reauthenticateWithCredential` then `user.delete()` to clean up the orphaned Auth record (`lib/core/services/auth_service.dart:~200-240`).

**Minor gap**
- The `GallonModel` registration (QR assignment) is not visibly inside a transaction with the order. If a network error occurs mid-assignment, a gallon could be linked to a customer without a matching order record. Minimal risk at single-station scale.

---

### 3. Scalability — 4 / 10
**This is the most serious production gap.**

`analytics_screen.dart:544` calls `streamOrders()` — the shared broadcast stream that subscribes to **all orders with no server-side filter**. Client-side filtering (`_isInPeriod`, `_monthlyRevenue`, `_weeklyRevenue`) is applied after the full dataset arrives. At a real water station running 80–120 orders/day:

| Age | Est. documents | Firestore reads on analytics open |
|-----|---------------|----------------------------------|
| 6 months | ~15,000 | 15,000 |
| 1 year | ~30,000 | 30,000 |
| 2 years | ~60,000 | 60,000 |

Each analytics page open (or any rebuild) reads and deserializes the entire collection. Firestore charges per document read. At ₱0.09/100k reads (Google pricing), this is financially fine for a demo but becomes slow and expensive if the station runs for months.

**Related:** `qr_screen.dart:73-83` fetches ALL customers from Firestore server on `initState()` with `source: Source.server`. Fine now; painful at 1,000+ customers.

The `expenseSub` in analytics is similarly unfiltered.

**No pagination exists anywhere** — orders table, customers table, and logbook all use load-more patterns but the underlying stream still delivers everything to the client.

---

### 4. Feature Completeness — 7 / 10

| Objective | Status | Evidence |
|-----------|--------|----------|
| QR-based gallon inventory / identification | ✅ Fully implemented | `qr_screen.dart` — `mobile_scanner` scan + `qr_flutter` display + label printing via JS interop (`gallon_label_print.dart`) |
| Delivery tracking + payment verification (incl. GCash) | ✅ Fully implemented | `delivery_screen.dart` uses `streamLiveOrders()`; GCash ref# required for GCash orders (`customer_order_screen.dart:42`, `firestore.rules` order-create rule) |
| Automated sales recording | ✅ | Every order, payment, and logbook entry is Firestore-persisted |
| Business analytics | ✅ Week / Month / Year views, KPI cards, Export CSV | `analytics_screen.dart` |
| Demand forecasting | ⚠️ Superficial | `analytics_screen.dart:354-365`: `forecast = avg(last 3 months) × 1.1`. This is a heuristic, not a forecast model. It has no seasonality awareness, no trend detection, and the +10% multiplier is hardcoded with no justification. |
| SMS notifications | ✅ Full pipeline | Auto-trigger + manual callable, idempotency, rate limiting, audit log |
| Loyalty points / rewards | ✅ | Atomic redemption, point-award idempotency |
| Customer self-service portal | ✅ | 7 customer screens including order, track, history, gallons, rewards |
| Messaging (staff ↔ customer) | ✅ Present | `customer_messages_screen.dart`, `staff_conversations_screen.dart` listed in layout |

**Missing:**
- No push/web notifications; only SMS (customer must be watching the Track screen to see updates in real time).
- No report export beyond CSV (no PDF invoice, no monthly report).
- No bulk order management (mark multiple delivered at once).

---

### 5. Code Quality — 6 / 10
**Good**
- `FirestoreService` is a clean service layer (897 lines) — UI never writes directly to Firestore.
- `_TableCols.from(w)` factory class for percentage-based flexible columns is the right abstraction.
- `_HoverRow` as a `StatefulWidget` with `AnimatedContainer` is properly isolated.
- No raw `Colors.blue` etc. — consistent `AppColors.*` token system.
- `AppTextStyles` has a documented scale (28/22/16/15/13/12/11 px) with a floor at `labelMd` 12px.

**Gaps**
- `kTopBarHeight = 64` is not a shared constant — it is embedded as a literal `64` in at least four places (`main_layout.dart`, `customer_layout.dart`, comments in session history). A later change will miss one.
- No automated tests. `flutter test` finds no test files. All correctness is validated by manual inspection.
- `README.md` contains only the default Flutter stub: *"A new Flutter project."* — zero documentation of setup, deployment, or architecture.
- `CLAUDE.md` is the only real documentation, and it is written for an AI, not a developer.

---

### 6. UX / UI — 8 / 10
**Good**
- Consistent design token system (`AppColors`, `AppTextStyles`) with light/dark theme.
- 44px minimum tap targets enforced (`CLAUDE.md` rule, visible in `_NavArrow` 44×44).
- Responsive: phone / tablet / desktop layouts with distinct logic.
- `AnimatedContainer` hover states on table rows; `AnimatedDefaultTextStyle` in bottom nav.
- Customer portal has a polished pill-style bottom nav with icon + label + active indicator.

**Minor issues**
- Bottom nav renders 7 items in `List.generate(7, ...)` but Profile is `_profileIndex = 7` and accessed via avatar only — the 8th nav item exists but is not in the bottom bar. This means on mobile, Profile is accessible only via the top-right avatar, which is not immediately obvious.
- No empty-state illustrations — just plain text "No orders found" etc.

---

### 7. Observability — 5 / 10
**Good**
- `smsLog` collection: every SMS attempt (success or failure) is logged with orderId, phone, template content, error message, triggeredBy, staffUid, sentAt (`functions/src/sms.ts:153-170`).
- Idempotency tracking via `smsSent` map per order document.

**Missing**
- No error reporting (Sentry, Firebase Crashlytics, or equivalent). Flutter Web exceptions are silent.
- No performance monitoring (Firebase Performance, or custom timing). The all-orders stream slowdown will be invisible until it hurts a user.
- No admin audit log for role changes, staff additions, or price changes.

---

### 8. Documentation — 2 / 10
- `README.md`: 4 lines, default Flutter content. Zero setup instructions.
- No architecture diagram.
- No API contract for the QR data format (only in `CLAUDE.md`).
- No deployment runbook — the user deploys manually with no written procedure.
- `AUDIT_REPORT.md` was in the file listing but not read — may partially offset this.

---

## Part 2 — Capstone Panel View

### Objectives Met
| Capstone Objective | Met? | How |
|--------------------|------|-----|
| QR-based gallon inventory/identification | ✅ | Full QR scan (camera), QR generate, A4 label print 3×4 grid, gallon registry per customer |
| Delivery tracking + transaction/payment verification incl. GCash | ✅ | 9-state order pipeline, real-time delivery queue, GCash reference number validation, receipt dialog |
| Automated sales recording | ✅ | Every order auto-records; logbook for manual historical entry |
| Business analytics with demand forecasting | ⚠️ Partial | Analytics are solid; "forecasting" is a 3-month average × 1.1 heuristic |

### Scope Gaps the Panel May Notice
1. **"Demand forecasting" is not forecasting.** The formula (`analytics_screen.dart:354-365`) is `avg(last 3 months) × 1.1`. There is no model, no confidence interval, no explanation of the 1.1 multiplier. A faculty member familiar with forecasting will ask: *Why 10%? What's the error rate? How does it handle seasonal spikes (e.g., summer)?*
2. **No direct proof of field use.** The system is built for "Edelycalie Water Refilling Station" but there is no demo data, no mention of actual deployment, and no user acceptance testing evidence visible in the codebase.
3. **Web-based QR scanning on desktop** uses `mobile_scanner` which relies on the device camera. On a desktop browser, the camera permission prompt may confuse a panel demo if no webcam is attached. The fallback is the search-by-code field, which is less impressive.
4. **SMS is the only notification channel.** Real-time push notifications to the customer app are absent. A panelist may ask why the system requires a phone number when the customer is already in the web app.

### Likely Panel Questions
1. *"Walk us through a complete order from customer placement to delivery confirmation — what happens in Firestore at each step?"* → You can answer this completely and with evidence.
2. *"How does your forecasting model work, and how accurate is it?"* → The honest answer is: it is a 3-month rolling average with a 10% growth assumption. Prepare a justification for why this is reasonable for a single-location business, or upgrade it before the defense.
3. *"What happens if the delivery person marks an order delivered but the customer's phone is off and they never got the SMS?"* → The customer can check the Track screen. The SMS is not the only mechanism, but it is the primary notification.
4. *"How does the QR system prevent a customer from scanning someone else's gallon?"* → The QR data embeds `customerId`; the lookup confirms ownership. This is a strong answer.
5. *"What security measures prevent a customer from changing their own points balance?"* → Firestore rules explicitly block `points` increases in customer self-updates. Strong answer.
6. *"If you were to scale this to 10 water stations, what would break first?"* → Honest answer: the all-orders analytics stream. Each additional station doubles the Firestore reads.

### Demo Risks
| Risk | Likelihood | Mitigation |
|------|-----------|------------|
| QR camera not working on demo laptop | Medium | Pre-load a gallon by search-by-code; show QR generation and print instead |
| Slow analytics load if many orders exist | Low (demo DB) | Keep demo DB small; demonstrate on a fresh account |
| SMS not firing during demo | Medium (UniSMS account/credits) | Show `smsLog` in Firestore console as proof of the feature |
| `sender` field in UniSMS unverified | Medium | SMS may arrive without a sender ID, but will still arrive |
| Panel asks for forecasting methodology detail | High | Prepare a one-paragraph justification or upgrade the formula |

---

## Part 3 — What to Add / Fix

### MUST-DO Before Defense

1. **Fix or honestly explain the forecasting.** Either:
   - Upgrade to a simple weighted moving average (more recent months weighted higher) and add a confidence range display, OR
   - Rename "Demand Forecasting" to "Revenue Projection" and explicitly say: *"Based on a 3-month average with a 10% growth factor — appropriate for a single-location stable business."*
   - Evidence: `analytics_screen.dart:354-365`

2. **Verify the UniSMS `sender` field name.**
   - `functions/src/sms.ts:117` has an explicit `// VERIFY` comment. Send a live test SMS with a sender ID and confirm it arrives correctly before the panel demo.

3. **Add a README with setup and architecture.**
   - Minimum: Firebase project setup, `flutter build web`, Cloud Functions deployment, Firestore indexes, Firestore rules deployment.
   - The README is currently the default Flutter stub.

4. **Prepare demo data and a demo script.**
   - A panel demo that starts from "no orders" is hard to read. Seed the demo database with 3 months of realistic orders so Analytics, Logbook, and Forecasting all show meaningful data.

### DIFFERENTIATORS (Already Present — Highlight These)

These are genuine competitive advantages most BSIT capstones at this level do not have:

1. **Atomic transactions for every critical mutation** — inventory deduction, cancel+restore, points award. Most capstones do two separate writes and hope. Cite `firestore_service.dart` transactions explicitly during the defense.

2. **Production-grade Firestore security rules** (277 lines). Show the panel the `getAfter()` cancel validation. This is graduate-level knowledge.

3. **Cloud Functions with idempotency and rate limiting** — the SMS pipeline has: auto-trigger, manual callable, per-status idempotency guard, 5/day rate limit per phone, full audit trail. This is not a typical capstone feature.

4. **Full customer self-service portal** — 7 screens including real-time order tracking with a 9-state pipeline, gallon registration, rewards redemption with an atomic transaction.

5. **QR label printing** — JS interop from Flutter Web calling a `printReceiptHtml()` function, generating an A4 3×4 label grid. This is a concrete physical-world integration that panels respond to.

---

## Part 4 — One-Page Executive Summary

### AquaLink PH — Assessment Summary

**What this is:** A Flutter Web + Firebase system for a single water refilling station. Three portals (Admin, Staff, Customer). Core features: QR gallon tracking, delivery management, analytics, loyalty rewards, SMS notifications.

**What it does well:**
- Security rules are production-quality. Role isolation, append-only subcollections, and `getAfter()` atomic validation are rare at this academic level.
- Every database mutation that touches money or inventory is wrapped in a Firestore transaction. No two-step writes.
- The Cloud Functions SMS pipeline — with idempotency, rate limiting, and a full audit trail — is genuinely well-engineered.
- The customer portal is complete: order, track, cancel, view gallons, redeem rewards, message staff.
- The UI is polished, consistently themed, and accessible (44px tap targets, responsive layouts, light/dark modes).

**What needs honest work:**
- **Analytics scalability is a ticking clock.** The analytics screen streams every order ever created with no server-side filter. This works for a demo but degrades with months of real use. It is the #1 production readiness issue.
- **"Demand forecasting" is a heuristic, not a model.** `avg(last 3 months) × 1.1`. The 10% growth factor is unexplained and the formula has no error bounds. Panels will probe this. Either justify it or upgrade it.
- **The `sender` field in the UniSMS integration is unverified** (per the code's own comment). This must be confirmed before go-live.
- **No automated tests and no README.** The codebase is well-structured but entirely undocumented for onboarding or maintenance.

**Capstone verdict:** Exceeds typical BSIT capstone scope in security, data integrity, and cloud architecture. The three stated objectives are substantially met. The "demand forecasting" objective is met only at a surface level. To compete for Best Capstone, address the forecasting methodology and prepare a compelling demo script that highlights the Firestore transaction architecture and the SMS pipeline — these are genuine differentiators that most panels will not have seen before at this level.

**Scores at a glance:**

| Dimension | Score |
|-----------|-------|
| Security | 8/10 |
| Data Integrity | 9/10 |
| Scalability | 4/10 |
| Feature Completeness | 7/10 |
| Code Quality | 6/10 |
| UX / UI | 8/10 |
| Observability | 5/10 |
| Documentation | 2/10 |
| **Overall** | **6.1/10** |

The 6.1 reflects a production lens. As a capstone competing on technical depth, the security + integrity + cloud architecture story pushes this to a strong 8/10 in that framing — provided the forecasting gap is addressed and the demo is well-prepared.
