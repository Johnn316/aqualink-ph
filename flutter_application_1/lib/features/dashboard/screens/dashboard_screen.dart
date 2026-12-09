import 'dart:async';
import 'dart:math';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/services/firestore_service.dart';
import '../../../core/services/branding_service.dart';
import '../../../core/utils/date_format.dart';
import '../../../core/widgets/kpi_card.dart';
import '../../../core/widgets/wf_card.dart';
import '../../../core/widgets/status_badge.dart';
import '../../../core/services/new_order_service.dart';
import '../../orders/models/order_model.dart';
import '../../orders/screens/orders_screen.dart';
import '../../inventory/models/inventory_model.dart';
import '../widgets/customer_feedback_card.dart';
import 'package:flutter_application_1/core/services/ledger_calc.dart';
import 'package:flutter_application_1/core/analytics/analytics_metrics.dart';

class DashboardScreen extends StatefulWidget {
  final VoidCallback? onNavigateToOrders;
  final VoidCallback? onNavigateToDelivery;
  final bool showCustomerFeedback;
  const DashboardScreen({
    super.key,
    this.onNavigateToOrders,
    this.onNavigateToDelivery,
    this.showCustomerFeedback = false,
  });
  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with SingleTickerProviderStateMixin {
  late final Stream<QuerySnapshot> _ordersStream;
  late final Stream<QuerySnapshot> _inventoryStream;
  late final AnimationController _pulseCtrl;
  StreamSubscription<OrderModel>? _newOrderSub;
  StreamSubscription<QuerySnapshot>? _custSub;
  double _outstandingBalance = 0;
  int    _outstandingCount   = 0;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _ordersStream    = FirestoreService.streamLiveOrders();
    _inventoryStream = FirestoreService.streamInventory();
    _custSub = FirestoreService.streamCustomers().listen((snap) {
      if (!mounted) return;
      double bal = 0;
      int cnt = 0;
      for (final d in snap.docs) {
        final b = ((d.data() as Map<String, dynamic>)['unpaidBalance'] as num?)
                ?.toDouble() ?? 0.0;
        if (b > 0) { bal += b; cnt++; }
      }
      setState(() { _outstandingBalance = bal; _outstandingCount = cnt; });
    });
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );
    _newOrderSub = NewOrderService.instance.onNewOrder.listen((_) {
      if (!mounted) return;
      _pulseCtrl.forward().then((_) {
        if (mounted) _pulseCtrl.reverse();
      });
    });
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _newOrderSub?.cancel();
    _custSub?.cancel();
    themeNotifier.removeListener(_onTheme);
    super.dispose();
  }

  void _onTheme() => setState(() {});

  // ── helpers ──────────────────────────────────────────────────────────────

  /// Gallons sold per day for the last 7 days (shared ledger rules).
  Map<int, int> _weeklySales(List<OrderModel> orders) {
    final now = DateTime.now();
    final Map<int, int> totals = {};
    for (int i = 6; i >= 0; i--) {
      final (start, end) = LedgerCalc.dayRange(now.subtract(Duration(days: i)));
      totals[6 - i] = LedgerCalc.compute(
          orders: orders, start: start, end: end,
          includeHistorical: false).gallonsSold;
    }
    return totals;
  }

  String _headerDate() {
    final now = DateTime.now();
    const days = [
      'Monday', 'Tuesday', 'Wednesday', 'Thursday',
      'Friday', 'Saturday', 'Sunday',
    ];
    const months = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December',
    ];
    return '${days[now.weekday - 1]}, ${months[now.month - 1]} ${now.day}, ${now.year}'
        ' — ${BrandingService.stationName}';
  }

  double _yInterval(double maxY) {
    if (maxY <= 0) return 5;
    final target = maxY / 4;
    if (target < 1) return 1;
    final exp  = (log(target) / log(10)).floor().toDouble();
    final mag  = pow(10, exp).toDouble();
    final norm = target / mag;
    final double nice;
    if (norm <= 1.5)    { nice = 1; }
    else if (norm <= 3) { nice = 2; }
    else if (norm <= 7) { nice = 5; }
    else                { nice = 10; }
    return nice * mag;
  }

  double _computeYMax(double rawMax) {
    if (rawMax <= 0) return 10;
    final iv = _yInterval(rawMax);
    return ((rawMax / iv).ceil() + 1) * iv;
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

  TextStyle _colStyle() => AppTextStyles.labelMd.copyWith(
      color: AppColors.muted, fontWeight: FontWeight.w600);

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

  // "● Live · updated hh:mm" — the time the latest orders snapshot arrived.
  Object? _lastOrdersData;
  DateTime _lastUpdated = DateTime.now();
  DateTime _updatedAt(AsyncSnapshot<QuerySnapshot> snap) {
    if (snap.hasData && !identical(snap.data, _lastOrdersData)) {
      _lastOrdersData = snap.data;
      _lastUpdated = DateTime.now();
    }
    return _lastUpdated;
  }

  String _hhmm(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  // ── build ─────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (ctx, outer) {
      return StreamBuilder<QuerySnapshot>(
        stream: _ordersStream,
        builder: (context, ordSnap) {
          if (ordSnap.hasError) return _streamError('orders');
          return StreamBuilder<QuerySnapshot>(
            stream: _inventoryStream,
            builder: (context, invSnap) {
              if (invSnap.hasError) return _streamError('inventory');

              final orders = (ordSnap.data?.docs ?? [])
                  .map((d) => OrderModel.fromMap(
                      d.id, d.data() as Map<String, dynamic>))
                  .where((o) => !o.isHistorical)
                  .toList();

              final inventory = (invSnap.data?.docs ?? [])
                  .map((d) => InventoryModel.fromMap(
                      d.id, d.data() as Map<String, dynamic>))
                  .toList();

              // KPI calculations — shared ledger rules (live orders only).
              final (dayStart, dayEnd) = LedgerCalc.dayRange(DateTime.now());
              final today = LedgerCalc.compute(
                  orders: orders, start: dayStart, end: dayEnd,
                  includeHistorical: false);
              final previousStart = dayStart.subtract(const Duration(days: 1));
              final previous = LedgerCalc.compute(
                  orders: orders, start: previousStart, end: dayStart,
                  includeHistorical: false);
              final todayOrders = orders.where((order) =>
                  order.createdAt != null &&
                  !order.createdAt!.isBefore(dayStart) &&
                  order.createdAt!.isBefore(dayEnd));
              final todayMetrics = AnalyticsMetrics.calculate(
                periodOrders: todayOrders,
                totals: today,
                previousTotals: previous,
              );
              final needsAction    = orders.where((o) => o.status == 'Pending').length;
              final outForDelivery = orders
                  .where((o) => o.type == 'Delivery' && o.status == 'In Transit')
                  .length;


              final lowStockItems = inventory.where((i) => i.isLowOrOut).toList();
              final weeklySales   = _weeklySales(orders);
              final maxSales      = weeklySales.values.isEmpty
                  ? 1
                  : weeklySales.values.reduce((a, b) => a > b ? a : b);

              final isPhone  = outer.maxWidth < 600;
              final isNarrow = outer.maxWidth < 700;

              // Row-fill: show enough rows so the card fills the viewport.
              // ~614 px is the fixed overhead above the table rows.
              final rowCount = isPhone ? 8
                  : ((outer.maxHeight - 614) / 48).floor().clamp(5, 15);

              final recentOrders = (orders.toList()
                ..sort((a, b) {
                  if (a.createdAt == null) return 1;
                  if (b.createdAt == null) return -1;
                  return b.createdAt!.compareTo(a.createdAt!);
                })).take(rowCount).toList();

              return Container(
                color: AppColors.bg,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [

                      // ── Header ────────────────────────────────────────
                      Text('Dashboard', style: AppTextStyles.pageTitle),
                      const SizedBox(height: 2),
                      Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, children: [
                        Text('${_headerDate()} · ${LedgerCalc.liveOnlyLabel}',
                            style: TextStyle(fontSize: 12, color: AppColors.muted)),
                        Text('● Live · updated ${_hhmm(_updatedAt(ordSnap))}',
                            style: TextStyle(fontSize: 12, color: AppColors.accent2,
                                fontWeight: FontWeight.w600)),
                      ]),
                      const SizedBox(height: 12),

                      // ── Low-stock banner ──────────────────────────────
                      if (lowStockItems.isNotEmpty)
                        Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: AppColors.warn.withValues(alpha: 0.08),
                            border: Border.all(
                                color: AppColors.warn.withValues(alpha: 0.3)),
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

                      _insightBanner(todayMetrics),
                      const SizedBox(height: 12),

                      // ── KPI row ───────────────────────────────────────
                      _kpiRow(
                        todayActive: today.orderCount,
                        gallonsSold: today.gallonsSold,
                        revenue: today.sales,
                        unpaid: today.unpaid,
                        needsAction: needsAction,
                        outForDelivery: outForDelivery,
                        outstandingBalance: _outstandingBalance,
                        outstandingCount: _outstandingCount,
                        collectedToday: today.collected,
                        collectedTodayCash: today.collectedCash,
                        collectedTodayGCash: today.collectedGCash,
                        isPhone: isPhone,
                        isTablet: !isPhone && outer.maxWidth <= 1024,
                      ),
                      const SizedBox(height: 16),

                      // ── Charts row ────────────────────────────────────
                      if (isNarrow)
                        Column(children: [
                          WfCard(
                            title: 'Weekly Gallons Sold',
                            child: SizedBox(
                              height: 180,
                              child: _gallonsChart(weeklySales, maxSales),
                            ),
                          ),
                          const SizedBox(height: 12),
                          WfCard(
                            title: 'Order Summary — This Month',
                            child: _summary(orders),
                          ),
                        ])
                      else
                        SizedBox(
                          height: 280,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(flex: 2, child: WfCard(
                                title: 'Weekly Gallons Sold',
                                // Expanded fills the WfCard column's remaining height.
                                child: Expanded(child: _gallonsChart(weeklySales, maxSales)),
                              )),
                              const SizedBox(width: 12),
                              Expanded(child: WfCard(
                                title: 'Order Summary — This Month',
                                child: _summary(orders),
                              )),
                            ],
                          ),
                        ),
                      const SizedBox(height: 16),

                      if (widget.showCustomerFeedback) ...[
                        CustomerFeedbackCard(
                          orders: orders,
                          isLoading: ordSnap.connectionState ==
                                  ConnectionState.waiting &&
                              !ordSnap.hasData,
                        ),
                        const SizedBox(height: 16),
                      ],

                      // ── Recent Orders ─────────────────────────────────
                      WfCard(
                          title: 'Recent Orders',
                          action: widget.onNavigateToOrders != null
                              ? TextButton(
                                  style: TextButton.styleFrom(
                                    minimumSize: Size.zero,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 4),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  onPressed: widget.onNavigateToOrders,
                                  child: Text('View all',
                                      style: TextStyle(
                                          fontSize: 12,
                                          color: AppColors.accent)),
                                )
                              : Text('Live data',
                                  style: TextStyle(
                                      fontSize: 11, color: AppColors.accent2)),
                          child: recentOrders.isEmpty
                              ? Padding(
                                  padding: const EdgeInsets.all(20),
                                  child: Center(child: Text('No orders yet.',
                                      style: TextStyle(
                                          color: AppColors.muted,
                                          fontSize: 13))))
                              : _ordersTable(recentOrders, isPhone),
                        ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      );
    });
  }

  // ── KPI row ───────────────────────────────────────────────────────────────
  Widget _insightBanner(AnalyticsMetrics metrics) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: AppColors.accent.withValues(alpha: 0.07),
          border: Border.all(color: AppColors.accent.withValues(alpha: 0.25)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.auto_awesome_outlined, size: 17, color: AppColors.accent),
          const SizedBox(width: 9),
          Expanded(child: Text(
            AnalyticsInsights.short(metrics),
            style: TextStyle(fontSize: 12, height: 1.4, color: AppColors.text2),
          )),
        ]),
      );

  Widget _kpiRow({
    required int todayActive,
    required int gallonsSold,
    required double revenue,
    required double unpaid,
    required int needsAction,
    required int outForDelivery,
    required double outstandingBalance,
    required int outstandingCount,
    required double collectedToday,
    required double collectedTodayCash,
    required double collectedTodayGCash,
    required bool isPhone,
    required bool isTablet,
  }) {
    Widget needsActionCard = AnimatedBuilder(
      animation: _pulseCtrl,
      builder: (_, child) => Transform.scale(
        scale: 1.0 + _pulseCtrl.value * 0.03,
        child: child,
      ),
      child: KpiCard(
        label: 'Needs Action',
        value: '$needsAction',
        sub: needsAction > 0 ? 'Confirm pending orders' : 'All clear',
        accentColor: needsAction > 0 ? AppColors.warn : AppColors.accent2,
        subType: needsAction > 0 ? SubType.down : SubType.up,
      ),
    );
    Widget outCard = KpiCard(
      label: 'Out for Delivery',
      value: '$outForDelivery',
      sub: outForDelivery > 0 ? 'Delivering now' : 'None out',
      accentColor: outForDelivery > 0 ? AppColors.accent : AppColors.accent2,
      subType: outForDelivery > 0 ? SubType.neutral : SubType.up,
    );

    if (widget.onNavigateToOrders != null) {
      needsActionCard = MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: widget.onNavigateToOrders,
          child: needsActionCard,
        ),
      );
    }
    if (widget.onNavigateToDelivery != null) {
      outCard = MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: widget.onNavigateToDelivery,
          child: outCard,
        ),
      );
    }

    final cards = [
      KpiCard(
        label: "Today's Orders",
        value: '$todayActive',
        sub: todayActive == 0
            ? 'No orders today'
            : '$gallonsSold gallons sold',
        accentColor: AppColors.accent2,
        subType: todayActive > 0 ? SubType.up : SubType.neutral,
      ),
      KpiCard(
        label: 'Sales today',
        value: '₱${revenue.toStringAsFixed(0)}',
        sub: 'orders placed today',
        info: 'Total of the orders placed today, paid or not'
            '${unpaid > 0 ? ' (₱${unpaid.toStringAsFixed(0)} still unpaid)' : ''}. '
            'Free reward orders are not sales.',
        subType: SubType.neutral,
      ),
      needsActionCard,
      outCard,
      KpiCard(
        label: 'Outstanding',
        value: '₱${outstandingBalance.toStringAsFixed(0)}',
        sub: outstandingBalance > 0
            ? '$outstandingCount customer${outstandingCount == 1 ? '' : 's'} owe'
            : 'All settled',
        accentColor: outstandingBalance > 0 ? AppColors.danger : AppColors.accent2,
        subType: outstandingBalance > 0 ? SubType.down : SubType.up,
      ),
      KpiCard(
        label: 'Cash received today',
        value: '₱${collectedToday.toStringAsFixed(0)}',
        sub: 'including old balances',
        info: 'Money actually received today (cash ₱${collectedTodayCash.toStringAsFixed(0)}'
            ' · GCash ₱${collectedTodayGCash.toStringAsFixed(0)}), including payments '
            'for older orders, minus change and refunds given today.',
        accentColor: collectedToday > 0 ? AppColors.accent2 : AppColors.muted,
        subType: SubType.neutral,
      ),
    ];

    // Phone 2 per row, tablet 3 per row, desktop one row; every card in a
    // row has the same height.
    final perRow = isPhone ? 2 : isTablet ? 3 : cards.length;
    final gap = isPhone ? 10.0 : 12.0;
    return Column(children: [
      for (int r = 0; r < cards.length; r += perRow) ...[
        if (r > 0) SizedBox(height: gap),
        IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (int i = r; i < r + perRow; i++) ...[
              if (i > r) SizedBox(width: gap),
              Expanded(child: i < cards.length ? cards[i] : const SizedBox()),
            ],
          ]),
        ),
      ],
    ]);
  }

  // ── fl_chart weekly gallons bar chart ─────────────────────────────────────
  Widget _gallonsChart(Map<int, int> data, int maxVal) {
    final values  = List.generate(7, (i) => (data[i] ?? 0).toDouble());
    final safeMax = maxVal <= 0 ? 10.0 : maxVal.toDouble();
    final yMax    = _computeYMax(safeMax);
    final iv      = _yInterval(yMax);

    return LayoutBuilder(builder: (_, c) {
        final barW = ((c.maxWidth / 7) * 0.55).clamp(6.0, 24.0);
        return BarChart(
          BarChartData(
            maxY: yMax,
            barGroups: List.generate(7, (i) {
              final v       = values[i];
              final isToday = i == 6;
              return BarChartGroupData(
                x: i,
                barRods: [
                  BarChartRodData(
                    toY: v <= 0 ? 0.3 : v,
                    color: v <= 0
                        ? AppColors.border
                        : isToday
                            ? AppColors.accent
                            : AppColors.accent.withValues(alpha: 0.55),
                    width: barW,
                    borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(4)),
                  ),
                ],
              );
            }),
            titlesData: FlTitlesData(
              leftTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 28,
                  interval: iv,
                  getTitlesWidget: (val, meta) {
                    if (val == 0) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Text('${val.toInt()}',
                          style: AppTextStyles.micro
                              .copyWith(color: AppColors.text2),
                          textAlign: TextAlign.right),
                    );
                  },
                ),
              ),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 30,
                  getTitlesWidget: (val, meta) {
                    final i = val.toInt();
                    if (i < 0 || i >= 7) return const SizedBox.shrink();
                    final d = DateTime.now().subtract(Duration(days: 6 - i));
                    const abbrevs = [
                      'Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat',
                    ];
                    final isToday = i == 6;
                    return Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(abbrevs[d.weekday % 7],
                            style: AppTextStyles.micro.copyWith(
                                color: isToday
                                    ? AppColors.accent
                                    : AppColors.muted)),
                        Text('${d.day}',
                            style: AppTextStyles.micro
                                .copyWith(color: AppColors.muted)),
                      ]),
                    );
                  },
                ),
              ),
              rightTitles: const AxisTitles(
                  sideTitles: SideTitles(showTitles: false)),
              topTitles:   const AxisTitles(
                  sideTitles: SideTitles(showTitles: false)),
            ),
            gridData: FlGridData(
              show: true,
              drawVerticalLine: false,
              horizontalInterval: iv,
              getDrawingHorizontalLine: (_) =>
                  FlLine(color: AppColors.border, strokeWidth: 0.5),
            ),
            borderData: FlBorderData(show: false),
            barTouchData: BarTouchData(
              touchTooltipData: BarTouchTooltipData(
                getTooltipColor: (_) => AppColors.surface2,
                getTooltipItem: (group, _, rod, rodIdx) => BarTooltipItem(
                  '${rod.toY.toInt()} gal',
                  TextStyle(
                      color: AppColors.text,
                      fontSize: 12,
                      fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ),
        );
    });
  }

  // ── Order Summary ─────────────────────────────────────────────────────────
  Widget _summary(List<OrderModel> allOrders) {
    final now = DateTime.now();
    final orders = allOrders
        .where((o) =>
            o.createdAt != null &&
            o.createdAt!.year  == now.year &&
            o.createdAt!.month == now.month)
        .toList();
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
      _summaryRow('Pending',             '$pending',   AppColors.warn,   total: total),
      _summaryRow('Confirmed',           '$confirmed', AppColors.accent,  total: total),
      _summaryRow('In Progress',         '$transit',   AppColors.accent2, total: total),
      _summaryRow('Completed/Delivered', '$done',      AppColors.accent2, total: total),
      _summaryRow('Cancelled',           '$cancelled', AppColors.danger,  total: total),
    ]);
  }

  Widget _summaryRow(String label, String val, Color color,
      {required int total}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(children: [
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Text(label, style: TextStyle(fontSize: 11, color: AppColors.muted)),
            Text(val,
                style: TextStyle(
                    fontSize: 11,
                    color: color,
                    fontFeatures: const [FontFeature('tnum')],
                    fontWeight: FontWeight.w600)),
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

  // ── Recent Orders table ───────────────────────────────────────────────────
  Widget _ordersTable(List<OrderModel> orders, bool isPhone) {
    if (isPhone) {
      return Column(
        children: orders.map((o) => GestureDetector(
          onTap: () => showDialog(
            context: context,
            builder: (_) => OrderDetailDialog(order: o),
          ),
          child: Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              border: Border.all(color: AppColors.border),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(children: [
              Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(o.displayId,
                      style: TextStyle(
                          fontSize: 11,
                          fontFeatures: const [FontFeature('tnum')],
                          color: AppColors.accent,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(o.customerName,
                      style: TextStyle(fontSize: 12, color: AppColors.text)),
                  Text('${o.quantity} gal • ${fmtDateTime(o.createdAt)}',
                      style: TextStyle(fontSize: 11, color: AppColors.muted)),
                ],
              )),
              StatusBadge(label: o.status, type: _badge(o.status)),
            ]),
          ),
        )).toList(),
      );
    }

    // Flex-based table: no DataTable (avoids checkbox column).
    // Flex weights: Order ID 1.4 | Customer 2 | Qty 0.6 | Payment 1 | Status 1.3 | Date & Time 1.7
    const hPad = EdgeInsets.symmetric(horizontal: 12, vertical: 0);
    Widget cell(Widget w, int flex) =>
        Expanded(flex: flex * 10 ~/ 1, child: Padding(padding: hPad, child: w));

    Widget headerCell(String t, int flex) => cell(
        Text(t, style: _colStyle(), overflow: TextOverflow.ellipsis), flex);

    return Column(children: [
      // Header
      Container(
        color: AppColors.surface2,
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(children: [
          headerCell('Order ID',    14),
          headerCell('Customer',    20),
          headerCell('Qty',          6),
          headerCell('Payment',     10),
          headerCell('Status',      13),
          headerCell('Date & Time', 17),
        ]),
      ),
      Container(height: 1, color: AppColors.border),
      // Data rows
      ...orders.map((o) => _RecentRow(
        onTap: () => showDialog(
          context: context,
          builder: (_) => OrderDetailDialog(order: o),
        ),
        child: Row(children: [
          cell(Text(o.displayId,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 12, color: AppColors.accent,
                  fontFeatures: const [FontFeature('tnum')],
                  fontWeight: FontWeight.w600)), 14),
          cell(Text(o.customerName,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 12, color: AppColors.text,
                  fontWeight: FontWeight.w500)), 20),
          cell(Text('${o.quantity}',
              style: TextStyle(fontSize: 12, color: AppColors.text2)), 6),
          cell(Text(o.paymentStatus,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 12,
                  color: o.paymentStatus == 'Paid'
                      ? AppColors.accent2 : AppColors.warn,
                  fontWeight: FontWeight.w500)), 10),
          cell(StatusBadge(label: o.status, type: _badge(o.status)), 13),
          cell(Text(fmtDateTime(o.createdAt),
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 12, color: AppColors.muted,
                  fontFeatures: const [FontFeature('tnum')])), 17),
        ]),
      )),
    ]);
  }
}

// ── Hover-highlight row for Recent Orders ─────────────────────────────────────

class _RecentRow extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  const _RecentRow({required this.child, this.onTap});
  @override
  State<_RecentRow> createState() => _RecentRowState();
}

class _RecentRowState extends State<_RecentRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter:  (_) => setState(() => _hovered = true),
      onExit:   (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          height: 48,
          color: _hovered
              ? AppColors.accent.withValues(alpha: 0.06)
              : AppColors.surface,
          child: widget.child,
        ),
      ),
    );
  }
}
