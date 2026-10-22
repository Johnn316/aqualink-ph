import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/services/firestore_service.dart';
import '../../../core/widgets/kpi_card.dart';
import '../../../core/widgets/wf_card.dart';
import '../../../core/widgets/status_badge.dart';
import '../../orders/models/order_model.dart';
import '../../inventory/models/inventory_model.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});
  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  late final Stream<QuerySnapshot> _ordersStream;
  late final Stream<QuerySnapshot> _inventoryStream;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _ordersStream    = FirestoreService.streamLiveOrders();
    _inventoryStream = FirestoreService.streamInventory();
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    super.dispose();
  }

  void _onTheme() => setState(() {});

  Widget _streamError(String label) => Container(
    color: AppColors.bg,
    child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.cloud_off_outlined, size: 48,
          color: AppColors.muted.withValues(alpha: 0.5)),
      const SizedBox(height: 12),
      Text('Could not load $label data.',
          style: TextStyle(color: AppColors.text, fontWeight: FontWeight.w600)),
      const SizedBox(height: 4),
      Text('Check your connection and try refreshing.',
          style: TextStyle(color: AppColors.muted, fontSize: 12)),
    ])),
  );

  // ── helpers ──────────────────────────────────────────────────────────────
  bool _isToday(DateTime? dt) {
    if (dt == null) return false;
    final now = DateTime.now();
    return dt.year == now.year && dt.month == now.month && dt.day == now.day;
  }

  // Returns gallons sold per day for the last 7 days (Sun=0 … Sat=6 from Mon to today)
  Map<int, int> _weeklySales(List<OrderModel> orders) {
    final now = DateTime.now();
    final Map<int, int> totals = {};
    for (int i = 6; i >= 0; i--) {
      final day = now.subtract(Duration(days: i));
      totals[6 - i] = 0;
      for (final o in orders) {
        if (o.createdAt == null) continue;
        if (o.status == 'Cancelled') continue;
        final d = o.createdAt!;
        if (d.year == day.year && d.month == day.month && d.day == day.day) {
          totals[6 - i] = (totals[6 - i] ?? 0) + o.quantity;
        }
      }
    }
    return totals;
  }

  String _dayLabel(int offset) {
    final d = DateTime.now().subtract(Duration(days: 6 - offset));
    const labels = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
    return labels[d.weekday % 7];
  }

  BadgeType _badge(String status) => switch (status) {
    'Delivered'             => BadgeType.delivered,
    'Picked Up'             => BadgeType.delivered,
    'In Transit'            => BadgeType.transit,
    'On the Way to Pick Up' => BadgeType.transit,
    'Gallons Collected'     => BadgeType.transit,
    'Refilling'             => BadgeType.transit,
    'Confirmed'             => BadgeType.pending,
    'Ready for Pickup'      => BadgeType.pending,
    'Pending'               => BadgeType.pending,
    'Cancelled'             => BadgeType.cancelled,
    'Completed'             => BadgeType.walkin,
    _                       => BadgeType.pending,
  };

  // ── build ─────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
      stream: _ordersStream,
      builder: (context, ordSnap) {
        if (ordSnap.hasError) return _streamError('orders');
        return StreamBuilder<QuerySnapshot>(
          stream: _inventoryStream,
          builder: (context, invSnap) {
            if (invSnap.hasError) return _streamError('inventory');
            final orders = (ordSnap.data?.docs ?? [])
                .map((d) => OrderModel.fromMap(d.id, d.data() as Map<String, dynamic>))
                .where((o) => !o.isHistorical)
                .toList();

            final inventory = (invSnap.data?.docs ?? [])
                .map((d) => InventoryModel.fromMap(d.id, d.data() as Map<String, dynamic>))
                .toList();

            // ── KPI calculations ─────────────────────────────────────────
            final todayOrders    = orders.where((o) => _isToday(o.createdAt)).toList();
            final todayActive    = todayOrders.where((o) => o.status != 'Cancelled').toList();
            final gallonsSoldToday = todayActive.fold(0, (s, o) => s + o.quantity);
            final revenueToday   = todayActive
                .where((o) => o.paymentStatus == 'Paid')
                .fold(0.0, (s, o) => s + o.amount);
            // Unpaid = delivered/completed today but not yet collected
            final unpaidToday    = todayActive
                .where((o) =>
                    (o.status == 'Delivered' || o.status == 'Completed' ||
                     o.status == 'Picked Up') &&
                    o.paymentStatus == 'Unpaid')
                .fold(0.0, (s, o) => s + o.amount);

            // Needs Action = all statuses Pending (any type), non-historical
            final needsAction    = orders.where((o) => o.status == 'Pending').length;
            // Out for Delivery = delivery orders actively In Transit
            final outForDelivery = orders
                .where((o) => o.type == 'Delivery' && o.status == 'In Transit')
                .length;

            final lowStockItems = inventory.where((i) => i.isLowOrOut).toList();

            final weeklySales = _weeklySales(orders);
            final maxSales = weeklySales.values.isEmpty ? 1
                : weeklySales.values.reduce((a, b) => a > b ? a : b);

            final recentOrders = (orders.toList()
              ..sort((a, b) {
                if (a.createdAt == null) return 1;
                if (b.createdAt == null) return -1;
                return b.createdAt!.compareTo(a.createdAt!);
              })).take(6).toList();

            return Container(
              color: AppColors.bg,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

                  // ── Header ───────────────────────────────────────────────
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Dashboard', style: AppTextStyles.pageTitle),
                      Text("Today's snapshot — Edelycalie Water Station",
                          style: TextStyle(fontSize: 12, color: AppColors.muted)),
                    ])),
                  ]),
                  const SizedBox(height: 12),

                  // ── Low-stock alert ──────────────────────────────────────
                  if (lowStockItems.isNotEmpty)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: AppColors.warn.withValues(alpha: 0.08),
                        border: Border.all(color: AppColors.warn.withValues(alpha: 0.3)),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(children: [
                        Icon(Icons.warning_amber_rounded,
                            size: 16, color: AppColors.warn),
                        const SizedBox(width: 8),
                        Expanded(child: Text(
                          'Low Stock: ${lowStockItems.map((i) => '${i.name} (${i.available})').join(', ')}',
                          style: TextStyle(fontSize: 12, color: AppColors.warn),
                        )),
                      ]),
                    ),

                  // ── KPI row ──────────────────────────────────────────────
                  LayoutBuilder(builder: (_, c) {
                    final isNarrow = c.maxWidth < 600;
                    final cards = [
                      KpiCard(
                        label: "Today's Orders",
                        value: '${todayActive.length}',
                        sub: todayActive.isEmpty
                            ? 'No orders today'
                            : '$gallonsSoldToday gallons sold',
                        accentColor: AppColors.accent2,
                        subType: todayActive.isNotEmpty ? SubType.up : SubType.neutral,
                      ),
                      KpiCard(
                        label: 'Revenue Today',
                        value: '₱${revenueToday.toStringAsFixed(0)}',
                        sub: unpaidToday > 0
                            ? '₱${unpaidToday.toStringAsFixed(0)} unpaid'
                            : 'All collected',
                        subType: unpaidToday > 0 ? SubType.down : SubType.up,
                      ),
                      KpiCard(
                        label: 'Needs Action',
                        value: '$needsAction',
                        sub: needsAction > 0
                            ? 'Confirm pending orders'
                            : 'All clear',
                        accentColor: needsAction > 0 ? AppColors.warn : AppColors.accent2,
                        subType: needsAction > 0 ? SubType.down : SubType.up,
                      ),
                      KpiCard(
                        label: 'Out for Delivery',
                        value: '$outForDelivery',
                        sub: outForDelivery > 0 ? 'Delivering now' : 'None out',
                        accentColor: outForDelivery > 0 ? AppColors.accent : AppColors.accent2,
                        subType: outForDelivery > 0 ? SubType.neutral : SubType.up,
                      ),
                    ];

                    if (isNarrow) {
                      return Column(children: [
                        Row(children: [
                          Expanded(child: cards[0]),
                          const SizedBox(width: 10),
                          Expanded(child: cards[1]),
                        ]),
                        const SizedBox(height: 10),
                        Row(children: [
                          Expanded(child: cards[2]),
                          const SizedBox(width: 10),
                          Expanded(child: cards[3]),
                        ]),
                      ]);
                    }

                    return Row(children: [
                      for (int i = 0; i < cards.length; i++) ...[
                        if (i > 0) const SizedBox(width: 12),
                        Expanded(child: cards[i]),
                      ],
                    ]);
                  }),
                  const SizedBox(height: 16),

                  // ── Charts row ───────────────────────────────────────────
                  LayoutBuilder(builder: (_, c) {
                    final isNarrow = c.maxWidth < 700;
                    if (isNarrow) {
                      return Column(children: [
                        WfCard(title: 'Weekly Gallons Sold',
                            child: _bars(weeklySales, maxSales)),
                        const SizedBox(height: 12),
                        WfCard(title: 'Order Summary — This Month', child: _summary(orders)),
                      ]);
                    }
                    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(flex: 2, child: WfCard(
                          title: 'Weekly Gallons Sold',
                          child: _bars(weeklySales, maxSales))),
                      const SizedBox(width: 12),
                      Expanded(child: WfCard(
                          title: 'Order Summary — This Month', child: _summary(orders))),
                    ]);
                  }),
                  const SizedBox(height: 16),

                  // ── Recent Orders ────────────────────────────────────────
                  WfCard(
                    title: 'Recent Orders',
                    action: Text('Live data', style: TextStyle(
                        fontSize: 11, color: AppColors.accent2)),
                    child: recentOrders.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.all(20),
                            child: Center(child: Text('No orders yet.',
                                style: TextStyle(color: AppColors.muted, fontSize: 13))))
                        : _ordersTable(recentOrders),
                  ),
                ]),
              ),
            );
          },
        );
      },
    );
  }

  // ── Widgets ───────────────────────────────────────────────────────────────


  Widget _bars(Map<int, int> data, int maxVal) {
    final safeMax = maxVal == 0 ? 1 : maxVal;
    // bar drawing area height; day labels + count labels sit outside this
    const double barArea = 116.0;
    return SizedBox(
      height: 140,
      child: Stack(children: [
        // Grid lines at 33% and 66%
        Positioned.fill(
          bottom: 20, // leave room for day labels
          child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            const SizedBox(),
            Divider(height: 1, color: AppColors.border.withValues(alpha: 0.5)),
            Divider(height: 1, color: AppColors.border.withValues(alpha: 0.5)),
            const SizedBox(height: 4),
          ]),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: List.generate(7, (i) {
            final count = data[i] ?? 0;
            final ratio = count / safeMax;
            final isToday = i == 6;
            final barColor = isToday
                ? AppColors.accent
                : ratio >= 0.7
                    ? AppColors.accent2
                    : AppColors.surface2;
            return Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                  if (count > 0)
                    Text('$count',
                        style: TextStyle(fontSize: 9, color: AppColors.muted)),
                  const SizedBox(height: 2),
                  Container(
                    height: (barArea * ratio).clamp(4.0, barArea),
                    decoration: BoxDecoration(
                      color: barColor,
                      borderRadius:
                          const BorderRadius.vertical(top: Radius.circular(3)),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(_dayLabel(i),
                      style: TextStyle(fontSize: 9, color: AppColors.muted)),
                ]),
              ),
            );
          }),
        ),
      ]),
    );
  }

  Widget _summary(List<OrderModel> allOrders) {
    final now = DateTime.now();
    final orders = allOrders.where((o) =>
        o.createdAt != null &&
        o.createdAt!.year  == now.year &&
        o.createdAt!.month == now.month).toList();
    int pending = 0, confirmed = 0, transit = 0, done = 0, cancelled = 0;
    for (final o in orders) {
      switch (o.status) {
        case 'Pending':               pending++;   break;
        case 'Confirmed':             confirmed++; break;
        case 'In Transit':
        case 'Gallons Collected':
        case 'Refilling':
        case 'On the Way to Pick Up':
        case 'Ready for Pickup':      transit++;   break;
        case 'Delivered':
        case 'Picked Up':
        case 'Completed':             done++;      break;
        case 'Cancelled':             cancelled++; break;
      }
    }
    final total = pending + confirmed + transit + done + cancelled;
    return Column(children: [
      _summaryRow('Pending',             '$pending',   AppColors.warn,    total: total),
      _summaryRow('Confirmed',           '$confirmed', AppColors.accent,   total: total),
      _summaryRow('In Transit',          '$transit',   AppColors.accent2,  total: total),
      _summaryRow('Completed/Delivered', '$done',      AppColors.accent2,  total: total),
      _summaryRow('Cancelled',           '$cancelled', AppColors.danger,   total: total),
    ]);
  }

  Widget _summaryRow(String label, String val, Color color, {required int total}) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Column(children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text(label, style: TextStyle(fontSize: 11, color: AppColors.muted)),
        Text(val, style: TextStyle(
            fontSize: 11, color: color,
            fontFeatures: const [FontFeature('tnum')], fontWeight: FontWeight.w600)),
      ]),
      const SizedBox(height: 4),
      LinearProgressIndicator(
        value: total == 0 ? 0.0 : (int.tryParse(val) ?? 0) / total,
        backgroundColor: AppColors.surface2,
        valueColor: AlwaysStoppedAnimation<Color>(color),
        minHeight: 4,
        borderRadius: BorderRadius.circular(3),
      ),
    ]),
  );

  Widget _ordersTable(List<OrderModel> orders) {
    return LayoutBuilder(builder: (_, c) {
      final isNarrow = c.maxWidth < 640;

      if (isNarrow) {
        return Column(
          children: orders.map((o) => Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              border: Border.all(color: AppColors.border),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(o.displayId,
                    style: TextStyle(fontSize: 11, fontFeatures: const [FontFeature('tnum')],
                        color: AppColors.accent, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(o.customerName,
                    style: TextStyle(fontSize: 12, color: AppColors.text)),
                Text('${o.quantity} gal • ₱${o.amount.toStringAsFixed(0)}',
                    style: TextStyle(fontSize: 11, color: AppColors.muted)),
              ])),
              StatusBadge(
                label: o.status,
                type: _badge(o.status),
              ),
            ]),
          )).toList(),
        );
      }

      return Table(
        columnWidths: const {
          0: FixedColumnWidth(100),
          1: FlexColumnWidth(2),
          2: FixedColumnWidth(40),
          3: FlexColumnWidth(2),
          4: FixedColumnWidth(65),
          5: FixedColumnWidth(110),
          6: FixedColumnWidth(55),
        },
        children: [
          TableRow(
            decoration: BoxDecoration(color: AppColors.surface2),
            children: ['Order ID', 'Customer', 'Qty', 'Address', 'Payment', 'Status', 'Time']
                .map((h) => Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(h,
                          style: TextStyle(
                              fontSize: 10,
                              color: AppColors.muted,
                              fontWeight: FontWeight.w600)),
                    ))
                .toList(),
          ),
          ...orders.map((o) {
            final time = o.createdAt != null
                ? '${o.createdAt!.hour.toString().padLeft(2, '0')}:${o.createdAt!.minute.toString().padLeft(2, '0')}'
                : '--:--';
            return TableRow(children: [
              _tc(o.displayId, mono: true, color: AppColors.accent),
              _tc(o.customerName),
              _tc('${o.quantity}'),
              _tc(o.address),
              _tc(o.paymentStatus,
                  color: o.paymentStatus == 'Paid'
                      ? AppColors.accent2
                      : AppColors.warn),
              Padding(
                  padding: const EdgeInsets.all(6),
                  child: StatusBadge(label: o.status, type: _badge(o.status))),
              _tc(time, mono: true, muted: true),
            ]);
          }),
        ],
      );
    });
  }

  Widget _tc(String t,
      {bool mono = false,
      bool muted = false,
      Color? color}) =>
      Padding(
        padding: const EdgeInsets.all(8),
        child: Text(t,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontFeatures: mono ? const [FontFeature('tnum')] : null,
              color: color ??
                  (muted ? AppColors.muted : AppColors.text2),
            )),
      );
}
