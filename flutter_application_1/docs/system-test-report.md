# AquaLink PH — System Test Report

_End-to-end verification and backend audit · October 28, 2026 (updated with Prompt 1 and Prompt 2)_

This report covers how the whole system was tested together — ordering,
refills with gallon locking, inventory, cancellations, unpaid orders and the
credit limit, stamps and rewards, households, SMS, the logbook, expenses,
analytics, the dashboard and CSV export — and what the backend audit found
and fixed. Everything ran on the Firebase **emulators** (a local copy of
Firebase). Nothing was deployed, no production data was touched and the real
SMS provider (UniSMS) was never called.

## 1. How we tested

| Suite | What it checks | How to run | Result |
|---|---|---|---|
| End-to-end (emulator) | Whole flows with real sign-ins, the app's exact database writes, security rules, Cloud Functions and their triggers | `cd functions && npm run test:e2e` | **60 / 60 passed** (Prompt 2; see §9.3) |
| Security rules | Who may read or write each record | `npm run test:rules` | **391 / 391 passed** |
| Refill placement | Gallon lock, idempotency, pricing, ownership, cash tendered, GCash amount sent | `npm run test:refill` | **13 / 13 passed** |
| Flutter unit tests | Shared calculator (incl. partial payments, overpayment change, refunds), error messages, money inputs, CSV, forecast | `flutter test` | **101 / 101 passed** |
| Browser tests | Error unwrapping; Dashboard KPI cards (equal heights, no mid-word wraps) | `flutter test --platform chrome test/web` | **7 / 7 passed** |
| Static analysis | Code quality | `flutter analyze` | **No issues** |

**End-to-end method.** The test signs in emulator users (1 admin, 2 staff,
4 main customers — a two-person household and a solo owner — plus extra
customers for household and concurrency tests). Customer and staff actions
are sent exactly the way the app sends them (same fields, same transactions),
so the security rules and Cloud Functions run for real. After each action
the test waits for the background functions to finish ("settle") and then
checks the final state of the database.

**SMS dry-run.** Inside the emulator (or when `SMS_DRY_RUN=true`) the SMS
function logs the message with reference `dry-run` instead of calling UniSMS.

## 2. Scenario results

