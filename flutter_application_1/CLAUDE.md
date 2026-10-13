# AquaLink PH — Flutter Web App

## Stack
- Flutter Web + Firebase (Auth, Firestore, Hosting)
- Three roles: Admin, Staff, Customer (separate layouts)
- `web/index.html` hosts `printReceiptHtml(html)` JS function for receipt + label printing

## Layout rules

### Breakpoints
- Phone: < 600 px
- Tablet: 600–1024 px
- Desktop: > 1024 px

Detect with `MediaQuery.sizeOf(context).width < 600`.  
Tablet and desktop layouts are the existing layouts — **do not change them**.

### Phone rules
- **No multi-column tables.** Replace with expandable cards:
  - Collapsed: avatar + name + one key status badge (44 px tap target min)
  - Expanded: all other fields + action buttons
  - Destructive / rare actions in a `⋮` overflow `PopupMenuButton`
- **Stat cards:** 2-column `Wrap` or `GridView`; number on top, FULL label below — never ellipsized
- **Page header:** title + subtitle full-width; action buttons on their own row below (never `Row(title, button)` on a narrow screen)
- **Never** put a fixed-width badge or icon in a `Row` with text without `Expanded`/`Flexible` on the text
- **Minimum tap target:** 44 px (`SizedBox(height: 44, child: …)` or `MaterialTapTargetSize.padded`)
- **Text size floor:** never below `AppTextStyles.labelMd` (12 px) in any UI element

### Collapsed card disambiguation rule
On phone collapsed cards (Orders, Customers, Delivery, QR Tracking, Inbox list):
- Show **only** the customer name — no code/phone line
- **Exception:** if two or more visible rows share the exact same customer name, show the `AQ-XXXXXX` code on those rows only
- In expanded card / detail dialogs: always show code + masked phone (`•••• XXXX`) in the details section

### Tablet/desktop
Unchanged. Existing table-based layouts stay as-is.

## Naming & format
- QR data format: `'AQUALINK:GAL-XXXXXX-01:customerId'`
- Customer display code: `CustomerModel.codeFromId(id)` → `'AQ-XXXXXX'`
- Masked phone helper: `PhPhone.mask(contact)` → `'•••• XXXX'` (last 4 digits)

## Printing
Reuse `printReceiptHtml(html)` declared in `gallon_label_print.dart` via `@JS` interop.  
Label grid: A4, 3 × 4, ~5 × 5 cm per label, CSS `@page { size: A4; margin: 8mm; }`.

## Constraints
- **DO NOT deploy `firestore.rules`** — user deploys manually
- **DO NOT deploy to Firebase** without explicit user instruction
- `flutter analyze` must be clean after every change
- The string `'5-Gallon Container'` must remain UNCHANGED
- UniSMS/Semaphore API key lives in Cloud Function environment only — never in Flutter
