import 'dart:async';
import 'dart:js_interop';
import 'dart:math';
import 'package:web/web.dart' as web;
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

  // ── Period navigation ─────────────────────────────────────────────────────
  // _viewMonth: the calendar month shown in month mode.
  // _viewWeekStart: the first day (date-only) of the 7-day window in week mode.
  // _defaultApplied: once true, auto-default never overrides manual navigation.
  late DateTime _viewMonth;
  late DateTime _viewWeekStart;
  int _viewYear = DateTime.now().year;
  bool _defaultApplied = false;
  DateTime? _earliestMonth; // null until loaded; ← disabled while null

  static DateTime _todayOnly() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  late final Stream<QuerySnapshot> _ordersStream;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _viewMonth     = DateTime(now.year, now.month);
    _viewWeekStart = _todayOnly().subtract(const Duration(days: 6));
    themeNotifier.addListener(_onTheme);
    _ordersStream = FirestoreService.streamOrders();
    _initEarliestMonth();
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

  // Auto-default: called once on first non-empty stream delivery.
  // _defaultApplied is set to true immediately so no subsequent stream
  // update (or user navigation) can trigger this again.
  void _applyDefault(List<OrderModel> orders) {
    if (_defaultApplied) return;
    _defaultApplied = true;
    final historical = orders
        .where((o) => o.isHistorical && o.createdAt != null)
        .toList();
    if (historical.isEmpty) return;

    final now          = DateTime.now();
    final currentKey   = _ym(now.year, now.month);

    // Count orders per month (exclude current month — it's still accumulating)
    final monthCounts = <String, int>{};
    for (final o in historical) {
      final key = _ym(o.createdAt!.year, o.createdAt!.month);
      if (key == currentKey) continue;
      monthCounts[key] = (monthCounts[key] ?? 0) + 1;
    }

    DateTime? candidate;
    if (monthCounts.isNotEmpty) {
      final avg       = monthCounts.values.fold(0, (s, v) => s + v) /
                        monthCounts.length;
      final threshold = avg * 0.5;
      final qualifying = monthCounts.entries
          .where((e) => e.value >= threshold)
          .toList()
        ..sort((a, b) => b.key.compareTo(a.key));
      if (qualifying.isNotEmpty) {
        final parts = qualifying.first.key.split('-');
        candidate = DateTime(int.parse(parts[0]), int.parse(parts[1]));
      }
    }

    // Fallback: latest historical order's month
    if (candidate == null) {
      DateTime? latest;
      for (final o in historical) {
        if (latest == null || o.createdAt!.isAfter(latest)) latest = o.createdAt;
      }
      if (latest != null) candidate = DateTime(latest.year, latest.month);
    }

    if (candidate == null) return;
    final currentMonth = DateTime(now.year, now.month);
    _viewMonth = candidate.isBefore(currentMonth) ? candidate : currentMonth;
    _viewYear  = _viewMonth.year;

    // Clamp week window — end day cannot exceed today
    final today   = _todayOnly();
    final weekEnd = candidate.isBefore(today)
        ? DateTime(candidate.year, candidate.month,
            DateTime(candidate.year, candidate.month + 1, 0).day)
        : today;
    final clampedWeekEnd = weekEnd.isBefore(today) ? weekEnd : today;
    _viewWeekStart = clampedWeekEnd.subtract(const Duration(days: 6));
  }

  // ── Month-mode navigation ─────────────────────────────────────────────────
  Future<void> _initEarliestMonth() async {
    try {
      final snap = await FirestoreService.orders
          .where('isHistorical', isEqualTo: true)
          .orderBy('createdAt', descending: false)
          .limit(1)
          .get();
      if (snap.docs.isEmpty) return;
      if (!mounted) return;
      final data = snap.docs.first.data() as Map<String, dynamic>;
      final ts = data['createdAt'] as Timestamp;
      final d  = ts.toDate();
      setState(() => _earliestMonth = DateTime(d.year, d.month));
    } catch (_) {
    }
  }

  bool get _atOldestMonth {
    if (_earliestMonth == null) return false; // allow ← while still loading
    return _viewMonth.year == _earliestMonth!.year &&
        _viewMonth.month == _earliestMonth!.month;
  }

  bool get _atCurrentMonth {
    final now = DateTime.now();
    return _viewMonth.year == now.year && _viewMonth.month == now.month;
  }

  void _prevMonth() {
    if (_atOldestMonth) return;
    setState(() => _viewMonth = DateTime(_viewMonth.year, _viewMonth.month - 1));
  }

  void _nextMonth() {
    if (_atCurrentMonth) return;
    setState(() => _viewMonth = DateTime(_viewMonth.year, _viewMonth.month + 1));
  }

  void _showMonthPicker(BuildContext ctx) {
    final now     = DateTime.now();
    final earliest = _earliestMonth ?? DateTime(now.year - 1, now.month);
    final ceiling = DateTime(now.year, now.month);
    const abbr    = ['Jan','Feb','Mar','Apr','May','Jun',
                     'Jul','Aug','Sep','Oct','Nov','Dec'];

    showDialog(
      context: ctx,
      builder: (_) => Dialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 300),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Text('Jump to Month', style: TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
                IconButton(
                  icon: Icon(Icons.close, size: 16, color: AppColors.muted),
                  onPressed: () => Navigator.pop(ctx),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(28, 28),
                    fixedSize: const Size(28, 28),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ]),
              const SizedBox(height: 12),
              ...List.generate(ceiling.year - earliest.year + 1, (yi) {
                final year   = earliest.year + yi;
                final mStart = year == earliest.year ? earliest.month : 1;
                final mEnd   = year == ceiling.year  ? ceiling.month  : 12;
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text('$year', style: TextStyle(
                        fontSize: 10, color: AppColors.muted,
                        fontWeight: FontWeight.w600, letterSpacing: 0.5)),
                  ),
                  Wrap(spacing: 6, runSpacing: 6, children: List.generate(
                    mEnd - mStart + 1, (mi) {
                      final m   = mStart + mi;
                      final sel = _viewMonth.year == year && _viewMonth.month == m;
                      return GestureDetector(
                        onTap: () {
                          Navigator.pop(ctx);
                          setState(() => _viewMonth = DateTime(year, m));
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: sel ? AppColors.accent2 : AppColors.surface2,
                            border: Border.all(color: sel
                                ? AppColors.accent2 : AppColors.border),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(abbr[m - 1], style: TextStyle(
                              fontSize: 12,
                              color: sel ? AppColors.onAccent2 : AppColors.text2,
                              fontWeight: sel
                                  ? FontWeight.w600 : FontWeight.normal)),
                        ),
                      );
                    },
                  )),
                  const SizedBox(height: 10),
                ]);
              }),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text('Cancel',
                      style: TextStyle(color: AppColors.muted, fontSize: 12)),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  // ── Week-mode navigation ──────────────────────────────────────────────────
  bool get _atCurrentWeek =>
      _viewWeekStart == _todayOnly().subtract(const Duration(days: 6));

  void _prevWeek() => setState(() =>
      _viewWeekStart = _viewWeekStart.subtract(const Duration(days: 7)));

  void _nextWeek() {
    if (_atCurrentWeek) return;
    final candidate = _viewWeekStart.add(const Duration(days: 7));
    final maxStart  = _todayOnly().subtract(const Duration(days: 6));
    setState(() => _viewWeekStart = candidate.isBefore(maxStart) ? candidate : maxStart);
  }

  // ── Year-mode navigation ──────────────────────────────────────────────────
  bool get _atCurrentYear => _viewYear == DateTime.now().year;
  void _prevYear() => setState(() => _viewYear--);
  void _nextYear() {
    if (_atCurrentYear) return;
    setState(() => _viewYear++);
  }

  void _showYearPicker(BuildContext ctx) {
    final now      = DateTime.now();
    final earliest = _earliestMonth?.year ?? (now.year - 5);
    showDialog(
      context: ctx,
      builder: (_) => Dialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 240),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Text('Select Year', style: TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
                IconButton(
                  icon: Icon(Icons.close, size: 16, color: AppColors.muted),
                  onPressed: () => Navigator.pop(ctx),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(28, 28),
                    fixedSize: const Size(28, 28),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ]),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: List.generate(
                now.year - earliest + 1, (i) {
                  final yr  = earliest + i;
                  final sel = yr == _viewYear;
                  return GestureDetector(
                    onTap: () {
                      Navigator.pop(ctx);
                      setState(() => _viewYear = yr);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: sel ? AppColors.accent2 : AppColors.surface2,
                        border: Border.all(
                            color: sel ? AppColors.accent2 : AppColors.border),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text('$yr', style: TextStyle(
                          fontSize: 13,
                          color: sel ? AppColors.onAccent2 : AppColors.text2,
                          fontWeight: sel ? FontWeight.w600 : FontWeight.normal)),
                    ),
                  );
                },
              )),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text('Cancel',
                      style: TextStyle(color: AppColors.muted, fontSize: 12)),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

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
    switch (_selectedPeriod) {
      case 'week':
        final end = _viewWeekStart.add(const Duration(days: 7));
        return !dt.isBefore(_viewWeekStart) && dt.isBefore(end);
      case 'year':
        return dt.year == _viewYear;
      default:
        return dt.year == _viewMonth.year && dt.month == _viewMonth.month;
    }
  }

  bool _isPrevPeriod(DateTime? dt) {
    if (dt == null) return false;
    switch (_selectedPeriod) {
      case 'week':
        final prevStart = _viewWeekStart.subtract(const Duration(days: 7));
        return !dt.isBefore(prevStart) && dt.isBefore(_viewWeekStart);
      case 'year':
        return dt.year == _viewYear - 1;
      default:
        final prevMonth = DateTime(_viewMonth.year, _viewMonth.month - 1);
        return dt.year == prevMonth.year && dt.month == prevMonth.month;
    }
  }

  // Current-year 12-slot array — used only for the year-mode bar chart display.
  List<double> _monthlyRevenue(List<OrderModel> orders) {
    final totals = List<double>.filled(12, 0);
    for (final o in orders) {
      if (o.createdAt == null) continue;
      if (o.createdAt!.year != _viewYear) continue;
      if (o.status == 'Cancelled') continue;
      if (o.paymentStatus != 'Paid') continue;
      totals[o.createdAt!.month - 1] += o.amount;
    }
    return totals;
  }

  // Cross-year keyed map for the forecast — avoids current-year-only bug.
  // Key format: "YYYY-MM" (zero-padded month). Paid, non-cancelled orders only.
  Map<String, double> _buildRevenueMap(List<OrderModel> orders) {
    final map = <String, double>{};
    for (final o in orders) {
      if (o.createdAt == null) continue;
      if (o.status == 'Cancelled') continue;
      if (o.paymentStatus != 'Paid') continue;
      final key =
          '${o.createdAt!.year}-${o.createdAt!.month.toString().padLeft(2, '0')}';
      map[key] = (map[key] ?? 0) + o.amount;
    }
    return map;
  }

  static String _ym(int year, int month) =>
      '$year-${month.toString().padLeft(2, '0')}';

  // 3-month trailing average × 1.10, with correct year-boundary handling.
  double _forecast(Map<String, double> revenueMap) {
    final now = DateTime.now();
    // Lookback: 3 months before the current month (may cross year boundary).
    final lookback = <double>[];
    for (int k = 1; k <= 3; k++) {
      int y = now.year, m = now.month - k;
      while (m <= 0) { m += 12; y--; }
      lookback.add(revenueMap[_ym(y, m)] ?? 0);
    }
    if (lookback.every((v) => v == 0)) return 0;
    final avg = lookback.fold(0.0, (s, v) => s + v) / lookback.length;
    return avg * 1.1;
  }

  List<double> _dailyRevenue(List<OrderModel> orders) {
    final daysInMonth = DateTime(_viewMonth.year, _viewMonth.month + 1, 0).day;
    final totals = List<double>.filled(daysInMonth, 0);
    for (final o in orders) {
      if (o.createdAt == null) continue;
      if (o.createdAt!.year != _viewMonth.year || o.createdAt!.month != _viewMonth.month) continue;
      if (o.status == 'Cancelled') continue;
      if (o.paymentStatus != 'Paid') continue;
      totals[o.createdAt!.day - 1] += o.amount;
    }
    return totals;
  }

  List<double> _weeklyRevenue(List<OrderModel> orders) {
    final weekEnd = _viewWeekStart.add(const Duration(days: 6));
    final totals  = List<double>.filled(7, 0);
    for (final o in orders) {
      if (o.createdAt == null) continue;
      if (o.status == 'Cancelled') continue;
      if (o.paymentStatus != 'Paid') continue;
      final d = DateTime(o.createdAt!.year, o.createdAt!.month, o.createdAt!.day);
      final diff = weekEnd.difference(d).inDays;
      if (diff >= 0 && diff < 7) totals[6 - diff] += o.amount;
    }
    return totals;
  }

  List<String> _chartLabels() {
    switch (_selectedPeriod) {
      case 'week':
        const days = ['Mon','Tue','Wed','Thu','Fri','Sat','Sun'];
        return List.generate(7, (i) {
          final d = _viewWeekStart.add(Duration(days: i));
          return days[(d.weekday - 1) % 7];
        });
      case 'month':
        final daysInMonth = DateTime(_viewMonth.year, _viewMonth.month + 1, 0).day;
        return List.generate(daysInMonth, (i) {
          final day = i + 1;
          if (day == 1 || day == 8 || day == 15 || day == 22 || day == 29 || day == daysInMonth) return '$day';
          return '';
        });
      default:
        return ['J','F','M','A','M','J','J','A','S','O','N','D'];
    }
  }

  int _highlightIdx() {
    final now = DateTime.now();
    switch (_selectedPeriod) {
      case 'week':
        // Highlight today's bar only when the current week is displayed
        if (!_atCurrentWeek) return -1;
        return 6;
      case 'month':
        // Highlight today's bar only when the current month is displayed
        if (!_atCurrentMonth) return -1;
        return now.day - 1;
      default:
        return now.month - 1;
    }
  }

  String _chartTitle() {
    const months = ['January','February','March','April','May','June',
                    'July','August','September','October','November','December'];
    switch (_selectedPeriod) {
      case 'week':
        final endDay = _viewWeekStart.add(const Duration(days: 6));
        final startLabel = '${months[_viewWeekStart.month - 1].substring(0, 3)} ${_viewWeekStart.day}';
        final endLabel   = '${months[endDay.month - 1].substring(0, 3)} ${endDay.day}, ${endDay.year}';
        return 'Daily Revenue — $startLabel – $endLabel';
      case 'month':
        return 'Daily Revenue — ${months[_viewMonth.month - 1]} ${_viewMonth.year}';
      default:
        return 'Monthly Revenue — $_viewYear';
    }
  }

  // ── Navigation strip widget (shown for week/month modes only) ─────────────
  Widget _navStrip(BuildContext ctx) {
    const months = ['January','February','March','April','May','June',
                    'July','August','September','October','November','December'];
    final String label;
    final bool prevDisabled;
    final VoidCallback onPrev;
    final VoidCallback? onNext;
    final bool canPick; // month picker only in month mode
    if (_selectedPeriod == 'week') {
      final endDay = _viewWeekStart.add(const Duration(days: 6));
      label       = '${months[_viewWeekStart.month - 1].substring(0, 3)} ${_viewWeekStart.day} – '
                    '${months[endDay.month - 1].substring(0, 3)} ${endDay.day}, ${endDay.year}';
      prevDisabled = false;
      onPrev      = _prevWeek;
      onNext      = _atCurrentWeek ? null : _nextWeek;
      canPick     = false;
    } else if (_selectedPeriod == 'year') {
      label        = '$_viewYear';
      prevDisabled = false;
      onPrev       = _prevYear;
      onNext       = _atCurrentYear ? null : _nextYear;
      canPick      = true;
    } else {
      label       = '${months[_viewMonth.month - 1]} ${_viewMonth.year}';
      prevDisabled = _atOldestMonth;
      onPrev      = _prevMonth;
      onNext      = _atCurrentMonth ? null : _nextMonth;
      canPick     = true;
    }
    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      _NavArrow(
        icon: Icons.chevron_left_rounded,
        disabled: prevDisabled,
        onTap: prevDisabled ? null : onPrev,
      ),
      const SizedBox(width: 6),
      MouseRegion(
        cursor: canPick ? SystemMouseCursors.click : MouseCursor.defer,
        child: GestureDetector(
          onTap: canPick
              ? () => _selectedPeriod == 'year'
                  ? _showYearPicker(ctx)
                  : _showMonthPicker(ctx)
              : null,
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: AppColors.surface2,
              border: Border.all(color: AppColors.border),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (canPick) ...[
                Icon(Icons.calendar_month_rounded, size: 16, color: AppColors.muted),
                const SizedBox(width: 6),
              ],
              Text(label,
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600,
                      color: AppColors.text)),
              if (canPick) ...[
                const SizedBox(width: 4),
                Icon(Icons.expand_more_rounded, size: 20, color: AppColors.muted),
              ],
            ]),
          ),
        ),
      ),
      const SizedBox(width: 6),
      _NavArrow(
        icon: Icons.chevron_right_rounded,
        disabled: onNext == null,
        onTap: onNext,
      ),
    ]);
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
      stream: _ordersStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) return _streamError();
        final orders = (snapshot.data?.docs ?? [])
            .map((d) => OrderModel.fromMap(d.id, d.data() as Map<String, dynamic>))
            .toList();

        // Auto-default: on first non-empty delivery, jump to latest data period.
        if (orders.isNotEmpty && !_defaultApplied) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            setState(() => _applyDefault(orders));
          });
        }

        final periodExpenses = _expenseDocs.fold(0.0, (s, d) {
          final ts = d['date'] as Timestamp?;
          if (ts == null) return s;
          return _isInPeriod(ts.toDate())
              ? s + ((d['amount'] as num?) ?? 0).toDouble()
              : s;
        });

        const monthNames = ['Jan','Feb','Mar','Apr','May','Jun',
                            'Jul','Aug','Sep','Oct','Nov','Dec'];
        final periodLabel = _selectedPeriod == 'week'
            ? () {
                final end = _viewWeekStart.add(const Duration(days: 6));
                return '${monthNames[_viewWeekStart.month - 1]} ${_viewWeekStart.day}–${end.day}';
              }()
            : _selectedPeriod == 'year'
                ? 'this year'
                : '${monthNames[_viewMonth.month - 1]} ${_viewMonth.year}';
        final thisPeriod = orders.where((o) => _isInPeriod(o.createdAt)).toList();
        final grossRevenue = thisPeriod
            .where((o) => o.paymentStatus == 'Paid' && o.status != 'Cancelled')
            .fold(0.0, (s, o) => s + o.amount);
        final transactions = thisPeriod
            .where((o) => o.status != 'Cancelled')
            .length;
        final netProfit = grossRevenue - periodExpenses;

        // Breakdown uses current period (not all-time active)
        final periodActive = thisPeriod.where((o) => o.status != 'Cancelled').toList();
        final walkinCount   = periodActive.where((o) => o.type == 'Walk-in').length;
        final deliveryCount = periodActive.where((o) => o.type == 'Delivery').length;
        final total = walkinCount + deliveryCount;
        final walkinPct   = total > 0 ? (walkinCount   / total * 100).round() : 0;
        final deliveryPct = total > 0 ? (deliveryCount / total * 100).round() : 0;

        // Average order value (KPI 4)
        final avgOrderValue = transactions > 0 ? grossRevenue / transactions : 0.0;

        // Previous period for delta chips
        final prevPeriodExpenses = _expenseDocs.fold(0.0, (s, d) {
          final ts = d['date'] as Timestamp?;
          if (ts == null) return s;
          return _isPrevPeriod(ts.toDate())
              ? s + ((d['amount'] as num?) ?? 0).toDouble()
              : s;
        });
        final prevPeriod = orders.where((o) => _isPrevPeriod(o.createdAt)).toList();
        final prevGrossRevenue = prevPeriod
            .where((o) => o.paymentStatus == 'Paid' && o.status != 'Cancelled')
            .fold(0.0, (s, o) => s + o.amount);
        final prevTransactions = prevPeriod.where((o) => o.status != 'Cancelled').length;
        final prevNetProfit = prevGrossRevenue - prevPeriodExpenses;
        final prevAvgOrderValue = prevTransactions > 0
            ? prevGrossRevenue / prevTransactions
            : 0.0;

        final monthly     = _monthlyRevenue(orders);   // current-year array for bar chart
        final revenueMap  = _buildRevenueMap(orders);  // cross-year map for forecast
        final chartValues = _selectedPeriod == 'week'
            ? _weeklyRevenue(orders)
            : _selectedPeriod == 'month' ? _dailyRevenue(orders) : monthly;
        final chartMax = chartValues.isEmpty ? 0.0 : chartValues.reduce(max);

        final forecast = _forecast(revenueMap);
        final projectedGallons = grossRevenue > 0 && transactions > 0
            ? ((forecast / (grossRevenue / transactions)) * 1.0).round()
            : 0;

        final isLoading = snapshot.connectionState == ConnectionState.waiting;

        return LayoutBuilder(builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 700;
          final isPhone  = constraints.maxWidth < 600;

          // ── Shared widgets ────────────────────────────────────────────────
          final exportBtn = GestureDetector(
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
          );
          final headerRow = isPhone
            ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Sales Analytics & Profit Reports', style: AppTextStyles.pageTitle),
                Text('Revenue tracking, forecasts, and business insights',
                    style: TextStyle(fontSize: 12, color: AppColors.muted)),
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  _periodToggle(),
                  exportBtn,
                ]),
              ])
            : Row(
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
                    exportBtn,
                  ]),
                ],
              );

          final kpiSection = LayoutBuilder(builder: (_, c) {
            final kpiNarrow = c.maxWidth < 600;
            final kpis = [
              _kpi('Gross Revenue', '₱${_fmt(grossRevenue)}', AppColors.accent2,
                  'Paid orders — $periodLabel',
                  delta: _deltaChip(grossRevenue, prevGrossRevenue)),
              _kpi('Net Profit',
                  netProfit >= 0 ? '₱${_fmt(netProfit)}' : '−₱${_fmt(netProfit.abs())}',
                  netProfit >= 0 ? AppColors.accent : AppColors.danger,
                  'Gross ₱${_fmt(grossRevenue)} − Exp ₱${_fmt(periodExpenses)}',
                  delta: _deltaChip(netProfit, prevNetProfit)),
              _kpi('Transactions', '$transactions', AppColors.text,
                  '$periodLabel (non-cancelled)',
                  delta: _deltaChip(transactions.toDouble(), prevTransactions.toDouble())),
              _kpi('Avg Order Value',
                  avgOrderValue > 0 ? '₱${_fmt(avgOrderValue)}' : '—',
                  AppColors.warn,
                  '$periodLabel (paid only)',
                  delta: _deltaChip(avgOrderValue, prevAvgOrderValue)),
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

          // "Compared with" label for nav strip
          final comparedLabel = _buildComparedLabel();

          // ── NARROW branch: existing stacked layout, unchanged bar height ─
          if (isNarrow) {
            return Container(
              color: AppColors.bg,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  headerRow,
                  const SizedBox(height: 12),
                  _navStrip(context),
                  const SizedBox(height: 4),
                  Center(
                    child: Text(comparedLabel,
                        style: TextStyle(fontSize: 10, color: AppColors.muted)),
                  ),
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
                    const SizedBox(height: 12),
                    _forecastSection(forecast, projectedGallons, grossRevenue),
                    const SizedBox(height: 16),
                    _insightRow(orders, thisPeriod),
                  ],
                ]),
              ),
            );
          }

          // ── WIDE branch ───────────────────────────────────────────────────
          return Container(
            color: AppColors.bg,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                headerRow,
                const SizedBox(height: 12),
                _navStrip(context),
                const SizedBox(height: 4),
                Center(
                  child: Text(comparedLabel,
                      style: TextStyle(fontSize: 10, color: AppColors.muted)),
                ),
                const SizedBox(height: 16),
                if (isLoading)
                  loadingSpinner
                else ...[
                  kpiSection,
                  const SizedBox(height: 16),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 6,
                        child: _revenueChart(
                          chartValues, chartMax, _highlightIdx(), _chartLabels(),
                          barAreaH: 220,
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
                  const SizedBox(height: 16),
                  _insightRow(orders, thisPeriod),
                ],
              ]),
            ),
          );
        });
      },
    );
  }

  // ── Layout helpers ────────────────────────────────────────────────────────

  String _buildComparedLabel() {
    const months = ['January','February','March','April','May','June',
                    'July','August','September','October','November','December'];
    const abbr   = ['Jan','Feb','Mar','Apr','May','Jun',
                    'Jul','Aug','Sep','Oct','Nov','Dec'];
    switch (_selectedPeriod) {
      case 'week':
        final ps = _viewWeekStart.subtract(const Duration(days: 7));
        final pe = _viewWeekStart.subtract(const Duration(days: 1));
        return 'Compared with ${abbr[ps.month - 1]} ${ps.day}–${pe.day}';
      case 'year':
        return 'Compared with ${_viewYear - 1}';
      default:
        final pm = DateTime(_viewMonth.year, _viewMonth.month - 1);
        return 'Compared with ${months[pm.month - 1]} ${pm.year}';
    }
  }

  /// Right panel (wide layout only): breakdown + profit summary + forecast.
  Widget _rightPanel(int walkinPct, int deliveryPct, double revenue,
      int transactions, double expenses, double forecast, int projectedGallons) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _breakdownCard(walkinPct, deliveryPct, revenue, transactions, expenses),
        const SizedBox(height: 12),
        _forecastSection(forecast, projectedGallons, revenue),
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
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Revenue Breakdown', style: AppTextStyles.cardTitle),
        const SizedBox(height: 16),
        _legend('Walk-in',  '$walkinPct%',   AppColors.accent),
        const SizedBox(height: 8),
        _legend('Delivery', '$deliveryPct%', AppColors.accent2),
        const SizedBox(height: 12),
        Divider(color: AppColors.border, height: 1),
        const SizedBox(height: 12),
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
    );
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
              fontWeight: FontWeight.w600, fontFeatures: const [FontFeature('tnum')])),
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
              color: color, fontFeatures: const [FontFeature('tnum')])),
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
    final blob = web.Blob(
      [csv.toJS].toJS,
      web.BlobPropertyBag(type: 'text/csv;charset=utf-8'),
    );
    final url = web.URL.createObjectURL(blob);
    final filename =
        'aqualink_report_${now.year}-${_csvPad(now.month)}-${_csvPad(now.day)}.csv';
    web.HTMLAnchorElement()
      ..href = url
      ..setAttribute('download', filename)
      ..click();
    web.URL.revokeObjectURL(url);
  }

  String _csvField(String s) {
    if (s.contains(',') || s.contains('"') || s.contains('\n')) {
      return '"${s.replaceAll('"', '""')}"';
    }
    return s;
  }

  String _csvPad(int n) => n.toString().padLeft(2, '0');

  Widget _kpi(String label, String value, Color color, String sub,
      {Widget? delta}) =>
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
            color: AppColors.surface,
            border: Border.all(color: AppColors.border),
            borderRadius: BorderRadius.circular(10)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text(label.toUpperCase(),
                  style: TextStyle(
                      fontSize: 10, color: AppColors.muted, letterSpacing: 0.5)),
            ),
            ?delta,
          ]),
          const SizedBox(height: 4),
          Text(value,
              style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: color,
                  fontFeatures: const [FontFeature('tnum')])),
          const SizedBox(height: 2),
          Text(sub, style: TextStyle(fontSize: 10, color: AppColors.muted)),
        ]),
      );

  Widget? _deltaChip(double current, double previous) {
    if (previous == 0) return null;
    final delta = (current - previous) / previous * 100;
    final isUp  = delta >= 0;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: (isUp ? AppColors.accent : AppColors.danger).withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        '${isUp ? '↑' : '↓'} ${delta.abs().toStringAsFixed(0)}%',
        style: TextStyle(
            fontSize: 9,
            color: isUp ? AppColors.accent : AppColors.danger,
            fontWeight: FontWeight.w600),
      ),
    );
  }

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

  // ── Insight row (3 bottom cards) ──────────────────────────────────────────

  double _revForMonth(List<OrderModel> orders, int year, int month) =>
      orders
          .where((o) =>
              o.createdAt != null &&
              o.createdAt!.year == year &&
              o.createdAt!.month == month &&
              o.paymentStatus == 'Paid' &&
              o.status != 'Cancelled')
          .fold(0.0, (s, o) => s + o.amount);

  Widget _insightCard({
    required String title,
    String? badge,
    Color? badgeColor,
    required Widget child,
  }) {
    final bColor = badgeColor ?? AppColors.accent2;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Expanded(child: Text(title, style: AppTextStyles.cardTitle)),
          if (badge != null) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: bColor.withValues(alpha: 0.12),
                border: Border.all(color: bColor.withValues(alpha: 0.4)),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(badge,
                  style: TextStyle(
                      fontSize: 10, color: bColor,
                      fontWeight: FontWeight.w600)),
            ),
          ],
        ]),
        const SizedBox(height: 14),
        child,
      ]),
    );
  }

  Widget _insightEmpty(String msg) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 18),
    child: Center(
      child: Text(msg,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: AppColors.muted)),
    ),
  );

  Widget _miniLegend(String label, Color color) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 8, height: 8,
          decoration: BoxDecoration(
              color: color, borderRadius: BorderRadius.circular(2))),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(fontSize: 10, color: AppColors.text2)),
      ]);

  // Card 1 ── Forecast vs Actual (last 6 complete months, no peeking)
  Widget _forecastVsActualCard(List<OrderModel> allOrders) {
    final now = DateTime.now();
    const abbr = ['Jan','Feb','Mar','Apr','May','Jun',
                   'Jul','Aug','Sep','Oct','Nov','Dec'];

    final fcValues  = <double>[];
    final actValues = <double>[];
    final moLabels  = <String>[];

    for (int i = 6; i >= 1; i--) {
      int y = now.year, m = now.month - i;
      while (m <= 0) { m += 12; y--; }

      final actual = _revForMonth(allOrders, y, m);

      final lookback = <double>[];
      for (int k = 1; k <= 3; k++) {
        int ly = y, lm = m - k;
        while (lm <= 0) { lm += 12; ly--; }
        lookback.add(_revForMonth(allOrders, ly, lm));
      }
      final nonZero = lookback.where((v) => v > 0).length;
      if (nonZero < 2) continue;

      final avg = lookback.fold(0.0, (s, v) => s + v) / lookback.length;
      fcValues.add(avg * 1.1);
      actValues.add(actual);
      moLabels.add(abbr[m - 1]);
    }

    // Accuracy = 100 - MAPE (clamped 0–100)
    String? accLabel;
    Color accColor = AppColors.accent2;
    if (fcValues.isNotEmpty) {
      double mapeSum = 0; int cnt = 0;
      for (int i = 0; i < fcValues.length; i++) {
        if (actValues[i] > 0) {
          mapeSum += (actValues[i] - fcValues[i]).abs() / actValues[i] * 100;
          cnt++;
        }
      }
      if (cnt > 0) {
        final acc = (100 - mapeSum / cnt).clamp(0.0, 100.0);
        accLabel = 'Accuracy: ${acc.toStringAsFixed(0)}%';
        accColor = acc >= 70 ? AppColors.accent2 : AppColors.warn;
      }
    }

    const barAreaH = 110.0;
    const maxBarH  = barAreaH - 18.0;
    final allVals  = [...fcValues, ...actValues];
    final safeMax  = allVals.isEmpty ? 1.0 : max(allVals.reduce(max), 1.0);

    Widget chart = Column(children: [
      SizedBox(
        height: barAreaH,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: List.generate(fcValues.length, (i) {
            final fcH  = (maxBarH * fcValues[i]  / safeMax).clamp(3.0, maxBarH);
            final actH = (maxBarH * actValues[i] / safeMax).clamp(3.0, maxBarH);
            return Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    // Forecast bar
                    Expanded(child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (fcValues[i] > 0) Text(_shortFmt(fcValues[i]),
                            style: TextStyle(fontSize: 7, color: AppColors.muted)),
                        const SizedBox(height: 2),
                        Container(height: fcH,
                          decoration: BoxDecoration(
                            color: AppColors.accent.withValues(alpha: 0.50),
                            borderRadius: const BorderRadius.vertical(top: Radius.circular(2)),
                          )),
                      ],
                    )),
                    const SizedBox(width: 1),
                    // Actual bar
                    Expanded(child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (actValues[i] > 0) Text(_shortFmt(actValues[i]),
                            style: TextStyle(fontSize: 7, color: AppColors.muted)),
                        const SizedBox(height: 2),
                        Container(height: actH,
                          decoration: BoxDecoration(
                            color: AppColors.accent2,
                            borderRadius: const BorderRadius.vertical(top: Radius.circular(2)),
                          )),
                      ],
                    )),
                  ],
                ),
              ),
            );
          }),
        ),
      ),
      const SizedBox(height: 4),
      Row(children: List.generate(moLabels.length, (i) => Expanded(
        child: Text(moLabels[i],
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 9, color: AppColors.muted)),
      ))),
      const SizedBox(height: 8),
      Row(children: [
        _miniLegend('Forecast', AppColors.accent.withValues(alpha: 0.50)),
        const SizedBox(width: 12),
        _miniLegend('Actual', AppColors.accent2),
      ]),
    ]);

    return _insightCard(
      title: 'Forecast vs Actual',
      badge: accLabel,
      badgeColor: accColor,
      child: fcValues.isEmpty
          ? _insightEmpty('Not enough historical months\nfor comparison yet')
          : chart,
    );
  }

  // Card 2 ── Busiest Days (DOW bar chart, selected period)
  Widget _busiestDaysCard(List<OrderModel> periodOrders) {
    const dayLabels = ['Mon','Tue','Wed','Thu','Fri','Sat','Sun'];
    final revByDow = List<double>.filled(7, 0);

    for (final o in periodOrders) {
      if (o.createdAt == null) continue;
      if (o.status == 'Cancelled') continue;
      if (o.paymentStatus != 'Paid') continue;
      final dow = (o.createdAt!.weekday - 1) % 7; // Mon=0, Sun=6
      revByDow[dow] += o.amount;
    }

    final maxRev  = revByDow.reduce(max);
    final topIdx  = maxRev > 0 ? revByDow.indexOf(maxRev) : -1;
    final safeMax = maxRev == 0 ? 1.0 : maxRev;
    final hasData = maxRev > 0;

    const barAreaH = 110.0;
    const maxBarH  = barAreaH - 18.0;

    return _insightCard(
      title: 'Busiest Days',
      badge: topIdx >= 0 ? '↑ ${dayLabels[topIdx]}' : null,
      badgeColor: AppColors.accent2,
      child: hasData
          ? Column(children: [
              SizedBox(
                height: barAreaH,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: List.generate(7, (i) {
                    final val = revByDow[i];
                    final ratio = val / safeMax;
                    final isTop = i == topIdx;
                    final barH = (maxBarH * ratio).clamp(3.0, maxBarH);
                    return Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (val > 0) Text(_shortFmt(val),
                                style: TextStyle(fontSize: 7, color: AppColors.muted)),
                            const SizedBox(height: 2),
                            Container(
                              height: barH,
                              decoration: BoxDecoration(
                                color: isTop ? AppColors.accent2 : AppColors.border,
                                borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(3)),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(dayLabels[i],
                                style: TextStyle(
                                    fontSize: 9,
                                    color: isTop ? AppColors.accent2 : AppColors.muted,
                                    fontWeight: isTop
                                        ? FontWeight.bold : FontWeight.normal)),
                          ],
                        ),
                      ),
                    );
                  }),
                ),
              ),
              const SizedBox(height: 6),
              Text('Revenue by day of week (paid, non-cancelled)',
                  style: TextStyle(fontSize: 10, color: AppColors.muted)),
            ])
          : _insightEmpty('No paid orders in this period'),
    );
  }

  // Card 3 ── Order Mix (product type + payment method splits)
  Widget _orderMixCard(List<OrderModel> periodOrders) {
    final active = periodOrders.where((o) => o.status != 'Cancelled').toList();

    final refillCount    = active.where((o) => o.orderCategory == 'Refill').length;
    final newGallonCount = active.where((o) => o.orderCategory == 'New Gallon').length;
    final productTotal   = refillCount + newGallonCount;

    // COD is treated as Cash (legacy method no longer offered; merged here).
    final cashCount  = active.where((o) => o.paymentMethod == 'Cash' || o.paymentMethod == 'COD').length;
    final gcashCount = active.where((o) => o.paymentMethod == 'GCash').length;
    final payTotal   = cashCount + gcashCount;

    final hasData = productTotal > 0 || payTotal > 0;

    return _insightCard(
      title: 'Order Mix',
      child: hasData
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('PRODUCT TYPE',
                  style: TextStyle(fontSize: 10, color: AppColors.muted,
                      fontWeight: FontWeight.w600, letterSpacing: 0.5)),
              const SizedBox(height: 8),
              if (productTotal > 0) ...[
                _mixBar('Refill',     refillCount,    productTotal, AppColors.accent),
                const SizedBox(height: 6),
                _mixBar('New Gallon', newGallonCount, productTotal, AppColors.accent2),
              ] else
                Text('No orders', style: TextStyle(fontSize: 12, color: AppColors.muted)),
              const SizedBox(height: 14),
              Text('PAYMENT METHOD',
                  style: TextStyle(fontSize: 10, color: AppColors.muted,
                      fontWeight: FontWeight.w600, letterSpacing: 0.5)),
              const SizedBox(height: 8),
              if (payTotal > 0) ...[
                _mixBar('Cash',  cashCount,  payTotal, AppColors.accent),
                const SizedBox(height: 6),
                _mixBar('GCash', gcashCount, payTotal, AppColors.accent2),
              ] else
                Text('No orders', style: TextStyle(fontSize: 12, color: AppColors.muted)),
            ])
          : _insightEmpty('No orders in this period'),
    );
  }

  Widget _mixBar(String label, int count, int total, Color color) {
    final pct    = total > 0 ? count / total : 0.0;
    final pctStr = '${(pct * 100).round()}%';
    return Row(children: [
      SizedBox(
        width: 68,
        child: Text(label, style: TextStyle(fontSize: 12, color: AppColors.text2)),
      ),
      Expanded(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: Stack(children: [
            Container(height: 10, color: AppColors.surface2),
            FractionallySizedBox(
              widthFactor: pct,
              child: Container(height: 10, color: color),
            ),
          ]),
        ),
      ),
      const SizedBox(width: 6),
      SizedBox(
        width: 28,
        child: Text('$count',
            textAlign: TextAlign.right,
            style: TextStyle(fontSize: 11, color: AppColors.muted)),
      ),
      SizedBox(
        width: 30,
        child: Text(pctStr,
            textAlign: TextAlign.right,
            style: TextStyle(fontSize: 11, color: color,
                fontWeight: FontWeight.w600)),
      ),
    ]);
  }

  Widget _insightRow(List<OrderModel> allOrders, List<OrderModel> periodOrders) {
    return LayoutBuilder(builder: (_, c) {
      final w = c.maxWidth;
      final cards = [
        _forecastVsActualCard(allOrders),
        _busiestDaysCard(periodOrders),
        _orderMixCard(periodOrders),
      ];
      if (w >= 900) {
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: cards[0]), const SizedBox(width: 12),
          Expanded(child: cards[1]), const SizedBox(width: 12),
          Expanded(child: cards[2]),
        ]);
      }
      if (w >= 600) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: cards[0]), const SizedBox(width: 12),
            Expanded(child: cards[1]),
          ]),
          const SizedBox(height: 12),
          cards[2],
        ]);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        cards[0], const SizedBox(height: 12),
        cards[1], const SizedBox(height: 12),
        cards[2],
      ]);
    });
  }
}

class _NavArrow extends StatelessWidget {
  const _NavArrow({required this.icon, required this.disabled, this.onTap});
  final IconData icon;
  final bool disabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: disabled ? MouseCursor.defer : SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: AppColors.surface2,
            border: Border.all(
              color: disabled
                  ? AppColors.border.withValues(alpha: 0.5)
                  : AppColors.border,
            ),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(
            icon,
            size: 22,
            color: disabled
                ? AppColors.muted.withValues(alpha: 0.35)
                : AppColors.text2,
          ),
        ),
      ),
    );
  }
}
