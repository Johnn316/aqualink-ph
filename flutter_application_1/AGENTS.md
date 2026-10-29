# AquaLink PH — Agent Instructions

## Project summary

AquaLink PH is a Flutter Web + Firebase water-refill delivery app.

- **Firebase project (live):** `aqualink-ph`
- **Firebase project (emulator):** `demo-aqualink`
- **Region:** `asia-southeast1`
- **Stack:** Flutter Web, Firebase Auth, Firestore, Cloud Functions gen2 TypeScript (Node 22), Firebase Hosting
- **Portals:** Customer (`/`), Staff (`/staff`), Admin (`/admin`), Super Admin (flag in Admin portal)
- **Staff sub-roles:** Cashier, Rider, Refiller, Staff (all)

---

## Folder map

```
lib/
  core/
    analytics/        forecast.dart (WMA/MAPE), busy_time_helper.dart
    constants/        app_colors.dart, app_text_styles.dart, app_dimensions.dart
    debug/            test_hooks.dart  (emulator hooks, test login — never in release)
    models/           pricing_model.dart, staff_role.dart, credit_limit_model.dart, stamp_costs_model.dart
    orders/           order_debt.dart, order_filters.dart, order_flow.dart
    paging/           paged_query.dart
    routing/          url_sync.dart (web JS interop), url_sync_paths.dart (pure Dart)
    services/         auth_service.dart, branding_service.dart, firestore_service.dart,
                      household_service.dart, archive_service.dart, audit_service.dart,
                      ledger_calc.dart, new_customer_service.dart, new_order_service.dart,
                      new_inbox_service.dart, customer_order_notification_service.dart,
                      permissions.dart, current_user.dart
    session/          session_guard.dart, inactivity_timer.dart
    utils/            errors.dart (friendlyError), money_input.dart, ledger_calc.dart,
                      csv.dart, ph_phone.dart, date_format.dart, geolocation_web.dart,
                      maps_link.dart, sms_utils.dart, sort_utils.dart
    widgets/          shared UI widgets (status_badge, list_toolbar, pagination, dialogs…)
    legal/            legal_text.dart
  features/
    admin/screens/    dashboard, orders, delivery, customers, inventory, analytics,
                      logbook, expenses, sms, archive, audit_log, manage_staff,
                      password_resets, payment_settings, faq, trust, branding
    analytics/        analytics_screen.dart
    auth/screens/     login, register, force_password_change
    customer_portal/  home, order, my_gallons, history, track, rewards, messages, profile
    customers/        customers_screen.dart
    dashboard/        dashboard_screen.dart
    delivery/         delivery_screen.dart
    expenses/         expenses_screen.dart
    household/        household_model.dart, household_service.dart, join_household_screen.dart
    inventory/        inventory_screen.dart, inventory_model.dart
    logbook/          logbook_screen.dart
    messaging/        staff_conversations_screen.dart, customer_messages_screen.dart
    orders/           orders_screen.dart, order_model.dart
    qr_tracking/      qr_screen.dart, gallon_model.dart
    sms/              sms_screen.dart
  layout/
    main_layout.dart      (staff + admin, IndexedStack nav)
    customer_layout.dart  (customer portal, IndexedStack nav)
  main.dart
  main_seed.dart

functions/src/
  index.ts        Cloud Function exports (placeRefillOrder, session, queue, busyTimes,
                  storeHours, dailyCapacity, analytics, closure, welcome message CF)
  refill.ts       placeRefillOrder callable logic
  session.ts      session management
  sms.ts          UniSMS/Semaphore wrapper (dry-run in emulator)
  archive.ts      archive callable
  search.ts       customer search callable
  secrets.ts      secret accessor helpers

functions/test/
  rules.test.js     Firestore security rules tests (391)
  refill.test.js    placeRefillOrder e2e tests (13)
  e2e.test.js       end-to-end emulator tests (61)

firestore.rules
firestore.indexes.json
web/index.html        (CSP, splash, printReceiptHtml JS function)
docs/                 system-test-report.md, HANDOVER.md
```

---

## Architecture rules

