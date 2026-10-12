import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/widgets/kpi_card.dart';
import 'package:flutter_application_1/core/widgets/payment_confirm_dialog.dart';
import 'package:flutter_application_1/core/widgets/receipt_dialog.dart';
import 'package:flutter_application_1/core/widgets/gallon_scan_dialog.dart';
import 'package:flutter_application_1/features/customers/models/customer_model.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

class DeliveryScreen extends StatefulWidget {
  const DeliveryScreen({super.key});
  @override
  State<DeliveryScreen> createState() => _DeliveryScreenState();
}

class _DeliveryScreenState extends State<DeliveryScreen> {
  Map<String, dynamic> _customerMap = {};
  StreamSubscription<QuerySnapshot>? _customerSub;
  late final Stream<QuerySnapshot> _ordersStream;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _ordersStream = FirestoreService.streamLiveOrders();
    _listenCustomers();
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    _customerSub?.cancel();
    super.dispose();
  }

  void _onTheme() => setState(() {});

  void _listenCustomers() {
    _customerSub = FirestoreService.streamCustomers().listen((snap) {
      if (mounted) {
        setState(() {
          _customerMap = {
            for (final d in snap.docs)
              d.id: d.data() as Map<String, dynamic>
          };
        });
      }
    });
  }

  // Relative for ≤24 h ("5m ago", "2h ago"), absolute for older ("Oct 2, 3:45 PM").
  String _relTime(DateTime? dt) {
    if (dt == null) return '—';
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1)  return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours   < 24) return '${diff.inHours}h ago';
    const mo = ['Jan','Feb','Mar','Apr','May','Jun',
                 'Jul','Aug','Sep','Oct','Nov','Dec'];
    final h    = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    final min  = dt.minute.toString().padLeft(2, '0');
    return '${mo[dt.month - 1]} ${dt.day}, $h:$min $ampm';
  }

  Widget _streamError() => Container(
    color: AppColors.bg,
    child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.cloud_off_outlined, size: 48,
          color: AppColors.muted.withValues(alpha: 0.5)),
      const SizedBox(height: 12),
      Text('Could not load delivery queue.',
          style: TextStyle(color: AppColors.text, fontWeight: FontWeight.w600)),
      const SizedBox(height: 4),
      Text('Check your connection and try refreshing.',
          style: TextStyle(color: AppColors.muted, fontSize: 12)),
    ])),
  );

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
      stream: _ordersStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) return _streamError();
        final allOrders = (snapshot.data?.docs ?? [])
            .map((d) => OrderModel.fromMap(d.id, d.data() as Map<String, dynamic>))
            .where((o) => !o.isHistorical)
            .toList()
          ..sort((a, b) {
            final ta = a.createdAt?.millisecondsSinceEpoch ?? 0;
            final tb = b.createdAt?.millisecondsSinceEpoch ?? 0;
            return ta.compareTo(tb); // oldest first — longest-waiting order dispatched first
          });

        final active = allOrders
            .where((o) =>
                o.type == 'Delivery' &&
                o.status != 'Delivered' &&
                o.status != 'Cancelled')
            .toList();

        final now = DateTime.now();
        final completedToday = allOrders.where((o) {
          if (o.status != 'Delivered' || o.type != 'Delivery') return false;
          final d = o.createdAt;
          return d != null &&
              d.year == now.year &&
              d.month == now.month &&
              d.day == now.day;
        }).length;

        final totalGallonsToday = allOrders
            .where((o) {
              if (o.status == 'Cancelled' || o.type != 'Delivery') return false;
              final d = o.createdAt;
              return d != null &&
                  d.year == now.year &&
                  d.month == now.month &&
                  d.day == now.day;
            })
            .fold(0, (s, o) => s + o.quantity);

        return Container(
          color: AppColors.bg,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

              // ── Header ───────────────────────────────────────────────────
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Delivery Queue', style: AppTextStyles.pageTitle),
                    Text('Active deliveries for today',
                        style: TextStyle(fontSize: 12, color: AppColors.muted)),
                  ]),
                  // Business hours badge
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    decoration: BoxDecoration(
                      color: AppColors.accent2.withValues(alpha: 0.1),
                      border: Border.all(color: AppColors.accent2.withValues(alpha: 0.3)),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.access_time, size: 13, color: AppColors.accent2),
                      const SizedBox(width: 6),
                      Text('Open: Mon–Fri  8 AM – 5 PM',
                          style: TextStyle(fontSize: 11, color: AppColors.accent2,
                              fontWeight: FontWeight.w600)),
                    ]),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // ── KPI cards ─────────────────────────────────────────────────
              LayoutBuilder(builder: (_, c) {
                final isNarrow = c.maxWidth < 500;
                final kpis = [
                  KpiCard(label: "Today's Total", value: '${active.length + completedToday}', accentColor: AppColors.text),
                  KpiCard(label: 'To Deliver',     value: '${active.length}',                  accentColor: AppColors.warn),
                  KpiCard(label: 'Done Today',     value: '$completedToday',                   accentColor: AppColors.accent2),
                  KpiCard(label: 'Gallons Out',    value: '$totalGallonsToday',                accentColor: AppColors.accent),
                ];
                if (isNarrow) {
                  return Column(children: [
                    Row(children: [
                      Expanded(child: kpis[0]), const SizedBox(width: 10),
                      Expanded(child: kpis[1]),
                    ]),
                    const SizedBox(height: 10),
                    Row(children: [
                      Expanded(child: kpis[2]), const SizedBox(width: 10),
                      Expanded(child: kpis[3]),
                    ]),
                  ]);
                }
                return Row(children: [
                  for (int i = 0; i < kpis.length; i++) ...[
                    if (i > 0) const SizedBox(width: 12),
                    Expanded(child: kpis[i]),
                  ],
                ]);
              }),
              const SizedBox(height: 20),

              // ── Active delivery cards (simplified for staff) ───────────────
              if (active.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 48),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(children: [
                    Icon(Icons.local_shipping_outlined, size: 48,
                        color: AppColors.muted.withValues(alpha: 0.4)),
                    const SizedBox(height: 12),
                    Text('No active deliveries',
                        style: TextStyle(fontSize: 15, color: AppColors.muted,
                            fontWeight: FontWeight.w500)),
                    const SizedBox(height: 4),
                    Text('All caught up for today!',
                        style: TextStyle(fontSize: 12, color: AppColors.muted)),
                  ]),
                )
              else
                ...active.asMap().entries.map((e) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _deliveryCard(context, e.key + 1, e.value),
                )),
            ]),
          ),
        );
      },
    );
  }

  // ── Delivery card — simplified, big-button design for staff ───────────────

  Widget _deliveryCard(BuildContext context, int stopNum, OrderModel o) {
    final isRefill    = o.isRefill;
    final isInTransit = o.status == 'In Transit';
    final isPaid      = o.paymentStatus == 'Paid';
    final statusColor = switch (o.status) {
      'In Transit'        => AppColors.accent,
      'Gallons Collected' => AppColors.accent,
      'Refilling'         => AppColors.accent,
      _                   => AppColors.warn,
    };
    final cData      = _customerMap[o.customerId];
    final isBlocked  = cData?['blocked']  as bool? ?? false;
    final isVerified = cData?['verified'] as bool? ?? false;

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: statusColor.withValues(alpha: 0.35), width: 1.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

        // ── Card header ──────────────────────────────────────────────
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: statusColor.withValues(alpha: 0.07),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(11)),
          ),
          child: Row(children: [
            // Stop number badge
            Container(
              width: 30, height: 30,
              decoration: BoxDecoration(
                color: statusColor.withValues(alpha: 0.15),
                shape: BoxShape.circle,
                border: Border.all(color: statusColor.withValues(alpha: 0.5)),
              ),
              child: Center(
                child: Text('$stopNum',
                    style: TextStyle(fontSize: 13, color: statusColor,
                        fontWeight: FontWeight.w800)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(o.customerName,
                  style: TextStyle(fontSize: 15, color: AppColors.text,
                      fontWeight: FontWeight.bold)),
              Text(CustomerModel.subLine(o.customerId, o.customerContact),
                  style: AppTextStyles.labelMd.copyWith(
                      color: AppColors.text2)),
              Text('Placed ${_relTime(o.createdAt)}',
                  style: TextStyle(
                      fontSize: 11,
                      color: statusColor.withValues(alpha: 0.8))),
            ])),
            // Status pill
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: statusColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: statusColor.withValues(alpha: 0.4)),
              ),
              child: Text(o.status,
                  style: TextStyle(fontSize: 11, color: statusColor,
                      fontWeight: FontWeight.w700)),
            ),
          ]),
        ),

        // ── Delivery info ────────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // Address
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.location_on_outlined, size: 16, color: AppColors.muted),
              const SizedBox(width: 6),
              Expanded(child: Text(o.address,
                  style: TextStyle(fontSize: 13, color: AppColors.text,
                      fontWeight: FontWeight.w500),
                  maxLines: 2, overflow: TextOverflow.ellipsis)),
            ]),
            const SizedBox(height: 8),
            // Order details row
            Row(children: [
              _infoPill(Icons.water_drop_outlined,
                  '${o.quantity} Gallon${o.quantity > 1 ? 's' : ''}',
                  AppColors.accent),
              const SizedBox(width: 8),
              _infoPill(Icons.payments_outlined,
                  '₱${o.amount.toStringAsFixed(0)}',
                  AppColors.accent2),
              const SizedBox(width: 8),
              _infoPill(
                  isPaid ? Icons.check_circle_outline : Icons.pending_outlined,
                  isPaid ? 'Paid' : 'Unpaid (${o.paymentMethod})',
                  isPaid ? AppColors.accent2 : AppColors.warn),
            ]),
          ]),
        ),

        // ── Customer verification status ─────────────────────────────
        if (isBlocked) ...[
          _verifyBanner(
            color: AppColors.danger,
            icon: Icons.block_rounded,
            text: 'Account flagged as fake by staff.',
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: _smallBtn(
              label: 'Unblock Account',
              icon: Icons.lock_open_outlined,
              color: AppColors.warn,
              onTap: () => _confirmUnblock(context, o),
            ),
          ),
          const SizedBox(height: 4),
        ] else if (!isVerified) ...[
          _verifyBanner(
            color: AppColors.warn,
            icon: Icons.new_releases_outlined,
            text: 'Unverified customer — check ID and verify at the door.',
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Row(children: [
              Expanded(child: _smallBtn(
                label: 'Verify Customer',
                icon: Icons.verified_user_outlined,
                color: AppColors.accent2,
                onTap: () => _confirmVerify(context, o),
              )),
              const SizedBox(width: 8),
              Expanded(child: _smallBtn(
                label: 'Flag as Fake',
                icon: Icons.flag_outlined,
                color: AppColors.danger,
                onTap: () => _confirmFlagFake(context, o),
              )),
            ]),
          ),
          const SizedBox(height: 4),
        ],

        // ── Action buttons ───────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(children: [
            // Primary action — big button
            if (isRefill && o.status == 'Confirmed')
              // Refill: collect gallons from customer (QR required)
              _bigBtn(
                label: 'Collect Gallons',
                icon: Icons.inventory_2_outlined,
                color: AppColors.accent,
                onTap: () async {
                  final logs = await GallonScanDialog.show(context,
                      orderId: o.id!,
                      gallonIds: o.gallonIds,
                      step: 'collected',
                      orderCustomerId: o.customerId);
                  if (logs == null || !context.mounted) return;
                  await FirestoreService.updateOrderStatus(
                      o.id!, 'Gallons Collected');
                  await FirestoreService.logScanEvents(o.id!, logs);
                  if (o.gallonIds.isNotEmpty) {
                    await FirestoreService.updateGallonsAtStation(o.gallonIds);
                  }
                },
              )
            else if (isRefill && o.status == 'Gallons Collected')
              // Waiting for refill — no action available from rider
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(Icons.water_drop_outlined,
                      size: 16, color: AppColors.muted),
                  const SizedBox(width: 8),
                  Text('At Station — Awaiting Refill',
                      style: TextStyle(
                          color: AppColors.muted,
                          fontWeight: FontWeight.w600)),
                ]),
              )
            else if (isRefill && o.status == 'Refilling')
              // Dispatch return delivery
              _bigBtn(
                label: 'Dispatch Return Delivery',
                icon: Icons.local_shipping_rounded,
                color: AppColors.accent,
                onTap: () => _confirmAction(
                  context, o,
                  title: 'Dispatch Return Delivery?',
                  message:
                      'Start the return delivery of refilled gallons to ${o.customerName}?',
                  confirmLabel: 'Dispatch',
                  confirmColor: AppColors.accent,
                  onConfirm: () async {
                    await FirestoreService.updateOrderStatus(
                        o.id!, 'In Transit');
                  },
                ),
              )
            else if (isRefill && isInTransit)
              // Return delivery — scan gallons on delivery
              _bigBtn(
                label: 'Mark as Delivered',
                icon: Icons.check_circle_rounded,
                color: AppColors.accent2,
                onTap: () async {
                  final logs = await GallonScanDialog.show(context,
                      orderId: o.id!,
                      gallonIds: o.gallonIds,
                      step: 'returned',
                      orderCustomerId: o.customerId);
                  if (logs == null || !context.mounted) return;
                  if (isPaid) {
                    await FirestoreService.updateOrderStatus(o.id!, 'Delivered');
                    await FirestoreService.logScanEvents(o.id!, logs);
                    await FirestoreService.refillGallons(o.gallonIds);
                  } else {
                    _confirmDeliveryWithPaymentRefill(
                        context, o, logs);
                  }
                },
              )
            else if (!isInTransit)
              _bigBtn(
                label: 'Dispatch — Start Delivery',
                icon: Icons.local_shipping_rounded,
                color: AppColors.accent,
                onTap: () => _confirmAction(
                  context, o,
                  title: 'Start Delivery?',
                  message:
                      'Mark this order as In Transit for ${o.customerName}?',
                  confirmLabel: 'Dispatch',
                  confirmColor: AppColors.accent,
                  onConfirm: () async {
                    await FirestoreService.updateOrderStatus(
                        o.id!, 'In Transit');
                  },
                ),
              )
            else
              _bigBtn(
                label: 'Mark as Delivered',
                icon: Icons.check_circle_rounded,
                color: AppColors.accent2,
                onTap: isPaid
                    ? () => _confirmAction(
                        context, o,
                        title: 'Order Delivered?',
                        message:
                            'Confirm delivery to ${o.customerName}?\nGallon(s) will be registered automatically.',
                        confirmLabel: 'Delivered',
                        confirmColor: AppColors.accent2,
                        onConfirm: () async {
                          await FirestoreService.updateOrderStatus(
                              o.id!, 'Delivered');
                          await FirestoreService.autoRegisterGallons(
                            orderId:      o.id!,
                            customerId:   o.customerId,
                            customerName: o.customerName,
                            quantity:     o.quantity,
                          );
                        },
                      )
                    : () => _confirmDeliveryWithPayment(context, o),
              ),

            // Secondary row — Mark Paid + Receipt
            const SizedBox(height: 8),
            Row(children: [
              if (!isPaid)
                Expanded(child: _smallBtn(
                  label: 'Mark Paid',
                  icon: Icons.payments_outlined,
                  color: AppColors.warn,
                  onTap: () async {
                    final ok = await confirmPaymentToggle(context, o, 'Paid');
                    if (ok == true) {
                      await FirestoreService.updateOrderPayment(o.id!, 'Paid');
                    }
                  },
                )),
              if (!isPaid) const SizedBox(width: 8),
              if (isInTransit || o.status == 'Delivered')
                Expanded(child: _smallBtn(
                  label: 'Print Receipt',
                  icon: Icons.receipt_outlined,
                  color: AppColors.muted,
                  onTap: () => showDialog(
                    context: context,
                    builder: (_) => ReceiptDialog(order: o),
                  ),
                )),
            ]),
          ]),
        ),
      ]),
    );
  }

  // ── Payment-gate dialog for delivering an unpaid order ────────────────────

  void _confirmDeliveryWithPayment(BuildContext context, OrderModel o) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => Dialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.check_circle_outline, color: AppColors.accent2, size: 40),
            const SizedBox(height: 12),
            Text('Order Delivered?', style: TextStyle(
                color: AppColors.text, fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text('Confirm delivery to ${o.customerName}.',
                style: TextStyle(color: AppColors.muted, fontSize: 13),
                textAlign: TextAlign.center),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.warn.withValues(alpha: 0.08),
                border: Border.all(color: AppColors.warn.withValues(alpha: 0.35)),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(children: [
                Icon(Icons.payments_outlined, size: 14, color: AppColors.warn),
                const SizedBox(width: 8),
                Expanded(child: Text(
                  'Payment of ₱${o.amount.toStringAsFixed(0)} is unpaid. '
                  'Choose how to proceed:',
                  style: TextStyle(fontSize: 12, color: AppColors.warn,
                      fontWeight: FontWeight.w500),
                )),
              ]),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.accent2,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                icon: const Icon(Icons.check_circle_outline, size: 15),
                label: const Text('Payment Received — Paid + Delivered',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                onPressed: () async {
                  Navigator.pop(context);
                  await FirestoreService.updateOrderStatus(o.id!, 'Delivered');
                  await FirestoreService.updateOrderPayment(o.id!, 'Paid');
                  if (o.isRefill) {
                    await FirestoreService.refillGallons(o.gallonIds);
                  } else {
                    await FirestoreService.autoRegisterGallons(
                      orderId: o.id!, customerId: o.customerId,
                      customerName: o.customerName, quantity: o.quantity,
                    );
                  }
                },
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.warn,
                  side: BorderSide(color: AppColors.warn.withValues(alpha: 0.5)),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                icon: const Icon(Icons.pending_outlined, size: 15),
                label: const Text('Delivered — Keep Payment Pending',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                onPressed: () async {
                  Navigator.pop(context);
                  await FirestoreService.updateOrderStatus(o.id!, 'Delivered');
                  await FirestoreService.logPendingDelivery(o.id!);
                  if (o.isRefill) {
                    await FirestoreService.refillGallons(o.gallonIds);
                  } else {
                    await FirestoreService.autoRegisterGallons(
                      orderId: o.id!, customerId: o.customerId,
                      customerName: o.customerName, quantity: o.quantity,
                    );
                  }
                },
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.muted,
                  side: BorderSide(color: AppColors.border),
                ),
                onPressed: () => Navigator.pop(context),
                child: const Text('Back'),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  // ── Payment-gate dialog for refill return delivery (carries scan logs) ───

  void _confirmDeliveryWithPaymentRefill(
      BuildContext context, OrderModel o, List<Map<String, dynamic>> logs) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => Dialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.check_circle_outline, color: AppColors.accent2, size: 40),
            const SizedBox(height: 12),
            Text('Order Delivered?', style: TextStyle(
                color: AppColors.text, fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text('Confirm delivery to ${o.customerName}.',
                style: TextStyle(color: AppColors.muted, fontSize: 13),
                textAlign: TextAlign.center),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.warn.withValues(alpha: 0.08),
                border: Border.all(color: AppColors.warn.withValues(alpha: 0.35)),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(children: [
                Icon(Icons.payments_outlined, size: 14, color: AppColors.warn),
                const SizedBox(width: 8),
                Expanded(child: Text(
                  'Payment of ₱${o.amount.toStringAsFixed(0)} is unpaid. '
                  'Choose how to proceed:',
                  style: TextStyle(fontSize: 12, color: AppColors.warn,
                      fontWeight: FontWeight.w500),
                )),
              ]),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.accent2,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                icon: const Icon(Icons.check_circle_outline, size: 15),
                label: const Text('Payment Received — Paid + Delivered',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                onPressed: () async {
                  Navigator.pop(context);
                  await FirestoreService.updateOrderStatus(o.id!, 'Delivered');
                  await FirestoreService.updateOrderPayment(o.id!, 'Paid');
                  await FirestoreService.logScanEvents(o.id!, logs);
                  await FirestoreService.refillGallons(o.gallonIds);
                },
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.warn,
                  side: BorderSide(color: AppColors.warn.withValues(alpha: 0.5)),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                icon: const Icon(Icons.pending_outlined, size: 15),
                label: const Text('Delivered — Keep Payment Pending',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                onPressed: () async {
                  Navigator.pop(context);
                  await FirestoreService.updateOrderStatus(o.id!, 'Delivered');
                  await FirestoreService.logPendingDelivery(o.id!);
                  await FirestoreService.logScanEvents(o.id!, logs);
                  await FirestoreService.refillGallons(o.gallonIds);
                },
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.muted,
                  side: BorderSide(color: AppColors.border),
                ),
                onPressed: () => Navigator.pop(context),
                child: const Text('Back'),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  Widget _infoPill(IconData icon, String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: color.withValues(alpha: 0.3)),
    ),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 12, color: color),
      const SizedBox(width: 4),
      Text(label, style: TextStyle(fontSize: 11, color: color,
          fontWeight: FontWeight.w600)),
    ]),
  );

  Widget _bigBtn({
    required String label,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(8),
            boxShadow: [
              BoxShadow(
                color: color.withValues(alpha: 0.3),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, size: 20, color: Colors.white),
            const SizedBox(width: 10),
            Text(label,
                style: const TextStyle(fontSize: 14, color: Colors.white,
                    fontWeight: FontWeight.bold)),
          ]),
        ),
      );

  Widget _smallBtn({
    required String label,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 13),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.08),
            border: Border.all(color: color.withValues(alpha: 0.4)),
            borderRadius: BorderRadius.circular(7),
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(fontSize: 12, color: color,
                fontWeight: FontWeight.w600)),
          ]),
        ),
      );

  Widget _verifyBanner({
    required Color color,
    required IconData icon,
    required String text,
  }) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.08),
            border: Border.all(color: color.withValues(alpha: 0.4)),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 8),
            Expanded(child: Text(text,
                style: TextStyle(fontSize: 12, color: color,
                    fontWeight: FontWeight.w600))),
          ]),
        ),
      );

  void _confirmVerify(BuildContext context, OrderModel o) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Text('Verify Customer?',
            style: TextStyle(color: AppColors.text, fontSize: 16,
                fontWeight: FontWeight.bold)),
        content: Text(
          'Mark ${o.customerName} as a verified customer?\n\n'
          'This confirms their identity was checked in person at delivery.',
          style: TextStyle(color: AppColors.muted, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.accent2,
                foregroundColor: Colors.white),
            onPressed: () async {
              Navigator.pop(context);
              await FirestoreService.verifyCustomer(
                  o.customerId, verified: true);
            },
            child: const Text('Verify Customer',
                style: TextStyle(fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  void _confirmUnblock(BuildContext context, OrderModel o) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Row(children: [
          Icon(Icons.lock_open_outlined, color: AppColors.warn, size: 18),
          const SizedBox(width: 8),
          Text('Unblock Account?',
              style: TextStyle(color: AppColors.text, fontSize: 16,
                  fontWeight: FontWeight.bold)),
        ]),
        content: Text(
          'Remove the fake/blocked flag from ${o.customerName}\'s account?\n\n'
          'The red badge will stop appearing on their future orders.',
          style: TextStyle(color: AppColors.muted, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.warn,
                foregroundColor: Colors.white),
            onPressed: () async {
              Navigator.pop(context);
              await FirestoreService.unblockCustomer(o.customerId);
            },
            child: const Text('Unblock Account',
                style: TextStyle(fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  void _confirmFlagFake(BuildContext context, OrderModel o) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Row(children: [
          Icon(Icons.flag_rounded, color: AppColors.danger, size: 18),
          const SizedBox(width: 8),
          Text('Flag as Fake?',
              style: TextStyle(color: AppColors.text, fontSize: 16,
                  fontWeight: FontWeight.bold)),
        ]),
        content: Column(mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Flag ${o.customerName}\'s account as fake?',
              style: TextStyle(color: AppColors.text, fontSize: 13,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.danger.withValues(alpha: 0.07),
              border: Border.all(
                  color: AppColors.danger.withValues(alpha: 0.35)),
              borderRadius: BorderRadius.circular(7),
            ),
            child: Text(
              'The account will be marked Blocked. A red badge will '
              'appear on all future orders from this customer, alerting '
              'staff immediately.',
              style: TextStyle(fontSize: 12, color: AppColors.danger),
            ),
          ),
        ]),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.danger,
                foregroundColor: Colors.white),
            onPressed: () async {
              Navigator.pop(context);
              await FirestoreService.blockCustomer(o.customerId);
            },
            child: const Text('Flag as Fake — Block Account',
                style: TextStyle(fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  void _confirmAction(
    BuildContext context,
    OrderModel o, {
    required String title,
    required String message,
    required String confirmLabel,
    required Color confirmColor,
    required Future<void> Function() onConfirm,
  }) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Text(title,
            style: TextStyle(color: AppColors.text, fontSize: 16,
                fontWeight: FontWeight.bold)),
        content: Text(message,
            style: TextStyle(color: AppColors.muted, fontSize: 13)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: confirmColor, foregroundColor: Colors.white),
            onPressed: () async {
              Navigator.pop(context);
              await onConfirm();
            },
            child: Text(confirmLabel,
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}