| # | Scenario | Expected | Actual | Result |
|---|---|---|---|---|
| a | New Gallon delivery, qty 3, paid cash | Stock −3 at order time; Confirm → Preparing → Out for delivery → Delivered + Paid; +3 stamps exactly once; no balance | Stock −3; status and payment correct; stamps +3 and still +3 after the order was edited again; balance 0; 3 gallons registered | Pass |
| b | Refill of 2 gallons via server placement | Both gallons locked; location "With customer" → "At station · Refilling" → "Out for delivery" → released at Delivered; order stores real gallon codes | Exactly as expected; codes `GAL-AAA001-01/02` stored; fill count +1 | Pass |
| c1 | Same gallon in a second refill | Refused: "GAL-… is already in order ORD-…" | Refused with that message | Pass |
| c2 | 5 simultaneous refill orders for one gallon | Exactly 1 order | 1 order created | Pass |
| c3 | Same checkout request sent twice | 1 order | 1 order (second call returned the first) | Pass |
| c4 | Customer creates a refill order directly (bypassing the server) | Denied by rules | Denied | Pass |
| d1 | Customer cancels Pending New Gallon qty 2 | Stock +2 exactly once, even if the cancel fires again | +2, still +2 after a forced re-trigger | Pass |
| d2 | Old app version cancels and restores stock itself | Stock +2 once (server must not add again) | +2 once | Pass |
| d3 | Customer cancels Pending refill | Gallon released | Released | Pass |
| e1 | Delivered but unpaid ("pay later") | Customer and household balances show the debt | Customer ₱250 (1 order); household ₱250 (1 order) | Pass |
| e2 | Pending / out-for-delivery cash orders | Not debt ("Pay on delivery") | Balances unchanged | Pass |
| e3 | Credit limit | Blocks only when switched on and at the limit; off or missing = no limit | Blocked at limit (New Gallon by rules, refill by server); allowed when off and when the setting is missing | Pass |
| e4 | Staff collects later | Paid, marked "collected later", stamps awarded then, balance 0 | As expected | Pass |
| e5 | Logbook (paper) records marked unpaid | Never part of customer balances | Balance stayed 0 | Pass |
| e6 | Editing a paid logbook record | No stamps | No stamps | Pass |
| e7 | "Recompute balances" dry run after all of the above | Nothing to change | 0 customers, 0 households to change | Pass |
| f | Walk-in Quick Sale | Completed + Paid, no stamps, no debt | As expected (tender cap checked in unit tests) | Pass |
| g1 | Create household, invite; only the owner can invite | Member gets "permission denied" on invite | As expected | Pass |
| g2 | Solo owner asks to join another household | Asked to confirm; request saved with the household they will leave | As expected | Pass |
| g3 | Owner declines | Requester sees "declined"; own request (and a deleted request) readable without errors | As expected | Pass |
| g4 | Owner approves the solo owner | Solo household dissolved in the same step, its invite links revoked, member added | As expected | Pass |
| g5 | Members share data | Member sees the owner's orders and household gallons; cannot cancel the owner's order | As expected | Pass |
| g6 | Remove member, member leaves | Membership cleared; former member can no longer read the household | As expected | Pass |
| h1 | 5 in stock, 10 people buy at once | At most 5 orders, stock never negative | **5 orders**, stock 0, the other 5 got "Not enough in stock" | Pass (after fix — see §5) |
| h2 | 10 staff press Confirm on one order at once | Exactly 1 succeeds, the others told it was already updated | 1 succeeded, 9 got the "already updated" message | Pass |
| i | Stamp rewards | Correct stamps deducted on the server; insufficient stamps refused; double tap redeems once; unverified accounts refused | 60 → 10 stamps; refused; one redemption, balance never negative; refused | Pass |
| j1 | SMS per status (dry run) | One log per order per event; UniSMS never called | Pick-up order: confirmed, ready for pickup, picked up. Refill delivery: confirmed, rider on the way, out for delivery, delivered. All `dry-run` | Pass |
| j2 | Demo mode vs limits | Demo mode ignores limits; with limits on, the per-order cap applies | Second message blocked with `limit_order` | Pass |
| j3 | SMS switched off | Status change still works; log says "disabled" | As expected | Pass |
| k | Load: 300 orders, 50 customers, 100 expenses | Triggers settle; balances correct; notification listeners never read more than their limit | See §3 | Pass |
| i2 | Reward redemption (bottle) | Category "Reward", ₱0, bottle stock −1, no gallons registered, no stamps earned | As expected; no stock record → nothing deducted and a note saved; out of stock refused | Pass |
| i3 | Cancel a reward (customer or staff) | Stamps refunded once, the reward item's stock restored once, 5-Gallon stock untouched | As expected | Pass |
| i4 | Reward backfill (admin) | Dry run lists old reward orders; apply fixes them; second dry run finds nothing | As expected | Pass |
| l1 | Cash + Delivery without "How much will you pay with" | Refused (server for refills, rules for New Gallon); Pick-up allowed without it | As expected | Pass |
| l2 | Cash tendered above total + change cap; exact amount | Too large refused; exact accepted with change ₱0 | As expected | Pass |
| l3 | GCash sent ₱300 for ₱250 | Flagged overpaid, change due ₱50; delivery blocked until "Confirm overpayment" and "Change given"; then +1 stamp; money movements +₱300 GCash, −₱50 cash = ₱250 | As expected | Pass |
| l4 | Changing change due / amount sent after checkout | Refused by rules | Refused | Pass |
| l5 | Paid GCash order | Customer cannot cancel (message the station); staff cancel → stock back, refund Pending; GCash refund needs a valid ref; refund recorded once (−₱250) and final | As expected | Pass |
| l6 | Partial payment ₱100 of ₱250 | Stays Unpaid, balance ₱150, no stamps; credit limit uses ₱150; cannot be marked Paid while ₱150 is owed | As expected | Pass |
| l7 | Remaining ₱150 paid by GCash | Paid, +1 stamp once, balance 0, movements ₱100 cash + ₱150 GCash | As expected | Pass |

