import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/payments/payment_request_id.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/core/utils/money_input.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

/// Shows a dialog that lets staff collect payment for one or more unpaid orders.
Future<bool> showCollectPaymentDialog({
  required BuildContext context,
  required String customerName,
  required List<OrderModel> orders,
}) async {
  if (orders.isEmpty) return false;
  final isPhone = MediaQuery.sizeOf(context).width < 600;

  if (isPhone) {
    return await showModalBottomSheet<bool>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.92,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        expand: false,
        builder: (_, sc) => Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: const BorderRadius.only(
              topLeft:  Radius.circular(24),
              topRight: Radius.circular(24),
            ),
          ),
          child: Column(children: [
            const SizedBox(height: 12),
            Center(
              child: Container(
                width: 36, height: 4,
                decoration: BoxDecoration(
                  color: AppColors.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Expanded(
              child: _CollectPaymentContent(
                customerName: customerName,
                orders: orders,
                scrollController: sc,
              ),
            ),
          ]),
        ),
      ),
    ) ?? false;
  }

  return await showGeneralDialog<bool>(
    context: context,
    barrierDismissible: false,
    barrierLabel: '',
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 220),
    transitionBuilder: (ctx2, anim, sec, child) => FadeTransition(
      opacity: anim,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.92, end: 1.0).animate(
          CurvedAnimation(parent: anim, curve: Curves.easeOutCubic),
        ),
        child: child,
      ),
    ),
    pageBuilder: (ctx3, a1, a2) => Center(
      child: Material(
        color: Colors.transparent,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500, maxHeight: 640),
          child: Container(
            margin: const EdgeInsets.all(24),
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(24),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.18),
                  blurRadius: 32,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: _CollectPaymentContent(
              customerName: customerName,
              orders: orders,
            ),
          ),
        ),
      ),
    ),
  ) ?? false;
}

// ─────────────────────────────────────────────────────────────────────────────

class _CollectPaymentContent extends StatefulWidget {
  final String customerName;
  final List<OrderModel> orders;
  final ScrollController? scrollController;

  const _CollectPaymentContent({
    required this.customerName,
    required this.orders,
    this.scrollController,
  });

  @override
  State<_CollectPaymentContent> createState() => _CollectPaymentContentState();
}

class _CollectPaymentContentState extends State<_CollectPaymentContent> {
  late List<OrderModel> _orders;
  late List<bool> _selected;
  late final String _requestId;
  String  _paymentMethod = 'Cash';
  final   _tenderCtrl    = TextEditingController();
  final   _gcashRefCtrl  = TextEditingController();
  double  _cashTendered  = 0;
  // Partial payment: staff record what the customer could pay now; the
  // orders stay Unpaid until the balance is cleared.
  bool    _partial       = false;
  final   _partialCtrl   = TextEditingController();
  double  _partialAmt    = 0;
  bool    _saving        = false;
  String? _error;

  double get _selectedTotal => [
    for (int i = 0; i < _orders.length; i++)
      if (_selected[i]) _orders[i].balanceDue,
  ].fold(0.0, (a, b) => a + b);

  double get _selectedOriginal => [
    for (int i = 0; i < _orders.length; i++)
      if (_selected[i]) _orders[i].amount,
  ].fold(0.0, (a, b) => a + b);

  double get _selectedPreviouslyPaid => [
    for (int i = 0; i < _orders.length; i++)
      if (_selected[i]) _orders[i].amountPaid,
  ].fold(0.0, (a, b) => a + b);

  String? _partialErr(double total) {
    if (!_partial) return null;
    if (_partialAmt <= 0) return 'Enter the amount received.';
    if (_partialAmt >= total) {
      return 'That covers the full balance — turn off Partial payment.';
    }
    return null;
  }

  bool get _isGcash => _paymentMethod == 'GCash';

  bool _isRefValid(String v) => RegExp(r'^\d{10,13}$').hasMatch(v.trim());

  String? _tErr(double total) {
    if (_isGcash || _partial) return null;
    return tenderError(_cashTendered, total, FirestoreService.pricingNotifier.value);
  }

  @override
  void initState() {
    super.initState();
    _orders = List.of(widget.orders);
    _selected = List.filled(_orders.length, true);
    _requestId = newPaymentRequestId();
    _tenderCtrl.addListener(() {
      final raw = _tenderCtrl.text.replaceAll(',', '');
      setState(() => _cashTendered = double.tryParse(raw) ?? 0);
    });
    _partialCtrl.addListener(() {
      final raw = _partialCtrl.text.replaceAll(',', '');
      setState(() => _partialAmt = double.tryParse(raw) ?? 0);
    });
  }

