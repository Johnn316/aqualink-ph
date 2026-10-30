# AquaLink PH — Final Defense Questions and Answers

Answers are intentionally short and accurate. Add detail only when the panel asks.

## Objectives and business value

1. **What business problem does AquaLink PH solve?**  It centralizes gallon identity, orders, delivery status, payments and reports that were previously split across paper and informal messages.
2. **Did you accomplish the General Objective?**  The integrated local system is demonstrable, but real-world outcomes and the deployed production environment still require station acceptance; we classify it Partial, not a guaranteed business result.
3. **Which objective is strongest?**  Integrated delivery and transaction management: one order is visible across Customer, Staff and Admin, with trusted status/payment workflows.
4. **Which objective is only partial?**  QR traceability, because current state and order history exist but every physical scan/handoff is not an append-only event; analytics outcomes also depend on complete source data.
5. **How does it reduce human error?**  Required fields, server validation, transactions, idempotency, role authorization, shared records and auditable payment/status evidence reduce risk; they cannot prevent unrecorded physical activity.

## Ordering and delivery

6. **Are deliveries GPS-tracked?**  No. Staff updates order stages and Firestore synchronizes them to the customer. Maps open a saved address; there is no live rider location.
7. **Do you optimize routes with AI?**  No. Same-address/day grouping helps staff organize stops, but staff chooses the route.
8. **What does realtime mean?**  Connected clients receive saved Firestore changes promptly. It is data synchronization, not OS push or continuous location tracking.
9. **How do you prevent duplicate refill orders?**  The callable uses a customer request id and a transaction; selected gallons are also locked against active orders.
10. **What is the maximum refill order?**  Ten distinct gallons online. The proposed two-gallon verified policy is deferred and not active.
11. **Why are Refill and New Gallon separate?**  Refill must verify owned/household gallons and locks through a trusted callable; New Gallon must deduct sellable inventory and later register new owned containers.
12. **Does pickup require an address?**  No. Delivery requires an address; pickup uses station handoff stages.
13. **What happens if the customer changes address later?**  Future orders use the current profile; an existing order keeps its own address/landmark/coordinate snapshot.
14. **What was the final gallon-status bug?**  The collection action wrote `At Station`, then the trigger changed only location to `Out for delivery`. The trigger now synchronizes both fields, and the customer display safely interprets older active records.
15. **Why show status and location?**  Status is operational container state; location describes the active refill stage. They now converge to consistent pairs.

## QR and inventory

16. **What is inside the QR code?**  A system-formatted gallon identity linked to its Firestore record; authorization controls what the signed-in staff user can read or change.
17. **Does scanning automatically record movement?**  No. It looks up identity/current context. The staff status action records the workflow transition.
18. **How do you handle a damaged gallon?**  Authorized staff records a reason; the trusted replacement flow derives ownership, adjusts inventory and writes audit evidence.
19. **Can a customer select another customer's gallon?**  UI filters help, but the refill callable independently verifies owner or household membership before creating the order.
20. **Can digital inventory be wrong?**  Yes if staff fails to record a physical event. The system provides controls and auditability; regular physical reconciliation is still required.

## Payments and finance

21. **Is GCash automatically verified?**  No. Customers enter reference/amount; staff compares it with station GCash history and records verification evidence.
22. **How are partial payments protected?**  A trusted callable re-reads current eligible balances, allocates oldest-first, rejects stale/invalid/overpayment cases and uses an idempotency key.
23. **What is Sales?**  Eligible order value created in the selected period.
24. **What is Collected?**  Net dated payment movements received in the selected period, including payment on older debt; refunds/change reduce it.
25. **Why can Sales and Collected differ?**  Current sales may be unpaid, and current collections may settle older orders.
26. **What is Net cash result?**  Collected minus recorded Expenses. It is not full accrual-accounting profit.
27. **How is Outstanding calculated?**  Eligible handed-over order charge minus confirmed net payments. Customer/household aggregate fields are asynchronous projections of those records.
28. **Are printed receipts official?**  No. They are operational transaction receipts, not BIR invoices or official receipts.
29. **How does Logbook differ from Audit Log?**  Logbook is the business transaction ledger of system and manual historical orders; Audit Log records sensitive actor/action evidence.
30. **Can analytics double-count partial payments?**  The shared ledger reads signed payment movements and deduplicated order records; focused tests cover partial/full/refund/change scenarios. A live period still needs reconciliation.

