import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/payments/payment_collection_error.dart';
import 'package:flutter_application_1/core/payments/payment_request_id.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/utils/money_input.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

typedef CollectPaymentSubmitter =
    Future<Map<String, dynamic>> Function({
      required List<String> orderIds,
      required String paymentMethod,
      required double amountReceived,
      required double expectedOutstanding,
      required String requestId,
      String? gcashRefNumber,
      double? cashTendered,
    });

/// Shared staff collection dialog used by Orders, Customers, and Delivery.
Future<bool> showCollectPaymentDialog({
  required BuildContext context,
  required String customerName,
  required List<OrderModel> orders,
  CollectPaymentSubmitter submitPayment = FirestoreService.collectPayment,
}) async {
  if (orders.isEmpty) return false;
  final phone = MediaQuery.sizeOf(context).width < 600;
  Widget body() => _CollectPaymentContent(
    customerName: customerName,
    orders: orders,
    submitPayment: submitPayment,
  );
  if (phone) {
    return await showModalBottomSheet<bool>(
          context: context,
          isDismissible: false,
          enableDrag: false,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (ctx) {
            final m = MediaQuery.of(ctx);
            final height =
                m.size.height - m.viewInsets.bottom - m.viewPadding.top;
            return AnimatedPadding(
              duration: const Duration(milliseconds: 180),
              padding: EdgeInsets.only(bottom: m.viewInsets.bottom),
              child: SafeArea(
                top: false,
                child: SizedBox(
                  height: math.max(320, height - 8),
                  child: Material(
                    color: AppColors.surface,
                    clipBehavior: Clip.antiAlias,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(24),
                    ),
                    child: body(),
                  ),
                ),
              ),
            );
          },
        ) ??
        false;
  }
  return await showGeneralDialog<bool>(
        context: context,
        barrierDismissible: false,
        barrierLabel: 'Collect Payment',
        barrierColor: Colors.black54,
        transitionDuration: const Duration(milliseconds: 180),
        transitionBuilder: (_, a, _, child) => FadeTransition(
          opacity: a,
          child: ScaleTransition(
            scale: Tween<double>(begin: .96, end: 1).animate(a),
            child: child,
          ),
        ),
        pageBuilder: (ctx, _, _) {
          final m = MediaQuery.of(ctx);
          final h =
              m.size.height - m.viewInsets.bottom - m.viewPadding.vertical - 32;
          return AnimatedPadding(
            duration: const Duration(milliseconds: 180),
            padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + m.viewInsets.bottom),
            child: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: 560,
                    maxHeight: math.max(320, math.min(680, h)),
                  ),
                  child: Material(
                    color: AppColors.surface,
                    elevation: 20,
                    clipBehavior: Clip.antiAlias,
                    borderRadius: BorderRadius.circular(24),
                    child: body(),
                  ),
                ),
              ),
            ),
          );
        },
      ) ??
      false;
}

class _CollectPaymentContent extends StatefulWidget {
  final String customerName;
  final List<OrderModel> orders;
  final CollectPaymentSubmitter submitPayment;
  const _CollectPaymentContent({
    required this.customerName,
    required this.orders,
    required this.submitPayment,
  });
  @override
  State<_CollectPaymentContent> createState() => _CollectPaymentContentState();
}

class _CollectPaymentContentState extends State<_CollectPaymentContent> {
  late List<OrderModel> _orders;
  late List<bool> _selected;
  late final String _requestId;
  final _tender = TextEditingController(),
      _partialCtrl = TextEditingController(),
      _gcash = TextEditingController();
  String _method = 'Cash';
  double _cash = 0, _partialAmount = 0;
  bool _partial = false, _saving = false;
  String? _error;

  Iterable<OrderModel> get _chosen sync* {
    for (var i = 0; i < _orders.length; i++) {
      if (_selected[i]) yield _orders[i];
    }
  }

  int get _count => _selected.where((v) => v).length;
  double get _total => _chosen.fold(0, (v, o) => v + o.balanceDue);
  double get _original => _chosen.fold(0, (v, o) => v + o.amount);
  double get _paid => _chosen.fold(0, (v, o) => v + o.amountPaid);
  bool get _isGcash => _method == 'GCash';