## 3. Load and timing (emulator, single machine)

| Measure | Result |
|---|---|
| Write 300 orders (3 batches) | about 65 ms |
| Write 100 expenses | about 11 ms |
| All background functions settled for 300 orders (balances correct for every customer: 43 customers with debt, 43 debt orders) | about 2.0 s |
| New-order notification listener (limit 50) | read 50 |
| New-customer notification listener (limit 50, 50+ matches) | read 50 |
| Staff inbox listener (limit 50, 60 matches) | read 50 |
| Cloud Functions instance cap | global `maxInstances: 3`; three heavy admin jobs set 1; none above 3 |
| 10 simultaneous New Gallon orders | about 0.5–0.9 s, 5 succeed |
| 10 simultaneous staff Confirms | 1 succeeds, 9 told "already updated" |

The emulator is faster than production and does not enforce the instance
cap, so these numbers show correctness under load, not production latency.

**Delivery screen lag (item 4).** Measured before changing anything:

| Step behind one status tap | Emulator | What it means in production |
|---|---|---|
| Status transaction (read + write) | ~25 ms | 2 server round trips |
| `statusHistory` write (was awaited) | ~15 ms | 1 more round trip before the button freed — now not awaited |
| Change visible in the staff list | ~25 ms | listener round trip |
| `placeRefillOrder` callable, warm | ~30 ms | warm call; cold starts are not modelled by the emulator |

The main cost was on the screen itself, not the network: Delivery listened to
**every live order ever** and **every customer**. Each change re-built every
card, and each status tap caused at least two full rebuilds: the order
change, then the customer balance update written by the server. Fixes: two
small queries (in-progress orders, plus orders finished today) applied one
changed document at a time; customer updates only rebuild when a field the
cards show changes; each card is cached and rebuilt only when its own data
changed; the tapped card shows the next status at once; the GCash QR and
account details are loaded once per session. The app now prints `[perf]`
lines in the browser console (write time, time until visible, snapshot apply
time, build time and cards rebuilt, SMS call time), so production timings
can be read from a staff phone.

**Cold starts.** Status taps on the Delivery screen do not call Cloud
Functions (they are direct database transactions), so a cold start cannot
slow them. The two callables a user waits on are `placeRefillOrder` (refill
checkout) and `notifyCustomerSms` (Send Update SMS). Keeping one warm
instance each (`minInstances: 1`) at 256 MiB in asia-southeast1 is billed
at the idle rate around the clock. Our estimate is about **US$3–4 per month
per function (about US$7–8 for both)**; check the Cloud Run pricing page
before deciding. This was **not enabled**, and the global options are
unchanged (`maxInstances: 3`).

## 4. Do the numbers agree everywhere?

Before this work each screen computed money its own way. For example, the
Dashboard's "Revenue Today" counted only paid orders created today, Analytics
counted money collected later on the day the order was *created*, and the
Logbook's "unpaid" included orders still being delivered.

All screens now use one shared calculator (`lib/core/services/ledger_calc.dart`):

| Term | Meaning |
|---|---|
| Sales | Orders placed in the period that were not cancelled — paid or unpaid |
| Collected | Money actually received in the period, counted on the day it was paid (walk-ins and paper records count on their order date) |
| Unpaid | Orders handed over (delivered, picked up or completed) but not yet paid |
| Expenses | Expenses dated in the period |
| Net | Collected − Expenses |
| Gallons sold | Gallons in non-cancelled orders (free stamp rewards excluded) |
| Orders | Non-cancelled orders placed in the period |

**Paper logbook records** — one rule per screen, shown on screen:

