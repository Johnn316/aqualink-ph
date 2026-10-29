import 'dart:async';
import 'package:flutter_application_1/core/widgets/archive_dialog.dart';
import 'package:flutter_application_1/core/paging/paged_query.dart';
import 'package:flutter_application_1/core/widgets/list_toolbar.dart';
import 'package:flutter_application_1/core/widgets/min_height_scroll.dart';
import 'package:flutter_application_1/core/widgets/page_nav.dart';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/services/session_service.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';
import 'package:flutter_application_1/features/orders/screens/orders_screen.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/core/services/ledger_calc.dart';
import 'package:flutter_application_1/core/utils/ph_phone.dart';
import 'package:flutter_application_1/core/widgets/phone_field.dart';

class LogbookScreen extends StatefulWidget {
  const LogbookScreen({super.key});
  @override
  State<LogbookScreen> createState() => _LogbookScreenState();
}

class _LogbookScreenState extends State<LogbookScreen> {
  // ── Form state ────────────────────────────────────────────────────────────
  DateTime _date           = DateTime.now().subtract(const Duration(days: 1));
  final _customerCtrl      = TextEditingController();
  final _contactCtrl       = TextEditingController();
  final _addressCtrl       = TextEditingController();
  final _qtyCtrl           = TextEditingController();
  final _amtCtrl           = TextEditingController();
  final _notesCtrl         = TextEditingController();
  String  _orderType       = 'Walk-in';
  String  _category        = 'New Gallon';
  String  _paymentMethod   = 'Cash';
  String  _paymentStatus   = 'Paid';
  bool    _saving          = false;
  String? _error;
  bool    _warnCurrentMonth = false;
  OrderModel? _editTarget; // non-null when editing an existing manual record

  // ── Month navigation ──────────────────────────────────────────────────────
  DateTime  _logbookMonth     = DateTime.now();
  bool      _monthInitialized = false;
  DateTime? _earliestMonth;
  late Stream<QuerySnapshot> _logbookStream;
  // Orders PAID this month (any creation date) — "Collected" counts money on
  // the day it was received (LedgerCalc), so collected-later orders from an
  // earlier month must be included.
  StreamSubscription<QuerySnapshot>? _paidSub;
  List<OrderModel> _paidInMonth = [];

  // ── View filters & day-group state ────────────────────────────────────────
  // Toolbar (search · sort · source · payment · type) over the month; the
  // month itself is the date filter. 10 records per page, grouped by day.
  String _search        = '';
  String _sort          = 'newest';   // newest | oldest | amount
  String _sourceFilter  = '';         // '' | System | Manual
  String _paymentFilter = '';         // '' | Cash | GCash | Unpaid
  String _typeFilter    = '';         // '' | Delivery | Pick-up | Walk-in | Reward
  final _pager = LocalPager<OrderModel>(pageSize: 10);
  final Set<String> _collapsedDays = {};
  Object _filterKey = '';
  Map<String, List<OrderModel>> _fullDayMap = {};

