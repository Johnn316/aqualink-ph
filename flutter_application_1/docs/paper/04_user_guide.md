# User Guide — AquaLink PH

**Edelycalie Water Refilling Station**  
Version: 1.0 | Platform: Web (aqualink-ph.web.app)

---

## Overview

AquaLink PH has three separate portals accessed via different URL paths:

| Portal | URL | Who uses it |
|---|---|---|
| Customer Portal | `/` (root) | Registered customers |
| Staff Portal | `/staff` | Station staff |
| Admin Portal | `/admin` | Station owner / administrator |

All portals open a Login screen. Navigate to the correct portal URL before logging in.

---

## Part 1 — Customer Portal

### 1.1 Creating an Account

1. Navigate to the registration URL (e.g. `https://aqualink-ph.web.app/register`).
2. Enter the **Team Access Code** provided by the station. This code gates registration to authorised customers only.
3. Fill in: First name, Last name, Email address, Phone number, Delivery address, Password (minimum 8 characters), Confirm password.
4. Check the **I accept the Terms and Conditions** checkbox.
5. Tap **Create Account**.

> **Notes:**
> - The Team Access Code is required; registration cannot proceed without it.
> - Each phone number can only be registered once.
> - Your email address is used to log in; it cannot be changed after registration.
> - If registration fails partway through, the system automatically removes the incomplete account so you can try again with the same email.

---

### 1.2 Logging In

1. Navigate to the customer portal URL.
2. Enter your email and password.
3. Tap **Log In**.

> If you see "Account deactivated", contact the station for assistance.

---

### 1.3 Home Screen

The Home screen shows:
- A welcome message with your name.
- A summary of your current active orders and their statuses.
- Quick links to place a new order or view your gallon containers.

---

### 1.4 Placing an Order

1. Tap **Order** in the navigation menu (or bottom tab on mobile).
2. Select the **Order Category**:
   - *New Gallon* — you are ordering a new 5-gallon container.
   - *Refill* — you are returning empty gallons to be refilled.
3. Enter the **Quantity** (1 to 50 gallons).
4. Select the **Order Type**:
   - *Walk-in* — you will come to the station.
   - *Delivery* — the station will deliver to your address.
   - *Pick-up* — you will pick up from the station after preparation.
5. Select the **Payment Method**:
   - *Cash* — pay in person.
   - *GCash* — pay via GCash; you will be required to enter a **GCash Reference Number**.
   - *COD* — pay cash when the order arrives.
6. Optionally add a note (e.g. gate code, landmark).
7. Tap **Place Order**.

Your order will appear in the system with a status of **Pending**.

---

### 1.5 Tracking an Order

1. Tap **Track** in the navigation.
2. Your active orders are listed. Tap any order to see the full status timeline.

**Status lifecycle (delivery refill):**

```
Pending → Confirmed → On the Way to Pick Up → Gallons Collected
        → Refilling → In Transit → Delivered
        → Cancelled (at any pre-completion step)
```

**Status lifecycle (walk-in / pick-up):**

```
Pending → Refilling → Ready for Pickup → Picked Up / Completed
        → Cancelled (while Pending only)
```

You will receive an **SMS notification** on your registered phone number at key status changes (if your network is Globe or DITO).

---

### 1.6 Cancelling an Order

You can cancel an order only while it is in **Pending** status.

1. Go to **Track** or **History**.
2. Open the Pending order.
3. Tap **Cancel Order**.
4. Enter a reason and confirm.

Once an order is Confirmed or beyond, contact the station directly.

---

### 1.7 My Gallons

The My Gallons screen shows all 5-gallon containers registered to your account. Each entry shows:
- Gallon code (e.g. `GAL-ABC123-01`)
- QR code
- Current status (Available / In Use)
- Fill count
- Condition (Good / Damaged)

---

### 1.8 Order History

The History screen shows all your past orders (including completed and cancelled), sorted by newest first. Tap any row to see full details.

---

### 1.9 Rewards Programme

Every completed order earns loyalty points. Verified customers can redeem points for rewards.