| Screen | Logbook records | Label shown |
|---|---|---|
| Dashboard | Excluded | "Live orders only" |
| Orders (cards, chips, list) | Excluded | "All time · Live orders only" |
| Customer balances | Excluded | — (balances are debt from live orders) |
| Analytics (Day / Week / Month / Year, charts, CSV) | Included | "Includes logbook history" |
| Logbook | Included | "Includes logbook history" |
| Expenses | Not applicable | — |

**Test fixture.** One set of 11 orders and 4 expenses covers every case:
a paid New Gallon delivery, a delivered-but-unpaid refill, a pending order,
a cancelled (refunded) order, a walk-in, an order collected later on another
day, a paid and an unpaid paper record, a free stamp reward, a pick-up and a
previous-month order. Expenses fall on three different days, one of them
saved without a date. The expected totals were worked out by hand:

| Range | Logbook | Sales | Collected | Unpaid | Expenses | Net | Gallons | Orders |
|---|---|---|---|---|---|---|---|---|
| Oct 15 (day) | either | ₱710 | ₱675 | ₱105 | ₱320 | ₱355 | 8 | 5 |
| Oct 12–18 (week) | included | ₱920 | ₱850 | ₱140 | ₱320 | ₱530 | 14 | 8 |
| Oct 12–18 (week) | excluded | ₱745 | ₱710 | ₱105 | ₱320 | ₱390 | 9 | 6 |
| October (month) | included | ₱1,025 | ₱850 | ₱140 | ₱1,320 | −₱470 | 17 | 9 |
| October (month) | excluded | ₱850 | ₱710 | ₱105 | ₱1,320 | −₱610 | 12 | 7 |

All 16 calculator tests pass. They also confirm that:
- the seven days add up to the week, and the months add up to the year;
- chart bars add up to Sales;
- the Logbook's extra "paid this month" data is never counted twice;
- cancelled orders change nothing;
- an unpaid order counts as a sale but not as collected;
- money collected later counts on the day it was paid;
- a customer's balance contains only real debt.

## 5. Bugs found and fixed

| Found by | Problem | Fix |
|---|---|---|
| E2E concurrency test | With 5 gallons in stock and 10 buyers at once, only **1** order went through; the other 9 saw "You don't have permission". The losing purchase was correctly refused by the stock rule, but the app did not retry. | The purchase now retries automatically on that conflict; 5 buyers succeed and the rest see "Not enough in stock". Security rules unchanged. |
| E2E logbook test | Editing a paid paper record awarded loyalty stamps | Stamps are never awarded for logbook records |
| E2E SMS test | With SMS switched off, nothing was logged | Logged as "disabled" |
| Audit | Editing an expense always failed — the rules had no "update" permission for expenses | Admin may edit expenses (rules tests added) |
| Audit | Old app versions that restore stock on cancel, combined with the new server restore, could add stock back twice | Server detects a restore already done by the app |
| Audit | Inventory items created before the "out in use" field existed blocked customer orders | Rules treat a missing value as 0 (stock conservation still enforced) |
| Audit | Missing database indexes for the per-order SMS history, the admin password-reset limits and the hourly auto-confirm job — these queries fail in production without them | Indexes added to `firestore.indexes.json` |
| Audit | The hourly auto-confirm job read **every** delivered order ever, every hour, and could fail beyond 500 orders | Reads only the last 7 days; writes in chunks |
| Audit | Gallon locations were rewritten on every order update (even SMS bookkeeping) | Only when the status or gallons change |
| Audit | CSV: dates had no year; a value starting with `=`, `+`, `-` or `@` could run as a spreadsheet formula; the Analytics file started with `===`, which Excel shows as an error in cell A1 | Dates like `2026-10-15 13:43`; risky values neutralised; safe section titles (unit tests added) |
| Audit | Staff had no "Open in Google Maps" | Added to delivery cards and order details |
| Numbers check | Screens disagreed on sales, collected and unpaid (see §4) | One shared calculator, labelled logbook rule |

## 6. Dead code and audit checklist

**Removed** (never opened or never called):
- Old SMS settings screen and old SMS log screen (both replaced by the
  current SMS screen).
