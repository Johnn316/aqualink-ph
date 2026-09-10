import 'dart:async';
// ignore: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

class AnalyticsScreen extends StatefulWidget {
  const AnalyticsScreen({super.key});
  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen> {
  String _selectedPeriod = 'month';
  List<Map<String, dynamic>> _expenseDocs = [];
  StreamSubscription<QuerySnapshot>? _expenseSub;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _expenseSub = FirestoreService.streamExpenses().listen((snap) {
      if (!mounted) return;
      setState(() {
        _expenseDocs = snap.docs
            .map((d) => d.data() as Map<String, dynamic>)
            .toList();
      });
    });
  }

  @override
  void dispose() {
    _expenseSub?.cancel();
    themeNotifier.removeListener(_onTheme);
    super.dispose();
  }

  void _onTheme() => setState(() {});

  Widget _streamError() => Container(
    color: AppColors.bg,
    child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.cloud_off_outlined, size: 48,
          color: AppColors.muted.withValues(alpha: 0.5)),
      const SizedBox(height: 12),
      Text('Could not load analytics data.',
          style: TextStyle(color: AppColors.text, fontWeight: FontWeight.w600)),
      const SizedBox(height: 4),
      Text('Check your connection and try refreshing.',
          style: TextStyle(color: AppColors.muted, fontSize: 12)),
    ])),
  );

  // ── Helpers ───────────────────────────────────────────────────────────────

  bool _isInPeriod(DateTime? dt) {
    if (dt == null) return false;
    final now = DateTime.now();
    switch (_selectedPeriod) {
      case 'week':
        final cutoff = DateTime(now.year, now.month, now.day)
            .subtract(const Duration(days: 6));
        return !dt.isBefore(cutoff);
      case 'year':
        return dt.year == now.year;
      default:
        return dt.year == now.year && dt.month == now.month;
    }
  }

  List<double> _monthlyRevenue(List<OrderModel> orders) {
    final now = DateTime.now();
    final totals = List<double>.filled(12, 0);
    for (final o in orders) {
      if (o.createdAt == null) continue;
      if (o.createdAt!.year != now.year) continue;
      if (o.status == 'Cancelled') continue;
      if (o.paymentStatus != 'Paid') continue;
      totals[o.createdAt!.month - 1] += o.amount;
    }
    return totals;
  }

  List<double> _dailyRevenue(List<OrderModel> orders) {
    final now = DateTime.now();
    final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
    final totals = List<double>.filled(daysInMonth, 0);
    for (final o in orders) {
      if (o.createdAt == null) continue;
      if (o.createdAt!.year != now.year || o.createdAt!.month != now.month) continue;
      if (o.status == 'Cancelled') continue;
      if (o.paymentStatus != 'Paid') continue;
      totals[o.createdAt!.day - 1] += o.amount;
    }
    return totals;
  }

  List<double> _weeklyRevenue(List<OrderModel> orders) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final totals = List<double>.filled(7, 0);
    for (final o in orders) {
      if (o.createdAt == null) continue;
      if (o.status == 'Cancelled') continue;
      if (o.paymentStatus != 'Paid') continue;
      final d = DateTime(o.createdAt!.year, o.createdAt!.month, o.createdAt!.day);
      final diff = today.difference(d).inDays;
      if (diff >= 0 && diff < 7) totals[6 - diff] += o.amount;
    }
    return totals;
  }

  List<String> _chartLabels() {
    final now = DateTime.now();
    switch (_selectedPeriod) {
      case 'week':
        const days = ['Mon','Tue','Wed','Thu','Fri','Sat','Sun'];
        return List.generate(7, (i) {
          final d = now.subtract(Duration(days: 6 - i));
          return days[(d.weekday - 1) % 7];
        });
      case 'month':
        final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
        return List.generate(daysInMonth, (i) {
          final day = i + 1;
          if (day == 1 || day % 7 == 0 || day == daysInMonth) return '$day';
          return '';
        });
      default:
        return ['J','F','M','A','M','J','J','A','S','O','N','D'];
    }
  }

  int _highlightIdx() {
    final now = DateTime.now();
    switch (_selectedPeriod) {
      case 'week':  return 6;
      case 'month': return now.day - 1;
      default:      return now.month - 1;
    }
  }

  String _chartTitle() {
    final now = DateTime.now();
    const months = ['January','February','March','April','May','June',
                    'July','August','September','October','November','December'];
    switch (_selectedPeriod) {
      case 'week':  return 'Daily Revenue — Last 7 Days';
      case 'month': return 'Daily Revenue — ${months[now.month - 1]} ${now.year}';
      default:      return 'Monthly Revenue — ${now.year}';
    }
  }

  double _forecast(List<double> monthly) {
    final now = DateTime.now();
    final idx = now.month - 1;
    final slice = monthly.sublist(max(0, idx - 3), idx);
    if (slice.isEmpty) return 0;
    final avg = slice.fold(0.0, (s, v) => s + v) / slice.length;
    return avg * 1.1;
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
      stream: FirestoreService.streamOrders(),
      builder: (context, snapshot) {
        if (snapshot.hasError) return _streamError();
        final orders = (snapshot.data?.docs ?? [])
            .map((d) => OrderModel.fromMap(d.id, d.data() as Map<String, dynamic>))
            .toList();

        final periodExpenses = _expenseDocs.fold(0.0, (s, d) {
          final ts = d['date'] as Timestamp?;
          if (ts == null) return s;
          return _isInPeriod(ts.toDate())
              ? s + ((d['amount'] as num?) ?? 0).toDouble()
              : s;
        });

        final periodLabel = _selectedPeriod == 'week'
            ? 'last 7 days'
            : _selectedPeriod == 'year' ? 'this year' : 'this month';
        final thisPeriod = orders.where((o) => _isInPeriod(o.createdAt)).toList();
        final grossRevenue = thisPeriod
            .where((o) => o.paymentStatus == 'Paid' && o.status != 'Cancelled')
            .fold(0.0, (s, o) => s + o.amount);
        final transactions = thisPeriod
            .where((o) => o.status != 'Cancelled')
            .length;
        final netProfit = grossRevenue - periodExpenses;

        final active = orders.where((o) => o.status != 'Cancelled').toList();
        final walkinCount   = active.where((o) => o.type == 'Walk-in').length;
        final deliveryCount = active.where((o) => o.type == 'Delivery').length;
        final total = walkinCount + deliveryCount;
        final walkinPct   = total > 0 ? (walkinCount   / total * 100).round() : 0;
        final deliveryPct = total > 0 ? (deliveryCount / total * 100).round() : 0;

        final monthly = _monthlyRevenue(orders);
        final chartValues = _selectedPeriod == 'week'
            ? _weeklyRevenue(orders)
            : _selectedPeriod == 'month' ? _dailyRevenue(orders) : monthly;
        final chartMax = chartValues.isEmpty ? 0.0 : chartValues.reduce(max);

        final forecast = _forecast(monthly);
        final projectedGallons = grossRevenue > 0 && transactions > 0
            ? ((forecast / (grossRevenue / transactions)) * 1.0).round()
            : 0;

        final isLoading = snapshot.connectionState == ConnectionState.waiting;

        return LayoutBuilder(builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 700;

          // ── Shared widgets ────────────────────────────────────────────────
          final headerRow = Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Sales Analytics & Profit Reports', style: AppTextStyles.pageTitle),
                Text('Revenue tracking, forecasts, and business insights',
                    style: TextStyle(fontSize: 12, color: AppColors.muted)),
              ]),
              Row(mainAxisSize: MainAxisSize.min, children: [
                _periodToggle(),
                const SizedBox(width: 10),
                GestureDetector(
                  onTap: isLoading
                      ? null
                      : () => _exportCsv(
                          periodOrders: thisPeriod,
                          monthly: monthly,
                          grossRevenue: grossRevenue,
                          expenses: periodExpenses,
                          netProfit: netProfit,
                          transactions: transactions,
                          periodLabel: periodLabel,
                        ),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                    decoration: BoxDecoration(
                        color: AppColors.surface2,
                        border: Border.all(color: AppColors.border),
                        borderRadius: BorderRadius.circular(6)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.download_outlined, size: 13, color: AppColors.muted),
                      const SizedBox(width: 4),
                      Text('Export CSV',
                          style: TextStyle(fontSize: 12, color: AppColors.text2)),
                    ]),
                  ),
                ),
              ]),
            ],
          );

          final kpiSection = LayoutBuilder(builder: (_, c) {
            final kpiNarrow = c.maxWidth < 600;
            final kpis = [
              _kpi('Gross Revenue', '₱${_fmt(grossRevenue)}', AppColors.accent2,
                  'Paid orders — $periodLabel'),
              _kpi('Net Profit',
                  netProfit >= 0 ? '₱${_fmt(netProfit)}' : '−₱${_fmt(netProfit.abs())}',
                  netProfit >= 0 ? AppColors.accent : AppColors.danger,
                  'Gross ₱${_fmt(grossRevenue)} − Exp ₱${_fmt(periodExpenses)}'),
              _kpi('Transactions', '$transactions', AppColors.text,
                  '${_selectedPeriod == 'week' ? 'Last 7 days' : _selectedPeriod == 'year' ? 'This year' : 'This month'} (non-cancelled)'),
              _kpi('Total Orders (All)', '${active.length}', AppColors.warn,
                  '${orders.where((o) => o.status == "Cancelled").length} cancelled'),
            ];
            if (kpiNarrow) {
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
          });

          final loadingSpinner = Padding(
            padding: const EdgeInsets.symmetric(vertical: 40),
            child: Center(child: CircularProgressIndicator(color: AppColors.accent)),
          );

          // ── NARROW branch: existing stacked layout, unchanged bar height ─
          if (isNarrow) {
            return Container(
              color: AppColors.bg,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  headerRow,
                  const SizedBox(height: 16),
                  if (isLoading)
                    loadingSpinner
                  else ...[
                    kpiSection,
                    const SizedBox(height: 16),
                    _revenueChart(chartValues, chartMax, _highlightIdx(), _chartLabels()),
                    const SizedBox(height: 12),
                    _breakdownCard(walkinPct, deliveryPct, grossRevenue,
                        transactions, periodExpenses),
                    if (_selectedPeriod == 'year') ...[
                      const SizedBox(height: 16),
                      _forecastSection(forecast, projectedGallons, grossRevenue),
                    ],
                  ],
                ]),
              ),
            );
          }

          // ── WIDE branch ───────────────────────────────────────────────────
          // mainRowH fills available viewport height.
          // Minimum is set to the right panel's natural content height so the
          // right-panel Column never clips — on short windows the outer
          // SingleChildScrollView scrolls past the forced minimum.
          //
          // Overhead = padding(40) + header(~50) + SizedBox(16) + KPI(~76) + SizedBox(16) = ~198
          const overhead = 198.0;
          final rightPanelMinH = _selectedPeriod == 'year' ? 440.0 : 290.0;
          final mainRowH =
              (constraints.maxHeight - overhead).clamp(rightPanelMinH, double.infinity);

          // barAreaH is what the SizedBox wrapping the bars gets.
          // Chart card overhead = padding(32) + title+gap(36) + gap+footer(20) = 88px
          final barAreaH = (mainRowH - 88.0).clamp(60.0, double.infinity);

          return Container(
            color: AppColors.bg,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                headerRow,
                const SizedBox(height: 16),
                if (isLoading)
                  loadingSpinner
                else ...[
                  kpiSection,
                  const SizedBox(height: 16),
                  SizedBox(
                    height: mainRowH,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 6,
                          child: _revenueChart(
                            chartValues, chartMax, _highlightIdx(), _chartLabels(),
                            barAreaH: barAreaH,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 4,
                          child: _rightPanel(
                            walkinPct, deliveryPct, grossRevenue,
                            transactions, periodExpenses,
                            forecast, projectedGallons,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ]),
            ),
          );
        });
      },
    );
  }

  // ── Layout helpers ────────────────────────────────────────────────────────

  /// Right panel (wide layout only): breakdown + profit summary + forecast.
  Widget _rightPanel(int walkinPct, int deliveryPct, double revenue,
      int transactions, double expenses, double forecast, int projectedGallons) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _breakdownCard(walkinPct, deliveryPct, revenue, transactions, expenses),
        if (_selectedPeriod == 'year') ...[
          const SizedBox(height: 12),
          _forecastSection(forecast, projectedGallons, revenue),
        ],
      ],
    );
  }

  /// Forecast card — shared between narrow (below breakdown) and wide (right panel).
  Widget _forecastSection(double forecast, int projectedGallons, double grossRevenue) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text('Sales Forecast (Trend)', style: AppTextStyles.cardTitle),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: AppColors.accent.withValues(alpha: 0.1),
              border: Border.all(color: AppColors.accent.withValues(alpha: 0.4)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text('Based on Last 3 Months',
                style: TextStyle(fontSize: 10, color: AppColors.accent,
                    fontWeight: FontWeight.w600)),
          ),
        ]),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: _forecastKpi(
              'Next Month Forecast',
              forecast > 0 ? '₱${_fmt(forecast)}' : 'No data yet',
              AppColors.accent2)),
          const SizedBox(width: 12),
          Expanded(child: _forecastKpi(
              'Projected Gallons',
              projectedGallons > 0 ? '$projectedGallons' : '—',
              AppColors.accent)),
          const SizedBox(width: 12),
          Expanded(child: _forecastKpi(
              'Trend',
              forecast > grossRevenue ? 'Growing' : forecast > 0 ? 'Stable' : 'No data',
              forecast > grossRevenue ? AppColors.accent2 : AppColors.warn)),
        ]),
      ]),
    );
  }

  // ── Sub-widgets ────────────────────────────────────────────────────────────

  /// Bar chart. On wide layout, [barAreaH] is computed from the viewport so bars
  /// fill the card height. On narrow layout it defaults to 120px (original size).
  Widget _revenueChart(List<double> values, double maxVal, int highlightIdx,
      List<String> labels, {double? barAreaH}) {
    final safeMax = maxVal == 0 ? 1.0 : maxVal;
    final effectiveBarH = barAreaH ?? 120.0;
    // Reserve ~24px above each bar for the floating value label.
    final maxBarH = (effectiveBarH - 24.0).clamp(60.0, double.infinity);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_chartTitle(), style: AppTextStyles.cardTitle),
        const SizedBox(height: 16),
        SizedBox(
          height: effectiveBarH,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: List.generate(values.length, (i) {
              final val = values[i];
              final ratio = val / safeMax;
              final isHighlight = i == highlightIdx;
              final isFuture = i > highlightIdx;
              final barH = (maxBarH * ratio).clamp(4.0, maxBarH);
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                    if (val > 0)
                      Text('₱${_shortFmt(val)}',
                          style: TextStyle(fontSize: 7, color: AppColors.muted)),
                    const SizedBox(height: 2),
                    Container(
                      height: barH,
                      decoration: BoxDecoration(
                        color: isFuture
                            ? AppColors.border
                            : isHighlight
                                ? AppColors.accent
                                : ratio >= 0.7
                                    ? AppColors.accent2
                                    : AppColors.border,
                        borderRadius:
                            const BorderRadius.vertical(top: Radius.circular(3)),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(labels[i],
                        style: TextStyle(
                            fontSize: 9,
                            color: isHighlight ? AppColors.accent : AppColors.muted,
                            fontWeight: isHighlight
                                ? FontWeight.bold
                                : FontWeight.normal)),
                  ]),
                ),
              );
            }),
          ),
        ),
        const SizedBox(height: 6),
        Text('Showing paid orders only',
            style: TextStyle(fontSize: 10, color: AppColors.muted)),
      ]),
    );
  }

  Widget _periodToggle() {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(5),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          _periodBtn('Week'),
          Container(width: 1, color: AppColors.border),
          _periodBtn('Month'),
          Container(width: 1, color: AppColors.border),
          _periodBtn('Year'),
        ]),
      ),
    );
  }

  Widget _periodBtn(String label) {
    final active = _selectedPeriod == label.toLowerCase();
    return GestureDetector(
      onTap: () => setState(() => _selectedPeriod = label.toLowerCase()),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
        color: active ? AppColors.accent : AppColors.surface2,
        child: Text(label,
            style: TextStyle(
                fontSize: 11,
                color: active ? Colors.white : AppColors.muted,
                fontWeight: active ? FontWeight.w600 : FontWeight.normal)),
      ),
    );
  }

  Widget _breakdownCard(int walkinPct, int deliveryPct, double revenue,
      int transactions, double expenses) {
    return Column(children: [
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            color: AppColors.surface,
            border: Border.all(color: AppColors.border),
            borderRadius: BorderRadius.circular(10)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Revenue Breakdown', style: AppTextStyles.cardTitle),
          const SizedBox(height: 16),
          _legend('Walk-in',       '$walkinPct%',   AppColors.accent),
          const SizedBox(height: 8),
          _legend('Delivery',      '$deliveryPct%', AppColors.accent2),
          const SizedBox(height: 8),
          _legend('Subscriptions', '—',             AppColors.warn),
        ]),
      ),
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            color: AppColors.surface,
            border: Border.all(color: AppColors.border),
            borderRadius: BorderRadius.circular(10)),
        child: Column(children: [
          _profitRow('Gross Revenue', revenue > 0 ? '₱${_fmt(revenue)}' : '—'),
          _profitRow('Expenses',
              expenses > 0 ? '−₱${_fmt(expenses)}' : '₱0.00'),
          _profitRow('Net Profit',
              (revenue > 0 || expenses > 0)
                  ? ((revenue - expenses) >= 0
                      ? '₱${_fmt(revenue - expenses)}'
                      : '−₱${_fmt((revenue - expenses).abs())}')
                  : '—'),
          _profitRow('Transactions', '$transactions'),
        ]),
      ),
    ]);
  }

  Widget _legend(String label, String pct, Color color) => Row(children: [
    Container(width: 10, height: 10,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
    const SizedBox(width: 8),
    Expanded(child: Text(label,
        style: TextStyle(fontSize: 12, color: AppColors.text2))),
    Text(pct,
        style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w600)),
  ]);

  Widget _profitRow(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      Text(label, style: TextStyle(fontSize: 12, color: AppColors.muted)),
      Text(value,
          style: TextStyle(fontSize: 12, color: AppColors.text,
              fontWeight: FontWeight.w600, fontFamily: 'monospace')),
    ]),
  );

  Widget _forecastKpi(String label, String value, Color color) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
        color: AppColors.surface2,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(8)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: TextStyle(fontSize: 10, color: AppColors.muted)),
      const SizedBox(height: 4),
      Text(value,
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700,
              color: color, fontFamily: 'monospace')),
    ]),
  );

  void _exportCsv({
    required List<OrderModel> periodOrders,
    required List<double> monthly,
    required double grossRevenue,
    required double expenses,
    required double netProfit,
    required int transactions,
    required String periodLabel,
  }) {
    final now = DateTime.now();
    const months = [
      'January','February','March','April','May','June',
      'July','August','September','October','November','December',
    ];
    final buf = StringBuffer();

    buf.writeln('=== Orders ($periodLabel) ===');
    buf.writeln('Order ID,Date,Customer,Type,Category,Payment Method,Payment Status,Order Status,Qty,Amount (PHP)');
    for (final o in periodOrders) {
      final date = o.createdAt != null
          ? '${o.createdAt!.year}-${_csvPad(o.createdAt!.month)}-${_csvPad(o.createdAt!.day)}'
          : '';
      buf.writeln([
        _csvField(o.displayId),
        date,
        _csvField(o.customerName),
        _csvField(o.type),
        _csvField(o.orderCategory),
        _csvField(o.paymentMethod),
        _csvField(o.paymentStatus),
        _csvField(o.status),
        '${o.quantity}',
        o.amount.toStringAsFixed(2),
      ].join(','));
    }
    buf.writeln();

    buf.writeln('=== Monthly Revenue (${now.year}) ===');
    buf.writeln('Month,Revenue (PHP)');
    for (int i = 0; i < 12; i++) {
      buf.writeln('${months[i]},${monthly[i].toStringAsFixed(2)}');
    }
    buf.writeln();

    buf.writeln('=== Profit Summary ($periodLabel) ===');
    buf.writeln('Gross Revenue (PHP),Expenses (PHP),Net Profit (PHP),Transactions');
    buf.writeln(
        '${grossRevenue.toStringAsFixed(2)},'
        '${expenses.toStringAsFixed(2)},'
        '${netProfit.toStringAsFixed(2)},'
        '$transactions');

    final csv = '﻿${buf.toString()}';
    final blob = html.Blob([csv], 'text/csv;charset=utf-8');
    final url = html.Url.createObjectUrlFromBlob(blob);
    final filename =
        'aqualink_report_${now.year}-${_csvPad(now.month)}-${_csvPad(now.day)}.csv';
    html.AnchorElement(href: url)
      ..setAttribute('download', filename)
      ..click();
    html.Url.revokeObjectUrl(url);
  }

  String _csvField(String s) {
    if (s.contains(',') || s.contains('"') || s.contains('\n')) {
      return '"${s.replaceAll('"', '""')}"';
    }
    return s;
  }

  String _csvPad(int n) => n.toString().padLeft(2, '0');

  Widget _kpi(String label, String value, Color color, String sub) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(10)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label.toUpperCase(),
          style: TextStyle(fontSize: 10, color: AppColors.muted, letterSpacing: 0.5)),
      const SizedBox(height: 4),
      Text(value,
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700,
              color: color, fontFamily: 'monospace')),
      const SizedBox(height: 2),
      Text(sub, style: TextStyle(fontSize: 10, color: AppColors.muted)),
    ]),
  );

  String _fmt(double v) {
    final s = v.toStringAsFixed(0);
    final buf = StringBuffer();
    int count = 0;
    for (int i = s.length - 1; i >= 0; i--) {
      if (count > 0 && count % 3 == 0) buf.write(',');
      buf.write(s[i]);
      count++;
    }
    return buf.toString().split('').reversed.join();
  }

  String _shortFmt(double v) {
    if (v >= 1000) return '${(v / 1000).toStringAsFixed(0)}k';
    return v.toStringAsFixed(0);
  }
}