1. Tap **Rewards** in the navigation.
2. Your current point balance is displayed.
3. Browse available rewards and tap **Redeem** on the one you want.
4. Select the fulfilment type (Delivery or Pick-up).
5. Confirm — points are deducted immediately and a reward order is created.

> **Note:** Your account must be marked as **Verified** by station staff before you can redeem rewards. Visit the station or contact staff to be verified.

---

### 1.10 Messages

1. Tap **Messages** in the navigation.
2. Your conversation thread with station staff is displayed.
3. Type a message and tap **Send**.

Staff will respond in the same thread.

---

### 1.11 My Profile

1. Tap **My Profile** (last tab on mobile, or the profile icon).
2. Edit your name, phone number, or delivery address.
3. Tap **Save Changes**.

---

### 1.12 Logging Out

On the My Profile screen, scroll to the bottom and tap **Log Out**.

---

---

## Part 2 — Staff Portal

Access the Staff Portal at `/staff`.

### 2.1 Dashboard

The Dashboard is the first screen after login. It shows:

- **Today's Orders** — total orders placed today.
- **Today's Revenue (₱)** — sum of paid amounts today.
- **Active Deliveries** — orders currently In Transit.
- **Low Stock Alerts** — inventory items at or below reorder threshold.
- **7-Day Sales Chart** — bar chart of gallon quantities sold over the past 7 days.

The Dashboard updates in real time as orders are placed and status changes are made.

---

### 2.2 Orders

#### Viewing Orders

1. Tap **Orders** in the sidebar.
2. The list shows all orders, most recent first.
3. Use the filter tabs (All / Pending / Confirmed / In Transit / etc.) to narrow the list.
4. Tap any order row to open the **Order Detail** dialog.

#### Order Detail Dialog

The detail dialog shows:
- Order ID (`ORD-XXXXXX`), created date/time
- Customer name, contact (masked), address
- Order category, type, quantity, amount
- Payment method and status
- Status timeline (visual stepper)
- Action buttons appropriate to the current status

#### Advancing an Order

**Delivery orders** go through a multi-step workflow so the system tracks the driver's round-trip to collect empty gallons before refilling:

| Current Status | Button | New Status | QR scan required? |
|---|---|---|---|
| Pending | **Confirm** | Confirmed | No |
| Confirmed | **Head Out for Pickup** | On the Way to Pick Up | No |
| On the Way to Pick Up | **Mark Gallons Collected** | Gallons Collected | Yes — scan the customer's gallon(s) |
| Gallons Collected | **Start Refilling** | Refilling | No |
| Refilling | **Out for Delivery** | In Transit | No |
| In Transit | **Mark Delivered** | Delivered | No |

**Walk-in orders:**

| Current Status | Button | New Status |
|---|---|---|
| Pending | **Start Refilling** | Refilling |
| Refilling | **Ready** | Ready for Pickup |
| Ready for Pickup | **Picked Up** | Picked Up |

**Pick-up orders:**

| Current Status | Button | New Status |
|---|---|---|
| Pending | **Ready** | Ready for Pickup |
| Ready for Pickup | **Picked Up** | Picked Up |

#### Cancelling an Order

1. Open the order detail.
2. Tap **Cancel Order** (visible at any pre-completion status).
3. Enter a cancellation reason.
4. Confirm.

#### Sending an SMS Notification

1. In the order detail, tap **Notify** (envelope icon).
2. The system sends an SMS to the customer for the current order status.
3. You can send a maximum of **30 manual SMS per day**.

---

### 2.3 QR Tracking

#### Viewing Gallons

1. Tap **QR Tracking** in the sidebar.
2. The gallon list shows all registered containers with status, customer name, fill count, and condition.

#### Registering a New Gallon

1. Tap **Register Gallon** (+ button).
2. Enter the gallon code or use the camera to scan an existing QR.
3. Assign to a customer (search by name or AQ-code).
4. Tap **Save**.

The QR data is stored as `AQUALINK:GAL-XXXXXX-01:customerId`.

#### Printing QR Labels

1. Select one or more gallons using the checkboxes.
2. Tap **Print Labels**.
3. The browser print dialog opens with an A4 sheet of 12 labels (3 columns × 4 rows).
4. Send to your printer.