- Unused sidebar and button widgets, and an unused Firebase options file.
- Eight unused database helper functions.
- The legacy "points" system. It was written on every paid order but never
  shown — loyalty runs on stamps. Order history now says "+N stamps earned".

**Checked and working:**
- Every server function the app can call has a button or screen that calls it.
- Background functions are idempotent (they use "already done" flags) and
  cannot trigger each other in a loop.
- No Cupertino (iOS-style) icons are used.
- The Delivery list is newest first.
- The customer list is paginated.
- Every cash-tendered field has the change cap.
- Every error a user can see goes through the friendly-error formatter.
- Every saved setting is read somewhere.

**Kept on purpose:**
- `registeredFrom` on gallons (which order created the gallon) is written
  and not displayed. It is an audit trail.
- Old `points` values remain on existing customer records; nothing reads them.
- The rule that lets an old app version restore stock when cancelling stays
  until every phone has the current version. The server now guards against
  double counting.

## 7. Known limitations

- **Emulator connection error in the load test.** In 1 of 7 runs this session,
  section k (300 orders) failed with "Failed to get documents from server".
  That is the Node test client's connection dropping under load, not an app
  error. Re-running passed. The two final runs passed 48 / 48.
- **The emulator is not production.** It does not enforce indexes or the
  instance cap, it handles conflicting writes slightly differently, and it
  runs on one machine. The retry added in §5 is correct either way.
- **The hourly auto-confirm job is not run by the emulator.** Its query was
  reviewed and fixed, but not executed in a test.
- **No real SMS was sent**, so message delivery to phones was not tested.
- **Screens were not clicked through by an automated tester.** The
  end-to-end tests send the same database writes the app sends (copied
  field-for-field from the app code), and the screen numbers come from the
  tested shared calculator. A future change to the app's write code must be
  mirrored in `functions/test/e2e/harness.ts`.
- **Live-data checks still to do after deploying.**
  - Run Settings → Recompute balances → Dry run.
  - An earlier guess blamed one customer's high stored balance (₱4,385) on
    paper logbook records. Paper records are saved without a customer, so
    they cannot be the cause. A stale stored value is more likely, and the
    dry run will show it.
  - Run Settings → Find duplicate gallon orders to list duplicates created
    before server-side refill placement.

## 8. Live-testing fixes and money handling (Prompt 1)

| Item | Change | Checked by |
|---|---|---|
| Reward bug | Rewards are their own category "Reward" (with the item), ₱0, never earn stamps, deduct the right stock item (none if there is no stock record, with a note), and show "Reward · item" everywhere. Analytics, Logbook and the calculator count "Rewards redeemed" separately, outside sales and gallons. Admin dry-run/apply backfill. | e2e i2–i4, rules, calculator tests |
| Customer notes | Shown on staff Orders cards and table, Delivery cards, order details, receipts and the thermal label (long notes are shortened, with "View note") | analyze; manual layout |
| Cash + Delivery | "How much will you pay with" is required, with an "Exact amount" button; range checked by rules / server (≥ total, ≤ total + change cap) | e2e l1–l2, rules, refill tests |
| Delivery lag | See §3 | e2e timing, `[perf]` logs |
| Dashboard | Tablet 3 cards per row, phone 2; equal heights; no mid-word wraps; "Sales today" (orders placed today) and "Cash received today" (including old balances), each with an (i) explanation; "● Live · updated hh:mm" | browser tests |
| GCash | "Amount sent" at checkout; overpayment → Confirm overpayment → Change given (recorded with staff and time); refunds Pending → Mark refunded (method, GCash ref, amount, staff, time); "GCash adjustments" list (pending vs done) on Orders | e2e l3–l5, rules, calculator tests |
| Partial payment | Collect payment accepts part of the balance; the order stays Unpaid until fully paid; stamps only when fully paid; balances and the credit limit use what is still owed; the customer profile shows "Remaining balance" with a per-order breakdown | e2e l6–l7, rules, calculator tests |