  @override
  void dispose() {
    _tenderCtrl.dispose();
    _partialCtrl.dispose();
    _gcashRefCtrl.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    setState(() { _error = null; _saving = true; });
    final selectedIds = [
      for (int i = 0; i < _orders.length; i++)
        if (_selected[i]) _orders[i].id!,
    ];
    final total = _selectedTotal;
    if (selectedIds.isEmpty) {
      setState(() { _saving = false; _error = 'Select at least one order.'; });
      return;
    }
    if (_isGcash && !_isRefValid(_gcashRefCtrl.text)) {
      setState(() {
        _saving = false;
        _error  = 'Enter a valid 10–13 digit GCash reference.';
      });
      return;
    }
    final tErrMsg = _tErr(total);
    if (!_isGcash && tErrMsg != null) {
      setState(() { _saving = false; _error = tErrMsg; });
      return;
    }
    final pErrMsg = _partialErr(total);
    if (pErrMsg != null) {
      setState(() { _saving = false; _error = pErrMsg; });
      return;
    }

    final nav = Navigator.of(context);
    final msg = ScaffoldMessenger.of(context);

    try {
      final amountToRecord = _partial ? _partialAmt : total;
      final result = await FirestoreService.collectPayment(
        orderIds:       selectedIds,
        paymentMethod:  _paymentMethod,
        amountReceived: amountToRecord,
        expectedOutstanding: total,
        requestId: _requestId,
        gcashRefNumber: _isGcash ? _gcashRefCtrl.text.trim() : null,
        cashTendered: !_isGcash
            ? (_partial ? amountToRecord : _cashTendered)
            : null,
      );
      if (mounted) {
        nav.pop(true);
        final remaining = (result['remainingAfter'] as num?)?.toDouble() ??
            (total - amountToRecord).clamp(0, double.infinity);
        msg.showSnackBar(SnackBar(
          content: Text(remaining > 0
              ? 'Payment ${pesoFmt(amountToRecord)} recorded. '
                'Remaining balance ${pesoFmt(remaining)}.'
              : 'Selected outstanding balance settled.'),
          backgroundColor: AppColors.accent2,
        ));
      }
    } catch (e) {
      final message = friendlyError(e);
      await _refreshOrders();
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '$message The displayed balances have been refreshed.';
        });
      }
    }
  }

  Future<void> _refreshOrders() async {
    final selectedIds = <String>{
      for (int i = 0; i < _orders.length; i++)
        if (_selected[i] && _orders[i].id != null) _orders[i].id!,
    };
    try {
      final snaps = await Future.wait([
        for (final order in _orders)
          FirestoreService.orders.doc(order.id!).get(),
      ]);
      if (!mounted) return;
      final fresh = <OrderModel>[
        for (final snap in snaps)
          if (snap.exists)
            OrderModel.fromMap(
              snap.id,
              Map<String, dynamic>.from(snap.data() as Map),
            ),
      ].where((order) =>
          order.paymentStatus == 'Unpaid' && order.balanceDue > 0).toList();
      setState(() {
        _orders = fresh;
        _selected = [
          for (final order in fresh) selectedIds.contains(order.id),
        ];
      });
    } catch (_) {
      // Keep the last visible snapshot; the actionable callable error remains.
    }
  }

  @override
  Widget build(BuildContext context) {
    final total  = _selectedTotal;
    final change = (!_isGcash && !_partial && _cashTendered > 0 && _cashTendered >= total)
        ? _cashTendered - total
        : null;
    final tErrMsg = _tErr(total);
    final pErrMsg = _partialErr(total);
    final canPay  = !_saving && _selected.contains(true) && total > 0 &&
        (_isGcash ? _isRefValid(_gcashRefCtrl.text)
                  : _partial || (tErrMsg == null && _cashTendered >= total)) &&
        (!_partial || pErrMsg == null);

    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 0),
      child: ListView(
        controller: widget.scrollController,
        padding: const EdgeInsets.all(4),
        shrinkWrap: widget.scrollController == null,
        children: [
          // ── Header ─────────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
            child: Row(children: [
              Container(
                width: 44, height: 44,
                decoration: BoxDecoration(
                  color: AppColors.danger.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.payments_outlined,
                    size: 22, color: AppColors.danger),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Collect Payment',
                        style: TextStyle(
                            fontSize: 18, fontWeight: FontWeight.w700)),
                    Text(widget.customerName,
                        style: AppTextStyles.bodySmall
                            .copyWith(color: AppColors.muted)),
                  ],
                ),
              ),
            ]),
          ),

          const SizedBox(height: 16),

          // ── Order checklist ─────────────────────────────────────────────
          ...List.generate(_orders.length, (i) {
            final o = _orders[i];
            return CheckboxListTile(
              value: _selected[i],
              onChanged: _saving
                  ? null
                  : (v) => setState(() => _selected[i] = v ?? false),
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(
                '${_fmtDate(o.createdAt)} · ${o.categoryLabel} × ${o.quantity}',
                style: const TextStyle(fontSize: 13),
              ),
              subtitle: Text(
                'Original ${pesoFmt(o.amount)} · Previously paid ${pesoFmt(o.amountPaid)}\n'
                'Current outstanding ${pesoFmt(o.balanceDue)}',
                style:
                    TextStyle(fontSize: 11, color: AppColors.muted),
              ),
              secondary: Text(
                pesoFmt(o.balanceDue),
                style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppColors.danger,
                    fontFeatures:
                        const [FontFeature('tnum')]),
              ),
            );
          }),

          const Divider(height: 24),

          // ── Total ────────────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(children: [
              Expanded(child: Column(children: [
                _summaryRow('Original selected total', _selectedOriginal),
                _summaryRow('Previously paid', _selectedPreviouslyPaid),
                _summaryRow('Combined outstanding', total,
                    valueColor: AppColors.danger, strong: true),
              ])),
            ]),
          ),

          const SizedBox(height: 16),

          // ── Payment method ────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(children: [
              Expanded(
                  child: _methodBtn(
                      'Cash', Icons.money_rounded)),
              const SizedBox(width: 8),
              Expanded(
                  child: _methodBtn('GCash',
                      Icons.account_balance_wallet_outlined)),
            ]),
          ),

          const SizedBox(height: 4),

          // ── Partial payment ──────────────────────────────────────────────
          SwitchListTile(
            value: _partial,
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            title: const Text('Partial payment',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            subtitle: Text(
                'Order stays Unpaid until the balance is paid. '
                'Stamps are given only when fully paid.',
                style: TextStyle(fontSize: 12, color: AppColors.muted)),
            onChanged: _saving ? null : (v) => setState(() {
              _partial = v;
              _error = null;
              if (!v) _partialCtrl.clear();
            }),
          ),
          if (_partial) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: TextField(
                controller: _partialCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: [const TenderInputFormatter()],
                decoration: InputDecoration(
                  labelText: 'Amount received now',
                  hintText: '0',
                  prefixText: '₱',
                  helperText: pErrMsg ?? (_partialAmt > 0
                      ? 'Remaining balance: ${pesoFmt(total - _partialAmt)}'
                      : null),
                  helperStyle: TextStyle(fontSize: 12,
                      color: pErrMsg != null && _partialAmt > 0
                          ? AppColors.danger : AppColors.muted),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8)),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 12),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],

          const SizedBox(height: 8),

          // ── Cash: tender + change ─────────────────────────────────────────
          if (!_isGcash && !_partial) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: TextField(
                controller: _tenderCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: [const TenderInputFormatter()],
                decoration: InputDecoration(
                  labelText: 'Cash Tendered',
                  hintText: '0',
                  prefixText: '₱',
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8)),
                  enabledBorder: OutlineInputBorder(
                      borderSide:
                          BorderSide(color: AppColors.border),
                      borderRadius: BorderRadius.circular(8)),
                  focusedBorder: OutlineInputBorder(
                      borderSide: BorderSide(
                          color: AppColors.accent, width: 1.5),
                      borderRadius: BorderRadius.circular(8)),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 12),
                ),
              ),
            ),
            if (tErrMsg != null)
              Padding(
                padding:
                    const EdgeInsets.fromLTRB(4, 4, 4, 0),
                child: Text(tErrMsg,
                    style: TextStyle(
                        fontSize: 11,
                        color: AppColors.danger)),
              ),
            if (change != null && tErrMsg == null) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppColors.accent2
                        .withValues(alpha: 0.08),
                    border: Border.all(
                        color: AppColors.accent2
                            .withValues(alpha: 0.3)),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(children: [
                    Icon(Icons.change_circle_outlined,
                        size: 14, color: AppColors.accent2),
                    const SizedBox(width: 6),
                    Text('Change',
                        style: TextStyle(
                            fontSize: 12,
                            color: AppColors.muted)),
                    const Spacer(),
                    Text(
                      pesoFmt(change),
                      style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: AppColors.accent2,
                          fontFeatures: const [
                            FontFeature('tnum')
                          ]),
                    ),
                  ]),
                ),
              ),
            ],
          ],

          // ── GCash ref field ───────────────────────────────────────────────
          if (_isGcash) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: TextField(
                controller: _gcashRefCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly
                ],
                maxLength: 13,
                decoration: InputDecoration(
                  labelText: 'GCash Reference Number',
                  hintText: '10–13 digits',
                  counterText: '',
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8)),
                  enabledBorder: OutlineInputBorder(
                      borderSide:
                          BorderSide(color: AppColors.border),
                      borderRadius: BorderRadius.circular(8)),
                  focusedBorder: OutlineInputBorder(
                      borderSide: BorderSide(
                          color: AppColors.accent, width: 1.5),
                      borderRadius: BorderRadius.circular(8)),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 12),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
          ],

          if (_selected.contains(true) && total > 0) ...[
            const SizedBox(height: 12),
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 4),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surface2,
                border: Border.all(color: AppColors.border),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(children: [
                _summaryRow(
                  'Amount to record',
                  _partial ? _partialAmt : total,
                  strong: true,
                ),
                if (!_isGcash && !_partial && _cashTendered > 0)
                  _summaryRow('Cash tendered', _cashTendered),
                _summaryRow(
                  'Remaining after payment',
                  (total - (_partial ? _partialAmt : total))
                      .clamp(0, double.infinity),
                  valueColor: _partial ? AppColors.warn : AppColors.accent2,
                  strong: true,
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _partial
                        ? 'The remaining balance stays unpaid until it is settled.'
                        : 'This settles the selected outstanding balance after server verification.',
                    style: TextStyle(fontSize: 11, color: AppColors.muted),
                  ),
                ),
              ]),
            ),
          ],

          if (_error != null) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(_error!,
                  style: TextStyle(
                      fontSize: 12, color: AppColors.danger)),
            ),
          ],

          const SizedBox(height: 16),

          // ── Confirm button ────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.accent2,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor:
                      AppColors.accent2.withValues(alpha: 0.4),
                  shape: const StadiumBorder(),
                  elevation: 0,
                ),
                icon: _saving
                    ? const SizedBox(
                        width: 16, height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white))
                    : const Icon(Icons.check_circle_rounded,
                        size: 18),
                label: Text(
                  _saving
                      ? 'Processing…'
                      : 'Confirm Payment ${pesoFmt(_partial ? _partialAmt : total)}',
                  style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13),
                ),
                onPressed: canPay ? _confirm : null,
              ),
            ),
          ),

          const SizedBox(height: 10),

          // ── Cancel button ─────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: SizedBox(
              width: double.infinity,
              height: 44,
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.muted,
                  shape: const StadiumBorder(),
                ),
                onPressed:
                    _saving ? null : () => Navigator.pop(context, false),
                child: const Text('Cancel',
                    style: TextStyle(
                        fontWeight: FontWeight.w500,
                        fontSize: 13)),
              ),
            ),
          ),

          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _methodBtn(String method, IconData icon) {
    final sel = _paymentMethod == method;
    return GestureDetector(
      onTap: _saving
          ? null
          : () => setState(() => _paymentMethod = method),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: sel
              ? AppColors.accent2.withValues(alpha: 0.12)
              : AppColors.surface2,
          border: Border.all(
            color: sel ? AppColors.accent2 : AppColors.border,
            width: sel ? 1.5 : 1,
          ),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon,
                size: 16,
                color: sel ? AppColors.accent2 : AppColors.muted),
            const SizedBox(width: 6),
            Text(
              method,
              style: TextStyle(
                  fontSize: 13,
                  fontWeight:
                      sel ? FontWeight.w700 : FontWeight.w400,
                  color: sel ? AppColors.accent2 : AppColors.muted),
            ),
          ],
        ),
      ),
    );
  }

  Widget _summaryRow(String label, double amount,
      {Color? valueColor, bool strong = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(children: [
        Expanded(child: Text(label,
            style: TextStyle(fontSize: 12, color: AppColors.muted))),
        Text(
          pesoFmt(amount),
          style: TextStyle(
            fontSize: strong ? 14 : 12,
            fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
            color: valueColor ?? AppColors.text,
            fontFeatures: const [FontFeature('tnum')],
          ),
        ),
      ]),
    );
  }

  String _fmtDate(DateTime? dt) {
    if (dt == null) return '—';
    return '${dt.month}/${dt.day}';
  }
}
