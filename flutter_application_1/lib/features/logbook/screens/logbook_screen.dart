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

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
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
    return StreamBuilder<QuerySnapshot>(
      stream: FirestoreService.streamLogbookOrders(),
      builder: (context, snap) {
        final docs = snap.data?.docs ?? [];
        final orders = docs
            .map((d) => OrderModel.fromMap(d.id, d.data() as Map<String, dynamic>))
            .toList()
          ..sort((a, b) {
            final ta = a.createdAt?.millisecondsSinceEpoch ?? 0;
            final tb = b.createdAt?.millisecondsSinceEpoch ?? 0;
            return tb.compareTo(ta);
          });

        return Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            border: Border.all(color: AppColors.border),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Text('Historical Records', style: AppTextStyles.cardTitle),
                Text('${orders.length} entr${orders.length == 1 ? 'y' : 'ies'}',
                    style: TextStyle(fontSize: 11, color: AppColors.muted)),
              ]),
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
                  Text('No historical records yet.',
                      style: TextStyle(fontSize: 13, color: AppColors.muted)),
                  const SizedBox(height: 4),
                  Text('Use the form to add your first backfill entry.',
                      style: TextStyle(fontSize: 11, color: AppColors.muted)),
                ])),
              )
            else
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 600),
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
                              fontFamily: 'monospace'))),
                      DataCell(SizedBox(
                          width: 120,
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
                              fontFamily: 'monospace'))),
                      DataCell(Text('₱${o.amount.toStringAsFixed(0)}',
                          style: TextStyle(fontSize: 12, color: AppColors.accent2,
                              fontWeight: FontWeight.w600, fontFamily: 'monospace'))),
                      DataCell(Text(o.paymentMethod,
                          style: TextStyle(fontSize: 11, color: AppColors.text2))),
                      DataCell(_payStatusChip(o.paymentStatus)),
                    ])).toList(),
                  ),
                ),
              ),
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