**How money is recorded.** Every payment, change and refund is a separate
entry on the order (`payments`), with amount, method, staff and time.
The shared calculator counts each entry on the day it happened. So a refund
reduces cash on the refund day, GCash change reduces cash when handed over,
and a partial payment counts only what was received that day. Orders with no
entries (all older orders) are counted as before. Rules make the entries
append-only. Customers cannot set any of these fields. A recorded refund
cannot be changed.

## 9. Archive, audit, staff roles, sessions, auto logout, paging, layout (Prompt 2)

### 9.1 What was added and how it was checked

| Item | Change | Checked by |
|---|---|---|
| Recycle bin | Deleting is now **archiving**. The `archiveItem` function moves the record (order, logbook record, customer, expense, gallon, staff account) to `archive/{collection}__{id}` in one transaction, with who, when, role and reason. Archived records leave every list, search, count and ledger total automatically, because they are no longer in the original collection. Archived customer and staff accounts are also disabled in Auth. Admin → Archive has a type filter, search, Restore, Delete permanently and Empty archive (you must type `EMPTY ARCHIVE`). Staff (Cashier and Staff (all)) may archive orders, logbook records, customers and gallons, but can never delete permanently. Security rules now block hard deletes for users, customers, orders, gallons and expenses. | e2e m) (7 tests), rules "archive" suite |
| 30-day purge | A daily job at 03:17 Manila time does a **dry run** unless the admin turns on Auto-purge (Admin → Archive). The page shows the last run (dry run or deleted, and how many items). "Preview purge" runs the same dry run on demand. | e2e m) purge test (dry run deletes nothing, then a real run deletes only items older than 30 days) |
| Audit log | `auditLog` is append-only: rules allow creating entries but never changing or deleting them. A client entry must name the signed-in user, their real role and the server time, and use a known action. Server functions log archive, restore, delete, empty, purge and recompute. The app logs payments, refunds, overpayment change, config changes, role and status changes, and "Sign out everywhere". Admin → Audit log has action and target filters and 10 entries per page. | rules "auditLog" suite, e2e m) |
| Staff roles | Cashier, Rider, Refiller and Staff (all). The role decides which screens appear in the menu and which buttons are shown (`StaffRole`, `Can`). The rules enforce it separately: only Cashier and Staff (all) may create orders or take payments; Refiller and Rider may change status but not money fields; only Staff (all) may change inventory totals (Cashier and Rider may only move stock between counts); Riders may only update a customer's verified/blocked flags. Staff cannot change their own role. | rules "staff roles" suite, `test/staff_role_test.dart`, e2e m) Rider/Refiller/Cashier test |
| Sessions (newest login wins) | Signing in writes a new `activeSessionId` on the user. Every other device sees it change and signs out with "Your account was signed in on another device." Order writes carry `sessionId`, and the rules reject a write from an old session. Callables check the session the same way (`requireSession`). Manage Staff shows the last device and time, and has "Sign out everywhere". | rules "sessions" suite, e2e n) (2 tests) |
| Auto logout | Customers are signed out after 30 minutes of inactivity and staff and admins after 15. Both values can be changed in Payment Settings → Auto logout. A "Stay signed in?" dialog counts down the last 60 seconds. | `test/inactivity_timer_test.dart` |
| Toolbar and paging | One shared toolbar: search, sort, filters with counts, date presets or a custom range, and Clear all. Paging comes from the server (`PagedQuery`: `count()`, `startAfter`/`endBefore` + `limitToLast`, First/Prev/Next/Last). There are 10 rows per page on admin and staff lists, 5 on Delivery and 10 on customer screens. Orders and Delivery show a live "In progress" section above the paged history. Rows are two lines. Orders shows totals from `count()`/`sum()` aggregates. The QR registry adds grouping by customer and bulk label printing. Search uses `searchKeys`, kept up to date by triggers; the `backfillSearchKeys` callable fills older records. 99 indexes are in `firestore.indexes.json`. | e2e o) (3 tests, 23 orders: `count()`, pages forward with `startAfter` and back with `endBefore` + `limitToLast`, aggregate sums, a filter change resets the total, search by order code and phone) |