  @override
  void initState() {
    super.initState();
    _orders = List.of(widget.orders);
    _selected = List.filled(_orders.length, true);
    _requestId = newPaymentRequestId();
    _tender.addListener(_readTender);
    _partialCtrl.addListener(_readPartial);
  }

  void _readTender() => setState(() {
    _cash = _number(_tender.text);
    _error = null;
  });
  void _readPartial() => setState(() {
    _partialAmount = _number(_partialCtrl.text);
    _error = null;
  });
  double _number(String value) =>
      double.tryParse(value.replaceAll(',', '')) ?? 0;
  @override
  void dispose() {
    _tender.removeListener(_readTender);
    _partialCtrl.removeListener(_readPartial);
    _tender.dispose();
    _partialCtrl.dispose();
    _gcash.dispose();
    super.dispose();
  }

  bool _validRef() => RegExp(r'^\d{10,13}$').hasMatch(_gcash.text.trim());
  String? _partialError(double total) {
    if (!_partial) return null;
    if (_partialAmount <= 0) return 'Enter the amount received.';
    if (_partialAmount >= total) {
      return 'That covers the full balance — turn off Partial payment.';
    }
    return null;
  }

  String? _cashError(double total) => _isGcash || _partial
      ? null
      : tenderError(_cash, total, FirestoreService.pricingNotifier.value);

