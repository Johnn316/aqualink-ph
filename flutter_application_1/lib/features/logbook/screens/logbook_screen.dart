import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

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

  // ── Month navigation ──────────────────────────────────────────────────────
  DateTime  _logbookMonth     = DateTime.now();
  bool      _monthInitialized = false;
  DateTime? _earliestMonth;
  late Stream<QuerySnapshot> _logbookStream;

  // ── Pagination ────────────────────────────────────────────────────────────
  static const int _pageSize = 50;
  int  _visibleCount = _pageSize;
  bool _loadingMore  = false;

  final ScrollController _pageScrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _logbookStream = FirestoreService.streamLogbookOrdersByMonth(_logbookMonth);
    _initDefaultMonth();
    _initEarliestMonth();
  }

  Future<void> _initDefaultMonth() async {
    try {
      final snap = await FirestoreService.orders
          .where('isHistorical', isEqualTo: true)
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
            _logbookStream = FirestoreService.streamLogbookOrdersByMonth(newMonth);
          });
          return;
        }
      }
      final ts       = (snap.docs.first.data() as Map<String, dynamic>)['createdAt'] as Timestamp;
      final d        = ts.toDate();
      final newMonth = DateTime(d.year, d.month);
      setState(() {
        _logbookMonth  = newMonth;
        _logbookStream = FirestoreService.streamLogbookOrdersByMonth(newMonth);
      });
    } catch (_) {}
    finally {
      if (mounted) setState(() => _monthInitialized = true);
    }
  }

  Future<void> _initEarliestMonth() async {
    try {
      final snap = await FirestoreService.orders
          .where('isHistorical', isEqualTo: true)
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

  void _resetVisible() {
    setState(() => _visibleCount = _pageSize);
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
    setState(() { _logbookMonth = m; _logbookStream = FirestoreService.streamLogbookOrdersByMonth(m); });
    _resetVisible();
  }

  void _nextMonth() {
    final now = DateTime.now();
    final m   = DateTime(_logbookMonth.year, _logbookMonth.month + 1);
    if (m.year > now.year || (m.year == now.year && m.month > now.month)) return;
    setState(() { _logbookMonth = m; _logbookStream = FirestoreService.streamLogbookOrdersByMonth(m); });
    _resetVisible();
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
                          _logbookStream = FirestoreService.streamLogbookOrdersByMonth(newMonth);
                        });
                        _resetVisible();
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
    themeNotifier.removeListener(_onTheme);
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

  Future<void> _submit() async {
    setState(() => _error = null);

    final customerName = _customerCtrl.text.trim();
    if (customerName.isEmpty) {
      setState(() => _error = 'Customer name is required.');
      return;
    }
    final qty = int.tryParse(_qtyCtrl.text.trim()) ?? 0;
    if (qty <= 0) {
      setState(() => _error = 'Enter a valid quantity (must be > 0).');
      return;
    }
    final amount = double.tryParse(_amtCtrl.text.trim()) ?? 0;
    if (amount <= 0) {
      setState(() => _error = 'Enter a valid amount (must be > 0).');
      return;
    }

    setState(() => _saving = true);
    try {
      await FirestoreService.addHistoricalOrder({
        'customerName':    customerName,
        'customerId':      '',
        'customerContact': _contactCtrl.text.trim(),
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
      });
      if (mounted) {
        _customerCtrl.clear();
        _contactCtrl.clear();
        _addressCtrl.clear();
        _qtyCtrl.clear();
        _amtCtrl.clear();
        _notesCtrl.clear();
        setState(() {
          _orderType        = 'Walk-in';
          _category         = 'New Gallon';
          _paymentMethod    = 'Cash';
          _paymentStatus    = 'Paid';
          _date             = DateTime.now().subtract(const Duration(days: 1));
          _warnCurrentMonth = false;
          _saving           = false;
          if (DateTime(_date.year, _date.month) == _logbookMonth) {
            _visibleCount++;
          }
        });
        // Close bottom sheet if one is open.
        if (Navigator.canPop(context)) Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text('Historical order added to logbook'),
          backgroundColor: AppColors.accent2,
        ));
      }
    } catch (e) {
      if (mounted) setState(() { _error = 'Failed to save: $e'; _saving = false; });
    }
  }

  // ── Bottom sheet (phone) ──────────────────────────────────────────────────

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
    return Container(
      color: AppColors.bg,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Digital Logbook', style: AppTextStyles.pageTitle),
          const SizedBox(height: 2),
          Text(
            'Backfill historical sales records for analytics. '
            'These entries do not affect live orders, delivery, or inventory.',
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
                      final orders = docs
                          .map((d) => OrderModel.fromMap(
                                d.id, d.data() as Map<String, dynamic>))
                          .where((o) => o.isHistorical)
                          .toList();
                      final totalAmt  = orders.fold(0.0, (s, o) => s + o.amount);
                      final totalCount = orders.length;
                      final distinctDays = orders
                          .where((o) => o.createdAt != null)
                          .map((o) =>
                              '${o.createdAt!.year}-${o.createdAt!.month}-${o.createdAt!.day}')
                          .toSet()
                          .length;
                      final avgPerDay =
                          distinctDays > 0 ? totalAmt / distinctDays : 0.0;
                      final visible = orders.take(_visibleCount).toList();
                      final isLoading =
                          snap.connectionState == ConnectionState.waiting;

                      return LayoutBuilder(builder: (_, c) {
                        final isWide = c.maxWidth >= 768;
                        if (isWide) {
                          return Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                            // ── Left column ──────────────────────────────
                            SizedBox(
                              width: 340,
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.only(bottom: 20),
                                child: Column(children: [
                                  _form(),
                                  if (orders.isNotEmpty) ...[
                                    const SizedBox(height: 16),
                                    _monthSummaryCard(orders),
                                  ],
                                ]),
                              ),
                            ),
                            const SizedBox(width: 20),
                            // ── Right panel ──────────────────────────────
                            Expanded(
                              child: _historyPanel(
                                orders:     orders,
                                visible:    visible,
                                totalAmt:   totalAmt,
                                totalCount: totalCount,
                                avgPerDay:  avgPerDay,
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
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8)),
                              ),
                              onPressed: () => _showAddRecordSheet(context),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Expanded(
                            child: _historyPanel(
                              orders:     orders,
                              visible:    visible,
                              totalAmt:   totalAmt,
                              totalCount: totalCount,
                              avgPerDay:  avgPerDay,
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
    );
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

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Add Historical Order',
            style: TextStyle(
                fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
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
        _textField(_contactCtrl, 'e.g. 09XX XXX XXXX',
            keyboard: TextInputType.phone),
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
                formatter: FilteringTextInputFormatter.digitsOnly),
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
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6)),
            ),
            child: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white))
                : const Text('Add to Logbook',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          ),
        ),
      ]),
    );
  }

  // ── History panel ─────────────────────────────────────────────────────────

  Widget _historyPanel({
    required List<OrderModel> orders,
    required List<OrderModel> visible,
    required double totalAmt,
    required int totalCount,
    required double avgPerDay,
    required bool isLoading,
  }) {
    const months = [
      'January','February','March','April','May','June',
      'July','August','September','October','November','December',
    ];
    final monthLabel =
        '${months[_logbookMonth.month - 1]} ${_logbookMonth.year}';

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

        // ── Header row: title + ‹ month › nav ────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 14, 14),
          child: Row(children: [
            Text('Historical Records', style: AppTextStyles.cardTitle),
            const Spacer(),
            _NavArrow(
              icon: Icons.chevron_left_rounded,
              disabled: _atOldestMonth,
              onTap: _atOldestMonth ? null : _prevMonth,
            ),
            const SizedBox(width: 6),
            MouseRegion(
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
                    Text(monthLabel,
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: AppColors.text)),
                    const SizedBox(width: 4),
                    Icon(Icons.expand_more_rounded,
                        size: 20, color: AppColors.muted),
                  ]),
                ),
              ),
            ),
            const SizedBox(width: 6),
            _NavArrow(
              icon: Icons.chevron_right_rounded,
              disabled: _atCurrentMonth,
              onTap: _atCurrentMonth ? null : _nextMonth,
            ),
          ]),
        ),

        // ── Summary stat chips ────────────────────────────────────────────────
        if (!isLoading && orders.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              _statChip('Records',       _fmtCount(totalCount)),
              _statChip('Total Revenue', '₱${_fmtAmt(totalAmt)}'),
              _statChip('Avg / day',     '₱${_fmtAmt(avgPerDay)}'),
            ]),
          ),

        Divider(color: AppColors.border, height: 1),

        // ── Body ─────────────────────────────────────────────────────────────
        Expanded(
          child: isLoading
              ? const Center(child: CircularProgressIndicator())
              : orders.isEmpty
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
                            'Use the form to add entries, or navigate to another month.',
                            style: TextStyle(fontSize: 11, color: AppColors.muted),
                          ),
                        ]),
                      ),
                    )
                  : LayoutBuilder(builder: (_, c) {
                      if (c.maxWidth < 640) {
                        return _cardScrollView(visible, totalCount);
                      }
                      return _tableView(visible, totalCount, c.maxWidth);
                    }),
        ),
      ]),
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

  // ── This-month summary card (left column) ─────────────────────────────────

  Widget _monthSummaryCard(List<OrderModel> orders) {
    final refill   = orders.where((o) => o.orderCategory == 'Refill').length;
    final newGal   = orders.where((o) => o.orderCategory == 'New Gallon').length;
    final delivery = orders.where((o) => o.type == 'Delivery').length;
    final walkIn   = orders.where((o) => o.type != 'Delivery').length;
    final cash     = orders.where((o) => o.paymentMethod == 'Cash').length;
    final gcash    = orders.where((o) => o.paymentMethod == 'GCash').length;
    final other    = orders
        .where((o) => o.paymentMethod != 'Cash' && o.paymentMethod != 'GCash')
        .length;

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

  // ── Card view (phone / narrow) ────────────────────────────────────────────

  Widget _cardScrollView(List<OrderModel> visible, int total) {
    return CustomScrollView(
      controller: _pageScrollCtrl,
      slivers: [
        SliverList.builder(
          itemCount: visible.length,
          itemBuilder: (ctx, i) {
            final o = visible[i];
            return Container(
              margin: const EdgeInsets.fromLTRB(10, 6, 10, 0),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.surface,
                border: Border.all(color: AppColors.border),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Row(children: [
                  Text(
                    o.createdAt != null ? _fmtDate(o.createdAt!) : '—',
                    style: TextStyle(
                        fontSize: 11,
                        color: AppColors.muted,
                        fontFeatures: const [FontFeature('tnum')]),
                  ),
                  const Spacer(),
                  _payStatusChip(o.paymentStatus),
                ]),
                const SizedBox(height: 4),
                Text(o.customerName,
                    style: TextStyle(
                        fontSize: 13,
                        color: AppColors.text,
                        fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis),
                const SizedBox(height: 4),
                Wrap(spacing: 6, runSpacing: 4, children: [
                  _logChip(o.type),
                  _logChip(o.orderCategory),
                  _logChip(o.paymentMethod),
                ]),
                const SizedBox(height: 6),
                Row(children: [
                  Text('₱${o.amount.toStringAsFixed(0)}',
                      style: TextStyle(
                          fontSize: 13,
                          color: AppColors.accent2,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature('tnum')])),
                  const SizedBox(width: 12),
                  Text('${o.quantity} gal',
                      style:
                          TextStyle(fontSize: 12, color: AppColors.text2)),
                ]),
              ]),
            );
          },
        ),
        SliverToBoxAdapter(child: _paginationFooter(total, visible.length)),
      ],
    );
  }

  // ── Table view (desktop / wide) ───────────────────────────────────────────
  // Column layout: sticky header row outside the CustomScrollView, so it
  // never scrolls away. Flexible column widths fill the card width.

  Widget _tableView(
      List<OrderModel> visible, int total, double availWidth) {
    const hPad  = 16.0;
    final cols  = _TableCols.from(availWidth - hPad * 2);

    return Column(children: [
      _tableHeader(cols, hPad),
      Container(height: 1, color: AppColors.border),
      Expanded(
        child: CustomScrollView(
          controller: _pageScrollCtrl,
          slivers: [
            SliverList.builder(
              itemCount: visible.length,
              itemBuilder: (ctx, i) =>
                  _tableRow(visible[i], i.isOdd, cols, hPad),
            ),
            SliverToBoxAdapter(
                child: _paginationFooter(total, visible.length)),
          ],
        ),
      ),
    ]);
  }

  Widget _tableHeader(_TableCols w, double hPad) {
    return Container(
      color: AppColors.surface2,
      padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 10),
      child: Row(children: [
        SizedBox(width: w.date,
            child: Text('DATE',     style: _hdrStyle())),
        SizedBox(width: w.customer,
            child: Text('CUSTOMER', style: _hdrStyle())),
        SizedBox(width: w.type,
            child: Text('TYPE',     style: _hdrStyle())),
        SizedBox(width: w.category,
            child: Text('CATEGORY', style: _hdrStyle())),
        SizedBox(width: w.qty,
            child: Text('QTY',      style: _hdrStyle(), textAlign: TextAlign.right)),
        SizedBox(width: w.amount,
            child: Text('AMOUNT',   style: _hdrStyle(), textAlign: TextAlign.right)),
        SizedBox(width: w.method,
            child: Text('METHOD',   style: _hdrStyle())),
        SizedBox(width: w.payment,
            child: Text('PAYMENT',  style: _hdrStyle())),
      ]),
    );
  }

  Widget _tableRow(OrderModel o, bool odd, _TableCols w, double hPad) {
    return _HoverRow(
      odd: odd,
      height: 52,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: hPad),
        child: Row(children: [
          SizedBox(
            width: w.date,
            child: Text(
              o.createdAt != null ? _fmtDate(o.createdAt!) : '—',
              style: TextStyle(
                  fontSize: 13,
                  color: AppColors.text2,
                  fontFeatures: const [FontFeature('tnum')]),
            ),
          ),
          SizedBox(
            width: w.customer,
            child: Text(o.customerName,
                style: TextStyle(
                    fontSize: 14,
                    color: AppColors.text,
                    fontWeight: FontWeight.w500),
                overflow: TextOverflow.ellipsis),
          ),
          SizedBox(
            width: w.type,
            child: Text(o.type,
                style: TextStyle(fontSize: 13, color: AppColors.text2)),
          ),
          SizedBox(
            width: w.category,
            child: Text(o.orderCategory,
                style: TextStyle(fontSize: 13, color: AppColors.text2)),
          ),
          SizedBox(
            width: w.qty,
            child: Text('${o.quantity}',
                style: TextStyle(
                    fontSize: 13,
                    color: AppColors.text,
                    fontFeatures: const [FontFeature('tnum')]),
                textAlign: TextAlign.right),
          ),
          SizedBox(
            width: w.amount,
            child: Text('₱${o.amount.toStringAsFixed(0)}',
                style: TextStyle(
                    fontSize: 13,
                    color: AppColors.accent2,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature('tnum')]),
                textAlign: TextAlign.right),
          ),
          SizedBox(
            width: w.method,
            child: Text(o.paymentMethod,
                style: TextStyle(fontSize: 13, color: AppColors.text2)),
          ),
          SizedBox(
            width: w.payment,
            child: Align(
              alignment: Alignment.centerLeft,
              child: _payStatusChip(o.paymentStatus),
            ),
          ),
        ]),
      ),
    );
  }

  TextStyle _hdrStyle() => TextStyle(
      fontSize: 10,
      color: AppColors.muted,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.5);

  // ── Pagination footer ─────────────────────────────────────────────────────

  Widget _paginationFooter(int total, int showing) {
    final allShown = showing >= total;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Row(children: [
        Expanded(
          child: Text(
            allShown
                ? 'All ${_fmtCount(total)} record${total == 1 ? '' : 's'} shown'
                : 'Showing $showing of ${_fmtCount(total)} records',
            style: AppTextStyles.bodySmall.copyWith(color: AppColors.text2),
          ),
        ),
        if (!allShown) ...[
          const SizedBox(width: 12),
          SizedBox(
            height: 44,
            child: OutlinedButton(
              onPressed: _loadingMore
                  ? null
                  : () {
                      setState(() {
                        _loadingMore = true;
                        _visibleCount += _pageSize;
                      });
                      Future.microtask(() {
                        if (mounted) setState(() => _loadingMore = false);
                      });
                    },
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: AppColors.border),
                foregroundColor: AppColors.text,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6)),
              ),
              child: _loadingMore
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: AppColors.accent),
                    )
                  : Text('Load 50 more',
                      style: TextStyle(fontSize: 12, color: AppColors.text)),
            ),
          ),
        ],
      ]),
    );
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

// ── Table column widths ────────────────────────────────────────────────────

class _TableCols {
  final double date, customer, type, category, qty, amount, method, payment;
  const _TableCols({
    required this.date,
    required this.customer,
    required this.type,
    required this.category,
    required this.qty,
    required this.amount,
    required this.method,
    required this.payment,
  });

  factory _TableCols.from(double w) => _TableCols(
        date:     w * 0.12,
        customer: w * 0.24,
        type:     w * 0.11,
        category: w * 0.11,
        qty:      w * 0.07,
        amount:   w * 0.12,
        method:   w * 0.11,
        payment:  w * 0.12,
      );
}

// ── Hover-highlight table row ──────────────────────────────────────────────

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
        height: widget.height,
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