**Logbook and Expenses page in memory.** They load one month (bounded) and
show 10 rows per page from that month. Their month totals must include every
record of the month, so they need the whole month anyway. All other lists page
on the server.

### 9.2 Responsive audit

Breakpoints: **≥ 1600** desktop · **1100–1599** laptop · **700–1099**
tablet · **< 700** phone.

**Method.** The app ran as a debug web build against the emulators
(`--dart-define=USE_EMULATORS=true`). The emulator-only hooks in
`lib/core/debug/test_hooks.dart` sign in from `?login=`, switch screens and
collect every Flutter layout error (RenderFlex overflow, unbounded size and
so on) with its source line. A normal build does not include them. Playwright
opened a fresh signed-in browser for every role × size combination and
visited 30 screens: 16 admin, 6 staff and 8 customer. It saved a screenshot
of each and recorded any layout error.

Sizes: 1280×720, 1366×768, 1440×900, 1536×864 and 1920×1080, each at 100 %,
125 % and 150 % zoom, plus 390×844 (phone) and 820×1180 (tablet). That is 17
sizes and 510 screen checks. Browser zoom was reproduced the way the browser
does it: the CSS viewport divided by the zoom, at a matching pixel density.
For example, 1280×720 at 150 % is 853×480.

**Found and fixed**

| Screen | Problem | Fix |
|---|---|---|
| Sidebar (all admin/staff screens) | Menu overflowed at the bottom on short windows (striped bar under "Archive") | Sidebar scrolls when shorter than the menu; profile stays pinned at the bottom otherwise |
| Analytics | Fixed row heights clipped charts and side panels on laptops | Natural heights, KPI rows by width, laptop stacks side panels, header wraps |
| Expenses | Body squeezed and overflowed at 1280×720 @150 %; phone KPI grid (fixed aspect ratio) clipped cards | Page scrolls below 640 px height (`MinHeightScroll`); phone KPIs are two-per-row at natural height |
| Logbook | Overflowed at 1280×720 and 1366×768 @150 %; phone month picker 0.5 px too wide; rows a fixed 56 px clipped wrapped chips | `MinHeightScroll`; month label flexible with ellipsis; rows have a minimum height |
| Archive | Auto-purge controls overflowed by 77 px on phone | Controls wrap under the description |
| Payment Settings | "Station & Payment Settings" header overflowed by 21 px on phone; switch tile ink invisible warning | Header text expands and wraps; tile wrapped in transparent `Material` |

**Result after fixes:** 0 layout errors in 510 checks (17 sizes × 30 screens). The screenshots were also checked by eye for clipping that Flutter does not report as an error.

### 9.3 Final runs (Prompt 2)

| Suite | Result |
|---|---|
| `flutter analyze` | No issues |
| `flutter test` | **101 / 101 passed** (adds staff roles and the auto-logout timer) |
| `flutter test --platform chrome test/web` | **7 / 7 passed** |
| `npm run test:rules` | **391 / 391 passed** (adds archive, auditLog, staff roles, sessions) |
| `npm run test:refill` | **13 / 13 passed** |
| `npm run test:e2e` | **60 / 60 passed** (adds m archive/audit, n sessions, o pagination) |
| Responsive audit (`tool/responsive_audit.js`) | **510 / 510 screen checks with no layout errors** after the fixes in §9.2 (the run before the fixes found 23) |

### 9.4 Limitations (Prompt 2)

- The responsive audit covers each screen's main view. Dialogs and sheets were
  not opened by the script. They use the existing scrollable dialog layout.
- Zoom was reproduced through viewport size and pixel density, not the
  browser's own zoom control. Flutter lays out the same way in both cases.
- The scheduled purge and the 03:17 schedule do not run in the emulator.
  `purgeArchiveNow` (the same code) was tested instead.
- Session takeover is enforced on order writes and callables. Other writes
  (for example inbox messages) are not session-checked by rules. The signed-out
  device stops writing as soon as its listener fires.
- The new composite indexes need `firebase deploy --only firestore:indexes`
  before the paged lists work in production. Nothing was deployed.
