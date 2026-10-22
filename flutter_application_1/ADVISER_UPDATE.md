# AquaLink PH — Progress Update (October 8–14, 2026)

**Prepared for:** Capstone Adviser
**Prepared by:** John Mark Albino
**Date:** October 14, 2026

---

## Summary

The AquaLink PH web application is now live at **aqualink-ph.com** under a custom domain, accessible to both the water station operators and their customers through any web browser. Over the past week, development focused on completing the core operational workflows, hardening the security of the system, making the application fully usable on mobile phones, and improving how it performs under real-world usage. The application is now feature-complete for thesis demonstration purposes.

---

## Deployment & Access

- The application is hosted and live at **aqualink-ph.com** with a custom branded domain.
- The system is configured so that users always load the latest version of the application — no cached outdated pages.
- A branded splash screen (displaying the AquaLink logo) appears instantly when the page is opened, eliminating blank or broken-looking loading states.
- Users' dark/light theme preference is saved and restored automatically on every visit, including after new account creation.

---

## Data & Analytics

- The Analytics screen now shows three insight cards alongside the revenue chart:
  - **Forecast vs. Actual** — a six-month revenue backtest comparing projected versus recorded income.
  - **Busiest Days** — a bar chart of order volume by day of the week, helping the station plan staffing.
  - **Order Mix** — a breakdown of orders by product type and payment method.
- Administrators can navigate back to any calendar month (back to the earliest record on file) and export data as a spreadsheet.
- The dashboard's order count indicators now reflect all-time totals, not just recent activity.

---

## Ordering & Delivery Flow

- The **Refill workflow** is fully implemented end-to-end:
  - *Delivery orders:* Pending → Confirmed → On the Way to Pick Up → Gallons Collected → Refilling → In Transit → Delivered
  - *Pick-up orders:* Pending → Refilling → Ready for Pickup → Picked Up
- Staff can print a receipt directly from any order record.
- The **Quick Sale** feature (walk-in transactions) now detects out-of-stock items in real time and prevents the sale from proceeding.
- GCash payments require a reference number before the order can be submitted, ensuring payment traceability.
- When an order is cancelled, the corresponding inventory is automatically restored in a single atomic step — there is no risk of the stock count becoming incorrect if a network interruption occurs.

---

## QR Gallon Tracking

- Staff can print QR label sheets from the customer management screen — each A4 sheet holds 12 labels, each containing the QR code, gallon identifier, customer name, and brand line.
- Each gallon now tracks whether its label has been printed, with a visible printed badge and the print date.
- Gallons can be registered in bulk (up to 20 at a time) directly from a customer's record.

---

## Customer Experience

- New customers with no registered gallons are automatically guided to the "Get a New Gallon" step when they first open the order screen.
- After placing an order, customers see a full confirmation screen: order code, summary, payment instructions, and a "What happens next" step-by-step guide.
- The Track My Order screen reflects all delivery and refill statuses in real time.
- The order history screen shows a contextual message ("Your order is in progress") when a customer has an active order but no completed orders yet.
- All customer portal screens now have a full **phone-friendly layout** — no horizontal scrolling, appropriately sized tap targets, and properly stacked buttons.

---

## Staff & Admin Tools

- A new **Manage Staff** screen (admin-only) allows the station owner to create new staff or admin accounts, change account roles, and activate or deactivate accounts — all without needing to use the Firebase console.
- Staff can message customers in real time through the Inbox screen; the conversation list correctly handles customers who share the same name.
- Customer records now include a detail view with full contact information, date joined, terms acceptance date, last three orders, and a one-tap phone call shortcut.
- The Delivery screen includes an **Unblock Account** button so staff can lift a customer account block without switching to a separate screen.

---

## Security & Data Integrity

- **Legal compliance:** Registration now requires customers to accept the Terms and Conditions and Privacy Notice (aligned with RA 10173, the Data Privacy Act of the Philippines). The acceptance timestamp is recorded on the account.
- **Phone number enforcement:** All customer phone numbers are stored and displayed in Philippine format (+63). Existing records can be migrated with a one-click tool.
- **Staff account controls:** Deactivated staff or admin accounts immediately lose all elevated permissions across the entire system. An admin cannot deactivate their own account or remove the last active administrator, preventing lockout.
- **Public registration security:** The public registration page creates customer accounts only. Staff and admin accounts must be provisioned by the owner through the admin portal.
- **Double-action prevention:** Every button that writes data (confirming orders, marking deliveries, registering gallons, etc.) is disabled while the action is in progress, preventing duplicate submissions from accidental double-taps.

---

## Performance & Reliability

- The application now streams only active orders in real time; completed and cancelled orders are loaded on demand in pages, significantly reducing database reads.
- Long lists (orders, customers, delivery cards) render only the rows currently visible on screen, keeping the application responsive even with hundreds of records.
- Stream connections are created once per screen and reused — switching between screens no longer causes a loading spinner to flash.
- Dashboard indicators are computed from server-side aggregate counts rather than downloading all records, keeping costs proportional to usage.

---

## Panel Recommendations Addressed

| Recommendation | Status |
|---|---|
| Full mobile phone compatibility across all screens | ✅ Completed — all admin, staff, and customer screens adapted for phone widths |
| Terms & Conditions and Privacy Notice (RA 10173) | ✅ Completed — required checkbox at registration; acceptance date recorded |
| QR label printing for physical gallon containers | ✅ Completed — bulk printing with A4 grid layout |
| Real-time staff-to-customer messaging | ✅ Completed — inbox with unread counts and same-name disambiguation |
| Customer-facing order tracking with status visibility | ✅ Completed — all delivery and refill stages visible in the customer portal |
| Inventory integrity on order cancellation | ✅ Completed — atomic transaction ensures no partial writes |

---

## Next Steps

1. **User Acceptance Testing (UAT):** Conduct a structured UAT session with actual water station staff and customers using a survey instrument. Document feedback and address critical issues before the defense.
2. **Chapter 3 / ERD updates:** Revise the system documentation, data model diagrams, and use case descriptions to reflect features added during this phase (refill workflow, messaging, QR printing, terms consent).
3. **Final system testing:** Run end-to-end tests covering all four order types (New Gallon Delivery, New Gallon Pick-up, Refill Delivery, Refill Pick-up), the registration flow, and the admin staff management screen on both desktop and mobile browsers.
4. **Demo environment preparation:** Seed a realistic demo dataset (customers, orders, gallon records) and prepare a script for the thesis panel demonstration.
