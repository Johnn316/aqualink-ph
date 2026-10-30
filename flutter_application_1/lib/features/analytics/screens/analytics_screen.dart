import 'dart:async';
import 'dart:js_interop';
import 'dart:math';
import 'package:web/web.dart' as web;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/analytics/forecast.dart';
import 'package:flutter_application_1/core/analytics/analytics_metrics.dart';
import 'package:flutter_application_1/core/analytics/busy_time_helper.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';
import 'package:flutter_application_1/core/services/ledger_calc.dart';
import 'package:flutter_application_1/features/expenses/models/expense_model.dart';
import 'package:flutter_application_1/features/analytics/widgets/analytics_explanations.dart';
import 'package:flutter_application_1/features/analytics/widgets/monthly_financial_comparison.dart';
import 'package:flutter_application_1/core/utils/csv.dart';
import 'package:flutter_application_1/core/widgets/kpi_card.dart';
import 'package:flutter_application_1/core/widgets/responsive_date_range_picker.dart';

class AnalyticsScreen extends StatefulWidget {
  const AnalyticsScreen({super.key});
  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen> {
  String _selectedPeriod = 'month';
  List<Map<String, dynamic>> _expenseDocs = [];
  StreamSubscription<QuerySnapshot>? _expenseSub;

  late DateTime _viewMonth;
  late DateTime _viewWeekStart;
  late DateTime _viewDay;
  int _viewYear = DateTime.now().year;
  bool _showAllHours = false;
  int  _dayOrderPage = 0;
  int  _feedbackPage = 0;
  bool _excludeTestData = true;
  DateTimeRange? _customRange;
  // Opens on current period — no auto-jump to historical data.
  DateTime? _earliestMonth;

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
    _viewDay       = _todayOnly();
    themeNotifier.addListener(_onTheme);
    _ordersStream = FirestoreService.streamOrders();
    FirestoreService.initBusyTimes();
    FirestoreService.busyTimesNotifier.addListener(_onBusyTimes);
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
    FirestoreService.busyTimesNotifier.removeListener(_onBusyTimes);
    themeNotifier.removeListener(_onTheme);
    super.dispose();
  }