---

### 2.4 Delivery

The Delivery screen shows all orders currently in transit and those ready for pickup, grouped for driver management.

1. Filter by status (In Transit / Collected).
2. Tap a delivery row to see full details.
3. Use the action button to mark as **Delivered** or flag an issue.

---

### 2.5 Inventory

#### Viewing Stock

1. Tap **Inventory** in the sidebar.
2. Items are listed with total, available, in-use, damaged counts, and a status badge:
   - **OK** — above reorder level
   - **Low** — at or below reorder level
   - **Out** — no available stock

#### Updating an Item

1. Tap the edit icon on an inventory item.
2. Adjust the quantities.
3. Set the **Reorder Level** — the system will flag Low when `available ≤ reorderLevel`.
4. Tap **Save**.

---

### 2.6 Customers

#### Viewing Customers

1. Tap **Customers** in the sidebar.
2. Search by name, phone, or AQ code.
3. Filter by type (All / Verified / Blocked).

#### Customer Detail

Tap a customer row to view full profile, order history summary, gallon list, and point balance.

#### Blocking / Unblocking

1. Open the customer detail.
2. Tap **Block** or **Unblock**.
3. Confirm.

Blocked customers cannot place new orders.

---

### 2.7 Inbox (Messages)

1. Tap **Inbox** in the sidebar.
2. A list of all customer conversations is shown (unread first).
3. Tap a conversation to open the message thread.
4. Type a reply and tap **Send**.

---

### 2.8 SMS Log

1. Tap **SMS Log** in the sidebar.
2. A full log of all SMS attempts is shown with:
   - Order ID, customer name, phone (last 4 digits)
   - Status, template used
   - Whether the send was auto or manual
   - Outcome (success / failed) and reason

---

---

## Part 3 — Admin Portal

Access the Admin Portal at `/admin`. Admin can do everything Staff can, plus the following.

### 3.1 Analytics

1. Tap **Analytics** in the sidebar.
2. The screen shows:
   - Monthly revenue chart (line/bar)
   - Monthly order volume
   - Expense breakdown by category
   - Net profit (revenue − expenses)
   - **Revenue Forecast** for next month: forecast value (₱), confidence range (±), and backtest accuracy percentage

> **Forecast requirements:** at least 2 qualifying months of order data (months with fewer than 50 % of peak-month order count are excluded as sparse data).

---

### 3.2 Expenses

1. Tap **Expenses** in the sidebar.
2. The list shows all recorded expenses sorted by date.
3. Tap **Add Expense** to log a new expense:
   - Amount (₱)
   - Category: Supplies, Utilities, Maintenance, Labor, Rent, or Other
   - Description
   - Date
4. Tap **Save**.

Expenses feed into the Analytics net profit calculation.

---

### 3.3 Logbook

The Logbook is used to manually enter historical or offline sales records — orders that were taken on paper before the system was deployed, or transactions that occurred without internet access.

**Entering a logbook record:**

1. Tap **Logbook** in the sidebar.
2. Select the **date** of the original transaction (defaults to yesterday).
3. Fill in: Customer name, Contact (optional), Address (optional), Order type (Walk-in / Delivery / Pick-up), Category (New Gallon / Refill), Quantity, Amount (₱), Payment method, Payment status (Paid / Unpaid), and any Notes.
4. Tap **Save Record**.

All logbook entries are flagged as historical records (`isHistorical: true`) and are included in analytics calculations but excluded from the operational order workflow — they cannot have their status advanced and do not trigger SMS.

**Viewing records:**
- Use the **← / →** arrows at the top to navigate between months.
- Records are listed in a paginated table showing date, customer, quantity, amount, and payment status.

---

### 3.4 SMS Alerts (Configuration)

1. Tap **SMS Alerts** in the sidebar.
2. Configure the following:

| Setting | Description |
|---|---|
| **Enable SMS** | Toggle to turn the entire SMS system on or off |
| **Sender ID** | Custom registered Sender ID (leave as "Unisoft" for the default Globe/DITO ID) |
| **Include tracking link** | Only available when a custom Sender ID is registered; adds a tracking link to messages |
| **Station website URL** | Used in tracking link SMS reminders |
| **Message templates** | Customise the SMS text for each status type (On the Way to Pick Up, In Transit, In Transit Refill, Ready for Pickup, Delivered) |

3. Tap **Save**.

> **Important:** Tracking links will only be included if a registered (non-default) Sender ID is set. The system enforces this rule server-side even if incorrectly configured.

---

### 3.5 Manage Staff

1. Tap **Manage Staff** in the sidebar.
2. The list shows all staff accounts with their name, email, and status.

#### Adding a Staff or Admin Account

1. Tap **Add Staff / Admin** (expand the form at the top of the screen).
2. Enter: First name, Last name, Email, Contact number, Password (minimum 8 characters).
3. Select the role: **Staff** or **Admin**.
4. Tap **Create Account**.

The account is created with the chosen role. Staff log in at `/staff`; admins at `/admin`. The creating admin remains signed in throughout.

#### Deactivating a Staff Account

1. Tap the three-dot menu (⋮) on a staff row.
2. Select **Deactivate**.
3. Confirm.

The account is marked `active: false`; the staff member cannot log in but their historical records are preserved.

---

### 3.6 Password Resets

Use this function when a customer cannot access their account and contacts the station for help.

1. Tap **Password Resets** in the sidebar.
2. Tap **Reset Password**.
3. Search for the customer by name or AQ code.
4. Perform identity verification — check each of the following that applies:
   - ✓ Phone number matches record
   - ✓ Address matches record
   - ✓ Can describe a recent order
5. Tap **Generate Temporary Password**.
6. The system generates an 8-character temporary password (no ambiguous characters) and displays it **once**.
7. Verbally communicate the temporary password to the customer.

The customer will be required to change their password the next time they log in.

> **Rate limits:**
> - Maximum **3 resets per customer** within 24 hours
> - Maximum **10 resets per admin** per day

The Password Resets log below the form shows all past reset events with the admin who performed them and the verification checks completed.

---

## Appendix A — Order Status Reference

| Status | Meaning | Order types |
|---|---|---|
| Pending | Order placed; awaiting staff confirmation | All |
| Confirmed | Staff confirmed; delivery driver preparing to head out | Delivery |
| On the Way to Pick Up | Driver is heading to customer to collect empty gallon | Delivery (refill) |
| Gallons Collected | Driver has collected the empty gallon and returned to station | Delivery (refill) |
| Refilling | Gallon is being refilled at the station | Delivery (refill), Walk-in |
| In Transit | Filled gallon is on the way to the customer | Delivery |
| Ready for Pickup | Order ready; customer can collect at the station | Walk-in, Pick-up |
| Delivered | Order delivered to customer's address | Delivery |
| Picked Up | Customer collected the order from the station | Walk-in, Pick-up |
| Completed | Order fully completed and closed | All |
| Cancelled | Order cancelled (by customer while Pending, or by staff) | All |

---

## Appendix B — Customer Code (AQ-XXXXXX)

Every customer is assigned a unique display code in the format `AQ-XXXXXX` (e.g. `AQ-7K2M9P`). This code is derived from the customer's account ID using a deterministic hash — it never changes and can be used to identify a customer when searching or when the customer calls in for support.

---

## Appendix C — SMS Coverage

AquaLink PH SMS notifications use the **UniSMS** provider with the **Unisoft** Sender ID, which covers:
- ✅ Globe subscribers
- ✅ DITO subscribers
- ❌ Smart / TNT / Sun subscribers (not supported with the default Sender ID)

To enable SMS for Smart/TNT/Sun customers, the station owner must register a custom Sender ID with UniSMS that supports all networks, and update the Sender ID in SMS Alerts configuration.

---

## Appendix D — Browser Print Tips

When printing QR labels or receipts, set your browser's print settings to:
- **Paper size:** A4
- **Margins:** None (or Minimum)
- **Scale:** 100 %
- **Background graphics:** Enabled

This ensures the labels print at the correct ~5 × 5 cm size on the A4 grid.