  final ScrollController _pageScrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    _pager.addListener(_onPage);
    themeNotifier.addListener(_onTheme);
    _setMonthStreams(_logbookMonth);
    _initDefaultMonth();
    _initEarliestMonth();
  }

  void _setMonthStreams(DateTime month) {
    _logbookStream = FirestoreService.streamLogbookOrdersByMonth(month);
    final (start, end) = LedgerCalc.monthRange(month);
    _paidSub?.cancel();
    _paidSub = FirestoreService.orders
        .where('paidAt', isGreaterThanOrEqualTo: Timestamp.fromDate(start))
        .where('paidAt', isLessThan: Timestamp.fromDate(end))
        .snapshots()
        .listen((snap) {
      if (!mounted) return;
      setState(() => _paidInMonth = snap.docs
          .map((d) => OrderModel.fromMap(d.id, d.data() as Map<String, dynamic>))
          .toList());
    }, onError: (_) {});
  }

  Future<void> _initDefaultMonth() async {
    try {
      final snap = await FirestoreService.orders
          .orderBy('createdAt', descending: true)
          .limit(20)
          .get();

      if (snap.docs.isEmpty || !mounted) return;

      final Map<String, List<Timestamp>> byMonth = {};
      for (final doc in snap.docs) {
        final data = doc.data() as Map<String, dynamic>;
        final ts   = data['createdAt'] as Timestamp?;
        if (ts == null) continue;
        final d   = ts.toDate();
        final key = '${d.year}-${d.month.toString().padLeft(2, '0')}';
        (byMonth[key] ??= []).add(ts);
      }
      for (final entry in byMonth.entries) {
        if (entry.value.length >= 5) {
          final d        = entry.value.first.toDate();
          final newMonth = DateTime(d.year, d.month);
          setState(() {
            _logbookMonth  = newMonth;
            _setMonthStreams(newMonth);
          });
          return;
        }
      }
      final ts       = (snap.docs.first.data() as Map<String, dynamic>)['createdAt'] as Timestamp;
      final d        = ts.toDate();
      final newMonth = DateTime(d.year, d.month);
      setState(() {
        _logbookMonth  = newMonth;
        _setMonthStreams(newMonth);
      });
    } catch (_) {}
    finally {
      if (mounted) setState(() => _monthInitialized = true);
    }
  }

  Future<void> _initEarliestMonth() async {
    try {
      final snap = await FirestoreService.orders
          .orderBy('createdAt', descending: false)
          .limit(1)
          .get();
      if (snap.docs.isEmpty || !mounted) return;
      final data = snap.docs.first.data() as Map<String, dynamic>;
      final ts   = data['createdAt'] as Timestamp;
      final d    = ts.toDate();
      setState(() => _earliestMonth = DateTime(d.year, d.month));
    } catch (_) {}
  }

  bool get _atOldestMonth {
    if (_earliestMonth == null) return false;
    return _logbookMonth.year  == _earliestMonth!.year &&
           _logbookMonth.month == _earliestMonth!.month;
  }

  bool get _atCurrentMonth {
    final now = DateTime.now();
    return _logbookMonth.year == now.year && _logbookMonth.month == now.month;
  }

  void _scrollToTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_pageScrollCtrl.hasClients) {
        _pageScrollCtrl.animateTo(0,
            duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      }
    });
  }

  void _prevMonth() {
    if (_atOldestMonth) return;
    final m = DateTime(_logbookMonth.year, _logbookMonth.month - 1);
    setState(() {
      _logbookMonth = m;
      _setMonthStreams(m);
      _collapsedDays.clear();
      _pager.page = 0;
    });
    _scrollToTop();
  }

  void _nextMonth() {
    final now = DateTime.now();
    final m   = DateTime(_logbookMonth.year, _logbookMonth.month + 1);
    if (m.year > now.year || (m.year == now.year && m.month > now.month)) return;
    setState(() {
      _logbookMonth = m;
      _setMonthStreams(m);
      _collapsedDays.clear();
      _pager.page = 0;
    });
    _scrollToTop();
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
                Text('Jump to Month',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
                IconButton(
                  icon: Icon(Icons.close, size: 16, color: AppColors.muted),
                  onPressed: () => Navigator.pop(ctx),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(28, 28), fixedSize: const Size(28, 28),
                    padding: EdgeInsets.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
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
                  Wrap(spacing: 6, runSpacing: 6,
                      children: List.generate(mEnd - mStart + 1, (mi) {
                    final m   = mStart + mi;
                    final sel = _logbookMonth.year == year && _logbookMonth.month == m;
                    return GestureDetector(
                      onTap: () {
                        final newMonth = DateTime(year, m);
                        Navigator.pop(ctx);
                        setState(() {
                          _logbookMonth  = newMonth;
                          _setMonthStreams(newMonth);
                          _collapsedDays.clear();
                          _pager.page = 0;
                        });
                        _scrollToTop();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: sel ? AppColors.accent2 : AppColors.surface2,
                          border: Border.all(color: sel ? AppColors.accent2 : AppColors.border),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(abbr[m - 1], style: TextStyle(
                            fontSize: 12,
                            color: sel ? AppColors.onAccent2 : AppColors.text2,
                            fontWeight: sel ? FontWeight.w600 : FontWeight.normal)),
                      ),
                    );
                  })),
                  const SizedBox(height: 10),
                ]);
              }),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text('Cancel', style: TextStyle(color: AppColors.muted, fontSize: 12)),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _pager.removeListener(_onPage);
    _pager.dispose();
    themeNotifier.removeListener(_onTheme);
    _paidSub?.cancel();
    _pageScrollCtrl.dispose();
    _customerCtrl.dispose();
    _contactCtrl.dispose();
    _addressCtrl.dispose();
    _qtyCtrl.dispose();
    _amtCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  void _onTheme() => setState(() {});
  void _onPage() {
    if (mounted) setState(() {});
  }

  void _checkMonthWarning(DateTime d) {
    final now = DateTime.now();
    _warnCurrentMonth = d.year == now.year && d.month == now.month;
  }

  Future<void> _pickDate(
      BuildContext ctx, void Function(VoidCallback) set) async {
    final now    = DateTime.now();
    final picked = await showDatePicker(
      context: ctx,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: now,
    );
    if (picked != null && mounted) {
      set(() { _date = picked; _checkMonthWarning(picked); });
    }
  }

  void _editOrder(OrderModel o) {
    _customerCtrl.text = o.customerName;
    _contactCtrl.text  = phPhoneSuffixFormatted(o.customerContact);
    _addressCtrl.text  = o.address;
    _qtyCtrl.text      = '${o.quantity}';
    _amtCtrl.text      = o.amount.toStringAsFixed(2);
    _notesCtrl.text    = o.notes ?? '';
    setState(() {
      _date             = o.createdAt ?? DateTime.now();
      _orderType        = o.type;
      _category         = o.orderCategory;
      _paymentMethod    = o.paymentMethod;
      _paymentStatus    = o.paymentStatus;
      _editTarget       = o;
      _warnCurrentMonth = false;
    });
    _showAddRecordSheet(context);
  }

  void _cancelEdit() {
    _customerCtrl.clear();
    _contactCtrl.clear();
    _addressCtrl.clear();
    _qtyCtrl.clear();
    _amtCtrl.clear();
    _notesCtrl.clear();
    setState(() {
      _editTarget       = null;
      _orderType        = 'Walk-in';
      _category         = 'New Gallon';
      _paymentMethod    = 'Cash';
      _paymentStatus    = 'Paid';
      _date             = DateTime.now().subtract(const Duration(days: 1));
      _warnCurrentMonth = false;
    });
    if (Navigator.canPop(context)) Navigator.pop(context);
  }

  Future<void> _deleteManualOrder(BuildContext ctx, OrderModel o) async {
    await showArchiveDialog(ctx, type: 'logbook', id: o.id!, noun: 'logbook record',
        label: '${o.customerName} · ${_fmtDate(o.createdAt ?? DateTime.now())} · ₱${o.amount.toStringAsFixed(0)}');
  }

  Future<void> _submit() async {
    setState(() => _error = null);

    final customerName = _customerCtrl.text.trim();
    if (customerName.isEmpty) {
      setState(() => _error = 'Customer name is required.');
      return;
    }
    final qty = int.tryParse(_qtyCtrl.text.trim()) ?? 0;
    if (qty <= 0 || qty > 99) {
      setState(() => _error = 'Enter a quantity from 1 to 99.');
      return;
    }
    final amount = double.tryParse(_amtCtrl.text.trim()) ?? 0;
    if (amount <= 0 || amount > 100000) {
      setState(() => _error = 'Enter an amount from ₱0.01 to ₱100,000.');
      return;
    }
    final phoneError = validatePHPhone(_contactCtrl.text);
    if (phoneError != null) {
      setState(() => _error = phoneError);
      return;
    }

    setState(() => _saving = true);
    try {
      final data = {
        'customerName':    customerName,
        'customerContact': normalizePHPhone(_contactCtrl.text),
        'address':         _addressCtrl.text.trim(),
        'quantity':        qty,
        'amount':          amount,
        'orderCategory':   _category,
        'type':            _orderType,
        'paymentMethod':   _paymentMethod,
        'paymentStatus':   _paymentStatus,
        'status':          'Delivered',
        'notes':           _notesCtrl.text.trim(),
        'createdAt':       Timestamp.fromDate(
            DateTime(_date.year, _date.month, _date.day, 12, 0)),
      };

      if (_editTarget != null) {
        await FirestoreService.orders.doc(_editTarget!.id).update(SessionService.stamp(data));
      } else {
        await FirestoreService.addHistoricalOrder({
          ...data,
          'customerId': '',
        });
      }

      if (mounted) {
        _customerCtrl.clear();
        _contactCtrl.clear();
        _addressCtrl.clear();
        _qtyCtrl.clear();
        _amtCtrl.clear();
        _notesCtrl.clear();
        setState(() {
          _editTarget       = null;
          _orderType        = 'Walk-in';
          _category         = 'New Gallon';
          _paymentMethod    = 'Cash';
          _paymentStatus    = 'Paid';
          _date             = DateTime.now().subtract(const Duration(days: 1));
          _warnCurrentMonth = false;
          _saving           = false;
        });
        if (Navigator.canPop(context)) Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(_editTarget == null
              ? 'Record updated in ledger'
              : 'Record added to ledger'),
          backgroundColor: AppColors.accent2,
        ));
      }
    } catch (e) {
      if (mounted) setState(() { _error = 'Failed to save: ${friendlyError(e)}'; _saving = false; });
    }
  }

  // ── Bottom sheet (phone / narrow) ─────────────────────────────────────────

  void _showAddRecordSheet(BuildContext outerCtx) {
    showModalBottomSheet(
      context: outerCtx,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (innerCtx, setSheet) {
          void combinedSet(VoidCallback fn) {
            fn();
            if (mounted) setState(() {});
            setSheet(() {});
          }
          return Padding(
            padding: EdgeInsets.only(
                bottom: MediaQuery.of(sheetCtx).viewInsets.bottom),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Center(
                  child: Container(
                    width: 36, height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.border,
                      borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                const SizedBox(height: 16),
                _form(combinedSet, innerCtx),
              ]),
            ),
          );
        },
      ),
    );
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return MinHeightScroll(child: Container(
      color: AppColors.bg,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Sales Ledger', style: AppTextStyles.pageTitle),
          const SizedBox(height: 2),
          Text(
            'Live system orders and manual records in one daily view. '
            'Use Add Record only for sales made outside the system.',
            style: TextStyle(fontSize: 12, color: AppColors.muted),
          ),
          const SizedBox(height: 20),

          Expanded(
            child: !_monthInitialized
                ? _loadingPlaceholder()
                : StreamBuilder<QuerySnapshot>(
                    stream: _logbookStream,
                    builder: (context, snap) {
                      final docs   = snap.data?.docs ?? [];

                      // Combined: all manual + system non-cancelled
                      final allOrders = docs
                          .map((d) => OrderModel.fromMap(
                                d.id, d.data() as Map<String, dynamic>))
                          .where((o) {
                            if (o.isHistorical) return true;       // Manual: all
                            return o.status != 'Cancelled';        // System: exclude cancelled
                          })
                          .toList();

                      // Toolbar filters (in memory over this month).
                      final q = _search.trim().toLowerCase();
                      final filtered = allOrders.where((o) {
                        if (_sourceFilter == 'System' && o.isHistorical) return false;
                        if (_sourceFilter == 'Manual' && !o.isHistorical) return false;
                        if (_paymentFilter == 'Unpaid' && o.paymentStatus == 'Paid') return false;
                        if ((_paymentFilter == 'Cash' || _paymentFilter == 'GCash') &&
                            (o.paymentStatus != 'Paid' || o.paymentMethod != _paymentFilter)) {
                          return false;
                        }
                        if (_typeFilter == 'Reward' && !o.isReward) return false;
                        if (_typeFilter.isNotEmpty && _typeFilter != 'Reward' &&
                            o.type != _typeFilter) { return false; }
                        if (q.isNotEmpty &&
                            !'${o.customerName} ${o.displayId} ${o.notes ?? ''}'
                                .toLowerCase().contains(q)) { return false; }
                        return o.createdAt != null;
                      }).toList()
                        ..sort((a, b) => switch (_sort) {
                          'oldest' => a.createdAt!.compareTo(b.createdAt!),
                          'amount' => b.amount != a.amount
                              ? b.amount.compareTo(a.amount)
                              : b.createdAt!.compareTo(a.createdAt!),
                          _        => b.createdAt!.compareTo(a.createdAt!),
                        });
                      final key = Object.hash(_search, _sort, _sourceFilter,
                          _paymentFilter, _typeFilter, _logbookMonth.month, _logbookMonth.year);
                      _pager.setItems(filtered, resetPage: key != _filterKey);
                      _filterKey = key;

                      // Whole-day groups (header totals) for the current page's days.
                      String dk(DateTime d) =>
                          '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
                      final fullDay = <String, List<OrderModel>>{};
                      for (final o in filtered) {
                        (fullDay[dk(o.createdAt!)] ??= []).add(o);
                      }
                      final dayMap = <String, List<OrderModel>>{};
                      final sortedDays = <String>[];
                      for (final o in _pager.items) {
                        final k = dk(o.createdAt!);
                        if (!dayMap.containsKey(k)) sortedDays.add(k);
                        (dayMap[k] ??= []).add(o);
                      }
                      _fullDayMap = fullDay;

                      // Shared ledger rules — same numbers as Analytics (Month).
                      final (mStart, mEnd) = LedgerCalc.monthRange(_logbookMonth);
                      final monthTotals = LedgerCalc.compute(
                          orders: [...docs.map((d) => OrderModel.fromMap(
                                      d.id, d.data() as Map<String, dynamic>)),
                                   ..._paidInMonth],
                          start: mStart, end: mEnd, includeHistorical: true);

                      final isLoading =
                          snap.connectionState == ConnectionState.waiting;

                      return LayoutBuilder(builder: (_, c) {
                        final isWide = c.maxWidth >= 768;
                        if (isWide) {
                          return Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                            SizedBox(
                              width: 340,
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.only(bottom: 20),
                                child: Column(children: [
                                  _form(),
                                  if (allOrders.isNotEmpty) ...[
                                    const SizedBox(height: 16),
                                    _monthSummaryCard(allOrders),
                                  ],
                                ]),
                              ),
                            ),
                            const SizedBox(width: 20),
                            Expanded(
                              child: _ledgerPanel(
                                allOrders:  allOrders,
                                dayMap:     dayMap,
                                sortedDays: sortedDays,
                                totals:     monthTotals,
                                isLoading:  isLoading,
                              ),
                            ),
                          ]);
                        }

                        // ── Narrow layout ─────────────────────────────────
                        return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          SizedBox(
                            width: double.infinity,
                            height: 44,
                            child: OutlinedButton.icon(
                              icon: const Icon(Icons.add_rounded, size: 16),
                              label: const Text('Add Record',
                                  style: TextStyle(
                                      fontSize: 13, fontWeight: FontWeight.w600)),
                              style: OutlinedButton.styleFrom(
                                side: BorderSide(color: AppColors.accent),
                                foregroundColor: AppColors.accent,
                              ),
                              onPressed: () => _showAddRecordSheet(context),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Expanded(
                            child: _ledgerPanel(
                              allOrders:  allOrders,
                              dayMap:     dayMap,
                              sortedDays: sortedDays,
                              totals:     monthTotals,
                              isLoading:  isLoading,
                            ),
                          ),
                        ]);
                      });
                    },
                  ),
          ),
        ]),
      ),
    ));
  }

  Widget _loadingPlaceholder() {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Center(child: CircularProgressIndicator(color: AppColors.accent)),
    );
  }

  // ── Entry form ────────────────────────────────────────────────────────────

  Widget _form([
    void Function(VoidCallback)? setLocal,
    BuildContext? formCtx,
  ]) {
    final set = setLocal ?? setState;
    final ctx = formCtx ?? context;
    final isEdit = _editTarget != null;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(
          color: isEdit ? AppColors.accent.withValues(alpha: 0.5) : AppColors.border,
          width: isEdit ? 1.5 : 1.0,
        ),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(
              isEdit ? 'Edit Record' : 'Add Record',
              style: TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
          ),
          if (isEdit)
            GestureDetector(
              onTap: _cancelEdit,
              child: Text('Cancel',
                  style: TextStyle(fontSize: 12, color: AppColors.muted)),
            ),
        ]),
        const SizedBox(height: 16),

        _label('Transaction Date *'),
        const SizedBox(height: 4),
        GestureDetector(
          onTap: () => _pickDate(ctx, set),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.surface2,
              border: Border.all(color: AppColors.border),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(children: [
              Icon(Icons.calendar_today_outlined, size: 14, color: AppColors.muted),
              const SizedBox(width: 8),
              Text(_fmtDate(_date),
                  style: TextStyle(fontSize: 13, color: AppColors.text)),
              const Spacer(),
              Text('Change',
                  style: TextStyle(fontSize: 11, color: AppColors.accent)),
            ]),
          ),
        ),

        if (_warnCurrentMonth) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: AppColors.warn.withValues(alpha: 0.10),
              border: Border.all(color: AppColors.warn.withValues(alpha: 0.45)),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(children: [
              Icon(Icons.warning_amber_rounded, size: 13, color: AppColors.warn),
              const SizedBox(width: 6),
              Expanded(child: Text(
                'This date is in the current month — the entry will appear '
                'in current-month analytics KPIs.',
                style: TextStyle(fontSize: 11, color: AppColors.warn),
              )),
            ]),
          ),
        ],
        const SizedBox(height: 12),

        _label('Customer Name *'),
        const SizedBox(height: 4),
        _textField(_customerCtrl, 'e.g. Juan dela Cruz'),
        const SizedBox(height: 10),

        _label('Contact Number'),
        const SizedBox(height: 4),
        PhoneField(controller: _contactCtrl, borderRadius: 6),
        const SizedBox(height: 10),

        _label('Address'),
        const SizedBox(height: 4),
        _textField(_addressCtrl, 'e.g. Brgy. San Jose'),
        const SizedBox(height: 10),

        Row(children: [
          Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
            _label('Order Type'),
            const SizedBox(height: 4),
            _dropdown(_orderType, ['Walk-in', 'Delivery', 'Pick-up'],
                (v) => set(() => _orderType = v!)),
          ])),
          const SizedBox(width: 10),
          Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
            _label('Category'),
            const SizedBox(height: 4),
            _dropdown(_category, ['New Gallon', 'Refill'],
                (v) => set(() => _category = v!)),
          ])),
        ]),
        const SizedBox(height: 10),

        Row(children: [
          Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
            _label('Qty *'),
            const SizedBox(height: 4),
            _textField(_qtyCtrl, '0',
                keyboard: TextInputType.number,
                formatter: FilteringTextInputFormatter.allow(RegExp(r'^\d{0,2}$'))),
          ])),
          const SizedBox(width: 10),
          Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
            _label('Amount (₱) *'),
            const SizedBox(height: 4),
            _textField(_amtCtrl, '0.00',
                keyboard: const TextInputType.numberWithOptions(decimal: true),
                formatter: FilteringTextInputFormatter.allow(
                    RegExp(r'^\d*\.?\d{0,2}'))),
          ])),
        ]),
        const SizedBox(height: 10),

        Row(children: [
          Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
            _label('Payment Method'),
            const SizedBox(height: 4),
            _dropdown(_paymentMethod, ['Cash', 'GCash', 'COD'],
                (v) => set(() => _paymentMethod = v!)),
          ])),
          const SizedBox(width: 10),
          Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
            _label('Payment Status'),
            const SizedBox(height: 4),
            _dropdown(_paymentStatus, ['Paid', 'Unpaid'],
                (v) => set(() => _paymentStatus = v!)),
          ])),
        ]),
        const SizedBox(height: 10),

        _label('Notes (optional)'),
        const SizedBox(height: 4),
        TextField(
          controller: _notesCtrl,
          style: TextStyle(fontSize: 13, color: AppColors.text),
          maxLines: 2,
          decoration: _inputDeco('Optional notes about this record'),
        ),

        if (_error != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.danger.withValues(alpha: 0.1),
              border: Border.all(color: AppColors.danger.withValues(alpha: 0.4)),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(_error!,
                style: TextStyle(fontSize: 12, color: AppColors.danger)),
          ),
        ],
        const SizedBox(height: 16),

        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: _saving ? null : _submit,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.accent,
              foregroundColor: Colors.white,
              disabledBackgroundColor: AppColors.accent.withValues(alpha: 0.5),
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
            child: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white))
                : Text(
                    isEdit ? 'Update Record' : 'Add to Ledger',
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          ),
        ),
      ]),
    );
  }

  // ── Ledger panel ──────────────────────────────────────────────────────────

  Widget _ledgerPanel({
    required List<OrderModel> allOrders,
    required Map<String, List<OrderModel>> dayMap,
    required List<String> sortedDays,
    required LedgerTotals totals,
    required bool isLoading,
  }) {
    const months = [
      'January','February','March','April','May','June',
      'July','August','September','October','November','December',
    ];
    final monthLabel = '${months[_logbookMonth.month - 1]} ${_logbookMonth.year}';
    final totalOrders = totals.orderCount;

    final distinctDays = allOrders
        .where((o) => o.createdAt != null)
        .map((o) =>
            '${o.createdAt!.year}-${o.createdAt!.month}-${o.createdAt!.day}')
        .toSet()
        .length;
    final avgPerDay = distinctDays > 0 ? totals.sales / distinctDays : 0.0;

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

        // ── Header row: title + month nav ─────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 14, 14),
          child: Row(children: [
            Text('Ledger', style: AppTextStyles.cardTitle),
            const Spacer(),
            _NavArrow(
              icon: Icons.chevron_left_rounded,
              disabled: _atOldestMonth,
              onTap: _atOldestMonth ? null : _prevMonth,
            ),
            const SizedBox(width: 6),
            Flexible(child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => _showMonthPicker(context),
                child: Container(
                  height: 44,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: AppColors.surface2,
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.calendar_month_rounded,
                        size: 16, color: AppColors.muted),
                    const SizedBox(width: 6),
                    Flexible(child: Text(monthLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: AppColors.text))),
                    const SizedBox(width: 4),
                    Icon(Icons.expand_more_rounded,
                        size: 20, color: AppColors.muted),
                  ]),
                ),
              ),
            )),
            const SizedBox(width: 6),
            _NavArrow(
              icon: Icons.chevron_right_rounded,
              disabled: _atCurrentMonth,
              onTap: _atCurrentMonth ? null : _nextMonth,
            ),
          ]),
        ),

        // ── Summary stat chips ────────────────────────────────────────────
        if (!isLoading && allOrders.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              // LedgerCalc totals — match Analytics (Month) exactly.
              _statChip('Orders',    _fmtCount(totalOrders)),
              _statChip('Sales',     '₱${_fmtAmt(totals.sales)}'),
              _statChip('Collected', '₱${_fmtAmt(totals.collected)}'),
              _statChip('Unpaid',    '₱${_fmtAmt(totals.unpaid)}'),
              if (totals.rewardsRedeemed > 0)
                _statChip('Rewards redeemed', _fmtCount(totals.rewardsRedeemed)),
              _statChip('Avg sales / day', '₱${_fmtAmt(avgPerDay)}'),
              Text(totals.historyLabel,
                  style: TextStyle(fontSize: 12, color: AppColors.muted)),
            ]),
          ),

        // ── Filter toolbar ────────────────────────────────────────────────
        if (!isLoading && allOrders.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: ListToolbar(
              searchHint: 'Search name, ORD-…, note',
              search: _search,
              onSearch: (v) => setState(() => _search = v),
              sortOptions: const [
                ToolbarOption('newest', 'Newest'),
                ToolbarOption('oldest', 'Oldest'),
                ToolbarOption('amount', 'Amount'),
              ],
              sort: _sort,
              onSort: (v) => setState(() => _sort = v),
              filters: const [
                ToolbarFilter(key: 'source', label: 'Source', icon: Icons.source_outlined,
                    options: [ToolbarOption('System', 'System'), ToolbarOption('Manual', 'Manual')]),
                ToolbarFilter(key: 'payment', label: 'Payment', icon: Icons.payments_outlined,
                    options: [ToolbarOption('Cash', 'Cash'), ToolbarOption('GCash', 'GCash'),
                              ToolbarOption('Unpaid', 'Unpaid')]),
                ToolbarFilter(key: 'type', label: 'Type', icon: Icons.local_shipping_outlined,
                    options: [ToolbarOption('Delivery', 'Delivery'), ToolbarOption('Pick-up', 'Pick-up'),
                              ToolbarOption('Walk-in', 'Walk-in'), ToolbarOption('Reward', 'Reward')]),
              ],
              values: {'source': _sourceFilter, 'payment': _paymentFilter, 'type': _typeFilter},
              onFilter: (k, v) => setState(() {
                if (k == 'source') _sourceFilter = v;
                if (k == 'payment') _paymentFilter = v;
                if (k == 'type') _typeFilter = v;
              }),
              counts: (k) async {
                final opts = {'source': ['System', 'Manual'], 'payment': ['Cash', 'GCash', 'Unpaid'],
                    'type': ['Delivery', 'Pick-up', 'Walk-in', 'Reward']}[k]!;
                return {
                  for (final v in opts)
                    v: allOrders.where((o) => switch (k) {
                      'source'  => v == 'Manual' ? o.isHistorical : !o.isHistorical,
                      'payment' => v == 'Unpaid' ? o.paymentStatus != 'Paid'
                          : o.paymentStatus == 'Paid' && o.paymentMethod == v,
                      _         => v == 'Reward' ? o.isReward : o.type == v,
                    }).length,
                };
              },
              onClearAll: () => setState(() {
                _search = ''; _sourceFilter = ''; _paymentFilter = ''; _typeFilter = '';
              }),
            ),
          ),

        Divider(color: AppColors.border, height: 1),

        // ── Body ─────────────────────────────────────────────────────────
        Expanded(
          child: isLoading
              ? const Center(child: CircularProgressIndicator())
              : allOrders.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(40),
                      child: Center(
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.book_outlined,
                              size: 40, color: AppColors.muted),
                          const SizedBox(height: 10),
                          Text('No records for $monthLabel.',
                              style: TextStyle(
                                  fontSize: 13, color: AppColors.muted)),
                          const SizedBox(height: 4),
                          Text(
                            'Use Add Record to log offline sales, or navigate to another month.',
                            style: TextStyle(fontSize: 11, color: AppColors.muted),
                            textAlign: TextAlign.center,
                          ),
                        ]),
                      ),
                    )
                  : sortedDays.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(40),
                          child: Center(
                            child: Text('No records match the current filters.',
                                style: TextStyle(fontSize: 13, color: AppColors.muted)),
                          ),
                        )
                      : _dayGroupedScrollView(dayMap, sortedDays),
        ),
        if (!isLoading && _pager.total > 0)
          ListenableBuilder(listenable: _pager,
              builder: (_, _) => PageNav(pager: _pager, label: 'records')),
      ]),
    );
  }

  // ── Filter bar ────────────────────────────────────────────────────────────


  // ── Day-grouped scroll view ───────────────────────────────────────────────

  Widget _dayGroupedScrollView(
      Map<String, List<OrderModel>> dayMap, List<String> sortedDays) {
    final today     = DateTime.now();
    final todayKey  = '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
    final yesterday = today.subtract(const Duration(days: 1));
    final yestKey   = '${yesterday.year}-${yesterday.month.toString().padLeft(2, '0')}-${yesterday.day.toString().padLeft(2, '0')}';

    String dayLabel(String key) {
      if (key == todayKey)  return 'Today';
      if (key == yestKey)   return 'Yesterday';
      final parts = key.split('-');
      final dt = DateTime(
          int.parse(parts[0]), int.parse(parts[1]), int.parse(parts[2]));
      const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      const abbr     = ['Jan','Feb','Mar','Apr','May','Jun',
                        'Jul','Aug','Sep','Oct','Nov','Dec'];
      return '${weekdays[dt.weekday - 1]}, ${abbr[dt.month - 1]} ${dt.day}';
    }

    return CustomScrollView(
      controller: _pageScrollCtrl,
      slivers: [
        for (final dayKey in sortedDays) ...[
          SliverToBoxAdapter(
            child: _dayGroupHeader(
              dayKey:   dayKey,
              label:    dayLabel(dayKey),
              orders:   _fullDayMap[dayKey] ?? dayMap[dayKey]!,
              isToday:  dayKey == todayKey,
              expanded: !_collapsedDays.contains(dayKey),
              onToggle: () => setState(() {
                if (_collapsedDays.contains(dayKey)) {
                  _collapsedDays.remove(dayKey);
                } else {
                  _collapsedDays.add(dayKey);
                }
              }),
            ),
          ),
          if (!_collapsedDays.contains(dayKey))
            SliverList.builder(
              itemCount: dayMap[dayKey]!.length,
              itemBuilder: (ctx, i) =>
                  _orderRow(ctx, dayMap[dayKey]![i]),
            ),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 32)),
      ],
    );
  }

  Widget _dayGroupHeader({
    required String dayKey,
    required String label,
    required List<OrderModel> orders,
    required bool isToday,
    required bool expanded,
    required VoidCallback onToggle,
  }) {
    // Sales and unpaid for the orders placed this day (LedgerCalc rules).
    final dayDate = DateTime.parse(dayKey);
    final (dStart, dEnd) = LedgerCalc.dayRange(dayDate);
    final day = LedgerCalc.compute(
        orders: orders, start: dStart, end: dEnd, includeHistorical: true);
    final sales  = day.sales;
    final unpaid = day.unpaid;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onToggle,
        child: Container(
          decoration: BoxDecoration(
            color: isToday
                ? AppColors.accent.withValues(alpha: 0.05)
                : AppColors.surface2.withValues(alpha: 0.5),
            border: Border(
              left: BorderSide(
                color: isToday ? AppColors.accent : Colors.transparent,
                width: 3,
              ),
              bottom: BorderSide(color: AppColors.border),
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          child: Row(children: [
            Icon(
              expanded
                  ? Icons.keyboard_arrow_down_rounded
                  : Icons.keyboard_arrow_right_rounded,
              size: 18,
              color: AppColors.text2,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Wrap(
                spacing: 4,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(label,
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: isToday ? AppColors.accent : AppColors.text)),
                  Text('—', style: TextStyle(fontSize: 12, color: AppColors.muted)),
                  Text('Sales ₱${_fmtAmt(sales)}',
                      style: TextStyle(fontSize: 12, color: AppColors.text2)),
                  if (unpaid > 0)
                    Text('·', style: TextStyle(fontSize: 12, color: AppColors.muted)),
                  if (unpaid > 0)
                    Text('Unpaid ₱${_fmtAmt(unpaid)}',
                        style: TextStyle(fontSize: 12, color: AppColors.warn)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text('${orders.length} order${orders.length == 1 ? '' : 's'}',
                style: TextStyle(fontSize: 11, color: AppColors.muted,
                    fontWeight: FontWeight.w500)),
          ]),
        ),
      ),
    );
  }

  Widget _orderRow(BuildContext ctx, OrderModel o) {
    final isManual = o.isHistorical;

    return _HoverRow(
      odd: false,
      height: 56,
      child: InkWell(
        onTap: isManual
            ? null
            : () => showDialog(
                  context: ctx,
                  builder: (_) => OrderDetailDialog(order: o),
                ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(children: [
            _sourceChip(isManual),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Row(children: [
                  Expanded(
                    child: Text(o.customerName,
                        style: TextStyle(
                            fontSize: 13,
                            color: AppColors.text,
                            fontWeight: FontWeight.w500),
                        overflow: TextOverflow.ellipsis),
                  ),
                  const SizedBox(width: 8),
                  Text('₱${_fmtAmt(o.amount)}',
                      style: TextStyle(
                          fontSize: 13,
                          color: AppColors.accent2,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature('tnum')])),
                ]),
                const SizedBox(height: 3),
                Wrap(spacing: 4, runSpacing: 2, children: [
                  _logChip(o.type),
                  _logChip(o.categoryLabel),
                  _logChip('${o.quantity} gal'),
                  _payStatusChip(o.paymentStatus),
                  if (o.paymentStatus == 'Paid') _logChip(o.paymentMethod),
                ]),
              ]),
            ),
            const SizedBox(width: 8),
            if (!isManual)
              IconButton(
                icon: Icon(Icons.open_in_new_rounded,
                    size: 16, color: AppColors.muted),
                tooltip: 'View order details',
                onPressed: () => showDialog(
                  context: ctx,
                  builder: (_) => OrderDetailDialog(order: o),
                ),
                style: IconButton.styleFrom(
                  minimumSize: const Size(36, 36),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              )
            else
              PopupMenuButton<String>(
                icon: Icon(Icons.more_vert_rounded,
                    size: 18, color: AppColors.muted),
                tooltip: 'Record options',
                color: AppColors.surface,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
                onSelected: (action) {
                  if (action == 'edit')   _editOrder(o);
                  if (action == 'delete') _deleteManualOrder(ctx, o);
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'edit',
                    child: Row(children: [
                      Icon(Icons.edit_outlined, size: 16, color: AppColors.text2),
                      const SizedBox(width: 8),
                      Text('Edit Record',
                          style: TextStyle(fontSize: 13, color: AppColors.text)),
                    ]),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: Row(children: [
                      Icon(Icons.archive_outlined,
                          size: 16, color: AppColors.danger),
                      const SizedBox(width: 8),
                      Text('Archive record',
                          style: TextStyle(fontSize: 13, color: AppColors.danger)),
                    ]),
                  ),
                ],
              ),
          ]),
        ),
      ),
    );
  }

  // ── Summary stat chip ─────────────────────────────────────────────────────

  Widget _statChip(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: AppTextStyles.heading2),
          const SizedBox(height: 2),
          Text(label,
              style: AppTextStyles.labelMd.copyWith(color: AppColors.muted)),
        ],
      ),
    );
  }

  // ── Month summary card (left column) ─────────────────────────────────────

  Widget _monthSummaryCard(List<OrderModel> orders) {
    final refill    = orders.where((o) => o.orderCategory == 'Refill').length;
    final newGal    = orders.where((o) => o.orderCategory == 'New Gallon').length;
    final delivery  = orders.where((o) => o.type == 'Delivery').length;
    final walkIn    = orders.where((o) => o.type != 'Delivery').length;
    final cash      = orders.where((o) => o.paymentMethod == 'Cash').length;
    final gcash     = orders.where((o) => o.paymentMethod == 'GCash').length;
    final other     = orders
        .where((o) => o.paymentMethod != 'Cash' && o.paymentMethod != 'GCash')
        .length;
    final manual    = orders.where((o) =>  o.isHistorical).length;
    final system    = orders.where((o) => !o.isHistorical).length;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('This Month', style: AppTextStyles.cardTitle),
        const SizedBox(height: 16),
        _stackedBar(
          'Source',
          ['System', 'Manual'],
          [system, manual],
          [AppColors.accent, AppColors.accent2],
        ),
        const SizedBox(height: 16),
        _stackedBar(
          'Category',
          ['Refill', 'New Gallon'],
          [refill, newGal],
          [AppColors.accent2, AppColors.accent],
        ),
        const SizedBox(height: 16),
        _stackedBar(
          'Type',
          ['Delivery', 'Walk-in / Pick-up'],
          [delivery, walkIn],
          [AppColors.accent, AppColors.warn],
        ),
        const SizedBox(height: 16),
        _stackedBar(
          'Payment',
          other > 0 ? ['Cash', 'GCash', 'Other'] : ['Cash', 'GCash'],
          other > 0 ? [cash, gcash, other] : [cash, gcash],
          [AppColors.accent2, AppColors.accent, AppColors.warn],
        ),
      ]),
    );
  }

  Widget _stackedBar(
      String label, List<String> names, List<int> counts, List<Color> colors) {
    final total = counts.fold(0, (a, b) => a + b);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label.toUpperCase(), style: AppTextStyles.labelMd),
      const SizedBox(height: 6),
      ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: total == 0
            ? Container(height: 8, color: AppColors.border)
            : Row(children: [
                for (int i = 0; i < names.length; i++)
                  if (counts[i] > 0)
                    Flexible(
                      flex: counts[i],
                      child: Container(
                          height: 8, color: colors[i % colors.length]),
                    ),
              ]),
      ),
      const SizedBox(height: 6),
      Wrap(spacing: 10, runSpacing: 4, children: [
        for (int i = 0; i < names.length; i++)
          if (counts[i] > 0)
            Row(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: colors[i % colors.length],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 4),
              Text('${names[i]} (${counts[i]})',
                  style: TextStyle(fontSize: 11, color: AppColors.text2)),
            ]),
      ]),
    ]);
  }

  // ── Widget helpers ────────────────────────────────────────────────────────

  Widget _label(String text) => Text(text,
      style: TextStyle(
          fontSize: 11, color: AppColors.text2, fontWeight: FontWeight.w500));

  Widget _textField(TextEditingController ctrl, String hint,
          {TextInputType? keyboard, TextInputFormatter? formatter}) =>
      TextField(
        controller: ctrl,
        keyboardType: keyboard,
        inputFormatters: formatter != null ? [formatter] : null,
        style: TextStyle(fontSize: 13, color: AppColors.text),
        decoration: _inputDeco(hint),
      );

  Widget _dropdown(String value, List<String> options,
          ValueChanged<String?> onChanged) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: AppColors.surface2,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(6),
        ),
        child: DropdownButton<String>(
          value: value,
          isExpanded: true,
          underline: const SizedBox(),
          dropdownColor: AppColors.surface,
          style: TextStyle(fontSize: 13, color: AppColors.text),
          items: options
              .map((o) => DropdownMenuItem(
                  value: o,
                  child: Text(o, style: TextStyle(color: AppColors.text))))
              .toList(),
          onChanged: onChanged,
        ),
      );

  InputDecoration _inputDeco(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
        filled: true,
        fillColor: AppColors.surface2,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: BorderSide(color: AppColors.border)),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: BorderSide(color: AppColors.border)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: BorderSide(color: AppColors.accent, width: 1.5)),
      );

  Widget _logChip(String label) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: AppColors.surface2,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(label,
            style: TextStyle(fontSize: 10, color: AppColors.text2)),
      );

  Widget _payStatusChip(String status) {
    final color = status == 'Paid' ? AppColors.accent2 : AppColors.warn;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        border: Border.all(color: color.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(status,
          style: TextStyle(
              fontSize: 10, color: color, fontWeight: FontWeight.w600)),
    );
  }

  Widget _sourceChip(bool isManual) {
    final color = isManual ? AppColors.muted : AppColors.accent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        border: Border.all(color: color.withValues(alpha: 0.35)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        isManual ? 'Manual' : 'System',
        style: TextStyle(
            fontSize: 10, color: color, fontWeight: FontWeight.w600),
      ),
    );
  }

  String _fmtDate(DateTime dt) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
  }

  String _fmtAmt(double v) {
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

  String _fmtCount(int n) => _fmtAmt(n.toDouble());
}

// ── Hover-highlight row ────────────────────────────────────────────────────

class _HoverRow extends StatefulWidget {
  const _HoverRow({
    required this.child,
    required this.height,
    required this.odd,
  });
  final Widget child;
  final double height;
  final bool   odd;

  @override
  State<_HoverRow> createState() => _HoverRowState();
}

class _HoverRowState extends State<_HoverRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit:  (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 100),
        // Minimum, not fixed: chips wrap to a second line on phones.
        constraints: BoxConstraints(minHeight: widget.height),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          color: _hovered
              ? AppColors.accent.withValues(alpha: 0.06)
              : widget.odd
                  ? AppColors.surface2.withValues(alpha: 0.35)
                  : Colors.transparent,
          border: Border(
              bottom: BorderSide(
                  color: AppColors.border.withValues(alpha: 0.3))),
        ),
        child: widget.child,
      ),
    );
  }
}

// ── Nav arrow button ──────────────────────────────────────────────────────

class _NavArrow extends StatelessWidget {
  const _NavArrow({required this.icon, required this.disabled, this.onTap});
  final IconData       icon;
  final bool           disabled;
  final VoidCallback?  onTap;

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