  Future<void> _confirm() async {
    setState(() {
      _error = null;
      _saving = true;
    });
    final ids = _chosen.map((o) => o.id!).toList(), total = _total;
    final validation = ids.isEmpty
        ? 'Select at least one order.'
        : _isGcash && !_validRef()
        ? 'Enter a valid 10–13 digit GCash reference.'
        : _cashError(total) ?? _partialError(total);
    if (validation != null) {
      setState(() {
        _saving = false;
        _error = validation;
      });
      return;
    }
    final amount = _partial ? _partialAmount : total;
    final nav = Navigator.of(context),
        messenger = ScaffoldMessenger.of(context);
    try {
      final result = await widget.submitPayment(
        orderIds: ids,
        paymentMethod: _method,
        amountReceived: amount,
        expectedOutstanding: total,
        requestId: _requestId,
        gcashRefNumber: _isGcash ? _gcash.text.trim() : null,
        cashTendered: !_isGcash ? (_partial ? amount : _cash) : null,
      );
      if (!mounted) return;
      nav.pop(true);
      final remaining =
          (result['remainingAfter'] as num?)?.toDouble() ??
          (total - amount).clamp(0, double.infinity);
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: AppColors.accent2,
          content: Text(
            remaining > 0
                ? 'Payment ${pesoFmt(amount)} recorded. Remaining balance ${pesoFmt(remaining)}.'
                : 'Selected outstanding balance settled.',
          ),
        ),
      );
    } catch (e) {
      final failure = classifyPaymentCollectionFailure(e);
      if (failure.kind == PaymentCollectionFailureKind.staleBalance) {
        await _refreshOrders();
        if (!mounted) return;
        if (_partial && _partialAmount >= _total) _partialCtrl.clear();
      }
      if (mounted) {
        setState(() {
          _saving = false;
          _error = failure.message;
        });
      }
    }
  }

  Future<void> _refreshOrders() async {
    final chosen = _chosen.map((o) => o.id).whereType<String>().toSet();
    try {
      final snaps = await Future.wait([
        for (final o in _orders) FirestoreService.orders.doc(o.id!).get(),
      ]);
      if (!mounted) return;
      final fresh = [
        for (final s in snaps)
          if (s.exists)
            OrderModel.fromMap(
              s.id,
              Map<String, dynamic>.from(s.data() as Map),
            ),
      ].where((o) => o.paymentStatus == 'Unpaid' && o.balanceDue > 0).toList();
      setState(() {
        _orders = fresh;
        _selected = [for (final o in fresh) chosen.contains(o.id)];
      });
    } catch (_) {
      debugPrint('[collectPayment] authoritative balance refresh failed');
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = _total, amount = _partial ? _partialAmount : _total;
    final remaining = (total - amount).clamp(0, double.infinity).toDouble();
    final cashError = _cashError(total), partialError = _partialError(total);
    final change =
        !_isGcash &&
            !_partial &&
            _cash >= total &&
            total > 0 &&
            cashError == null
        ? _cash - total
        : null;
    final canPay =
        !_saving &&
        _count > 0 &&
        total > 0 &&
        (_isGcash
            ? _validRef()
            : _partial || (cashError == null && _cash >= total)) &&
        (!_partial || partialError == null);
    return Column(
      children: [
        _header(),
        Divider(height: 1, color: AppColors.border),
        Expanded(
          child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            children: [
              _ordersBox(),
              const SizedBox(height: 14),
              _balanceBox(total),
              const SizedBox(height: 18),
              const Text(
                'Payment',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: _methodButton('Cash', Icons.money_rounded)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _methodButton(
                      'GCash',
                      Icons.account_balance_wallet_outlined,
                    ),
                  ),
                ],
              ),
              SwitchListTile.adaptive(
                value: _partial,
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Partial payment',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  'Keep the remaining balance unpaid.',
                  style: TextStyle(fontSize: 13, color: AppColors.muted),
                ),
                onChanged: _saving
                    ? null
                    : (v) => setState(() {
                        _partial = v;
                        _error = null;
                        if (!v) _partialCtrl.clear();
                      }),
              ),
              if (_partial)
                _moneyField(
                  _partialCtrl,
                  'Amount received now',
                  partialError ??
                      (_partialAmount > 0
                          ? 'Remaining balance: ${pesoFmt(remaining)}'
                          : null),
                  partialError != null && _partialAmount > 0,
                ),
              if (!_isGcash && !_partial) ...[
                _moneyField(
                  _tender,
                  'Cash tendered',
                  cashError,
                  cashError != null && _cash > 0,
                ),
                if (change != null) ...[
                  const SizedBox(height: 10),
                  _valueBanner('Change', change),
                ],
              ],
              if (_isGcash)
                TextField(
                  controller: _gcash,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  maxLength: 13,
                  decoration: _decoration(
                    'GCash reference number',
                    hint: '10–13 digits',
                  ).copyWith(counterText: ''),
                  onChanged: (_) => setState(() => _error = null),
                ),
              if (_count > 0 && total > 0) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.surface2,
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    children: [
                      _summary('Amount to record', amount, strong: true),
                      if (!_isGcash && !_partial && _cash > 0)
                        _summary('Cash tendered', _cash),
                      _summary(
                        'Remaining after payment',
                        remaining,
                        strong: true,
                        color: _partial ? AppColors.warn : AppColors.accent2,
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        Divider(height: 1, color: AppColors.border),
        _footer(canPay, amount),
      ],
    );
  }

  Widget _header() => Padding(
    padding: const EdgeInsets.fromLTRB(20, 16, 12, 14),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Collect Payment',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 2),
              Text(
                widget.customerName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, color: AppColors.muted),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: AppColors.accent2.withValues(alpha: .1),
            borderRadius: BorderRadius.circular(99),
          ),
          child: Text(
            '$_count selected',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppColors.accent2,
            ),
          ),
        ),
        IconButton(
          tooltip: 'Close',
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          icon: const Icon(Icons.close_rounded),
        ),
      ],
    ),
  );

  Widget _ordersBox() => Container(
    decoration: BoxDecoration(
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(12),
    ),
    child: ExpansionTile(
      initiallyExpanded: _orders.length == 1,
      tilePadding: const EdgeInsets.symmetric(horizontal: 14),
      childrenPadding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      title: Text(
        _orders.length == 1 ? 'Selected order' : 'Order breakdown',
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      ),
      subtitle: Text(
        '$_count of ${_orders.length} selected',
        style: TextStyle(fontSize: 12, color: AppColors.muted),
      ),
      children: [for (var i = 0; i < _orders.length; i++) _orderTile(i)],
    ),
  );

  Widget _orderTile(int i) {
    final o = _orders[i];
    return CheckboxListTile(
      value: _selected[i],
      dense: true,
      controlAffinity: ListTileControlAffinity.leading,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      onChanged: _saving
          ? null
          : (v) => setState(() {
              _selected[i] = v ?? false;
              _error = null;
            }),
      title: Text(
        '${_date(o.createdAt)} · ${o.categoryLabel} × ${o.quantity}',
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        'Original ${pesoFmt(o.amount)} · Paid ${pesoFmt(o.amountPaid)}',
        style: TextStyle(fontSize: 12, color: AppColors.muted),
      ),
      secondary: Text(
        pesoFmt(o.balanceDue),
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: AppColors.danger,
          fontFeatures: const [FontFeature('tnum')],
        ),
      ),
    );
  }

  Widget _balanceBox(double total) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.danger.withValues(alpha: .06),
      border: Border.all(color: AppColors.danger.withValues(alpha: .22)),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      children: [
        _summary('Original selected total', _original),
        _summary('Previously confirmed payments', _paid),
        const SizedBox(height: 8),
        Divider(height: 1, color: AppColors.danger.withValues(alpha: .2)),
        const SizedBox(height: 10),
        _summary(
          'Current outstanding balance',
          total,
          strong: true,
          prominent: true,
          color: AppColors.danger,
        ),
      ],
    ),
  );

  Widget _footer(bool canPay, double amount) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_error != null) ...[
              Container(
                key: const Key('collect-payment-error'),
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.danger.withValues(alpha: .08),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      size: 18,
                      color: AppColors.danger,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _error!,
                        softWrap: true,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.3,
                          color: AppColors.danger,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
            Row(
              children: [
                TextButton(
                  onPressed: _saving
                      ? null
                      : () => Navigator.pop(context, false),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.accent2,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: AppColors.accent2.withValues(
                          alpha: .4,
                        ),
                        shape: const StadiumBorder(),
                      ),
                      onPressed: canPay ? _confirm : null,
                      icon: _saving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.check_circle_rounded, size: 18),
                      label: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          _saving
                              ? 'Processing…'
                              : 'Confirm Payment ${pesoFmt(amount)}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _methodButton(String method, IconData icon) {
    final selected = _method == method;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: _saving
            ? null
            : () => setState(() {
                _method = method;
                _error = null;
              }),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: selected
                ? AppColors.accent2.withValues(alpha: .12)
                : AppColors.surface2,
            border: Border.all(
              color: selected ? AppColors.accent2 : AppColors.border,
              width: selected ? 1.5 : 1,
            ),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 17,
                color: selected ? AppColors.accent2 : AppColors.muted,
              ),
              const SizedBox(width: 6),
              Text(
                method,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? AppColors.accent2 : AppColors.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _moneyField(
    TextEditingController c,
    String label,
    String? helper,
    bool error,
  ) => TextField(
    controller: c,
    keyboardType: TextInputType.number,
    inputFormatters: [const TenderInputFormatter()],
    decoration: _decoration(label).copyWith(
      prefixText: '₱',
      helperText: helper,
      helperMaxLines: 2,
      helperStyle: TextStyle(color: error ? AppColors.danger : AppColors.muted),
    ),
  );
  InputDecoration _decoration(String label, {String? hint}) => InputDecoration(
    labelText: label,
    hintText: hint,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
  );
  Widget _valueBanner(String label, double value) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
    decoration: BoxDecoration(
      color: AppColors.accent2.withValues(alpha: .08),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(
      children: [
        Text(label, style: TextStyle(fontSize: 13, color: AppColors.muted)),
        const Spacer(),
        Text(
          pesoFmt(value),
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: AppColors.accent2,
          ),
        ),
      ],
    ),
  );
  Widget _summary(
    String label,
    double amount, {
    Color? color,
    bool strong = false,
    bool prominent = false,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: prominent ? 15 : 13,
              fontWeight: strong ? FontWeight.w700 : FontWeight.w400,
              color: strong ? AppColors.text : AppColors.muted,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Text(
          pesoFmt(amount),
          style: TextStyle(
            fontSize: prominent
                ? 22
                : strong
                ? 16
                : 13,
            fontWeight: strong ? FontWeight.w800 : FontWeight.w600,
            color: color ?? AppColors.text,
            fontFeatures: const [FontFeature('tnum')],
          ),
        ),
      ],
    ),
  );
  String _date(DateTime? d) => d == null ? '—' : '${d.month}/${d.day}';
}