### Firestore streams
- **Create streams ONCE** in `initState()` or a service singleton. Store as a field; cancel in `dispose()`.
- **Never** create a stream inside `build()`, a getter called from `build()`, or a `StreamBuilder` with an inline `.snapshots()` call.
- **Never** cancel and recreate a listener for the same query while the widget is still alive.
- Tab screens are mounted in an `IndexedStack` — they stay alive while the user navigates, so their listeners are not recreated on tab switches.
- Config docs (`settings/storeHours`, `settings/closure`, `config/branding`, `config/trust`, `config/faq`, `stats/queueCounter`) are managed by app-wide services (`BrandingService`, `FirestoreService`), not by individual screens.

### Data access
- Always use `data() ?? {}` (with defaults) when reading Firestore document snapshots — never assume fields exist.
- Rules: use `.get()` for optional fields to avoid `KeyError`.

### Counters
- Use `FieldValue.increment()` or `runTransaction()` for all counters (queue number, daily capacity, inventory counts, reward stamps).

### Server-only fields
These fields are written only by Cloud Functions or Firebase Admin SDK — never by the Flutter client:
`queueNumber`, `sessionId` (on login), `createdAt` (server timestamp), `dailyCapacity_DATE` counter, `busyTimes`, `welcomeMessageSent`.

### Session handling
- Each login writes a new `sessionId` to the user document.
- `SessionGuard` detects a mismatch: cancel ALL Firestore listeners first, then sign out once (guarded by `_signingOut` boolean), then show "signed in on another device".
- The device that just signed in keeps its data; only the old device is signed out.
- Session touch is debounced (at most once every few minutes); never called from `build()`.

### Error display
- `friendlyError(e)` in `lib/core/utils/errors.dart` maps Firebase error codes and SDK internals to user-safe messages.
- Raw SDK error text must never appear in the UI. Map unknown Firestore internals to "Something went wrong. Please refresh and try again."

### Money
- `MoneyInput` / `PesoInputFormatter` for all currency fields.
- `LedgerCalc` for all balance computations.

### Pagination
- `ListToolbar` + server-side pagination: 10 items/page for most lists, 5 items/page for Delivery.
- `PagedQuery` handles Firestore cursor-based pagination.

### URL routing
- `UrlSync` (web JS interop) + `UrlSyncPaths` (pure Dart) handle `history.pushState/replaceState` and `popstate`.
- No router library. Each layout reads URL on mount, pushes on navigation.

### Branding
- `BrandingService` streams `config/branding`; `businessName` defaults to `"Edelycalie"` until loaded.
- Never hardcode `"Edelycalie"` in UI — always use `BrandingService.businessName`.

### Archive
- Records are never deleted. Use `ArchiveService` to soft-delete (move to archive).

### Audit log
- Write to `logs/audit` for sensitive actions (gallon replacement, damage, role changes).

### Refill orders
- Must go through the `placeRefillOrder` Cloud Function callable. Client never writes order documents directly.

---

## NEVER

- Deploy to Firebase (`firebase deploy`) — the owner deploys manually.
- Use project `aqualink-a2964` (an old project). Only `aqualink-ph` (live) or `demo-aqualink` (emulator).
- Put the UniSMS/Semaphore API key in Flutter code, client config, or env. Cloud Function environment only.
- Call real UniSMS — always dry-run in emulator (`sms.ts` checks `process.env.FUNCTIONS_EMULATOR`).
- Weaken `firestore.rules` to make tests pass.
- Run `npm audit fix --force` (can silently break CF deps).
- Migrate production data without a dry run.
- Log IP addresses.
- Let admins see or set permanent customer passwords.
- Remove global function options (`maxInstances: 3, region: 'asia-southeast1'`).
- Push to git (`git push`) — the owner pushes.

---

## Commands before finishing any task

```powershell
# Java 21 (required for e2e tests via Firebase emulator)
$env:Path = "C:\Program Files\Android\Android Studio\jbr\bin;" + $env:Path

flutter analyze          # must be 0 issues
flutter test             # must all pass

cd functions
npm run build            # TypeScript compile check
npm run test:rules       # Firestore rules tests
npm run test:refill      # refill callable tests
npm run test:e2e         # end-to-end emulator tests
cd ..
```

## Production build

```powershell
flutter build web --release
```

Pass `--dart-define=BUILD_TIME=$(date -u +%Y%m%d-%H%M)` to stamp the build (optional but recommended).

---

## Report format

Reply with:
- Commit hash(es)
- Root cause per fix (1 sentence)
- Test counts: `flutter test N ✓ · rules N ✓ · refill N ✓ · e2e N ✓`
- Anything not done
