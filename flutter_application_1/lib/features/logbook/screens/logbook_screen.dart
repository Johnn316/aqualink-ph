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
  DateTime _date          = DateTime.now().subtract(const Duration(days: 1));
  final _customerCtrl     = TextEditingController();
  final _contactCtrl      = TextEditingController();
  final _addressCtrl      = TextEditingController();
  final _qtyCtrl          = TextEditingController();
  final _amtCtrl          = TextEditingController();
  final _notesCtrl        = TextEditingController();
  String _orderType       = 'Walk-in';
  String _category        = 'New Gallon';
  String _paymentMethod   = 'Cash';
  String _paymentStatus   = 'Paid';
  bool   _saving          = false;
  String? _error;
  bool   _warnCurrentMonth = false;

  // ── Month navigation ─────────────────────────────────────────────────────
  DateTime  _logbookMonth     = DateTime.now();
  bool      _monthInitialized = false;
  DateTime? _earliestMonth;   // null until loaded; ← disabled while null
  late Stream<QuerySnapshot> _logbookStream;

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
      // Composite index required: isHistorical ASC + createdAt DESC (firestore.indexes.json).
      // Fetch a small window and apply a minimum-records guard so a handful of stray
      // test entries cannot hijack the default over a month with bulk data.
      final snap = await FirestoreService.orders
          .where('isHistorical', isEqualTo: true)
          .orderBy('createdAt', descending: true)
          .limit(20)
          .get();

      if (snap.docs.isEmpty || !mounted) return;

      // Group by month, take the first month that has >= 5 records.
      // With the composite index the docs arrive newest-first, so the first
      // qualifying month is the latest month with meaningful data.
      final Map<String, List<Timestamp>> byMonth = {};
      for (final doc in snap.docs) {
        final data = doc.data() as Map<String, dynamic>;
        final ts   = data['createdAt'] as Timestamp?;
        if (ts == null) continue;
        final d   = ts.toDate();
        final key = '${d.year}-${d.month.toString().padLeft(2, '0')}';
        (byMonth[key] ??= []).add(ts);
      }
      // Walk months in descending order (already newest-first from the query)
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
      // Fallback: use the latest record even if its month has < 5 entries
      final ts       = (snap.docs.first.data() as Map<String, dynamic>)['createdAt'] as Timestamp;
      final d        = ts.toDate();
      final newMonth = DateTime(d.year, d.month);
      setState(() {
        _logbookMonth  = newMonth;
        _logbookStream = FirestoreService.streamLogbookOrdersByMonth(newMonth);
      });
    } catch (e) {
      // ignore: init failure leaves month unset
    } finally {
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
      if (snap.docs.isEmpty) return;
      if (!mounted) return;
      final data = snap.docs.first.data() as Map<String, dynamic>;
      final ts = data['createdAt'] as Timestamp;
      final d  = ts.toDate();
      setState(() => _earliestMonth = DateTime(d.year, d.month));
    } catch (e) {
      // ignore: leave _earliestMonth null
    }
  }

  bool get _atOldestMonth {
    if (_earliestMonth == null) return false; // allow ← while still loading
    return _logbookMonth.year == _earliestMonth!.year &&
        _logbookMonth.month == _earliestMonth!.month;
  }

  bool get _atCurrentMonth {
    final now = DateTime.now();
    return _logbookMonth.year == now.year && _logbookMonth.month == now.month;
  }

  void _prevMonth() {
    if (_atOldestMonth) return;
    final newMonth = DateTime(_logbookMonth.year, _logbookMonth.month - 1);
    setState(() {
      _logbookMonth  = newMonth;
      _logbookStream = FirestoreService.streamLogbookOrdersByMonth(newMonth);
    });
  }

  void _nextMonth() {
    final now      = DateTime.now();
    final newMonth = DateTime(_logbookMonth.year, _logbookMonth.month + 1);
    if (newMonth.year > now.year || (newMonth.year == now.year && newMonth.month > now.month)) return;
    setState(() {
      _logbookMonth  = newMonth;
      _logbookStream = FirestoreService.streamLogbookOrdersByMonth(newMonth);
    });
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
                      final sel = _logbookMonth.year == year &&
                                  _logbookMonth.month == m;
                      return GestureDetector(
                        onTap: () {
                          final newMonth = DateTime(year, m);
                          Navigator.pop(ctx);
                          setState(() {
                            _logbookMonth  = newMonth;
                            _logbookStream = FirestoreService.streamLogbookOrdersByMonth(newMonth);
                          });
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

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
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

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      // Disallow future dates — lastDate is today
      lastDate: now,
    );
    if (picked != null && mounted) {
      setState(() {
        _date = picked;
        _checkMonthWarning(picked);
      });
    }
  }

  Future<void> _submit() async {
    setState(() { _error = null; });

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
        // Use noon of the selected date so timezone offset never shifts the day
        'createdAt': Timestamp.fromDate(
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
          _orderType         = 'Walk-in';
          _category          = 'New Gallon';
          _paymentMethod     = 'Cash';
          _paymentStatus     = 'Paid';
          _date              = DateTime.now().subtract(const Duration(days: 1));
          _warnCurrentMonth  = false;
          _saving            = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text('Historical order added to logbook'),
          backgroundColor: AppColors.accent2,
        ));
      }
    } catch (e) {
      if (mounted) setState(() { _error = 'Failed to save: $e'; _saving = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.bg,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

          // ── Header ─────────────────────────────────────────────────────────
          Text('Digital Logbook', style: AppTextStyles.pageTitle),
          const SizedBox(height: 2),
          Text('Backfill historical sales records for analytics. '
              'These entries do not affect live orders, delivery, or inventory.',
              style: TextStyle(fontSize: 12, color: AppColors.muted)),
          const SizedBox(height: 20),

          LayoutBuilder(builder: (_, c) {
            final isWide = c.maxWidth >= 768;
            if (isWide) {
              return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 340, child: _form()),
                const SizedBox(width: 20),
                Expanded(child: _historyPanel()),
              ]);
            }
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _form(),
              const SizedBox(height: 20),
              _historyPanel(),
            ]);
          }),
        ]),
      ),
    );
  }

  // ── Entry form ──────────────────────────────────────────────────────────────

  Widget _form() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Add Historical Order',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700,
                color: AppColors.text)),
        const SizedBox(height: 16),

        // ── Date picker ─────────────────────────────────────────────────────
        _label('Transaction Date *'),
        const SizedBox(height: 4),
        GestureDetector(
          onTap: _pickDate,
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

        // Enforce: no future dates — picker's lastDate:now already blocks them.
        // Warn if current month (will affect live KPIs).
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

        // ── Customer ────────────────────────────────────────────────────────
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

        // ── Type + Category ─────────────────────────────────────────────────
        Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _label('Order Type'),
            const SizedBox(height: 4),
            _dropdown(_orderType, ['Walk-in', 'Delivery', 'Pick-up'],
                (v) => setState(() => _orderType = v!)),
          ])),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _label('Category'),
            const SizedBox(height: 4),
            _dropdown(_category, ['New Gallon', 'Refill'],
                (v) => setState(() => _category = v!)),
          ])),
        ]),
        const SizedBox(height: 10),

        // ── Qty + Amount ────────────────────────────────────────────────────
        Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _label('Qty *'),
            const SizedBox(height: 4),
            _textField(_qtyCtrl, '0',
                keyboard: TextInputType.number,
                formatter: FilteringTextInputFormatter.digitsOnly),
          ])),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _label('Amount (₱) *'),
            const SizedBox(height: 4),
            _textField(_amtCtrl, '0.00',
                keyboard: const TextInputType.numberWithOptions(decimal: true),
                formatter: FilteringTextInputFormatter.allow(
                    RegExp(r'^\d*\.?\d{0,2}'))),
          ])),
        ]),
        const SizedBox(height: 10),

        // ── Payment ─────────────────────────────────────────────────────────
        Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _label('Payment Method'),
            const SizedBox(height: 4),
            _dropdown(_paymentMethod, ['Cash', 'GCash', 'COD'],
                (v) => setState(() => _paymentMethod = v!)),
          ])),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _label('Payment Status'),
            const SizedBox(height: 4),
            _dropdown(_paymentStatus, ['Paid', 'Unpaid'],
                (v) => setState(() => _paymentStatus = v!)),
          ])),
        ]),
        const SizedBox(height: 10),

        // ── Notes ───────────────────────────────────────────────────────────
        _label('Notes (optional)'),
        const SizedBox(height: 4),
        TextField(
          controller: _notesCtrl,
          style: TextStyle(fontSize: 13, color: AppColors.text),
          maxLines: 2,
          decoration: _inputDeco('Optional notes about this record'),
        ),

        // ── Inline error ─────────────────────────────────────────────────────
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
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
            ),
            child: _saving
                ? const SizedBox(width: 16, height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white))
                : const Text('Add to Logbook',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          ),
        ),
      ]),
    );
  }

  // ── History list ─────────────────────────────────────────────────────────────

  Widget _historyPanel() {
    // Show a loading placeholder while the default month is being resolved
    if (!_monthInitialized) {
      return Container(
        padding: const EdgeInsets.all(40),
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Center(child: CircularProgressIndicator(color: AppColors.accent)),
      );
    }

    return StreamBuilder<QuerySnapshot>(
      stream: _logbookStream,
      builder: (context, snap) {
        // Filter isHistorical client-side on the small per-month result set
        final docs = snap.data?.docs ?? [];
        final orders = docs
            .map((d) => OrderModel.fromMap(d.id, d.data() as Map<String, dynamic>))
            .where((o) => o.isHistorical)
            .toList();

        final totalAmt = orders.fold(0.0, (s, o) => s + o.amount);
        final countLabel = '${orders.length} record${orders.length == 1 ? '' : 's'}';
        final amtLabel   = '₱${totalAmt.toStringAsFixed(0)}';

        const months = ['January','February','March','April','May','June',
                        'July','August','September','October','November','December'];
        final monthLabel = '${months[_logbookMonth.month - 1]} ${_logbookMonth.year}';

        return Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            border: Border.all(color: AppColors.border),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

            // ── Header: title + month nav + summary ────────────────────────
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
              child: Row(children: [
                Flexible(child: Text('Historical Records',
                    style: AppTextStyles.cardTitle,
                    overflow: TextOverflow.ellipsis)),
                const Spacer(),
                // Month nav strip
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
                      height: 40,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: AppColors.surface2,
                        border: Border.all(color: AppColors.border),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.calendar_month_rounded, size: 16, color: AppColors.muted),
                        const SizedBox(width: 6),
                        Text(monthLabel,
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600,
                                color: AppColors.text)),
                        const SizedBox(width: 4),
                        Icon(Icons.expand_more_rounded, size: 20, color: AppColors.muted),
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

            // ── Summary row ────────────────────────────────────────────────
            if (snap.connectionState != ConnectionState.waiting && orders.isNotEmpty)
              Container(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                child: Text('$countLabel · $amtLabel total',
                    style: TextStyle(fontSize: 11, color: AppColors.muted)),
              ),

            Divider(color: AppColors.border, height: 1),

            if (snap.connectionState == ConnectionState.waiting)
              const Padding(
                padding: EdgeInsets.all(40),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (orders.isEmpty)
              Padding(
                padding: const EdgeInsets.all(40),
                child: Center(child: Column(children: [
                  Icon(Icons.book_outlined, size: 40, color: AppColors.muted),
                  const SizedBox(height: 10),
                  Text('No records for $monthLabel.',
                      style: TextStyle(fontSize: 13, color: AppColors.muted)),
                  const SizedBox(height: 4),
                  Text('Use the form to add entries, or navigate to another month.',
                      style: TextStyle(fontSize: 11, color: AppColors.muted)),
                ])),
              )
            else
              LayoutBuilder(builder: (_, tableConstraints) {
                if (tableConstraints.maxWidth < 640) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: orders.map((o) => Container(
                      margin: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        border: Border.all(color: AppColors.border),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Text(o.createdAt != null ? _fmtDate(o.createdAt!) : '—',
                              style: TextStyle(fontSize: 11, color: AppColors.muted,
                                  fontFeatures: const [FontFeature('tnum')])),
                          const Spacer(),
                          _payStatusChip(o.paymentStatus),
                        ]),
                        const SizedBox(height: 4),
                        Text(o.customerName,
                            style: TextStyle(fontSize: 13, color: AppColors.text,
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
                              style: TextStyle(fontSize: 13, color: AppColors.accent2,
                                  fontWeight: FontWeight.w600, fontFeatures: const [FontFeature('tnum')])),
                          const SizedBox(width: 12),
                          Text('${o.quantity} gal',
                              style: TextStyle(fontSize: 12, color: AppColors.text2)),
                        ]),
                      ]),
                    )).toList(),
                  );
                }
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: tableConstraints.maxWidth),
                    child: DataTable(
                      headingRowColor: WidgetStateProperty.all(AppColors.surface2),
                      dataRowColor: WidgetStateProperty.all(AppColors.surface),
                      columnSpacing: 16,
                      horizontalMargin: 16,
                      columns: [
                        DataColumn(label: Text('Date',     style: _colStyle())),
                        DataColumn(label: Text('Customer', style: _colStyle())),
                        DataColumn(label: Text('Type',     style: _colStyle())),
                        DataColumn(label: Text('Category', style: _colStyle())),
                        DataColumn(label: Text('Qty',      style: _colStyle())),
                        DataColumn(label: Text('Amount',   style: _colStyle())),
                        DataColumn(label: Text('Method',   style: _colStyle())),
                        DataColumn(label: Text('Payment',  style: _colStyle())),
                      ],
                      rows: orders.map((o) => DataRow(cells: [
                        DataCell(Text(
                            o.createdAt != null ? _fmtDate(o.createdAt!) : '—',
                            style: TextStyle(fontSize: 11, color: AppColors.muted,
                                fontFeatures: const [FontFeature('tnum')]))),
                        DataCell(ConstrainedBox(
                            constraints: const BoxConstraints(minWidth: 140),
                            child: Text(o.customerName,
                                style: TextStyle(fontSize: 12, color: AppColors.text,
                                    fontWeight: FontWeight.w500),
                                overflow: TextOverflow.ellipsis))),
                        DataCell(Text(o.type,
                            style: TextStyle(fontSize: 11, color: AppColors.text2))),
                        DataCell(Text(o.orderCategory,
                            style: TextStyle(fontSize: 11, color: AppColors.text2))),
                        DataCell(Text('${o.quantity}',
                            style: TextStyle(fontSize: 12, color: AppColors.text,
                                fontFeatures: const [FontFeature('tnum')]))),
                        DataCell(Text('₱${o.amount.toStringAsFixed(0)}',
                            style: TextStyle(fontSize: 12, color: AppColors.accent2,
                                fontWeight: FontWeight.w600, fontFeatures: const [FontFeature('tnum')]))),
                        DataCell(Text(o.paymentMethod,
                            style: TextStyle(fontSize: 11, color: AppColors.text2))),
                        DataCell(_payStatusChip(o.paymentStatus)),
                      ])).toList(),
                    ),
                  ),
                );
              }),
          ]),
        );
      },
    );
  }

  // ── Widget helpers ────────────────────────────────────────────────────────────

  Widget _label(String text) => Text(text,
      style: TextStyle(fontSize: 11, color: AppColors.text2,
          fontWeight: FontWeight.w500));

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
          items: options.map((o) => DropdownMenuItem(value: o,
              child: Text(o, style: TextStyle(color: AppColors.text)))).toList(),
          onChanged: onChanged,
        ),
      );

  InputDecoration _inputDeco(String hint) => InputDecoration(
    hintText: hint,
    hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
    filled: true,
    fillColor: AppColors.surface2,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: AppColors.border)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: AppColors.border)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: AppColors.accent, width: 1.5)),
  );

  TextStyle _colStyle() => TextStyle(
      fontSize: 10, color: AppColors.muted,
      fontWeight: FontWeight.w600, letterSpacing: 0.5);

  Widget _logChip(String label) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: AppColors.surface2,
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(label, style: TextStyle(fontSize: 10, color: AppColors.text2)),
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
          style: TextStyle(fontSize: 10, color: color, fontWeight: FontWeight.w600)),
    );
  }

  String _fmtDate(DateTime dt) {
    const months = ['Jan','Feb','Mar','Apr','May','Jun',
                    'Jul','Aug','Sep','Oct','Nov','Dec'];
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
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