## Analytics and forecasting

31. **Is the forecast AI?**  No. It is a deterministic three-month Weighted Moving Average with MAPE backtesting.
32. **Why 50/30/20?**  It weights recent completed months more heavily. With two qualifying months, weights rescale to 62.5/37.5.
33. **When is forecast unavailable?**  When fewer than two qualifying completed months remain after sparse-history filtering.
34. **What does forecast accuracy mean?**  It summarizes historical backtest error. It does not guarantee the next month.
35. **Why use median delivery time?**  Median is less distorted by long valid delays. Missing/inverted evidence is excluded and sample/exclusion counts are disclosed.
36. **What is order collection rate?**  Net payments currently attached to eligible orders created in the selected period divided by those orders' eligible charges.
37. **Does Exclude test orders also exclude test expenses?**  No reliable expense test marker exists, so the UI discloses that expenses remain included.
38. **Are historical records complete?**  Not guaranteed. The system can report the earliest stored history, not prove every later transaction was entered.

## Verification, rewards and household

39. **Is Firebase email verification the same as station verification?**  No. Email verifies email control; the customer `verified` flag represents the station's identity/business verification.
40. **Can unverified customers earn stamps?**  The current award trigger does not check verification. Do not claim otherwise.
41. **Can unverified customers redeem?**  No. Reward redemption checks the verified customer record transactionally.
42. **Why defer the new verification policy?**  Legacy records cannot be classified safely without a read-only audit and approved migration policy; both order-creation paths also need one trusted enforcement definition.
43. **What does a household share?**  Approved service visibility such as eligible gallons/orders/balance/address context. Accounts and reward stamps remain individual.
44. **Does one verified household member verify everyone?**  No. Verification is account-specific.

## Messaging, SMS and trust

45. **Are notifications push notifications?**  No. The system uses in-app realtime updates and SMS; dedicated mobile push is future work.
46. **Does SMS work on every Philippine network?**  Not with the current default UniSMS sender. Globe/DITO are supported; Smart/TNT/Sun are skipped/logged, so portal tracking is the fallback.
47. **Do FAQ changes send automatic messages?**  No. Admin publishes `config/faq`; Customer Home/Messages reads it. It does not alter unread messaging state.
48. **Does the app guarantee water safety?**  No. It publishes station-entered test/permit information. Authentic documents and regulatory compliance remain the station's responsibility.

## Security and testing

49. **Why have roles in both UI and backend?**  UI visibility improves usability; Firestore rules and callables enforce security even against a modified client.
50. **How do sensitive Admin actions work?**  The Admin re-enters the current password; the backend checks recent auth, active role/session, target policy and writes audit evidence.
51. **What happens on a second login?**  A new session id replaces the old one; the older device cancels listeners and signs out.
52. **What does Stay Signed In do?**  It renews inactivity only if the same authenticated, active session remains valid; revoked/expired sessions cannot be revived.
53. **Do emulator tests prove production?**  No. They verify logic, authorization and integration locally. Browser, provider, deployment configuration and real station data need acceptance tests.
54. **Did you load test the app?**  No formal throughput benchmark is evidenced. Responsive use was observed; `maxInstances:3` is a configuration limit, not a performance result.
55. **Why no production migration before defense?**  Stability and data safety. The verification migration needs classification, dry run, rollback and explicit owner approval.

## Closing question

56. **What is the most honest conclusion?**  AquaLink PH implements an integrated and well-tested operational workflow that can improve accountability, but its business impact depends on correct daily use, complete data and final production acceptance.
