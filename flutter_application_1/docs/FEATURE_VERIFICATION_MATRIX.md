# AquaLink PH Feature Verification Matrix

Deployment status is **Not verified** throughout: the repository contains no authoritative evidence that the current local commits, rules, indexes and functions are the active production release.

| Feature | Role | Source file | Backend enforcement | Test evidence | Deployment status | Limitations |
|---|---|---|---|---|---|---|
| Registration/access code | Customer | `lib/features/auth/screens/register_screen.dart`, `lib/core/services/auth_service.dart` | Auth, customer/user writes and phone index rules | E2E registration; rules; Flutter validation | Not verified | Access code is present in client; no SIM ownership proof |
| Three-step onboarding | Customer | `customer_onboarding_screen.dart`, `customer_layout.dart` | Customer onboarding fields/rules | Flutter/E2E per final report | Not verified | Browser/device acceptance still needed |
| Login and portal routing | All | `login_screen.dart`, `main.dart`, layouts | Firebase Auth and role documents | URL/role/E2E tests | Not verified | Correct production account claims required |
| Single active session | All | `session_guard.dart`, `session_service.dart`, `functions/src/session.ts` | Callable writes session ID | E2E/report | Not verified | Newest login invalidates older app session |
| Inactivity logout | All | `inactivity_timer.dart`, layouts | Client timer plus sign-out | Flutter timer tests | Not verified | Configurable; defaults 30 min customer/15 min staff-admin |
| Profile/contact/location | Customer | `customer_profile_screen.dart`, `ph_phone.dart`, geolocation utility | Ownership/field rules | Phone unit tests; rules/E2E location | Not verified | Browser permission; format does not verify phone ownership |
| Customer search/manage | Staff/admin | `customers_screen.dart`, `functions/src/search.ts` | Role rules/callable | Rules/E2E/report | Not verified | Search quality depends on indexed fields |
| Refill order placement | Customer | `customer_order_screen.dart`, `functions/src/refill.ts` | Callable validates ownership, locks, pricing, hours, capacity, credit | 13 refill; E2E; rules | Not verified | 10-gallon online cap; network required |
| New-gallon purchase | Customer/staff | order screens, `functions/src/index.ts` | Rules, stock transactions/triggers | E2E/report | Not verified | Stock/config dependent |
| Quick Sale/walk-in | Cashier/staff/admin | `orders_screen.dart`, new order service | Role/rules and inventory/payment logic | E2E/report; limited direct UI evidence | Not verified | Operational entry accuracy required |
| Order lifecycle | Staff by sub-role | `order_flow.dart`, `orders_screen.dart`, `staff_role.dart` | Rules and triggers | Rules/E2E | Not verified | Different fulfillment sequences; concurrent refresh may be needed |
| Customer cancellation | Customer/staff | customer home/track, orders screen | Rules plus cancellation/refund triggers | Rules/E2E | Not verified | Only permitted state/fields; reward refund asynchronous trigger |
| Queue and daily capacity | Customer/staff | Firestore service, dashboard, `functions/src/index.ts` | Server counters/transactions | Flutter capacity/queue; E2E | Not verified | Date/time configuration and trigger availability matter |
| Store hours/closure | Customer/admin | payment settings, home/order, functions | Callable/config checks and scheduled reopen | Flutter hours/closure; E2E | Not verified | Scheduled execution timing not directly proven by suite |
| Delivery queue/grouping | Rider/staff/admin | `delivery_screen.dart` | Role/rules; order fields | E2E/report | Not verified | Grouping is not route optimization |
| Maps/location links | Staff/customer | `maps_link.dart`, delivery/customer screens | Coordinates governed by rules | Flutter utility/location E2E where documented | Not verified | No live rider tracking; external Maps availability |
| Gallon ownership/My Gallons | Customer/staff | my-gallons, QR model/screen | Ownership/household rules and triggers | Rules/E2E | Not verified | Proprietary QR format |
| QR scan/register/labels | Rider/refiller/staff/admin | `qr_screen.dart`, label widgets | Role/rules | Rules/E2E; limited browser UI evidence | Not verified | Camera/printing permissions and hardware vary |
| Inventory/restock | Refiller/staff/admin | `inventory_screen.dart` | Quantity bounds, transactions/increments | Rules/E2E/report | Not verified | Physical counts depend on staff entry |
| Damaged gallon/replacement | Authorized staff/admin | inventory/QR, `replaceDamagedGallon` in functions | Callable derives replacement and audit | Rules/E2E final report | Not verified | Cannot validate physical damage automatically |
| Cash payments | Cashier/staff/admin | payment dialogs, `ledger_calc.dart` | Authorized fields/rules | Ledger Flutter tests; rules/E2E | Not verified | Cash handling remains physical/manual |
| GCash record/adjustment | Cashier/staff/admin | payment settings/dialogs/adjustments | Rules and payment movements | Ledger/rules/E2E | Not verified | No gateway or automatic reference verification |
| Debt/credit limits | Customer/staff/admin | `order_debt.dart`, `credit_limit_model.dart`, rules/functions | Household-aware rule/callable checks and balance trigger | Rules/E2E/ledger tests | Not verified | Depends on complete payment movements |
| Receipt/invoice printing | Customer/staff | `receipt_dialog.dart`, `web/index.html` | None beyond source order access | Limited UI/manual evidence | Not verified | Operational receipt; no official BIR claim; browser printing varies |
| Stamp earning | Customer | `awardStampsForOrder`, rewards screen | Server trigger, idempotent flag, protected stamp field | E2E/report | Not verified | Trigger timing; only eligible paid completed sales |
| Reward redemption | Verified customer | rewards screen, `redeemRewardOrder` | Callable transaction reads cost/stock server-side | E2E/report | Not verified | Configurable costs and stock; stamps personal |
| Household create/invite/join | Customer | household service/screens, household callables | Callables enforce owner, expiry, max six and transitions | Rules/E2E/report | Not verified | Invite expires after 48 hours; owner approval required |
| Household shared visibility | Customer/staff | household service, stamping triggers, rules | Household IDs and rules | Rules/E2E | Not verified | Stamps excluded; old unstamped data may need documented backfill |
| In-app messages | Customer/staff | customer/staff message screens | Conversation/message ownership rules | Rules/E2E | Not verified | Not email/SMS; connectivity required |
| Welcome message | Customer | customer messages, `onCustomerCreated` | Server trigger/flag | E2E/report | Not verified | Trigger/deployment must be active |
| Automatic/manual SMS | Staff/admin/customer recipient | `sms_screen.dart`, `functions/src/sms.ts`, index triggers | Secret-backed functions, logs/rate limits | E2E emulator dry-run | Not verified | Smart/TNT/Sun skipped; real provider not tested locally |
| SMS configuration/credits | Admin | SMS/settings screens, SMS callable | Admin checks and secret-backed provider request | Rules/E2E limited | Not verified | Provider dashboard/sender identity external |
| Expenses | Admin | `expenses_screen.dart`, expense model | Admin-only rules | Rules/E2E/ledger tests | Not verified | Not full accounting/procurement |
| Logbook/historical records | Admin | `logbook_screen.dart`, order model, historical asset | Admin rules; excluded from operational triggers as applicable | Ledger/E2E/report | Not verified | Data gaps/provenance; no stamps/live workflow |
| Dashboard KPIs | Staff/admin | `dashboard_screen.dart`, ledger/analytics helpers | Read access/rules | Flutter analytics/ledger; E2E data | Not verified | Data completeness affects values |
| Operational analytics | Admin | `analytics_screen.dart`, `analytics_metrics.dart` | Admin reads/rules | Analytics unit tests; E2E/report | Not verified | Missing timestamps/history cause gaps |
| WMA forecast/MAPE | Admin | `forecast.dart`, analytics screen | Client computation over authorized data | Forecast unit tests | Not verified | At least two qualifying months; not a guarantee |
| Peak/busy hours | Customer/admin | busy helper, Firestore service, busy-time trigger | Server increments stats | Busy-time unit/E2E/report | Not verified | Counts orders, not waiting/service time; historical gaps possible |
| Manage Staff/sub-roles | Admin | `admin_manage_staff_screen.dart`, `staff_role.dart` | Admin rules/functions | Role/rules/E2E | Not verified | Admin cannot know permanent password |
| Temporary password/reset | Admin and target user | password-reset/force-change screens, `setTemporaryPassword` | Admin callable/Auth Admin SDK and audit log | E2E/report | Not verified | Customer profile must exist for force-change flag |
| Store/payment/pricing settings | Admin | `admin_payment_settings_screen.dart`, pricing/credit models | Config rules/callables | Rules/E2E/report | Not verified | Bad live config can affect operations; GCash remains manual |
| FAQ management/display | Admin/customer | `admin_faq_screen.dart`, home/help | Admin-write/public-authenticated-read rules | Rules/E2E final report | Not verified | `docs/FAQ_SEED.md` absent; content manually maintained |
| Quality/permit display | Admin/customer | `admin_trust_screen.dart`, customer home | Admin config rules | Rules/E2E final report | Not verified | Display does not certify authenticity/current validity |
| Branding | Super admin | `admin_branding_screen.dart`, branding service | Existing super-admin-only write rule | Rules/E2E final report | Not verified | Super-admin provisioning external/sensitive |
| Grouped responsive navigation | Staff/admin | `main_layout.dart`, `staff_navigation.dart`, URL paths | Role guard determines visible items | Flutter routing/role tests; 1366/390 checks | Not verified | Browser acceptance still needed; switch at 1024 px |
| Settings hub URLs | Admin/super admin | settings hub, URL sync paths | Role/super-admin guard | URL/role tests | Not verified | Inner Staff/Records subtabs share section URL |
| Archive/restore | Authorized staff/admin | ArchiveService/screen, `archive.ts` | Callable/rules and type allowlist | Rules/E2E/report | Not verified | Privileged permanent deletion exists; normal flow is soft archive |
| Audit log | Admin | AuditService/screen and function writes | Admin read; server/authorized writes | Rules/E2E/report | Not verified | Completeness depends on every sensitive path logging |
| Friendly error/recovery | All | `errors.dart`, main/web recovery hooks | N/A client safety behavior | Flutter/web tests; report | Not verified | Reload fallback does not correct underlying network outages |
| Firestore listener lifecycle | All | services/layout/screens, stream registry | N/A architecture | Analyzer/regression report | Not verified | Emulator/unit evidence cannot rule out every browser SDK issue |

## Features with limited or no direct evidence

- Real provider SMS delivery, credits and sender identity.
- Production deployment parity, production rules/indexes/functions and production data migration.
- Browser print layout on every target printer; official tax-document compliance.
- Camera/geolocation behavior across target phones and permission states.
- Scheduled functions executing on production schedule.
- Production load, latency, resilience and multi-user capacity.
- Permit/content authenticity and current legal compliance.
- Full accessibility and cross-browser manual acceptance.

## Source/manuscript conflicts

- Paper: Node 20; implementation instructions: Node 22.
- Paper: 1–50 online gallons; current UI/rules: 1–10.
- Paper: points; current implementation: stamps.
- Paper: 130 rules and manual-only Cloud Function/UI behavior; final evidence: 398 rules, 13 refill, 64 e2e, 201 Flutter.
- Paper: COD as a separate payment mode; source models operational cash-at-delivery without an external COD gateway.
- Paper: phone breakpoint below 600; current staff navigation switches at 1024.