  void _onTheme() => setState(() {});
  void _onBusyTimes() => setState(() {});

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
      final ts = data['createdAt'];
      if (ts is! Timestamp) return;
      final d  = ts.toDate();
      setState(() => _earliestMonth = DateTime(d.year, d.month));
    } catch (_) {}
  }

  bool get _atOldestMonth {
    if (_earliestMonth == null) return false;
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
    final now      = DateTime.now();
    final earliest = _earliestMonth ?? DateTime(now.year - 1, now.month);
    final ceiling  = DateTime(now.year, now.month);
    const abbr     = ['Jan','Feb','Mar','Apr','May','Jun',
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
                    fontSize: 14, fontWeight: FontWeight.w700,
                    color: AppColors.text)),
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
                return Column(crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text('$year', style: TextStyle(
                        fontSize: 10, color: AppColors.muted,
                        fontWeight: FontWeight.w600, letterSpacing: 0.5)),
                  ),
                  Wrap(spacing: 6, runSpacing: 6, children: List.generate(
                    mEnd - mStart + 1, (mi) {
                      final m   = mStart + mi;
                      final sel = _viewMonth.year == year &&
                          _viewMonth.month == m;
                      return GestureDetector(
                        onTap: () {
                          Navigator.pop(ctx);
                          setState(() => _viewMonth = DateTime(year, m));
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: sel
                                ? AppColors.accent2 : AppColors.surface2,
                            border: Border.all(color: sel
                                ? AppColors.accent2 : AppColors.border),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(abbr[m - 1], style: TextStyle(
                              fontSize: 12,
                              color: sel
                                  ? AppColors.onAccent2 : AppColors.text2,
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
    setState(
        () => _viewWeekStart =
            candidate.isBefore(maxStart) ? candidate : maxStart);
  }

  // ── Year-mode navigation ──────────────────────────────────────────────────
  bool get _atCurrentYear => _viewYear == DateTime.now().year;
  void _prevYear() => setState(() => _viewYear--);
  void _nextYear() {
    if (_atCurrentYear) return;
    setState(() => _viewYear++);
  }

  // ── Day-mode navigation ───────────────────────────────────────────────────
  bool get _atToday => _viewDay == _todayOnly();
  void _prevDay() => setState(() {
    _viewDay = _viewDay.subtract(const Duration(days: 1));
    _dayOrderPage = 0;
  });
  void _nextDay() {
    if (_atToday) return;
    setState(() {
      _viewDay = _viewDay.add(const Duration(days: 1));
      _dayOrderPage = 0;
    });
  }

  Future<void> _showDayPicker(BuildContext ctx) async {
    final picked = await showDatePicker(
      context: ctx,
      initialDate: _viewDay,
      firstDate: DateTime(2020),
      lastDate: _todayOnly(),
    );
    if (picked != null && mounted) setState(() { _viewDay = picked; _dayOrderPage = 0; });
  }

  Future<void> _showCustomRangePicker(BuildContext ctx) async {
    final now = _todayOnly();
    final picked = await showResponsiveDateRangePicker(
      context: ctx,
      firstDate: DateTime(2020),
      lastDate: now,
      initialDateRange: _customRange ?? DateTimeRange(
        start: now.subtract(const Duration(days: 6)), end: now),
      helpText: 'Select analytics date range',
    );
    if (picked == null || !mounted) return;
    setState(() { _customRange = picked; _selectedPeriod = 'custom'; });
  }

  String _fmtViewDay() {
    const months = ['Jan','Feb','Mar','Apr','May','Jun',
                    'Jul','Aug','Sep','Oct','Nov','Dec'];
    return '${months[_viewDay.month - 1]} ${_viewDay.day}, ${_viewDay.year}';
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
                    fontSize: 14, fontWeight: FontWeight.w700,
                    color: AppColors.text)),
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
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: sel
                            ? AppColors.accent2 : AppColors.surface2,
                        border: Border.all(
                            color: sel
                                ? AppColors.accent2 : AppColors.border),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text('$yr', style: TextStyle(
                          fontSize: 13,
                          color: sel
                              ? AppColors.onAccent2 : AppColors.text2,
                          fontWeight: sel
                              ? FontWeight.w600 : FontWeight.normal)),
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
          style: TextStyle(
              color: AppColors.text, fontWeight: FontWeight.w600)),
      const SizedBox(height: 4),
      Text('Check your connection and try refreshing.',
          style: TextStyle(color: AppColors.muted, fontSize: 12)),
    ])),
  );

  // ── Data helpers ──────────────────────────────────────────────────────────

  /// The selected period as [start, end) for LedgerCalc.
  (DateTime, DateTime) _periodRange() => switch (_selectedPeriod) {
        'day'  => LedgerCalc.dayRange(_viewDay),
        'week' => LedgerCalc.weekRange(_viewWeekStart),
        'year' => LedgerCalc.yearRange(_viewYear),
        'custom' => (_customRange!.start, DateTime(
            _customRange!.end.year, _customRange!.end.month,
            _customRange!.end.day + 1)),
        _      => LedgerCalc.monthRange(_viewMonth),
      };

  (DateTime, DateTime) _previousPeriodRange() => switch (_selectedPeriod) {
        'day' => LedgerCalc.dayRange(_viewDay.subtract(const Duration(days: 1))),
        'week' => LedgerCalc.weekRange(
            _viewWeekStart.subtract(const Duration(days: 7))),
        'year' => LedgerCalc.yearRange(_viewYear - 1),
        'custom' => () {
          final (start, end) = _periodRange();
          final duration = end.difference(start);
          return (start.subtract(duration), start);
        }(),
        _ => LedgerCalc.monthRange(
            DateTime(_viewMonth.year, _viewMonth.month - 1)),
      };

  bool _isInPeriod(DateTime? dt) {
    if (dt == null) return false;
    switch (_selectedPeriod) {
      case 'day':
        final dayEnd = _viewDay.add(const Duration(days: 1));
        return !dt.isBefore(_viewDay) && dt.isBefore(dayEnd);
      case 'week':
        final end = _viewWeekStart.add(const Duration(days: 7));
        return !dt.isBefore(_viewWeekStart) && dt.isBefore(end);
      case 'year':
        return dt.year == _viewYear;
      case 'custom':
        final (start, end) = _periodRange();
        return !dt.isBefore(start) && dt.isBefore(end);
      default:
        return dt.year == _viewMonth.year && dt.month == _viewMonth.month;
    }
  }

  // Current-year 12-slot array for the year-mode bar chart.
  List<double> _monthlyRevenue(List<OrderModel> orders) {
    final totals = List<double>.filled(12, 0);
    for (final o in orders) {
      if (o.createdAt == null) continue;
      if (o.createdAt!.year != _viewYear) continue;
      if (!LedgerCalc.isSale(o)) continue;
      totals[o.createdAt!.month - 1] += o.amount;
    }
    return totals;
  }

  // Cross-year keyed map for the forecast.
  Map<String, double> _buildRevenueMap(List<OrderModel> orders) {
    final map = <String, double>{};
    for (final o in orders) {
      if (o.createdAt == null) continue;
      if (!LedgerCalc.isSale(o)) continue;
      final key =
          '${o.createdAt!.year}-${o.createdAt!.month.toString().padLeft(2, '0')}';
      map[key] = (map[key] ?? 0) + o.amount;
    }
    return map;
  }

  // Order count per month (all non-cancelled orders regardless of payment).
  Map<String, int> _buildOrderCountMap(List<OrderModel> orders) {
    final map = <String, int>{};
    for (final o in orders) {
      if (o.createdAt == null) continue;
      if (!LedgerCalc.isSale(o)) continue;
      final key =
          '${o.createdAt!.year}-${o.createdAt!.month.toString().padLeft(2, '0')}';
      map[key] = (map[key] ?? 0) + 1;
    }
    return map;
  }

  List<double> _dailyRevenue(List<OrderModel> orders) {
    final daysInMonth =
        DateTime(_viewMonth.year, _viewMonth.month + 1, 0).day;
    final totals = List<double>.filled(daysInMonth, 0);
    for (final o in orders) {
      if (o.createdAt == null) continue;
      if (o.createdAt!.year != _viewMonth.year ||
          o.createdAt!.month != _viewMonth.month) { continue; }
      if (!LedgerCalc.isSale(o)) continue;
      totals[o.createdAt!.day - 1] += o.amount;
    }
    return totals;
  }

  List<double> _weeklyRevenue(List<OrderModel> orders) {
    final weekEnd = _viewWeekStart.add(const Duration(days: 6));
    final totals  = List<double>.filled(7, 0);
    for (final o in orders) {
      if (o.createdAt == null) continue;
      if (!LedgerCalc.isSale(o)) continue;
      final d = DateTime(
          o.createdAt!.year, o.createdAt!.month, o.createdAt!.day);
      final diff = weekEnd.difference(d).inDays;
      if (diff >= 0 && diff < 7) totals[6 - diff] += o.amount;
    }
    return totals;
  }

  List<double> _customRevenue(List<OrderModel> orders) {
    final (start, end) = _periodRange();
    final totals = List<double>.filled(end.difference(start).inDays, 0);
    for (final o in orders) {
      if (o.createdAt == null || !LedgerCalc.isSale(o)) continue;
      final day = DateTime(o.createdAt!.year, o.createdAt!.month, o.createdAt!.day);
      final index = day.difference(start).inDays;
      if (index >= 0 && index < totals.length) totals[index] += o.amount;
    }
    return totals;
  }

  List<double> _collectionTrend(List<OrderModel> orders) {
    final (start, end) = _periodRange();
    final length = switch (_selectedPeriod) {
      'day' => 24,
      'week' => 7,
      'month' => DateTime(_viewMonth.year, _viewMonth.month + 1, 0).day,
      'custom' => end.difference(start).inDays,
      _ => 12,
    };
    final totals = List<double>.filled(length, 0);
    for (final order in orders) {
      for (final movement in LedgerCalc.movementsOf(order)) {
        final at = movement.at;
        if (at == null || at.isBefore(start) || !at.isBefore(end)) continue;
        final index = switch (_selectedPeriod) {
          'day' => at.hour,
          'week' || 'custom' =>
            DateTime(at.year, at.month, at.day).difference(start).inDays,
          'month' => at.day - 1,
          _ => at.month - 1,
        };
        if (index >= 0 && index < totals.length) totals[index] += movement.amount;
      }
    }
    return totals;
  }

  // 24-slot array counting orders per hour (0–23) for the Day view bar chart.
  List<double> _hourlyOrderCounts(List<OrderModel> orders) {
    final counts = List<double>.filled(24, 0);
    for (final o in orders) {
      if (o.createdAt == null) continue;
      if (!LedgerCalc.isSale(o)) continue;
      counts[o.createdAt!.hour] += 1;
    }
    return counts;
  }

  // 24-slot array of paid revenue per hour for tooltips.
  List<double> _hourlyRevenue(List<OrderModel> orders) {
    final totals = List<double>.filled(24, 0);
    for (final o in orders) {
      if (o.createdAt == null) continue;
      if (!LedgerCalc.isSale(o)) continue;
      totals[o.createdAt!.hour] += o.amount;
    }
    return totals;
  }

  // "7a", "8a" … "12p" … "9p"
  String _hour12Label(int h) {
    if (h == 0)  return '12a';
    if (h < 12)  return '${h}a';
    if (h == 12) return '12p';
    return '${h - 12}p';
  }

  List<String> _chartLabels() {
    switch (_selectedPeriod) {
      case 'day':
        return List.generate(24, (i) {
          if (i % 3 == 0) return '$i';
          return '';
        });
      case 'week':
        const days = ['Mon','Tue','Wed','Thu','Fri','Sat','Sun'];
        return List.generate(7, (i) {
          final d = _viewWeekStart.add(Duration(days: i));
          return days[(d.weekday - 1) % 7];
        });
      case 'month':
        final daysInMonth =
            DateTime(_viewMonth.year, _viewMonth.month + 1, 0).day;
        return List.generate(daysInMonth, (i) {
          final day = i + 1;
          if (day == 1 || day == 8 || day == 15 || day == 22 ||
              day == 29 || day == daysInMonth) { return '$day'; }
          return '';
        });
      case 'custom':
        final (start, end) = _periodRange();
        final length = end.difference(start).inDays;
        final step = max(1, (length / 6).ceil());
        return List.generate(length, (i) {
          if (i % step != 0 && i != length - 1) return '';
          final day = start.add(Duration(days: i));
          return '${day.month}/${day.day}';
        });
      default:
        return ['J','F','M','A','M','J','J','A','S','O','N','D'];
    }
  }

  int _highlightIdx() {
    final now = DateTime.now();
    switch (_selectedPeriod) {
      case 'day':
        return _atToday ? now.hour : -1;
      case 'week':
        if (!_atCurrentWeek) return -1;
        return 6;
      case 'month':
        if (!_atCurrentMonth) return -1;
        return now.day - 1;
      case 'custom':
        final (start, end) = _periodRange();
        if (now.isBefore(start) || !now.isBefore(end)) return -1;
        return DateTime(now.year, now.month, now.day).difference(start).inDays;
      default:
        return _viewYear == now.year ? now.month - 1 : -1;
    }
  }

  String _chartTitle() {
    const months = [
      'January','February','March','April','May','June',
      'July','August','September','October','November','December'
    ];
    switch (_selectedPeriod) {
      case 'day':
        return 'Orders by Hour — ${_atToday ? "Today" : _fmtViewDay()}';
      case 'week':
        final endDay = _viewWeekStart.add(const Duration(days: 6));
        final s =
            '${months[_viewWeekStart.month - 1].substring(0, 3)} ${_viewWeekStart.day}';
        final e =
            '${months[endDay.month - 1].substring(0, 3)} ${endDay.day}, ${endDay.year}';
        return 'Daily Revenue — $s – $e';
      case 'month':
        return 'Daily Revenue — ${months[_viewMonth.month - 1]} ${_viewMonth.year}';
      case 'custom':
        return 'Daily Sales — $_dateRangeCaption';
      default:
        return 'Monthly Revenue — $_viewYear';
    }
  }

  // ── Navigation strip ──────────────────────────────────────────────────────
  Widget _navStrip(BuildContext ctx) {
    const months = [
      'January','February','March','April','May','June',
      'July','August','September','October','November','December'
    ];
    final String label;
    final bool prevDisabled;
    final VoidCallback onPrev;
    final VoidCallback? onNext;
    final bool canPick;

    if (_selectedPeriod == 'day') {
      label        = _atToday ? 'Today' : _fmtViewDay();
      prevDisabled = false;
      onPrev       = _prevDay;
      onNext       = _atToday ? null : _nextDay;
      canPick      = true;
    } else if (_selectedPeriod == 'week') {
      final endDay = _viewWeekStart.add(const Duration(days: 6));
      label = '${months[_viewWeekStart.month - 1].substring(0, 3)}'
          ' ${_viewWeekStart.day} – '
          '${months[endDay.month - 1].substring(0, 3)}'
          ' ${endDay.day}, ${endDay.year}';
      prevDisabled = false;
      onPrev  = _prevWeek;
      onNext  = _atCurrentWeek ? null : _nextWeek;
      canPick = false;
    } else if (_selectedPeriod == 'year') {
      label        = '$_viewYear';
      prevDisabled = false;
      onPrev       = _prevYear;
      onNext       = _atCurrentYear ? null : _nextYear;
      canPick      = true;
    } else if (_selectedPeriod == 'custom') {
      label        = _dateRangeCaption;
      prevDisabled = true;
      onPrev       = () {};
      onNext       = null;
      canPick      = true;
    } else {
      label        = '${months[_viewMonth.month - 1]} ${_viewMonth.year}';
      prevDisabled = _atOldestMonth;
      onPrev       = _prevMonth;
      onNext       = _atCurrentMonth ? null : _nextMonth;
      canPick      = true;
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
              ? () => _selectedPeriod == 'custom'
                  ? _showCustomRangePicker(ctx)
                  : _selectedPeriod == 'year'
                  ? _showYearPicker(ctx)
                  : _selectedPeriod == 'day'
                      ? _showDayPicker(ctx)
                      : _showMonthPicker(ctx)
              : null,
          child: Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: AppColors.surface2,
              border: Border.all(color: AppColors.border),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (canPick) ...[
                Icon(Icons.calendar_month_rounded,
                    size: 16, color: AppColors.muted),
                const SizedBox(width: 6),
              ],
              Text(label,
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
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

        final allOrders = (snapshot.data?.docs ?? [])
            .map((d) =>
                OrderModel.fromMap(d.id, d.data() as Map<String, dynamic>))
            .toList();
        final orders = filterAnalyticsOrders(
            allOrders, excludeTestOrders: _excludeTestData);

        // Shared ledger rules (LedgerCalc). Analytics includes logbook
        // history; the label says so.
        final expenseModels = _expenseDocs
            .where((d) => d['date'] is Timestamp || d['createdAt'] is Timestamp)
            .map((d) => ExpenseModel.fromMap('', d)).toList();
        final (periodStart, periodEnd) = _periodRange();
        final totals = LedgerCalc.compute(
            orders: orders, expenses: expenseModels,
            start: periodStart, end: periodEnd, includeHistorical: true);
        final periodExpenses = totals.expenses;
        final (previousStart, previousEnd) = _previousPeriodRange();
        final previousTotals = LedgerCalc.compute(
            orders: orders,
            expenses: expenseModels,
            start: previousStart,
            end: previousEnd,
            includeHistorical: true);

        const monthNames = [
          'Jan','Feb','Mar','Apr','May','Jun',
          'Jul','Aug','Sep','Oct','Nov','Dec'
        ];
        final periodLabel = _selectedPeriod == 'day'
            ? (_atToday ? 'today' : _fmtViewDay())
            : _selectedPeriod == 'week'
            ? () {
                final end = _viewWeekStart.add(const Duration(days: 6));
                return '${monthNames[_viewWeekStart.month - 1]}'
                    ' ${_viewWeekStart.day}–${end.day}';
              }()
            : _selectedPeriod == 'year'
                ? 'this year'
                : _selectedPeriod == 'custom'
                    ? _dateRangeCaption
                : '${monthNames[_viewMonth.month - 1]} ${_viewMonth.year}';

        final thisPeriod =
            orders.where((o) => _isInPeriod(o.createdAt)).toList();
        final previousPeriod = orders.where((order) {
          final created = order.createdAt;
          return created != null &&
              !created.isBefore(previousStart) &&
              created.isBefore(previousEnd);
        }).toList();
        final metrics = AnalyticsMetrics.calculate(
          periodOrders: thisPeriod,
          totals: totals,
          previousTotals: previousTotals,
        );
        final previousMetrics = AnalyticsMetrics.calculate(
          periodOrders: previousPeriod,
          totals: previousTotals,
          previousTotals: previousTotals,
        );
        final now = DateTime.now();
        final DateTime comparisonFirstMonth;
        final int comparisonMonthCount;
        if (_selectedPeriod == 'year') {
          comparisonFirstMonth = DateTime(_viewYear);
          comparisonMonthCount = _viewYear == now.year ? now.month : 12;
        } else {
          final anchor = switch (_selectedPeriod) {
            'day' => _viewDay,
            'week' => _viewWeekStart.add(const Duration(days: 6)),
            'custom' => _customRange!.end,
            _ => _viewMonth,
          };
          comparisonFirstMonth = DateTime(anchor.year, anchor.month - 5);
          comparisonMonthCount = 6;
        }
        final monthlyComparison = MonthlyFinancialComparison.build(
          orders: orders,
          expenses: expenseModels,
          firstMonth: comparisonFirstMonth,
          monthCount: comparisonMonthCount,
          now: now,
        );
        final financialExplanation = AnalyticsExplanations.financial(
          sales: totals.sales,
          collected: totals.collected,
          expenses: totals.expenses,
          net: totals.net,
        );
        final salesTotal     = totals.sales;
        // Money in hand for the period — what Net is computed from.
        final grossRevenue   = totals.collected;
        final transactions   = totals.orderCount;
        final netProfit      = totals.net;

        final typeBreakdown = orderTypeBreakdown(thisPeriod);
        final walkinPct = typeBreakdown.percent(typeBreakdown.walkIn).round();
        final deliveryPct = typeBreakdown.percent(typeBreakdown.delivery).round();
        final pickupPct = typeBreakdown.percent(typeBreakdown.pickup).round();

        final monthly     = _monthlyRevenue(orders);
        final chartValues = _selectedPeriod == 'day'
            ? _hourlyOrderCounts(thisPeriod)
            : _selectedPeriod == 'week'
            ? _weeklyRevenue(orders)
            : _selectedPeriod == 'custom'
                ? _customRevenue(orders)
            : _selectedPeriod == 'month'
                ? _dailyRevenue(orders)
                : monthly;
        final collectionValues = _collectionTrend(orders);
        final chartMax =
            [...chartValues, ...collectionValues].isEmpty
                ? 0.0
                : [...chartValues, ...collectionValues].reduce(max);
        final hourlyRevenue = _selectedPeriod == 'day'
            ? _hourlyRevenue(thisPeriod)
            : List<double>.filled(24, 0);

        final isLoading =
            snapshot.connectionState == ConnectionState.waiting;

        return LayoutBuilder(builder: (context, constraints) {
          final w         = constraints.maxWidth;
          // Breakpoints: ≥1600 desktop, 1100–1599 laptop, 700–1099 tablet,
          // <700 phone. Laptop stacks side panels under the main chart.
          final isDesktop = w >= 1100;
          final isWide    = w >= 1600;
          final isPhone   = w < 700;

          // ── Header ────────────────────────────────────────────────────────
          final periodExpenseDocs = _expenseDocs.where((d) {
            if (d['date'] is! Timestamp && d['createdAt'] is! Timestamp) {
              return false;
            }
            return _isInPeriod(ExpenseModel.fromMap('', d).date);
          }).toList();
          final exportFilename = _selectedPeriod == 'day'
              ? 'aqualink-sales-${_viewDay.year}-${_csvPad(_viewDay.month)}-${_csvPad(_viewDay.day)}.csv'
              : _selectedPeriod == 'month'
              ? 'aqualink-sales-${_viewMonth.year}-${_csvPad(_viewMonth.month)}.csv'
              : _selectedPeriod == 'week'
                  ? 'aqualink-sales-week-${_viewWeekStart.year}-'
                      '${_csvPad(_viewWeekStart.month)}-'
                      '${_csvPad(_viewWeekStart.day)}.csv'
                  : _selectedPeriod == 'custom'
                      ? 'aqualink-sales-custom-${_csvPad(_customRange!.start.month)}-'
                          '${_csvPad(_customRange!.start.day)}-to-'
                          '${_csvPad(_customRange!.end.month)}-'
                          '${_csvPad(_customRange!.end.day)}.csv'
                      : 'aqualink-sales-$_viewYear.csv';
          final exportBtn = OutlinedButton.icon(
            onPressed: isLoading
                ? null
                : () => _exportCsv(
                    periodOrders: thisPeriod,
                    monthly: monthly,
                    totals: totals,
                    metrics: metrics,
                    periodLabel: periodLabel,
                    periodExpenseDocs: periodExpenseDocs,
                    filename: exportFilename,
                  ),
            icon: const Icon(Icons.download_outlined, size: 14),
            label: const Text('Export CSV'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 44),
              shape: const StadiumBorder(),
              side: BorderSide(color: AppColors.border),
              foregroundColor: AppColors.text2,
            ),
          );
          final testToggle = FilterChip(
            selected: _excludeTestData,
            onSelected: (value) => setState(() => _excludeTestData = value),
            label: const Text('Exclude test orders'),
            avatar: const Icon(Icons.science_outlined, size: 16),
            selectedColor: AppColors.accent.withValues(alpha: 0.12),
            checkmarkColor: AppColors.accent,
          );

          final headerRow = isPhone
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Sales Analytics & Profit Reports',
                        style: AppTextStyles.pageTitle),
                    Text(
                        'Sales, collections, expenses, and operational performance',
                        style: TextStyle(
                            fontSize: 12, color: AppColors.muted)),
                    const SizedBox(height: 10),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      _periodToggle(),
                      testToggle,
                      exportBtn,
                    ]),
                  ],
                )
              : Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text('Sales Analytics & Profit Reports',
                          style: AppTextStyles.pageTitle),
                      Text(
                          'Sales, collections, expenses, and operational performance',
                          style: TextStyle(
                              fontSize: 12, color: AppColors.muted)),
                    ]),
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      _periodToggle(),
                      const SizedBox(width: 10),
                      testToggle,
                      const SizedBox(width: 10),
                      exportBtn,
                    ]),
                  ],
                );

          // ── KPI row ───────────────────────────────────────────────────────
          String compare(num current, num previous) {
            if (previous == 0) {
              return current == 0
                  ? 'No change from previous period'
                  : 'No comparable previous-period baseline';
            }
            final pct = ((current - previous) / previous * 100).round();
            return pct >= 0
                ? '▲$pct% vs previous period'
                : '▼${pct.abs()}% vs previous period';
          }

          final kpiCards = [
            _kpi('Sales', '₱${_fmt(totals.sales)}', AppColors.accent,
                compare(totals.sales, previousTotals.sales)),
            _kpi('Collected', '₱${_fmt(totals.collected)}',
                AppColors.accent2,
                compare(totals.collected, previousTotals.collected)),
            _kpi('Expenses', '₱${_fmt(totals.expenses)}', AppColors.warn,
                compare(totals.expenses, previousTotals.expenses)),
            _kpi(
                'Net cash result',
                netProfit >= 0
                    ? '₱${_fmt(netProfit)}'
                    : '−₱${_fmt(netProfit.abs())}',
                netProfit >= 0 ? AppColors.accent : AppColors.danger,
                '${compare(netProfit, previousTotals.net)} · Collected minus expenses'),
          ];

          final kpiWide = IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
              Expanded(child: kpiCards[0]),
              const SizedBox(width: 16),
              Expanded(child: kpiCards[1]),
              const SizedBox(width: 16),
              Expanded(child: kpiCards[2]),
              const SizedBox(width: 16),
              Expanded(child: kpiCards[3]),
            ]),
          );

          final kpiNarrow = Column(children: [
            IntrinsicHeight(
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
              Expanded(child: kpiCards[0]),
              const SizedBox(width: 12),
              Expanded(child: kpiCards[1]),
            ])),
            const SizedBox(height: 12),
            IntrinsicHeight(
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
              Expanded(child: kpiCards[2]),
              const SizedBox(width: 12),
              Expanded(child: kpiCards[3]),
            ])),
          ]);

          // ── Day-specific KPIs (same LedgerCalc totals) ───────────────────
          final dayUnpaid  = totals.unpaid;

          // Payment method breakdown — money collected that day.
          final dayCash  = totals.collectedCash;
          final dayGcash = totals.collectedGCash;

          // Order-type mix
          final dayDelivOrders = thisPeriod
              .where((o) => o.type == 'Delivery' && LedgerCalc.isSale(o)).length;
          final dayPickupOrders = thisPeriod
              .where((o) => o.type == 'Pick-up' && LedgerCalc.isSale(o)).length;
          final dayWalkinOrders = thisPeriod
              .where((o) => o.type == 'Walk-in' && LedgerCalc.isSale(o)).length;
          final dayRefill = thisPeriod
              .where((o) => o.orderCategory == 'Refill' && LedgerCalc.isSale(o)).length;
          final dayNewGallon = thisPeriod
              .where((o) => o.orderCategory == 'New Gallon' && !o.isReward && o.status != 'Cancelled').length;
          final dayNetProfit = totals.net;

          final dayKpiCards = kpiCards;

          final loadingSpinner = Padding(
            padding: const EdgeInsets.symmetric(vertical: 60),
            child: Center(
                child: CircularProgressIndicator(
                    color: AppColors.accent)),
          );

          final double pad = isDesktop ? 24 : isPhone ? 16 : 20;

          // ── PHONE ─────────────────────────────────────────────────────────
          if (isPhone) {
            return Container(
              color: AppColors.bg,
              child: SingleChildScrollView(
                padding: EdgeInsets.all(pad),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  headerRow,
                  const SizedBox(height: 12),
                  _navStrip(context),
                  const SizedBox(height: 16),
                  if (isLoading)
                    loadingSpinner
                  else if (_selectedPeriod == 'day') ...[
                    _sectionIntro('Financial Overview', financialExplanation),
                    const SizedBox(height: 8),
                    _dayKpiNarrow(dayKpiCards),
                    const SizedBox(height: 16),
                    _sectionIntro('Monthly Financial Comparison',
                        MonthlyFinancialComparison.interpretation(
                            monthlyComparison)),
                    const SizedBox(height: 8),
                    _monthlyFinancialComparisonCard(monthlyComparison),
                    const SizedBox(height: 16),
                    _analyticsSummary(metrics, previousMetrics, periodLabel,
                        thisPeriod, orders, narrow: true,
                        periodDetails: Column(children: [
                          _hourlyOrderChart(chartValues, _highlightIdx(),
                              hourlyRevenue, chartH: 200),
                          const SizedBox(height: 12),
                          _dayBreakdownCard(
                            dayCash, dayGcash, dayUnpaid,
                            dayDelivOrders, dayPickupOrders, dayWalkinOrders,
                            dayRefill, dayNewGallon,
                            totals.collected, periodExpenses, dayNetProfit,
                          ),
                          const SizedBox(height: 12),
                          _dayOrdersTable(thisPeriod, isPhone: true),
                        ])),
                  ] else ...[
                    _sectionIntro('Financial Overview', financialExplanation),
                    const SizedBox(height: 8),
                    kpiNarrow,
                    const SizedBox(height: 16),
                    _sectionIntro('Monthly Financial Comparison',
                        MonthlyFinancialComparison.interpretation(
                            monthlyComparison)),
                    const SizedBox(height: 8),
                    _monthlyFinancialComparisonCard(monthlyComparison),
                    const SizedBox(height: 16),
                    _analyticsSummary(metrics, previousMetrics, periodLabel,
                        thisPeriod, orders, narrow: true,
                        periodDetails: Column(children: [
                          _revenueChart(chartValues, collectionValues, chartMax,
                              _highlightIdx(), _chartLabels(), chartH: 200),
                          const SizedBox(height: 12),
                          _breakdownCard(walkinPct, deliveryPct, pickupPct,
                              salesTotal, grossRevenue, transactions,
                              periodExpenses, periodExpenseDocs.length),
                        ])),
                  ],
                ]),
              ),
            );
          }

          // ── TABLET ────────────────────────────────────────────────────────
          if (!isDesktop) {
            return Container(
              color: AppColors.bg,
              child: SingleChildScrollView(
                padding: EdgeInsets.all(pad),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  headerRow,
                  const SizedBox(height: 12),
                  _navStrip(context),
                  const SizedBox(height: 16),
                  if (isLoading)
                    loadingSpinner
                  else if (_selectedPeriod == 'day') ...[
                    _sectionIntro('Financial Overview', financialExplanation),
                    const SizedBox(height: 8),
                    _dayKpiNarrow(dayKpiCards),
                    const SizedBox(height: 16),
                    _sectionIntro('Monthly Financial Comparison',
                        MonthlyFinancialComparison.interpretation(
                            monthlyComparison)),
                    const SizedBox(height: 8),
                    _monthlyFinancialComparisonCard(monthlyComparison),
                    const SizedBox(height: 16),
                    _analyticsSummary(metrics, previousMetrics, periodLabel,
                        thisPeriod, orders, narrow: true,
                        periodDetails: Column(children: [
                          _hourlyOrderChart(chartValues, _highlightIdx(),
                              hourlyRevenue, chartH: 240),
                          const SizedBox(height: 12),
                          _dayBreakdownCard(
                            dayCash, dayGcash, dayUnpaid,
                            dayDelivOrders, dayPickupOrders, dayWalkinOrders,
                            dayRefill, dayNewGallon,
                            totals.collected, periodExpenses, dayNetProfit,
                          ),
                          const SizedBox(height: 12),
                          _dayOrdersTable(thisPeriod),
                        ])),
                  ] else ...[
                    _sectionIntro('Financial Overview', financialExplanation),
                    const SizedBox(height: 8),
                    kpiNarrow,
                    const SizedBox(height: 16),
                    _sectionIntro('Monthly Financial Comparison',
                        MonthlyFinancialComparison.interpretation(
                            monthlyComparison)),
                    const SizedBox(height: 8),
                    _monthlyFinancialComparisonCard(monthlyComparison),
                    const SizedBox(height: 16),
                    _analyticsSummary(metrics, previousMetrics, periodLabel,
                        thisPeriod, orders, narrow: true,
                        periodDetails: Column(children: [
                          _revenueChart(chartValues, collectionValues, chartMax,
                              _highlightIdx(), _chartLabels(), chartH: 240),
                          const SizedBox(height: 12),
                          _breakdownCard(walkinPct, deliveryPct, pickupPct,
                              salesTotal, grossRevenue, transactions,
                              periodExpenses, periodExpenseDocs.length),
                        ])),
                  ],
                ]),
              ),
            );
          }

          // ── DESKTOP (≥1600) / LAPTOP (1100–1599) ─────────────────────────
          // No fixed heights: charts have a set chart height, every card
          // sizes to its content; laptop stacks the side panels below.
          const double mainChartH = 280;

          // One-row header: title | ‹ period › | toggle + export
          const dhMonths = [
            'January','February','March','April','May','June',
            'July','August','September','October','November','December',
          ];
          final String dhLabel;
          final bool dhPrevDis;
          final VoidCallback dhOnPrev;
          final VoidCallback? dhOnNext;
          final bool dhCanPick;
          if (_selectedPeriod == 'day') {
            dhLabel   = _atToday ? 'Today' : _fmtViewDay();
            dhPrevDis = false;
            dhOnPrev  = _prevDay;
            dhOnNext  = _atToday ? null : _nextDay;
            dhCanPick = true;
          } else if (_selectedPeriod == 'week') {
            final e = _viewWeekStart.add(const Duration(days: 6));
            dhLabel   = '${dhMonths[_viewWeekStart.month - 1].substring(0, 3)}'
                ' ${_viewWeekStart.day} – '
                '${dhMonths[e.month - 1].substring(0, 3)} ${e.day}, ${e.year}';
            dhPrevDis = false;
            dhOnPrev  = _prevWeek;
            dhOnNext  = _atCurrentWeek ? null : _nextWeek;
            dhCanPick = false;
          } else if (_selectedPeriod == 'year') {
            dhLabel   = '$_viewYear';
            dhPrevDis = false;
            dhOnPrev  = _prevYear;
            dhOnNext  = _atCurrentYear ? null : _nextYear;
            dhCanPick = true;
          } else if (_selectedPeriod == 'custom') {
            dhLabel   = _dateRangeCaption;
            dhPrevDis = true;
            dhOnPrev  = () {};
            dhOnNext  = null;
            dhCanPick = true;
          } else {
            dhLabel   = '${dhMonths[_viewMonth.month - 1]} ${_viewMonth.year}';
            dhPrevDis = _atOldestMonth;
            dhOnPrev  = _prevMonth;
            dhOnNext  = _atCurrentMonth ? null : _nextMonth;
            dhCanPick = true;
          }
          final dhDate = MouseRegion(
            cursor: dhCanPick ? SystemMouseCursors.click : MouseCursor.defer,
            child: GestureDetector(
              onTap: dhCanPick
                  ? () => _selectedPeriod == 'custom'
                      ? _showCustomRangePicker(context)
                      : _selectedPeriod == 'year'
                      ? _showYearPicker(context)
                      : _selectedPeriod == 'day'
                          ? _showDayPicker(context)
                          : _showMonthPicker(context)
                  : null,
              child: Container(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  border: Border.all(color: AppColors.border),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (dhCanPick) ...[
                    Icon(Icons.calendar_month_rounded,
                        size: 16, color: AppColors.muted),
                    const SizedBox(width: 6),
                  ],
                  Text(dhLabel,
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.text)),
                  if (dhCanPick) ...[
                    const SizedBox(width: 4),
                    Icon(Icons.expand_more_rounded,
                        size: 20, color: AppColors.muted),
                  ],
                ]),
              ),
            ),
          );
          final desktopHeader = Wrap(
            spacing: 16, runSpacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Sales Analytics & Profit Reports',
                        style: AppTextStyles.pageTitle),
                    Text(
                        'Sales, collections, expenses, and operational performance',
                        style: TextStyle(
                            fontSize: 12, color: AppColors.muted)),
                  ],
                ),
              ),
              Wrap(spacing: 10, runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center, children: [
                Row(mainAxisSize: MainAxisSize.min, children: [
                  _NavArrow(
                      icon: Icons.chevron_left_rounded,
                      disabled: dhPrevDis,
                      onTap: dhPrevDis ? null : dhOnPrev),
                  const SizedBox(width: 6),
                  dhDate,
                  const SizedBox(width: 6),
                  _NavArrow(
                      icon: Icons.chevron_right_rounded,
                      disabled: dhOnNext == null,
                      onTap: dhOnNext),
                ]),
                _periodToggle(),
                testToggle,
                exportBtn,
              ]),
            ],
          );

          return Container(
            color: AppColors.bg,
            child: SingleChildScrollView(
              child: Padding(
                padding: EdgeInsets.all(pad),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  desktopHeader,
                  const SizedBox(height: 16),
                  if (isLoading)
                    loadingSpinner
                  else if (_selectedPeriod == 'day') ...[
                    _sectionIntro('Financial Overview', financialExplanation),
                    const SizedBox(height: 8),
                    _kpiRows(dayKpiCards, isWide ? 5 : 3),
                    const SizedBox(height: 16),
                    _sectionIntro('Monthly Financial Comparison',
                        MonthlyFinancialComparison.interpretation(
                            monthlyComparison)),
                    const SizedBox(height: 8),
                    _monthlyFinancialComparisonCard(monthlyComparison),
                    const SizedBox(height: 16),
                    _analyticsSummary(metrics, previousMetrics, periodLabel,
                        thisPeriod, orders, narrow: !isWide,
                        periodDetails: Column(children: [
                          _hourlyOrderChart(chartValues, _highlightIdx(),
                              hourlyRevenue, chartH: mainChartH),
                          const SizedBox(height: 12),
                          _dayBreakdownCard(
                            dayCash, dayGcash, dayUnpaid,
                            dayDelivOrders, dayPickupOrders, dayWalkinOrders,
                            dayRefill, dayNewGallon,
                            totals.collected, periodExpenses, dayNetProfit),
                          const SizedBox(height: 12),
                          _dayOrdersTable(thisPeriod),
                        ])),
                  ] else ...[
                    _sectionIntro('Financial Overview', financialExplanation),
                    const SizedBox(height: 8),
                    kpiWide,
                    const SizedBox(height: 16),
                    _sectionIntro('Monthly Financial Comparison',
                        MonthlyFinancialComparison.interpretation(
                            monthlyComparison)),
                    const SizedBox(height: 8),
                    _monthlyFinancialComparisonCard(monthlyComparison),
                    const SizedBox(height: 16),
                    _analyticsSummary(metrics, previousMetrics, periodLabel,
                        thisPeriod, orders, narrow: !isWide,
                        periodDetails: Column(children: [
                          _revenueChart(chartValues, collectionValues, chartMax,
                              _highlightIdx(), _chartLabels(), chartH: mainChartH),
                          const SizedBox(height: 12),
                          _breakdownCard(walkinPct, deliveryPct, pickupPct,
                              salesTotal, grossRevenue, transactions,
                              periodExpenses, periodExpenseDocs.length),
                        ])),
                  ],
                ]),
              ),
            ),
          );
        });
      },
    );
  }

  Widget _analyticsSummary(
    AnalyticsMetrics metrics,
    AnalyticsMetrics previous,
    String periodLabel,
    List<OrderModel> periodOrders,
    List<OrderModel> allOrders, {
    required bool narrow,
    Widget? periodDetails,
  }) {
    String trend(num current, num old) {
      if (old == 0) return current == 0 ? '— no change' : '▲ new';
      final pct = ((current - old) / old * 100).round();
      return pct >= 0 ? '▲$pct%' : '▼${pct.abs()}%';
    }

    final insights = AnalyticsInsights.generate(metrics);
    final recommendations = AnalyticsInsights.recommendations(metrics);
    final busiest = peakHours(hourlyOrdersInManila(periodOrders));
    final forecastRevenue = filterSparseMonths(
        _buildRevenueMap(allOrders), _buildOrderCountMap(allOrders));
    final forecastResult = ForecastEngine.forecast(forecastRevenue);
    final reasonText = metrics.topCancellationReasons.isEmpty
        ? 'No cancellations'
        : metrics.topCancellationReasons.entries
            .map((entry) => '${entry.key} (${entry.value})')
            .join(' · ');

    final metricTiles = [
      _metricTile('Average order value',
          '₱${_fmt(metrics.averageOrderValue)}',
          '${trend(metrics.averageOrderValue, previous.averageOrderValue)} vs previous'),
      _metricTile('Repeat rate', '${metrics.repeatRate.toStringAsFixed(0)}%',
          '${trend(metrics.repeatRate, previous.repeatRate)} vs previous'),
      _metricTile('Cancellation rate',
          '${metrics.cancellationRate.toStringAsFixed(1)}%', reasonText),
      _metricTile('Median delivery time',
          metrics.medianDeliveryMinutes == null
              ? 'Insufficient data'
              : formatMinutes(metrics.medianDeliveryMinutes!),
          'n=${metrics.deliverySampleSize} · ${metrics.deliveryOmittedCount} omitted'
          '${metrics.deliveryExtremeCount == 0 ? '' : ' · ${metrics.deliveryExtremeCount} over 24 hr'}'),
      _metricTile('Gallons per identified customer',
          metrics.identifiedCustomerCount == 0
              ? 'Insufficient data'
              : metrics.gallonsPerIdentifiedCustomer.toStringAsFixed(1),
          '${metrics.identifiedCustomerCount} identified customers · walk-ins excluded'),
      _metricTile('Order collection rate',
          metrics.orderCollectionRate == null
              ? 'Insufficient data'
              : '${metrics.orderCollectionRate!.toStringAsFixed(0)}%',
          'As of now · ${metrics.collectionInconsistentCount} inconsistent omitted'),
      _metricTile('Rewards redeemed', '${metrics.rewardsRedeemed}',
          '${trend(metrics.rewardsRedeemed, previous.rewardsRedeemed)} vs previous'),
    ];

    final insightCard = Container(
      padding: const EdgeInsets.all(20),
      decoration: _cardDecor,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.auto_awesome_outlined, size: 18, color: AppColors.accent),
          const SizedBox(width: 8),
          Expanded(child: Text('Operational insights',
              style: AppTextStyles.heading2.copyWith(color: AppColors.text))),
          _chip(periodLabel, AppColors.accent),
        ]),
        const SizedBox(height: 10),
        Text('Insights', style: AppTextStyles.labelMd),
        const SizedBox(height: 6),
        if (insights.isEmpty)
          Text('Insufficient evidence for a period insight.',
              style: AppTextStyles.bodySmall)
        else
          ...insights.map((text) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(Icons.circle, size: 6, color: AppColors.accent),
                  const SizedBox(width: 9),
                  Expanded(child: Text(text, style: AppTextStyles.bodySmall)),
                ]),
              )),
        if (recommendations.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('Recommendations', style: AppTextStyles.labelMd),
          const SizedBox(height: 6),
        ],
        ...recommendations.map((text) => Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.arrow_right_rounded, size: 18, color: AppColors.accent2),
                const SizedBox(width: 5),
                Expanded(child: Text(text, style: AppTextStyles.bodySmall)),
              ]),
            )),
      ]),
    );

    final topCustomersCard = Container(
      padding: const EdgeInsets.all(20),
      decoration: _cardDecor,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _cardHeader('Top 10 Customers'),
        const SizedBox(height: 10),
        if (metrics.topCustomers.isEmpty)
          _insightEmpty('No customer sales in this period')
        else
          ...metrics.topCustomers.asMap().entries.map((row) {
            final customer = row.value;
            final maxSales = metrics.topCustomers.first.sales;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(children: [
                SizedBox(width: 22, child: Text('${row.key + 1}',
                    style: AppTextStyles.micro)),
                Expanded(flex: 3, child: Text(customer.name,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: AppColors.text2))),
                const SizedBox(width: 8),
                Expanded(flex: 2, child: LinearProgressIndicator(
                  value: maxSales == 0 ? 0 : customer.sales / maxSales,
                  color: AppColors.accent,
                  backgroundColor: AppColors.surface2,
                )),
                const SizedBox(width: 8),
                SizedBox(width: 72, child: Text('₱${_fmt(customer.sales)}',
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 11, color: AppColors.text))),
              ]),
            );
          }),
        const SizedBox(height: 6),
        _chartCaption('What this shows: customers ranked by non-cancelled sales. '
            'Calculated from orders created in $periodLabel.'),
      ]),
    );

    final peakCard = Container(
      padding: const EdgeInsets.all(20),
      decoration: _cardDecor,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _cardHeader('Peak Hours'),
        const SizedBox(height: 10),
        if (busiest.isEmpty)
          _insightEmpty('No eligible orders with creation times in this period')
        else
          ...busiest.map((entry) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(children: [
                  SizedBox(width: 72, child: Text(
                      BusyTimeHelper.formatHour(entry.key),
                      style: TextStyle(fontSize: 12, color: AppColors.text2))),
                  Expanded(child: LinearProgressIndicator(
                    value: entry.value / busiest.first.value,
                    color: AppColors.accent2,
                    backgroundColor: AppColors.surface2,
                  )),
                  const SizedBox(width: 8),
                  Text('${entry.value} orders', style: AppTextStyles.micro),
                ]),
              )),
        const SizedBox(height: 6),
        _chartCaption('What this shows: selected-period order creation hours in '
            'Asia/Manila time, calculated from loaded eligible orders.'),
      ]),
    );

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _sectionIntro('Outstanding',
          AnalyticsExplanations.outstanding(metrics.outstanding)),
      const SizedBox(height: 8),
      _metricTile('Selected-period outstanding',
          '₱${_fmt(metrics.outstanding)}',
          metrics.outstandingChange == 0
              ? '— no change vs previous period'
              : '${metrics.outstandingChange > 0 ? '▲' : '▼'}₱${_fmt(metrics.outstandingChange.abs())} vs previous period'),
      const SizedBox(height: 16),
      _sectionIntro('Product Sales Breakdown',
          'Refill versus New Gallon sales value from eligible orders in $periodLabel.'),
      const SizedBox(height: 8),
      _orderMixCard(periodOrders),
      const SizedBox(height: 16),
      _sectionIntro('Sales Forecast', AnalyticsExplanations.forecast(
          hasData: forecastResult.hasData,
          sampleCount: forecastResult.backtestMonths)),
      const SizedBox(height: 8),
      _forecastVsActualCard(allOrders),
      const SizedBox(height: 12),
      Container(
        decoration: _cardDecor,
        child: ExpansionTile(
          initiallyExpanded: false,
          leading: Icon(Icons.analytics_outlined, color: AppColors.accent),
          title: Text('Additional Reports', style: TextStyle(
              color: AppColors.text, fontWeight: FontWeight.w700)),
          subtitle: Text('Operations, customers, activity, and feedback',
              style: AppTextStyles.micro),
          childrenPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          children: [
            insightCard,
            const SizedBox(height: 12),
            LayoutBuilder(builder: (context, constraints) {
              final perRow = narrow ? 2 : 4;
              final width = (constraints.maxWidth - (perRow - 1) * 10) / perRow;
              return Wrap(spacing: 10, runSpacing: 10, children: metricTiles
                  .map((tile) => SizedBox(width: width, child: tile)).toList());
            }),
            const SizedBox(height: 12),
            if (narrow) ...[
              topCustomersCard,
              const SizedBox(height: 12),
              peakCard,
            ] else
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: topCustomersCard),
                const SizedBox(width: 12),
                Expanded(child: peakCard),
              ]),
            const SizedBox(height: 12),
            _busiestDaysCard(periodOrders),
            const SizedBox(height: 12),
            _feedbackCard(allOrders),
            if (periodDetails != null) ...[
              const SizedBox(height: 12),
              periodDetails,
            ],
          ],
        ),
      ),
      if (_earliestMonth != null) ...[
        const SizedBox(height: 8),
        Text(
          'Historical logbook records available in this system begin '
          '${_earliestMonth!.year}-'
          '${_earliestMonth!.month.toString().padLeft(2, '0')}. Earlier records '
          'are not represented here; later coverage is not guaranteed complete.',
          style: AppTextStyles.micro.copyWith(color: AppColors.warn),
        ),
      ],
    ]);
  }

  Widget _metricTile(String label, String value, String sub) => Container(
        padding: const EdgeInsets.all(14),
        decoration: _cardDecor,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: AppTextStyles.micro),
          const SizedBox(height: 6),
          Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700,
              color: AppColors.text)),
          const SizedBox(height: 4),
          Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: AppTextStyles.micro),
        ]),
      );

  Widget _chartCaption(String text) => Text(text,
      style: AppTextStyles.micro.copyWith(color: AppColors.muted, height: 1.35));

  Widget _sectionIntro(String title, String explanation) =>
      AnalyticsSectionIntro(title: title, explanation: explanation);

  String get _dateRangeCaption {
    final (start, end) = _periodRange();
    String date(DateTime value) =>
        '${value.year}-${value.month.toString().padLeft(2, '0')}-'
        '${value.day.toString().padLeft(2, '0')}';
    return '${date(start)} to ${date(end.subtract(const Duration(days: 1)))}';
  }

  // ── Shared card shell ─────────────────────────────────────────────────────

  BoxDecoration get _cardDecor => BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(14),
      );

  Widget _cardHeader(String title, {Widget? badge}) => SizedBox(
        height: 32,
        child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Expanded(
            child: Text(title,
                style: AppTextStyles.heading2,
                overflow: TextOverflow.ellipsis),
          ),
          ?badge,
        ]),
      );

  Widget _chip(String text, Color color) => Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          border: Border.all(color: color.withValues(alpha: 0.4)),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(text,
            style: TextStyle(
                fontSize: 10,
                color: color,
                fontWeight: FontWeight.w600)),
      );

  Widget _monthlyFinancialComparisonCard(
      List<MonthlyFinancialPoint> points) {
    final values = [
      for (final point in points) ...[
        point.totals.sales,
        point.totals.collected,
        point.totals.expenses,
      ],
    ];
    final hasData = points.any((point) => point.hasEvidence);
    final maxAbs = values.isEmpty
        ? 1.0
        : values.map((value) => value.abs()).reduce(max)
            .clamp(1.0, double.infinity).toDouble();
    final axisMax = _computeYMax(maxAbs);
    final hasNegative = values.any((value) => value < 0);
    final interval = _yInterval(axisMax);
    final chartWidth = max(360.0, points.length * 72.0);
    final now = DateTime.now();
    final partial = points.where((point) => point.isPartial).toList();
    final first = points.isEmpty ? null : points.first.month;
    final last = points.isEmpty ? null : points.last.month;
    String monthYear(DateTime value) {
      const names = [
        'Jan','Feb','Mar','Apr','May','Jun',
        'Jul','Aug','Sep','Oct','Nov','Dec',
      ];
      return '${names[value.month - 1]} ${value.year}';
    }

    final content = !hasData
        ? SizedBox(height: 220,
            child: _insightEmpty('No recorded monthly financial activity'))
        : SizedBox(
            height: 270,
            child: LayoutBuilder(builder: (context, constraints) {
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: max(chartWidth, constraints.maxWidth),
                  child: BarChart(BarChartData(
                    minY: hasNegative ? -axisMax : 0,
                    maxY: axisMax,
                    barGroups: List.generate(points.length, (index) {
                      final point = points[index];
                      return BarChartGroupData(
                        x: index,
                        barsSpace: 2,
                        barRods: [
                          BarChartRodData(toY: point.totals.sales,
                              width: 8, color: AppColors.accent,
                              borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(2))),
                          BarChartRodData(toY: point.totals.collected,
                              width: 8, color: AppColors.accent2,
                              borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(2))),
                          BarChartRodData(toY: point.totals.expenses,
                              width: 8, color: AppColors.warn,
                              borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(2))),
                        ],
                      );
                    }),
                    titlesData: FlTitlesData(
                      leftTitles: AxisTitles(sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 56,
                        interval: interval,
                        getTitlesWidget: (value, meta) => Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Text(value == 0 ? '' : '₱${_shortFmt(value)}',
                              style: AppTextStyles.micro,
                              textAlign: TextAlign.right),
                        ),
                      )),
                      bottomTitles: AxisTitles(sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 24,
                        getTitlesWidget: (value, meta) {
                          final index = value.toInt();
                          if (index < 0 || index >= points.length) {
                            return const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(top: 5),
                            child: Text(points[index].shortLabel,
                                style: AppTextStyles.micro),
                          );
                        },
                      )),
                      rightTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false)),
                      topTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false)),
                    ),
                    borderData: FlBorderData(show: false),
                    gridData: FlGridData(
                      drawVerticalLine: false,
                      horizontalInterval: interval,
                      getDrawingHorizontalLine: (_) =>
                          FlLine(color: AppColors.border, strokeWidth: 0.5),
                    ),
                    barTouchData: BarTouchData(
                      touchTooltipData: BarTouchTooltipData(
                        getTooltipColor: (_) => AppColors.surface2,
                        getTooltipItem: (group, groupIndex, rod, rodIndex) {
                          const labels = ['Sales', 'Collected', 'Expenses'];
                          return BarTooltipItem(
                            '${labels[rodIndex]}: ₱${_fmt(rod.toY)}',
                            TextStyle(color: AppColors.text,
                                fontSize: 11, fontWeight: FontWeight.w600),
                          );
                        },
                      ),
                    ),
                  )),
                ),
              );
            }),
          );

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: _cardDecor,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _cardHeader('Sales · Collected · Expenses'),
        const SizedBox(height: 10),
        Wrap(spacing: 14, runSpacing: 6, children: [
          _miniLegend('Sales', AppColors.accent),
          _miniLegend('Collected', AppColors.accent2),
          _miniLegend('Expenses', AppColors.warn),
        ]),
        const SizedBox(height: 12),
        content,
        const SizedBox(height: 8),
        if (first != null && last != null)
          _chartCaption('Coverage: ${monthYear(first)} to ${monthYear(last)}. '
              'Sales follows order creation month; Collected follows dated '
              'payment movements; Expenses follows expense date. '
              '${partial.isEmpty ? '' : '* ${monthYear(partial.first.month)} is partial through ${now.month}/${now.day}/${now.year}. '}'
              'Stored records only; zero may mean no recorded activity.'),
      ]),
    );
  }

  // ── Sub-widgets ────────────────────────────────────────────────────────────

  /// Revenue bar chart. [chartH] is the pixel height of the bar area.
  Widget _revenueChart(List<double> values, List<double> collections, double maxVal,
      int highlightIdx, List<String> labels, {required double chartH}) {
    final safeMax  = maxVal <= 0 ? 100.0 : maxVal;
    final yMax     = _computeYMax(safeMax);
    final minCollection = collections.isEmpty ? 0.0 : collections.reduce(min);
    final yMin = minCollection < 0 ? -_computeYMax(minCollection.abs()) : 0.0;
    final interval = _yInterval(yMax);

    Widget barArea = LayoutBuilder(builder: (_, c) {
      final avail       = c.maxWidth;
      final minSlot     = 8.0;
      final needsScroll =
          (_selectedPeriod == 'month' || _selectedPeriod == 'custom') &&
          values.isNotEmpty &&
          avail / values.length < minSlot;
      final scrollW     =
          needsScroll ? (values.length * 12.0 + 64) : avail;

      Widget chart = SizedBox(
        width: needsScroll ? scrollW : double.infinity,
        child: BarChart(
          BarChartData(
            minY: yMin,
            maxY: yMax,
            barGroups: List.generate(values.length, (i) {
              final v           = values[i];
              final collected   = i < collections.length ? collections[i] : 0.0;
              final isHighlight = i == highlightIdx;
              return BarChartGroupData(
                x: i,
                barsSpace: 2,
                barRods: [
                  BarChartRodData(
                    toY: v <= 0 ? 0.5 : v,
                    color: v <= 0
                        ? AppColors.border
                        : isHighlight
                            ? AppColors.accent
                            : AppColors.accent.withValues(alpha: 0.55),
                    width: _barWidth(values.length, avail) * 0.45,
                    borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(4)),
                  ),
                  BarChartRodData(
                    toY: collected == 0 ? 0.5 : collected,
                    color: collected == 0
                        ? AppColors.border
                        : AppColors.accent2.withValues(
                            alpha: isHighlight ? 1 : 0.7),
                    width: _barWidth(values.length, avail) * 0.45,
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
                  reservedSize: 64,
                  interval: interval,
                  getTitlesWidget: (val, meta) {
                    if (val == 0) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Text('₱${_fmt(val)}',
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
                  reservedSize: 22,
                  getTitlesWidget: (val, meta) {
                    final i = val.toInt();
                    if (i < 0 ||
                        i >= labels.length ||
                        labels[i].isEmpty) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(labels[i],
                          style: AppTextStyles.micro),
                    );
                  },
                ),
              ),
              rightTitles: const AxisTitles(
                  sideTitles: SideTitles(showTitles: false)),
              topTitles: const AxisTitles(
                  sideTitles: SideTitles(showTitles: false)),
            ),
            gridData: FlGridData(
              show: true,
              drawVerticalLine: false,
              horizontalInterval: interval,
              getDrawingHorizontalLine: (_) => FlLine(
                color: AppColors.border,
                strokeWidth: 0.5,
              ),
            ),
            borderData: FlBorderData(show: false),
            barTouchData: BarTouchData(
              touchTooltipData: BarTouchTooltipData(
                getTooltipColor: (_) => AppColors.surface2,
                getTooltipItem: (group, _, rod, rodIdx) => BarTooltipItem(
                  '${rodIdx == 0 ? 'Sales' : 'Collected'}: ₱${_fmt(rod.toY)}',
                  TextStyle(
                      color: AppColors.text,
                      fontSize: 12,
                      fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ),
        ),
      );

      if (needsScroll) {
        return SingleChildScrollView(
            scrollDirection: Axis.horizontal, child: chart);
      }
      return chart;
    });

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: _cardDecor,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cardHeader(_chartTitle()),
          const SizedBox(height: 16),
          SizedBox(height: chartH, child: barArea),
          const SizedBox(height: 8),
          Wrap(spacing: 14, runSpacing: 6, children: [
            _miniLegend('Sales', AppColors.accent),
            _miniLegend('Collected', AppColors.accent2),
          ]),
          const SizedBox(height: 6),
          _chartCaption('What this shows: order sales created in the period '
              'versus payment movements received in the period. Older debt '
              'collections can therefore appear only in Collected. Range: '
              '$_dateRangeCaption.'),
        ],
      ),
    );
  }

  double _barWidth(int count, double availW) {
    if (count == 0) return 14;
    final w = (availW / count) * 0.6;
    return w.clamp(4.0, 28.0);
  }

  double _yInterval(double maxY) {
    if (maxY <= 0) return 500;
    final target = maxY / 4;
    final exp    = (log(target) / log(10)).floor().toDouble();
    final mag    = pow(10, exp).toDouble();
    final norm   = target / mag;
    final double nice;
    if (norm <= 1.5) { nice = 1; }
    else if (norm <= 3) { nice = 2; }
    else if (norm <= 7) { nice = 5; }
    else { nice = 10; }
    return nice * mag;
  }

  double _computeYMax(double rawMax) {
    final iv = _yInterval(rawMax);
    return ((rawMax / iv).ceil() + 1) * iv;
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
          _periodBtn('Day'),
          Container(width: 1, color: AppColors.border),
          _periodBtn('Week'),
          Container(width: 1, color: AppColors.border),
          _periodBtn('Month'),
          Container(width: 1, color: AppColors.border),
          _periodBtn('Year'),
          Container(width: 1, color: AppColors.border),
          _periodBtn('Custom'),
        ]),
      ),
    );
  }

  Widget _periodBtn(String label) {
    final active = _selectedPeriod == label.toLowerCase();
    return GestureDetector(
      onTap: () {
        if (label == 'Custom') {
          _showCustomRangePicker(context);
        } else {
          setState(() => _selectedPeriod = label.toLowerCase());
        }
      },
      child: Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
        color: active ? AppColors.accent : AppColors.surface2,
        child: Text(label,
            style: TextStyle(
                fontSize: 11,
                color: active ? Colors.white : AppColors.muted,
                fontWeight:
                    active ? FontWeight.w600 : FontWeight.normal)),
      ),
    );
  }

  // ── Day-view helpers ──────────────────────────────────────────────────────

  Widget _dayKpiNarrow(List<Widget> cards) {
    return Column(children: [
      IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
        Expanded(child: cards[0]),
        const SizedBox(width: 12),
        Expanded(child: cards[1]),
      ])),
      const SizedBox(height: 12),
      IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
        Expanded(child: cards[2]),
        const SizedBox(width: 12),
        Expanded(child: cards[3]),
      ])),
    ]);
  }

  static const double _insightChartH = 200;

  /// KPI cards [perRow] per row; every card in a row shares one height.
  Widget _kpiRows(List<Widget> cards, int perRow) {
    final rows = <Widget>[];
    for (var i = 0; i < cards.length; i += perRow) {
      if (i > 0) rows.add(const SizedBox(height: 12));
      rows.add(IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var j = i; j < i + perRow; j++) ...[
            if (j > i) const SizedBox(width: 12),
            Expanded(child: j < cards.length ? cards[j] : const SizedBox()),
          ],
        ]),
      ));
    }
    return Column(children: rows);
  }


  Widget _hourlyOrderChart(List<double> counts, int highlightHour,
      List<double> hourlyRevenue, {required double chartH}) {
    const businessStart = 7;
    const businessEnd   = 21;

    final visibleHours = _showAllHours
        ? List.generate(24, (i) => i)
        : List.generate(businessEnd - businessStart + 1, (i) => i + businessStart);

    final visibleCounts = visibleHours.map((h) => counts[h]).toList();
    final maxCount = visibleCounts.isEmpty ? 0.0 : visibleCounts.reduce(max);
    final safeMax  = maxCount <= 0 ? 5.0 : maxCount;
    final yMax     = (safeMax / 5).ceil() * 5.0 + 5.0;
    final interval = yMax / 5;

    Widget barArea = LayoutBuilder(builder: (_, c) {
      return BarChart(BarChartData(
        maxY: yMax,
        barGroups: List.generate(visibleHours.length, (i) {
          final hour        = visibleHours[i];
          final v           = counts[hour];
          final isHighlight = hour == highlightHour;
          final isBusiness  = hour >= businessStart && hour <= businessEnd;
          final Color barColor;
          if (v <= 0) {
            barColor = AppColors.border;
          } else if (isHighlight) {
            barColor = AppColors.accent;
          } else if (isBusiness) {
            barColor = AppColors.accent.withValues(alpha: 0.65);
          } else {
            barColor = AppColors.accent.withValues(alpha: 0.28);
          }
          return BarChartGroupData(x: i, barRods: [
            BarChartRodData(
              toY: v <= 0 ? 0.3 : v,
              color: barColor,
              width: _barWidth(visibleHours.length, c.maxWidth),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
            ),
          ]);
        }),
        titlesData: FlTitlesData(
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 32,
              interval: interval,
              getTitlesWidget: (val, meta) {
                if (val == 0) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Text('${val.toInt()}',
                      style: AppTextStyles.micro.copyWith(color: AppColors.text2),
                      textAlign: TextAlign.right),
                );
              },
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 22,
              getTitlesWidget: (val, meta) {
                final barIdx = val.toInt();
                if (barIdx < 0 || barIdx >= visibleHours.length) {
                  return const SizedBox.shrink();
                }
                final hour = visibleHours[barIdx];
                final showLabel = _showAllHours
                    ? (hour % 3 == 0)
                    : (barIdx == 0 || barIdx == visibleHours.length - 1 ||
                       barIdx % 3 == 0);
                if (!showLabel) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(_hour12Label(hour), style: AppTextStyles.micro),
                );
              },
            ),
          ),
          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        ),
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          horizontalInterval: interval,
          getDrawingHorizontalLine: (_) => FlLine(
              color: AppColors.border, strokeWidth: 0.5),
        ),
        borderData: FlBorderData(show: false),
        barTouchData: BarTouchData(
          touchTooltipData: BarTouchTooltipData(
            getTooltipColor: (_) => AppColors.surface2,
            getTooltipItem: (group, gi, rod, ri) {
              final hour    = visibleHours[group.x];
              final cnt     = counts[hour].toInt();
              final rev     = hourlyRevenue[hour];
              final timeStr = hour == 0 ? '12 AM'
                  : hour < 12 ? '$hour AM'
                  : hour == 12 ? '12 PM'
                  : '${hour - 12} PM';
              final revStr  = rev > 0 ? ' · ₱${_fmt(rev)}' : '';
              return BarTooltipItem(
                '$timeStr: $cnt order${cnt == 1 ? '' : 's'}$revStr',
                TextStyle(color: AppColors.text, fontSize: 12,
                    fontWeight: FontWeight.w600),
              );
            },
          ),
        ),
      ));
    });

    final toggleBtn = TextButton(
      onPressed: () => setState(() => _showAllHours = !_showAllHours),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        minimumSize: const Size(0, 28),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Text(
        _showAllHours ? 'Business hours only' : 'Show all hours',
        style: TextStyle(fontSize: 11, color: AppColors.accent),
      ),
    );

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: _cardDecor,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _cardHeader(_chartTitle(), badge: toggleBtn),
        const SizedBox(height: 16),
        SizedBox(height: chartH, child: barArea),
        const SizedBox(height: 8),
        if (_showAllHours)
          Row(children: [
            _miniLegend('Business hrs', AppColors.accent.withValues(alpha: 0.65)),
            const SizedBox(width: 12),
            _miniLegend('Off-hours', AppColors.accent.withValues(alpha: 0.28)),
          ])
        else
          _miniLegend('Business hours (7 AM – 9 PM)',
              AppColors.accent.withValues(alpha: 0.65)),
        const SizedBox(height: 6),
        _chartCaption('What this shows: orders by hour with sales in tooltips. '
            'Calculated from orders created in $_dateRangeCaption.'),
      ]),
    );
  }

  Widget _dayBreakdownCard(
    double cash, double gcash, double unpaid,
    int delivOrders, int pickupOrders, int walkinOrders,
    int refill, int newGallon,
    double revenue, double expenses, double netProfit,
    {bool fillHeight = false}
  ) {
    final totalOrders = delivOrders + pickupOrders + walkinOrders;

    Widget typeRow(String label, int count, Color color) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 8, height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Text(label, style: AppTextStyles.labelMd),
        ]),
        Text('$count', style: AppTextStyles.labelMd.copyWith(
            color: color, fontWeight: FontWeight.w700)),
      ]),
    );

    final bodyContent = <Widget>[
      Text('Payment', style: AppTextStyles.micro.copyWith(
          color: AppColors.muted, letterSpacing: 0.4)),
      const SizedBox(height: 4),
      _profitRow('Cash', cash > 0 ? '₱${_fmt(cash)}' : '—', AppColors.text),
      _profitRow('GCash', gcash > 0 ? '₱${_fmt(gcash)}' : '—', AppColors.text),
      _profitRow('Unpaid', unpaid > 0 ? '₱${_fmt(unpaid)}' : '—',
          unpaid > 0 ? AppColors.warn : AppColors.muted),
      const SizedBox(height: 8),
      Divider(color: AppColors.border, height: 1),
      const SizedBox(height: 8),
      Text('Order Type ($totalOrders orders)', style: AppTextStyles.micro
          .copyWith(color: AppColors.muted, letterSpacing: 0.4)),
      const SizedBox(height: 4),
      typeRow('Delivery', delivOrders, AppColors.accent2),
      typeRow('Pick-up', pickupOrders, AppColors.accent),
      typeRow('Walk-in', walkinOrders, AppColors.text2),
      const SizedBox(height: 6),
      Text('Category', style: AppTextStyles.micro.copyWith(
          color: AppColors.muted, letterSpacing: 0.4)),
      const SizedBox(height: 4),
      _profitRow('Refill', '$refill', AppColors.text2),
      _profitRow('New Gallon', '$newGallon', AppColors.text2),
      const SizedBox(height: 8),
      Divider(color: AppColors.border, height: 1),
      const SizedBox(height: 8),
      _profitRow('Collected', revenue > 0 ? '₱${_fmt(revenue)}' : '—',
          AppColors.text),
      _profitRow('Expenses',
          expenses > 0 ? '−₱${_fmt(expenses)}' : '₱0.00',
          expenses > 0 ? AppColors.danger : AppColors.text2),
      _profitRow('Net',
          (revenue > 0 || expenses > 0)
              ? (netProfit >= 0
                  ? '₱${_fmt(netProfit)}'
                  : '−₱${_fmt(netProfit.abs())}')
              : '—',
          netProfit >= 0 ? AppColors.accent : AppColors.danger),
    ];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _cardDecor,
      child: Column(
        mainAxisSize: fillHeight ? MainAxisSize.max : MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cardHeader('Day Breakdown'),
          const SizedBox(height: 10),
          if (fillHeight)
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: bodyContent,
                ),
              ),
            )
          else
            ...bodyContent,
        ],
      ),
    );
  }

  // ── Day Orders Table / Cards ──────────────────────────────────────────────

  void _showOrderDetail(OrderModel o) {
    showDialog(
      context: context,
      builder: (_) {
        const months = ['Jan','Feb','Mar','Apr','May','Jun',
                        'Jul','Aug','Sep','Oct','Nov','Dec'];
        String fmtTime(DateTime? dt) {
          if (dt == null) return '—';
          final h  = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
          final m  = dt.minute.toString().padLeft(2, '0');
          final ap = dt.hour >= 12 ? 'PM' : 'AM';
          return '${months[dt.month - 1]} ${dt.day}, $h:$m $ap';
        }
        Color sColor(String s) {
          if (s == 'Delivered' || s == 'Picked Up' || s == 'Completed') {
            return AppColors.accent2;
          }
          if (s == 'Cancelled') return AppColors.danger;
          if (s == 'Pending')   return AppColors.warn;
          return AppColors.accent;
        }
        final rows = <(String, String)>[
          ('Customer',  o.customerName),
          ('Time',      fmtTime(o.createdAt)),
          ('Type',      o.type),
          ('Category',  o.categoryLabel),
          ('Quantity',  '${o.quantity} gal'),
          ('Amount',    '₱${_fmt(o.amount)}'),
          ('Payment',   '${o.paymentMethod} · ${o.paymentStatus}'),
          ('Status',    o.status),
        ];
        return Dialog(
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  Expanded(child: Text(o.displayId, style: AppTextStyles.heading2)),
                  IconButton(
                    icon: Icon(Icons.close, size: 18, color: AppColors.muted),
                    onPressed: () => Navigator.pop(context),
                    style: IconButton.styleFrom(
                      minimumSize: const Size(32, 32),
                      fixedSize: const Size(32, 32),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ]),
                const SizedBox(height: 12),
                ...rows.map((kv) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SizedBox(width: 76,
                      child: Text(kv.$1, style: AppTextStyles.labelMd
                          .copyWith(color: AppColors.muted))),
                    Expanded(child: Text(kv.$2,
                        style: AppTextStyles.labelMd.copyWith(
                          fontWeight: FontWeight.w600,
                          color: kv.$1 == 'Status' ? sColor(kv.$2) : AppColors.text,
                        ))),
                  ]),
                )),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text('Close',
                        style: TextStyle(color: AppColors.muted, fontSize: 12)),
                  ),
                ),
              ]),
            ),
          ),
        );
      },
    );
  }

  Widget _dayOrdersTable(List<OrderModel> periodOrders, {bool isPhone = false}) {
    const pageSize = 10;
    final sorted = [
      ...periodOrders.where((o) => o.status != 'Cancelled'),
    ]..sort((a, b) {
        final ta = a.createdAt ?? DateTime(0);
        final tb = b.createdAt ?? DateTime(0);
        return tb.compareTo(ta);
      });

    const months = ['Jan','Feb','Mar','Apr','May','Jun',
                    'Jul','Aug','Sep','Oct','Nov','Dec'];
    final tableTitle = _atToday
        ? "Today's Orders"
        : 'Orders on ${months[_viewDay.month - 1]} ${_viewDay.day}';

    final totalPages = sorted.isEmpty ? 1 : ((sorted.length + pageSize - 1) ~/ pageSize);
    final page       = _dayOrderPage.clamp(0, totalPages - 1);
    final start      = page * pageSize;
    final end        = (start + pageSize).clamp(start, sorted.length);
    final pageOrders = sorted.sublist(start, end);

    String orderTime(OrderModel o) {
      if (o.createdAt == null) return '—';
      final h  = o.createdAt!.hour % 12 == 0 ? 12 : o.createdAt!.hour % 12;
      final m  = o.createdAt!.minute.toString().padLeft(2, '0');
      final ap = o.createdAt!.hour >= 12 ? 'PM' : 'AM';
      return '$h:$m $ap';
    }

    Color statusColor(String s) {
      if (s == 'Delivered' || s == 'Picked Up' || s == 'Completed') {
        return AppColors.accent2;
      }
      if (s == 'Cancelled') return AppColors.danger;
      if (s == 'Pending')   return AppColors.warn;
      return AppColors.accent;
    }

    Widget statusChip(String s) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: statusColor(s).withValues(alpha: 0.12),
        border: Border.all(color: statusColor(s).withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(s, style: TextStyle(fontSize: 9, color: statusColor(s),
          fontWeight: FontWeight.w600)),
    );

    Widget paginationRow = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
          onPressed: page > 0
              ? () => setState(() => _dayOrderPage = page - 1)
              : null,
          icon: const Icon(Icons.chevron_left_rounded, size: 18),
          color: AppColors.text2,
          disabledColor: AppColors.border,
          iconSize: 18,
          padding: const EdgeInsets.all(4),
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
        ),
        Text('${page + 1} / $totalPages',
            style: TextStyle(fontSize: 11, color: AppColors.text2)),
        IconButton(
          onPressed: page < totalPages - 1
              ? () => setState(() => _dayOrderPage = page + 1)
              : null,
          icon: const Icon(Icons.chevron_right_rounded, size: 18),
          color: AppColors.text2,
          disabledColor: AppColors.border,
          iconSize: 18,
          padding: const EdgeInsets.all(4),
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
        ),
      ],
    );

    if (isPhone) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: _cardDecor,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _cardHeader(tableTitle,
              badge: sorted.isNotEmpty ? _chip('${sorted.length}', AppColors.text2) : null),
          const SizedBox(height: 12),
          if (sorted.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: _insightEmpty('No orders for this day'),
            )
          else ...[
            ...pageOrders.map((o) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: InkWell(
                onTap: () => _showOrderDetail(o),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(8),
                    color: AppColors.surface2,
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(o.displayId, style: TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w600,
                          color: AppColors.text))),
                      statusChip(o.status),
                    ]),
                    const SizedBox(height: 4),
                    Text('${orderTime(o)} · ${o.customerName}',
                        style: TextStyle(fontSize: 11, color: AppColors.text2)),
                    const SizedBox(height: 2),
                    Row(children: [
                      Expanded(child: Text('${o.type} · ${o.categoryLabel} · ${o.quantity}${o.isReward ? '' : ' gal'}',
                          style: TextStyle(fontSize: 11, color: AppColors.muted))),
                      Text('₱${_fmt(o.amount)}',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
                              color: AppColors.accent2,
                              fontFeatures: const [FontFeature('tnum')])),
                    ]),
                  ]),
                ),
              ),
            )),
            if (totalPages > 1) ...[
              const SizedBox(height: 4),
              paginationRow,
            ],
          ],
        ]),
      );
    }

    // Table layout (tablet / desktop)
    const colLabels = ['Time', 'Order ID', 'Customer', 'Type', 'Category',
                       'Qty', 'Amount', 'Payment', 'Status'];
    const colFlex   = [2, 3, 4, 3, 3, 1, 3, 3, 4];

    Widget headerCell(String t) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      child: Text(t, style: TextStyle(fontSize: 10, color: AppColors.muted,
          fontWeight: FontWeight.w600, letterSpacing: 0.3)),
    );

    Widget dataCell(Widget child, {TextAlign align = TextAlign.start}) =>
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
          child: child,
        );

    Widget buildRow(OrderModel o, bool isEven) {
      return InkWell(
        onTap: () => _showOrderDetail(o),
        child: Container(
          color: isEven
              ? AppColors.surface
              : AppColors.surface2.withValues(alpha: 0.4),
          child: Row(children: [
            Expanded(flex: colFlex[0], child: dataCell(
                Text(orderTime(o), style: AppTextStyles.micro))),
            Expanded(flex: colFlex[1], child: dataCell(
                Text(o.displayId, style: AppTextStyles.micro
                    .copyWith(fontWeight: FontWeight.w600, color: AppColors.text)))),
            Expanded(flex: colFlex[2], child: dataCell(
                Text(o.customerName, style: AppTextStyles.micro,
                    overflow: TextOverflow.ellipsis))),
            Expanded(flex: colFlex[3], child: dataCell(
                Text(o.type, style: AppTextStyles.micro))),
            Expanded(flex: colFlex[4], child: dataCell(
                Text(o.categoryLabel, style: AppTextStyles.micro))),
            Expanded(flex: colFlex[5], child: dataCell(
                Text('${o.quantity}', style: AppTextStyles.micro,
                    textAlign: TextAlign.center))),
            Expanded(flex: colFlex[6], child: dataCell(
                Text('₱${_fmt(o.amount)}', style: AppTextStyles.micro.copyWith(
                    color: AppColors.accent2, fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature('tnum')])))),
            Expanded(flex: colFlex[7], child: dataCell(
                Text(o.paymentMethod, style: AppTextStyles.micro))),
            Expanded(flex: colFlex[8], child: dataCell(statusChip(o.status))),
          ]),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _cardDecor,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _cardHeader(tableTitle,
            badge: sorted.isNotEmpty ? _chip('${sorted.length}', AppColors.text2) : null),
        const SizedBox(height: 12),
        if (sorted.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: _insightEmpty('No orders for this day'),
          )
        else ...[
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface2,
              border: Border(bottom: BorderSide(color: AppColors.border)),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
            ),
            child: Row(children: List.generate(colLabels.length, (i) =>
              Expanded(flex: colFlex[i], child: headerCell(colLabels[i])))),
          ),
          ...pageOrders.asMap().entries.map((e) =>
              buildRow(e.value, e.key.isEven)),
          if (totalPages > 1)
            Container(
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: AppColors.border)),
              ),
              child: paginationRow,
            ),
        ],
      ]),
    );
  }

  Widget _breakdownCard(int walkinPct, int deliveryPct, int pickupPct,
      double sales, double collected, int transactions, double expenses,
      int expenseCount, {bool fillHeight = false}) {
    final netP = collected - expenses;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _cardDecor,
      child: Column(
        mainAxisSize: fillHeight ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment:
            fillHeight ? MainAxisAlignment.spaceBetween : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cardHeader('Sales Breakdown'),
          const SizedBox(height: 12),
          // Stacked bar: Delivery (accent2) left | Walk-in (accent) right
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              height: 12,
              child: Row(children: [
                if (deliveryPct > 0)
                  Flexible(
                      flex: deliveryPct,
                      child: Container(color: AppColors.accent2)),
                if (walkinPct > 0)
                  Flexible(
                      flex: walkinPct,
                      child: Container(color: AppColors.accent)),
                if (pickupPct > 0)
                  Flexible(
                      flex: pickupPct,
                      child: Container(color: AppColors.warn)),
                if (deliveryPct == 0 && walkinPct == 0 && pickupPct == 0)
                  Expanded(child: Container(color: AppColors.border)),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 16, runSpacing: 6, children: [
            _legend('Delivery', '$deliveryPct%', AppColors.accent2),
            _legend('Walk-in', '$walkinPct%', AppColors.accent),
            _legend('Pickup', '$pickupPct%', AppColors.warn),
          ]),
          const SizedBox(height: 10),
          Divider(color: AppColors.border, height: 1),
          const SizedBox(height: 8),
          _profitRow('Sales',
              sales > 0 ? '₱${_fmt(sales)}' : '—', AppColors.text),
          _profitRow('Collected',
              collected > 0 ? '₱${_fmt(collected)}' : '—', AppColors.text),
          _profitRow(
              'Expenses ($expenseCount docs)',
              expenses > 0 ? '−₱${_fmt(expenses)}' : '₱0.00',
              expenses > 0 ? AppColors.danger : AppColors.text2),
          _profitRow(
              'Net',
              (collected > 0 || expenses > 0)
                  ? (netP >= 0
                      ? '₱${_fmt(netP)}'
                      : '−₱${_fmt(netP.abs())}')
                  : '—',
              netP >= 0 ? AppColors.accent : AppColors.danger),
          _profitRow('Orders', '$transactions', AppColors.text),
          const SizedBox(height: 6),
          _chartCaption('What this shows: selected-period order-type share and '
              'finances. Sales are order value; Collected is payment movement; '
              'Net is Collected minus Expenses. Expenses are not filtered by '
              'the test-order toggle. Calculated for $_dateRangeCaption.'),
        ],
      ),
    );
  }

  Widget _legend(String label, String pct, Color color) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
            width: 10,
            height: 10,
            decoration:
                BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Text(label,
            style:
                AppTextStyles.labelMd.copyWith(color: AppColors.text2)),
        const SizedBox(width: 4),
        Text(pct,
            style: AppTextStyles.labelMd.copyWith(
                color: color, fontWeight: FontWeight.w700)),
      ]);

  Widget _profitRow(String label, String value, Color valueColor) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child:
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(label, style: AppTextStyles.labelMd),
          Text(value,
              style: AppTextStyles.labelMd.copyWith(
                  color: valueColor,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature('tnum')])),
        ]),
      );

  Widget _kpi(String label, String value, Color color, String sub) =>
      Container(
        padding: const EdgeInsets.all(12),
        decoration: _cardDecor,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            NoMidWordText(label, style: AppTextStyles.labelMd),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(value, maxLines: 1,
                  style: AppTextStyles.kpiValue.copyWith(color: color)),
            ),
            const SizedBox(height: 2),
            Text(sub, style: AppTextStyles.labelMd),
          ],
        ),
      );

  // ── CSV export (unchanged) ─────────────────────────────────────────────────

  void _exportCsv({
    required List<OrderModel> periodOrders,
    required List<double> monthly,
    required LedgerTotals totals,
    required AnalyticsMetrics metrics,
    required String periodLabel,
    required List<Map<String, dynamic>> periodExpenseDocs,
    required String filename,
  }) {
    final now = DateTime.now();
    const months = [
      'January','February','March','April','May','June',
      'July','August','September','October','November','December',
    ];
    final buf = StringBuffer();

    buf.writeln(csvSection('Orders ($periodLabel)'));
    buf.writeln(
        'Order ID,Date,Customer,Type,Category,Payment Method,'
        'Payment Status,Order Status,Qty,Amount (PHP)');
    for (final o in periodOrders) {
      buf.writeln([
        csvCell(o.displayId), csvDate(o.createdAt),
        csvCell(o.customerName),
        csvCell(o.type), csvCell(o.categoryLabel),
        csvCell(o.paymentMethod), csvCell(o.paymentStatus),
        csvCell(o.status), '${o.quantity}',
        o.amount.toStringAsFixed(2),
      ].join(','));
    }
    buf.writeln();

    buf.writeln(csvSection('Expenses ($periodLabel)'));
    buf.writeln('Date,Category,Description,Amount (PHP)');
    for (final d in periodExpenseDocs) {
      final expense = ExpenseModel.fromMap('', d);
      buf.writeln([
        csvDate(expense.date),
        csvCell(expense.category),
        csvCell(expense.description),
        expense.amount.toStringAsFixed(2),
      ].join(','));
    }
    buf.writeln();

    buf.writeln(csvSection('Monthly Sales (${now.year})'));
    buf.writeln('Month,Sales (PHP)');
    for (int i = 0; i < 12; i++) {
      buf.writeln('${months[i]},${monthly[i].toStringAsFixed(2)}');
    }
    buf.writeln();

    buf.writeln(csvSection('Profit Summary ($periodLabel)'));
    buf.writeln(
        'Sales (PHP),Collected (PHP),Unpaid (PHP),Expenses (PHP),'
        'Net = Collected - Expenses (PHP),Orders,Gallons Sold');
    buf.writeln(
        '${totals.sales.toStringAsFixed(2)},'
        '${totals.collected.toStringAsFixed(2)},'
        '${totals.unpaid.toStringAsFixed(2)},'
        '${totals.expenses.toStringAsFixed(2)},'
        '${totals.net.toStringAsFixed(2)},'
        '${totals.orderCount},${totals.gallonsSold}');
    buf.writeln(totals.historyLabel);
    buf.writeln();

    buf.writeln(csvSection('Analytics definitions ($periodLabel)'));
    buf.writeln('Metric,Value,Definition');
    buf.writeln([
      csvCell('Median delivery time'),
      csvCell(metrics.medianDeliveryMinutes == null
          ? 'Insufficient data'
          : formatMinutes(metrics.medianDeliveryMinutes!)),
      csvCell('Non-historical Delivery orders with createdAt and Delivered '
          'status-history timestamps; n=${metrics.deliverySampleSize}, '
          '${metrics.deliveryOmittedCount} omitted, '
          '${metrics.deliveryExtremeCount} over 24 hours retained.'),
    ].join(','));
    buf.writeln([
      csvCell('Gallons per identified customer'),
      metrics.identifiedCustomerCount == 0
          ? csvCell('Insufficient data')
          : metrics.gallonsPerIdentifiedCustomer.toStringAsFixed(2),
      csvCell('Eligible gallons for identified customer IDs divided by '
          '${metrics.identifiedCustomerCount} distinct identified customers; '
          'unidentified walk-ins excluded.'),
    ].join(','));
    buf.writeln([
      csvCell('Order collection rate'),
      metrics.orderCollectionRate == null
          ? csvCell('Insufficient data')
          : '${metrics.orderCollectionRate!.toStringAsFixed(2)}%',
      csvCell('Net eligible payments as of now for orders created in the '
          'selected period divided by their eligible charges; '
          '${metrics.collectionInconsistentCount} inconsistent records omitted.'),
    ].join(','));

    final csv = '\u{FEFF}${buf.toString()}';
    final blob = web.Blob(
      [csv.toJS].toJS,
      web.BlobPropertyBag(type: 'text/csv;charset=utf-8'),
    );
    final url = web.URL.createObjectURL(blob);
    web.HTMLAnchorElement()
      ..href = url
      ..setAttribute('download', filename)
      ..click();
    web.URL.revokeObjectURL(url);
  }


  String _csvPad(int n) => n.toString().padLeft(2, '0');

  // ── Number formatting ──────────────────────────────────────────────────────

  String _fmt(double v) {
    final s   = v.toStringAsFixed(0);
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

  // ── Insight cards ──────────────────────────────────────────────────────────

  Widget _insightEmpty(String msg) => Center(
        child: Text(msg,
            textAlign: TextAlign.center,
            style: AppTextStyles.labelMd),
      );

  Widget _miniLegend(String label, Color color) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
                color: color, borderRadius: BorderRadius.circular(2))),
        const SizedBox(width: 4),
        Text(label,
            style: TextStyle(fontSize: 10, color: AppColors.text2)),
      ]);

  // Card 1 — Forecast vs Actual (fl_chart version)
  Widget _forecastVsActualCard(List<OrderModel> allOrders) {
    final revenueMap = filterSparseMonths(
        _buildRevenueMap(allOrders), _buildOrderCountMap(allOrders));
    final now = DateTime.now();
    final forecastResult = ForecastEngine.forecast(revenueMap, now: now);
    final qualifyingMonths =
        collectPriorMonths(revenueMap, now.year, now.month).length;
    final btPoints = ForecastEngine.backtestPoints(revenueMap, now: now);

    final fcValues  = btPoints.map((p) => p.forecast).toList();
    final actValues = btPoints.map((p) => p.actual).toList();
    final moLabels  = btPoints.map((p) => p.label).toList();

    String? accLabel;
    Color accColor = AppColors.accent2;
    if (fcValues.isNotEmpty) {
      double mapeSum = 0;
      int cnt = 0;
      for (int i = 0; i < fcValues.length; i++) {
        if (actValues[i] > 0) {
          mapeSum +=
              (actValues[i] - fcValues[i]).abs() / actValues[i] * 100;
          cnt++;
        }
      }
      if (cnt > 0) {
        final acc = (100 - mapeSum / cnt).clamp(0.0, 100.0);
        accLabel  = '${acc.toStringAsFixed(0)}% backtest · n=$cnt';
        accColor  = acc >= 70 ? AppColors.accent2 : AppColors.warn;
      }
    }

    final allVals = [...fcValues, ...actValues];
    final safeMax = allVals.isEmpty ? 100.0 : max(allVals.reduce(max), 1.0);
    final yMax    = _computeYMax(safeMax);
    final interval = _yInterval(yMax);

    Widget chartContent = fcValues.isEmpty
        ? _insightEmpty(
            'Not enough historical months\nfor comparison yet')
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: BarChart(BarChartData(
                  maxY: yMax,
                  barGroups: List.generate(fcValues.length, (i) {
                    return BarChartGroupData(
                      x: i,
                      barsSpace: 3,
                      barRods: [
                        BarChartRodData(
                          toY: fcValues[i],
                          color:
                              AppColors.accent.withValues(alpha: 0.35),
                          width: 10,
                          borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(3)),
                        ),
                        BarChartRodData(
                          toY: actValues[i],
                          color: AppColors.accent2,
                          width: 10,
                          borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(3)),
                        ),
                      ],
                    );
                  }),
                  titlesData: FlTitlesData(
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 56,
                        interval: interval,
                        getTitlesWidget: (val, meta) {
                          if (val == 0) return const SizedBox.shrink();
                          return Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: Text('₱${_shortFmt(val)}',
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
                        reservedSize: 20,
                        getTitlesWidget: (val, meta) {
                          final i = val.toInt();
                          if (i < 0 || i >= moLabels.length) {
                            return const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(moLabels[i],
                                style: AppTextStyles.micro),
                          );
                        },
                      ),
                    ),
                    rightTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    topTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                  ),
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: interval,
                    getDrawingHorizontalLine: (_) => FlLine(
                        color: AppColors.border, strokeWidth: 0.5),
                  ),
                  borderData: FlBorderData(show: false),
                  barTouchData: BarTouchData(
                    touchTooltipData: BarTouchTooltipData(
                      getTooltipColor: (_) => AppColors.surface2,
                      getTooltipItem: (group, _, rod, rodIndex) =>
                          BarTooltipItem(
                        '${rodIndex == 0 ? 'Forecast' : 'Actual'}: ₱${_fmt(rod.toY)}',
                        TextStyle(
                            color: AppColors.text,
                            fontSize: 11,
                            fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                )),
              ),
              const SizedBox(height: 8),
              Row(children: [
                _miniLegend(
                    'Forecast', AppColors.accent.withValues(alpha: 0.35)),
                const SizedBox(width: 12),
                _miniLegend('Actual', AppColors.accent2),
              ]),
            ],
          );

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: _cardDecor,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cardHeader('Forecast vs Actual',
              badge: accLabel != null
                  ? _chip(accLabel, accColor)
                  : null),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(8),
            ),
            child: forecastResult.hasData
                ? Column(crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Next-month WMA estimate',
                          style: AppTextStyles.labelMd),
                      const SizedBox(height: 3),
                      Text('₱${_fmt(forecastResult.value)}',
                          style: AppTextStyles.heading2),
                      const SizedBox(height: 2),
                      Text(
                        'Historical error range: ₱${_fmt(forecastResult.rangeLow)}'
                        '–₱${_fmt(forecastResult.rangeHigh)} · '
                        '$qualifyingMonths qualifying input month${qualifyingMonths == 1 ? '' : 's'} · '
                        '${forecastResult.backtestMonths} backtest sample${forecastResult.backtestMonths == 1 ? '' : 's'}',
                        style: AppTextStyles.micro,
                      ),
                    ])
                : Text(
                    'No future estimate yet · $qualifyingMonths qualifying '
                    'input month${qualifyingMonths == 1 ? '' : 's'} available',
                    style: AppTextStyles.bodySmall,
                  ),
          ),
          const SizedBox(height: 16),
          SizedBox(height: _insightChartH, child: chartContent),
          const SizedBox(height: 6),
          _chartCaption('What this shows: WMA backtests against actual monthly '
              'sales. Accuracy is 100% minus MAPE across ${btPoints.length} '
              'qualifying completed months; it does not guarantee future results.'),
        ],
      ),
    );
  }

  // Card 2 — Busiest Days (fl_chart)
  Widget _busiestDaysCard(List<OrderModel> periodOrders) {
    const dayLabels = ['Mon','Tue','Wed','Thu','Fri','Sat','Sun'];
    final revByDow  = List<double>.filled(7, 0);

    for (final o in periodOrders) {
      if (o.createdAt == null) continue;
      if (!LedgerCalc.isSale(o)) continue;
      final dow = (o.createdAt!.weekday - 1) % 7;
      revByDow[dow] += o.amount;
    }

    final maxRev  = revByDow.reduce(max);
    final topIdx  = maxRev > 0 ? revByDow.indexOf(maxRev) : -1;
    final safeMax = maxRev == 0 ? 1.0 : maxRev;
    final hasData = maxRev > 0;
    final yMax    = _computeYMax(safeMax);
    final interval = _yInterval(yMax);

    Widget chartContent = hasData
        ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: BarChart(BarChartData(
                maxY: yMax,
                barGroups: List.generate(7, (i) {
                  final isTop = i == topIdx;
                  return BarChartGroupData(
                    x: i,
                    barRods: [
                      BarChartRodData(
                        toY: revByDow[i] <= 0 ? 0.5 : revByDow[i],
                        color: isTop
                            ? AppColors.accent
                            : AppColors.accent.withValues(alpha: 0.40),
                        width: 22,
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
                      reservedSize: 56,
                      interval: interval,
                      getTitlesWidget: (val, meta) {
                        if (val == 0) return const SizedBox.shrink();
                        return Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Text('₱${_shortFmt(val)}',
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
                      reservedSize: 20,
                      getTitlesWidget: (val, meta) {
                        final i = val.toInt();
                        if (i < 0 || i >= 7) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(dayLabels[i],
                              style: AppTextStyles.micro.copyWith(
                                  color: i == topIdx
                                      ? AppColors.accent
                                      : AppColors.muted,
                                  fontWeight: i == topIdx
                                      ? FontWeight.bold
                                      : FontWeight.normal)),
                        );
                      },
                    ),
                  ),
                  rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false)),
                  topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false)),
                ),
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  horizontalInterval: interval,
                  getDrawingHorizontalLine: (_) => FlLine(
                      color: AppColors.border, strokeWidth: 0.5),
                ),
                borderData: FlBorderData(show: false),
                barTouchData: BarTouchData(
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipColor: (_) => AppColors.surface2,
                    getTooltipItem: (group, _, rod, rodIdx) =>
                        BarTooltipItem(
                      '${dayLabels[group.x]}: ₱${_fmt(rod.toY)}',
                      TextStyle(
                          color: AppColors.text,
                          fontSize: 11,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              )),
            ),
            const SizedBox(height: 6),
            Text('Sales by day of week (non-cancelled)',
                style: AppTextStyles.micro),
          ])
        : _insightEmpty('No paid orders in this period');

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: _cardDecor,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cardHeader('Busiest Days',
              badge:
                  topIdx >= 0 ? _chip('↑ ${dayLabels[topIdx]}', AppColors.accent2) : null),
          const SizedBox(height: 16),
          SizedBox(height: _insightChartH, child: chartContent),
          const SizedBox(height: 6),
          _chartCaption('What this shows: sales by weekday. Calculated from '
              'non-cancelled orders created in $_dateRangeCaption.'),
        ],
      ),
    );
  }

  // Card 3 — Order Mix (unchanged data, minor style update)
  Widget _orderMixCard(List<OrderModel> periodOrders) {
    final active = periodOrders.where(LedgerCalc.isSale).toList();

    final refillSales = active
        .where((o) => o.orderCategory == 'Refill')
        .fold(0.0, (total, order) => total + order.amount);
    final newGallonSales = active
        .where((o) => o.orderCategory == 'New Gallon')
        .fold(0.0, (total, order) => total + order.amount);
    final productTotal = refillSales + newGallonSales;

    final cashSales = active
        .where((o) => o.paymentMethod == 'Cash' || o.paymentMethod == 'COD')
        .fold(0.0, (total, order) => total + order.amount);
    final gcashSales = active
        .where((o) => o.paymentMethod == 'GCash')
        .fold(0.0, (total, order) => total + order.amount);
    final payTotal = cashSales + gcashSales;

    final hasData = productTotal > 0 || payTotal > 0;

    Widget content = hasData
        ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
              Text('PRODUCT TYPE', style: AppTextStyles.labelMd),
              const SizedBox(height: 8),
              if (productTotal > 0) ...[
                _mixBar('Refill', refillSales, productTotal,
                    AppColors.accent),
                const SizedBox(height: 6),
                _mixBar('New Gallon', newGallonSales, productTotal,
                    AppColors.accent2),
              ] else
                Text('No orders',
                    style: TextStyle(fontSize: 12, color: AppColors.muted)),
              const SizedBox(height: 14),
              Text('PAYMENT METHOD', style: AppTextStyles.labelMd),
              const SizedBox(height: 8),
              if (payTotal > 0) ...[
                _mixBar('Cash', cashSales, payTotal, AppColors.accent),
                const SizedBox(height: 6),
                _mixBar('GCash', gcashSales, payTotal, AppColors.accent2),
              ] else
                Text('No orders',
                    style: TextStyle(fontSize: 12, color: AppColors.muted)),
            ])
        : SizedBox(height: 120, child: _insightEmpty('No orders in this period'));

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: _cardDecor,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cardHeader('Product Sales Breakdown'),
          const SizedBox(height: 16),
          content,
          const SizedBox(height: 8),
          _chartCaption(AnalyticsExplanations.product(
              refillSales, newGallonSales)),
        ],
      ),
    );
  }

  Widget _mixBar(String label, double amount, double total, Color color) {
    final pct    = total > 0 ? amount / total : 0.0;
    final pctStr = '${(pct * 100).round()}%';
    return Row(children: [
      SizedBox(
        width: 72,
        child: Text(label,
            style: TextStyle(fontSize: 12, color: AppColors.text2)),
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
        width: 64,
        child: Text('₱${_fmt(amount)}',
            textAlign: TextAlign.right,
            style: TextStyle(fontSize: 11, color: AppColors.muted)),
      ),
      SizedBox(
        width: 34,
        child: Text(pctStr,
            textAlign: TextAlign.right,
            style: TextStyle(
                fontSize: 11,
                color: color,
                fontWeight: FontWeight.w600)),
      ),
    ]);
  }

  // ── Customer Feedback card ───────────────────────────────────────────────

  Widget _feedbackCard(List<OrderModel> allOrders) {
    const pageSize = 10;
    final withFeedback = allOrders
        .where((o) => o.feedback != null)
        .toList()
      ..sort((a, b) {
        final aTs = a.feedback!['createdAt'] as Timestamp?;
        final bTs = b.feedback!['createdAt'] as Timestamp?;
        if (aTs == null) return 1;
        if (bTs == null) return -1;
        return bTs.compareTo(aTs);
      });

    final count     = withFeedback.length;
    final avg       = count == 0
        ? 0.0
        : withFeedback.fold<int>(
              0, (s, o) => s + ((o.feedback!['rating'] as num?)?.toInt() ?? 0))
            / count;

    final totalPages = count == 0 ? 1 : ((count + pageSize - 1) ~/ pageSize);
    final page       = _feedbackPage.clamp(0, totalPages - 1);
    final start      = page * pageSize;
    final end        = (start + pageSize).clamp(start, count);
    final pageItems  = withFeedback.sublist(start, end);

    Widget starRow(int rating) => Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(5, (i) => Icon(
        i < rating ? Icons.star_rounded : Icons.star_outline_rounded,
        size: 12,
        color: i < rating ? AppColors.accent : AppColors.border,
      )),
    );

    String fmtDate(dynamic ts) {
      if (ts is! Timestamp) return '—';
      final dt = ts.toDate();
      const mo = ['Jan','Feb','Mar','Apr','May','Jun',
                   'Jul','Aug','Sep','Oct','Nov','Dec'];
      return '${mo[dt.month - 1]} ${dt.day}, ${dt.year}';
    }

    return Container(
      decoration: _cardDecor,
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _cardHeader('Customer Feedback'),
        const SizedBox(height: 14),
        if (count == 0)
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text('No feedback yet.',
                  style: TextStyle(fontSize: 13, color: AppColors.muted)),
            ),
          )
        else ...[
          // Summary row
          Row(children: [
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(avg.toStringAsFixed(1),
                  style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800,
                      color: AppColors.accent)),
              Row(children: List.generate(5, (i) => Icon(
                i < avg.round() ? Icons.star_rounded : Icons.star_outline_rounded,
                size: 16,
                color: i < avg.round() ? AppColors.accent : AppColors.border,
              ))),
            ]),
            const SizedBox(width: 16),
            Text('$count ${count == 1 ? 'rating' : 'ratings'}',
                style: TextStyle(fontSize: 12, color: AppColors.muted)),
          ]),
          const SizedBox(height: 14),
          Divider(color: AppColors.border, height: 1),
          const SizedBox(height: 10),
          // Comment list
          ...pageItems.map((o) {
            final fb      = o.feedback!;
            final rating  = (fb['rating']  as num?)?.toInt() ?? 0;
            final comment = fb['comment']  as String? ?? '';
            final ts      = fb['createdAt'];
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Container(
                  width: 32, height: 32,
                  decoration: BoxDecoration(
                    color: AppColors.accent.withValues(alpha: 0.08),
                    shape: BoxShape.circle,
                    border: Border.all(
                        color: AppColors.accent.withValues(alpha: 0.3)),
                  ),
                  child: Center(
                    child: Text(
                      o.customerName.isNotEmpty
                          ? o.customerName[0].toUpperCase()
                          : '?',
                      style: TextStyle(fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: AppColors.accent),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Row(children: [
                    Expanded(child: Text(o.customerName,
                        style: TextStyle(fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.text),
                        overflow: TextOverflow.ellipsis)),
                    const SizedBox(width: 6),
                    starRow(rating),
                    const SizedBox(width: 6),
                    Text(fmtDate(ts),
                        style: TextStyle(fontSize: 10, color: AppColors.muted)),
                  ]),
                  if (comment.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(comment,
                        style: TextStyle(fontSize: 12, color: AppColors.text2),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis),
                  ],
                ])),
              ]),
            );
          }),
          // Pagination
          if (totalPages > 1) ...[
            const SizedBox(height: 4),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton(
                onPressed: page > 0
                    ? () => setState(() => _feedbackPage = page - 1)
                    : null,
                icon: const Icon(Icons.chevron_left_rounded, size: 18),
                style: IconButton.styleFrom(
                  minimumSize: const Size(32, 32),
                  fixedSize: const Size(32, 32),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
              const SizedBox(width: 8),
              Text('${page + 1} / $totalPages',
                  style: TextStyle(fontSize: 12, color: AppColors.text2)),
              const SizedBox(width: 8),
              IconButton(
                onPressed: page < totalPages - 1
                    ? () => setState(() => _feedbackPage = page + 1)
                    : null,
                icon: const Icon(Icons.chevron_right_rounded, size: 18),
                style: IconButton.styleFrom(
                  minimumSize: const Size(32, 32),
                  fixedSize: const Size(32, 32),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ]),
          ],
        ],
      ]),
    );
  }

}

// ── Nav arrow button ──────────────────────────────────────────────────────────

class _NavArrow extends StatelessWidget {
  const _NavArrow(
      {required this.icon, required this.disabled, this.onTap});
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
          width: 44,
          height: 44,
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
