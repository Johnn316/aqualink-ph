import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:web/web.dart' as web;
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/services/new_order_service.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/core/utils/sms_utils.dart';
import 'package:flutter_application_1/core/widgets/delivery_payment_dialog.dart';
import 'package:flutter_application_1/core/widgets/gcash_qr_dialog.dart';
import 'package:flutter_application_1/core/widgets/kpi_card.dart';
import 'package:flutter_application_1/core/widgets/payment_confirm_dialog.dart';
import 'package:flutter_application_1/core/widgets/receipt_dialog.dart';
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
  final Set<String> _busyMarkPaid = {};
  final Set<String> _busySmsSend  = {};

  bool _sortNewest = true;

  bool _smsEnabled = false;
  Map<String, dynamic> _smsConfig = {};
  StreamSubscription<DocumentSnapshot>? _smsConfigSub;

  String? _currentUid;
  String? _currentUserName;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    try {
      final s = web.window.localStorage.getItem('aq_del_sort');
      if (s == 'oldest') _sortNewest = false;
    } catch (_) {}
    _ordersStream = FirestoreService.streamLiveOrders();
    _listenCustomers();
    _listenSmsConfig();
    _loadCurrentUser();
  }

  Future<void> _loadCurrentUser() async {
    final user = AuthService.currentUser;
    if (user == null) return;
    final name = await AuthService.getDisplayName();
    if (mounted) {
      setState(() {
        _currentUid      = user.uid;
        _currentUserName = name ?? '';
      });
    }
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    _customerSub?.cancel();
    _smsConfigSub?.cancel();
    super.dispose();
  }

  void _listenSmsConfig() {
    _smsConfigSub = FirestoreService.streamSmsConfig().listen((snap) {
      final config  = snap.data() as Map<String, dynamic>? ?? {};
      final enabled = config['enabled'] as bool? ?? false;
      if (mounted) setState(() { _smsEnabled = enabled; _smsConfig = config; });
    });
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

  Widget _newPill() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
    decoration: BoxDecoration(
      color: AppColors.accent,
      borderRadius: BorderRadius.circular(4),
    ),
    child: const Text('NEW',
        style: TextStyle(fontSize: 9, color: Colors.white,
            fontWeight: FontWeight.w800, letterSpacing: 0.5)),
  );

  Widget _sortToggleBtn() => GestureDetector(
    onTap: () {
      setState(() => _sortNewest = !_sortNewest);
      try {
        web.window.localStorage.setItem(
            'aq_del_sort', _sortNewest ? 'newest' : 'oldest');
      } catch (_) {}
    },
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(_sortNewest ? Icons.arrow_downward : Icons.arrow_upward,
            size: 12, color: AppColors.muted),
        const SizedBox(width: 4),
        Text(_sortNewest ? 'Newest' : 'Oldest',
            style: TextStyle(fontSize: 12, color: AppColors.muted)),
      ]),
    ),
  );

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
            return _sortNewest ? tb.compareTo(ta) : ta.compareTo(tb);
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
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                sliver: SliverToBoxAdapter(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    // ── Header ─────────────────────────────────────────────
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          Text('Delivery Queue', style: AppTextStyles.pageTitle),
                          Text('Active deliveries for today',
                              style: TextStyle(
                                  fontSize: 12, color: AppColors.muted)),
                        ]),
                        _sortToggleBtn(),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 7),
                          decoration: BoxDecoration(
                            color: AppColors.accent2.withValues(alpha: 0.1),
                            border: Border.all(
                                color: AppColors.accent2.withValues(alpha: 0.3)),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.access_time,
                                size: 13, color: AppColors.accent2),
                            const SizedBox(width: 6),
                            Text('Open: Mon–Fri  8 AM – 5 PM',
                                style: TextStyle(
                                    fontSize: 11,
                                    color: AppColors.accent2,
                                    fontWeight: FontWeight.w600)),
                          ]),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // ── KPI cards ───────────────────────────────────────────
                    LayoutBuilder(builder: (_, c) {
                      final isNarrow = c.maxWidth < 500;
                      final kpis = [
                        KpiCard(
                            label: "Today's Total",
                            value: '${active.length + completedToday}',
                            accentColor: AppColors.text),
                        KpiCard(
                            label: 'To Deliver',
                            value: '${active.length}',
                            accentColor: AppColors.warn),
                        KpiCard(
                            label: 'Done Today',
                            value: '$completedToday',
                            accentColor: AppColors.accent2),
                        KpiCard(
                            label: 'Gallons Out',
                            value: '$totalGallonsToday',
                            accentColor: AppColors.accent),
                      ];
                      if (isNarrow) {
                        return Column(children: [
                          Row(children: [
                            Expanded(child: kpis[0]),
                            const SizedBox(width: 10),
                            Expanded(child: kpis[1]),
                          ]),
                          const SizedBox(height: 10),
                          Row(children: [
                            Expanded(child: kpis[2]),
                            const SizedBox(width: 10),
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

                    // ── Empty state ─────────────────────────────────────────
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
                          Icon(Icons.local_shipping_outlined,
                              size: 48,
                              color: AppColors.muted.withValues(alpha: 0.4)),
                          const SizedBox(height: 12),
                          Text('No active deliveries',
                              style: TextStyle(
                                  fontSize: 15,
                                  color: AppColors.muted,
                                  fontWeight: FontWeight.w500)),
                          const SizedBox(height: 4),
                          Text('All caught up for today!',
                              style: TextStyle(
                                  fontSize: 12, color: AppColors.muted)),
                        ]),
                      ),
                  ]),
                ),
              ),

              // ── Delivery cards — lazy SliverList ──────────────────────────
              if (active.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (_, i) => Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _deliveryCard(context, i + 1, active[i]),
                      ),
                      childCount: active.length,
                    ),
                  ),
                ),

              const SliverPadding(padding: EdgeInsets.only(bottom: 20)),
            ],
          ),
        );
      },
    );
  }

  // ── Delivery card — simplified, big-button design for staff ───────────────

  Widget _deliveryCard(BuildContext context, int stopNum, OrderModel o) {
    final isNew       = NewOrderService.instance.isNew(o);
    final isPhone     = MediaQuery.sizeOf(context).width < 600;
    final isRefill    = o.isRefill;
    final isInTransit = o.status == 'In Transit';
    final isPaid      = o.paymentStatus == 'Paid';
    final statusColor = switch (o.status) {
      'In Transit'            => AppColors.accent,
      'On the Way to Pick Up' => AppColors.accent,
      'Gallons Collected'     => AppColors.accent,
      'Refilling'             => AppColors.accent,
      _                       => AppColors.warn,
    };
    final cData      = _customerMap[o.customerId];
    final isBlocked  = cData?['blocked']  as bool? ?? false;
    final isVerified = cData?['verified'] as bool? ?? false;

    return Container(
      decoration: BoxDecoration(
        color: isNew ? AppColors.accent.withValues(alpha: 0.03) : AppColors.surface,
        border: isNew
            ? Border(
                left:   BorderSide(color: AppColors.accent, width: 3),
                right:  BorderSide(color: statusColor.withValues(alpha: 0.35), width: 1.5),
                top:    BorderSide(color: statusColor.withValues(alpha: 0.35), width: 1.5),
                bottom: BorderSide(color: statusColor.withValues(alpha: 0.35), width: 1.5),
              )
            : Border.all(color: statusColor.withValues(alpha: 0.35), width: 1.5),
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
              if (!isPhone)
                Text(CustomerModel.subLine(
                        o.customerId,
                        (_customerMap[o.customerId]?['contact'] as String?) ?? o.customerContact),
                    style: AppTextStyles.labelMd.copyWith(
                        color: AppColors.text2)),
              Text('Placed ${_relTime(o.createdAt)}',
                  style: TextStyle(
                      fontSize: 11,
                      color: statusColor.withValues(alpha: 0.8))),
            ])),
            // Status pill + NEW badge
            Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
              if (isNew) ...[
                _newPill(),
                const SizedBox(height: 4),
              ],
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
            Wrap(spacing: 8, runSpacing: 6, children: [
              _infoPill(Icons.water_drop_outlined,
                  '${o.quantity} Gallon${o.quantity > 1 ? 's' : ''}',
                  AppColors.accent),
              _infoPill(Icons.payments_outlined,
                  '₱${o.amount.toStringAsFixed(0)}',
                  AppColors.accent2),
              _infoPill(
                  isPaid ? Icons.check_circle_outline : Icons.pending_outlined,
                  isPaid ? 'Paid' : 'Unpaid (${o.paymentMethod})',
                  isPaid ? AppColors.accent2 : AppColors.warn),
              if (_smsEnabled)
                _infoPill(
                  o.smsTotal > 0 ? Icons.check_circle_outline : Icons.sms_outlined,
                  o.smsTotal > 0 ? 'SMS ✓' : 'SMS not sent',
                  o.smsTotal > 0 ? AppColors.accent2 : AppColors.muted,
                ),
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
              _bigBtn(
                label: 'Head Out for Pickup',
                icon: Icons.directions_outlined,
                color: AppColors.warn,
                onTap: () => _confirmAction(
                  context, o,
                  title: 'Head Out for Pickup?',
                  message: 'Mark order as On the Way to Pick Up for ${o.customerName}?',
                  confirmLabel: 'Head Out',
                  confirmColor: AppColors.warn,
                  onConfirm: () async {
                    await FirestoreService.updateOrderStatus(
                        o.id!, 'On the Way to Pick Up');
                  },
                ),
              )
            else if (isRefill && o.status == 'On the Way to Pick Up')
              _bigBtn(
                label: 'Mark Gallons Collected',
                icon: Icons.inventory_2_outlined,
                color: AppColors.accent,
                onTap: () => _confirmAction(
                  context, o,
                  title: 'Gallons Collected?',
                  message: 'Confirm you have picked up the empty gallons from ${o.customerName}?',
                  confirmLabel: 'Collected',
                  confirmColor: AppColors.accent,
                  onConfirm: () async {
                    await FirestoreService.updateOrderStatus(
                        o.id!, 'Gallons Collected');
                    if (o.gallonIds.isNotEmpty) {
                      await FirestoreService.updateGallonsAtStation(o.gallonIds);
                    }
                  },
                ),
              )
            else if (isRefill && o.status == 'Gallons Collected')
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
              _bigBtn(
                label: 'Mark as Delivered',
                icon: Icons.check_circle_rounded,
                color: AppColors.accent2,
                onTap: isPaid
                    ? () => _confirmAction(
                        context, o,
                        title: 'Order Delivered?',
                        message:
                            'Confirm delivery of refilled gallons to ${o.customerName}?',
                        confirmLabel: 'Delivered',
                        confirmColor: AppColors.accent2,
                        onConfirm: () async {
                          await FirestoreService.updateOrderStatus(o.id!, 'Delivered');
                          await FirestoreService.refillGallons(o.gallonIds);
                        },
                      )
                    : () => _confirmDeliveryWithPayment(context, o),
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

            // Secondary row — Mark Paid / GCash QR + Receipt
            const SizedBox(height: 8),
            Row(children: [
              if (!isPaid && o.paymentMethod != 'GCash') ...[
                Expanded(child: _smallBtn(
                  label: 'Mark Paid',
                  icon: Icons.payments_outlined,
                  color: AppColors.warn,
                  busy: _busyMarkPaid.contains(o.id),
                  onTap: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    final ok = await confirmPaymentToggle(context, o, 'Paid');
                    if (ok != true || !mounted) return;
                    setState(() => _busyMarkPaid.add(o.id!));
                    try {
                      await FirestoreService.updateOrderPayment(o.id!, 'Paid',
                          byUid: _currentUid ?? '', byName: _currentUserName ?? '');
                    } catch (e) {
                      messenger.showSnackBar(SnackBar(
                        content: Text(friendlyError(e)),
                        backgroundColor: AppColors.danger,
                      ));
                    } finally {
                      if (mounted) setState(() => _busyMarkPaid.remove(o.id!));
                    }
                  },
                )),
                const SizedBox(width: 8),
              ],
              // Show GCash QR for any unpaid order — customer may switch at door
              if (!isPaid)
                Expanded(child: _smallBtn(
                  label: 'Show GCash QR',
                  icon: Icons.qr_code_outlined,
                  color: AppColors.accent,
                  onTap: () => showGcashQrDialog(context, amount: o.amount),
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
            // Verify GCash for any unpaid order — customer may switch to GCash at door
            if (!isPaid) ...[
              const SizedBox(height: 8),
              _smallBtn(
                label: 'Verify GCash',
                icon: Icons.verified_outlined,
                color: AppColors.accent,
                busy: _busyMarkPaid.contains(o.id),
                onTap: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  final ref = await confirmGcashPayment(context, o);
                  if (ref == null || !mounted) return;
                  setState(() => _busyMarkPaid.add(o.id!));
                  try {
                    await FirestoreService.updateOrderPayment(o.id!, 'Paid',
                        byUid: _currentUid ?? '',
                        byName: _currentUserName ?? '',
                        gcashRefNumber: ref,
                        paymentMethod: 'GCash');
                  } catch (e) {
                    messenger.showSnackBar(SnackBar(
                      content: Text(friendlyError(e)),
                      backgroundColor: AppColors.danger,
                    ));
                  } finally {
                    if (mounted) setState(() => _busyMarkPaid.remove(o.id!));
                  }
                },
              ),
            ],

            // SMS send button — shown when SMS is enabled and status has a template
            if (_smsEnabled && smsEligibleStatus(o.status)) ...[
              const SizedBox(height: 8),
              _smallBtn(
                label: _busySmsSend.contains(o.id) ? 'Sending…' : 'Send Update SMS',
                icon: Icons.sms_outlined,
                color: AppColors.accent,
                busy: _busySmsSend.contains(o.id),
                onTap: () => _handleSmsSend(context, o),
              ),
            ],
          ]),
        ),
      ]),
    );
  }

  Future<void> _handleSmsSend(BuildContext context, OrderModel o) async {
    final preview   = buildSmsPreview(o, _smsConfig);
    if (preview == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final firstName = o.customerName.split(' ').first;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: AppColors.border),
        ),
        constraints: const BoxConstraints(maxWidth: 420),
        title: Text('Send SMS to $firstName?',
            style: TextStyle(
                fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Message that will be sent:',
                style: TextStyle(fontSize: 12, color: AppColors.muted)),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.border),
              ),
              child: Text(preview,
                  style: TextStyle(
                      fontSize: 12, color: AppColors.text, height: 1.5)),
            ),
            const SizedBox(height: 8),
            Text('Max 2 SMS per order. Respects daily phone limit.',
                style: TextStyle(fontSize: 11, color: AppColors.muted)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel',
                style: TextStyle(color: AppColors.muted, fontSize: 12)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.accent,
                foregroundColor: AppColors.onAccent),
            child: const Text('Send',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || o.id == null) return;

    setState(() => _busySmsSend.add(o.id!));
    try {
      final result = await FirestoreService.notifyCustomerSms(o.id!);
      if (!mounted) return;
      final sent   = result['smsSent'] as bool? ?? false;
      final reason = result['reason']  as String?;
      if (sent) {
        messenger.showSnackBar(const SnackBar(content: Text('SMS sent successfully.')));
      } else {
        messenger.showSnackBar(SnackBar(
          content: Text(smsBlockReason(reason)),
          backgroundColor: AppColors.warn,
        ));
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text('SMS failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _busySmsSend.remove(o.id!));
    }
  }

  // ── Payment-gate dialog for delivering an unpaid order ────────────────────

  void _confirmDeliveryWithPayment(BuildContext context, OrderModel o) {
    showDeliveryPaymentDialog(
      context: context,
      customerName: o.customerName,
      amount: o.amount,
      paidStatus: 'Delivered',
      paymentMethod: o.paymentMethod,
      orderId: o.id ?? '',
      onPaid: () async {
        await FirestoreService.completeDeliveryAndPay(
          o.id!, 'Delivered',
          byUid: _currentUid ?? '', byName: _currentUserName ?? '');
        if (o.isRefill) {
          await FirestoreService.refillGallons(o.gallonIds);
        } else {
          await FirestoreService.autoRegisterGallons(
            orderId: o.id!, customerId: o.customerId,
            customerName: o.customerName, quantity: o.quantity,
          );
        }
      },
      onPaidWithRef: (ref) async {
        await FirestoreService.completeDeliveryAndPay(
          o.id!, 'Delivered',
          byUid: _currentUid ?? '', byName: _currentUserName ?? '',
          gcashRefNumber: ref,
          paymentMethod: 'GCash');
        if (o.isRefill) {
          await FirestoreService.refillGallons(o.gallonIds);
        } else {
          await FirestoreService.autoRegisterGallons(
            orderId: o.id!, customerId: o.customerId,
            customerName: o.customerName, quantity: o.quantity,
          );
        }
      },
      onPending: () async {
        await FirestoreService.completeDeliveryPaymentPending(
          o.id!, 'Delivered',
          byUid: _currentUid ?? '', byName: _currentUserName ?? '');
        if (o.isRefill) {
          await FirestoreService.refillGallons(o.gallonIds);
        } else {
          await FirestoreService.autoRegisterGallons(
            orderId: o.id!, customerId: o.customerId,
            customerName: o.customerName, quantity: o.quantity,
          );
        }
      },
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
    VoidCallback? onTap,
    bool busy = false,
  }) =>
      GestureDetector(
        onTap: busy ? null : onTap,
        child: Opacity(
          opacity: busy ? 0.6 : 1.0,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 13),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.08),
              border: Border.all(color: color.withValues(alpha: 0.4)),
              borderRadius: BorderRadius.circular(7),
            ),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              if (busy)
                SizedBox(width: 14, height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2,
                        color: color))
              else
                Icon(icon, size: 14, color: color),
              const SizedBox(width: 6),
              Text(label, style: TextStyle(fontSize: 12, color: color,
                  fontWeight: FontWeight.w600)),
            ]),
          ),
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
      builder: (ctx) {
        var working = false;
        return StatefulBuilder(
          builder: (ctx, setS) => AlertDialog(
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            constraints: const BoxConstraints(maxWidth: 420),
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
                onPressed: working ? null : () => Navigator.pop(ctx),
                child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.accent2,
                    foregroundColor: Colors.white),
                onPressed: working ? null : () async {
                  setS(() => working = true);
                  try {
                    await FirestoreService.verifyCustomer(
                        o.customerId, verified: true);
                  } finally {
                    if (ctx.mounted) Navigator.pop(ctx);
                  }
                },
                child: working
                    ? const SizedBox(width: 16, height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2,
                            color: Colors.white))
                    : const Text('Verify Customer',
                        style: TextStyle(fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        );
      },
    );
  }

  void _confirmUnblock(BuildContext context, OrderModel o) {
    showDialog(
      context: context,
      builder: (ctx) {
        var working = false;
        return StatefulBuilder(
          builder: (ctx, setS) => AlertDialog(
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            constraints: const BoxConstraints(maxWidth: 420),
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
                onPressed: working ? null : () => Navigator.pop(ctx),
                child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.accent2,
                    foregroundColor: Colors.white,
                    elevation: 0),
                onPressed: working ? null : () async {
                  setS(() => working = true);
                  try {
                    await FirestoreService.unblockCustomer(o.customerId);
                  } finally {
                    if (ctx.mounted) Navigator.pop(ctx);
                  }
                },
                child: working
                    ? const SizedBox(width: 16, height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2,
                            color: Colors.white))
                    : const Text('Unblock Account',
                        style: TextStyle(fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        );
      },
    );
  }

  void _confirmFlagFake(BuildContext context, OrderModel o) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        var working = false;
        return StatefulBuilder(
          builder: (ctx, setS) => AlertDialog(
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            constraints: const BoxConstraints(maxWidth: 420),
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
                onPressed: working ? null : () => Navigator.pop(ctx),
                child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.danger,
                    foregroundColor: Colors.white,
                    elevation: 0),
                onPressed: working ? null : () async {
                  setS(() => working = true);
                  try {
                    await FirestoreService.blockCustomer(o.customerId);
                  } finally {
                    if (ctx.mounted) Navigator.pop(ctx);
                  }
                },
                child: working
                    ? const SizedBox(width: 16, height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2,
                            color: Colors.white))
                    : const Text('Flag as Fake — Block Account',
                        style: TextStyle(fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        );
      },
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
      builder: (ctx) {
        var working = false;
        return StatefulBuilder(
          builder: (ctx, setS) => AlertDialog(
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            constraints: const BoxConstraints(maxWidth: 420),
            title: Text(title,
                style: TextStyle(color: AppColors.text, fontSize: 16,
                    fontWeight: FontWeight.bold)),
            content: Text(message,
                style: TextStyle(color: AppColors.muted, fontSize: 13)),
            actions: [
              TextButton(
                onPressed: working ? null : () => Navigator.pop(ctx),
                child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: confirmColor,
                    foregroundColor: Colors.white,
                    elevation: 0),
                onPressed: working ? null : () async {
                  setS(() => working = true);
                  try {
                    await onConfirm();
                  } finally {
                    if (ctx.mounted) Navigator.pop(ctx);
                  }
                },
                child: working
                    ? const SizedBox(width: 16, height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2,
                            color: Colors.white))
                    : Text(confirmLabel,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        );
      },
    );
  }
}
