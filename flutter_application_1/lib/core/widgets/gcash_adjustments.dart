import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/paging/paged_query.dart';
import 'package:flutter_application_1/core/widgets/page_nav.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/services/ledger_calc.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/core/utils/money_input.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

/// GCash overpayments and refunds of cancelled paid orders.
///
/// Overpayment: Unverified → staff verify the ref → "Confirm overpayment"
/// (order Paid, +amountSent GCash) → "Change given ₱X" (−change, cash).
/// Refund: staff cancel a paid order → refundStatus Pending → "Mark refunded"
/// (−amount, Cash or GCash with ref). Every step is a payments[] entry, so
/// LedgerCalc counts each movement on the day it happened.

bool hasGcashAdjustment(OrderModel o) => o.overpaid || o.refundStatus != null;

bool isAdjustmentPending(OrderModel o) =>
    (o.overpaid && o.status != 'Cancelled' && o.overpaymentStatus != 'Change given') ||
    o.refundStatus == 'Pending';

/// Money still held for the order: what a refund gives back by default.
double netReceived(OrderModel o) =>
    LedgerCalc.movementsOf(o).fold(0.0, (s, m) => s + m.amount);

Future<(String, String)> _me() async {
  final uid  = AuthService.currentUser?.uid ?? '';
  final name = await AuthService.getDisplayName() ?? '';
  return (uid, name);
}

Future<void> _run(BuildContext context, Future<void> Function() action,
    String done) async {
  final msg = ScaffoldMessenger.of(context);
  try {
    await action();
    msg.showSnackBar(SnackBar(content: Text(done), backgroundColor: AppColors.accent2));
  } catch (e) {
    msg.showSnackBar(SnackBar(content: Text(friendlyError(e)), backgroundColor: AppColors.danger));
  }
}

/// Status line + the next action for one order. Empty when nothing applies.
class GcashOrderActions extends StatefulWidget {
  final OrderModel order;
  const GcashOrderActions({super.key, required this.order});

  @override
  State<GcashOrderActions> createState() => _GcashOrderActionsState();
}

class _GcashOrderActionsState extends State<GcashOrderActions> {
  bool _busy = false;

  Future<void> _act(Future<void> Function(String uid, String name) f, String done) async {
    setState(() => _busy = true);
    final (uid, name) = await _me();
    if (!mounted) return;
    await _run(context, () => f(uid, name), done);
    if (mounted) setState(() => _busy = false);
  }

  Widget _line(IconData icon, String text, Color color) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 14, color: color),
      const SizedBox(width: 6),
      Expanded(child: Text(text, style: AppTextStyles.labelMd.copyWith(color: color))),
    ],
  );

  Widget _btn(String label, VoidCallback? onTap) => SizedBox(
    height: 44,
    child: OutlinedButton(
      onPressed: _busy ? null : onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.accent,
        side: BorderSide(color: AppColors.accent.withValues(alpha: 0.5)),
        shape: const StadiumBorder(),
      ),
      child: _busy
          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
          : Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final o = widget.order;
    if (!hasGcashAdjustment(o) || o.id == null) return const SizedBox.shrink();
    final rows = <Widget>[];

    if (o.overpaid && o.status != 'Cancelled') {
      final sent = pesoFmt(o.amountSent ?? o.amount);
      final due  = pesoFmt(o.changeDue);
      switch (o.overpaymentStatus) {
        case null:
          rows.add(_line(Icons.info_outline,
              'GCash overpaid: sent $sent for ${pesoFmt(o.amount)}. Change due $due. '
              'Verify ref ${o.gcashRefNumber ?? '—'} first.', AppColors.warn));
          rows.add(_btn('Confirm overpayment', () => _act(
              (u, n) => FirestoreService.confirmGcashOverpayment(o.id!, byUid: u, byName: n),
              'Overpayment confirmed. Give $due change on hand-over.')));
        case 'Confirmed':
          rows.add(_line(Icons.payments_outlined,
              'GCash $sent received. Give $due change on '
              '${o.type == 'Pick-up' ? 'pick-up' : 'delivery'}.', AppColors.warn));
          rows.add(_btn('Change given $due', () => _act(
              (u, n) => FirestoreService.markGcashChangeGiven(o.id!, byUid: u, byName: n),
              'Change $due recorded.')));
        default:
          rows.add(_line(Icons.check_circle_outline,
              'Change given $due by ${o.changeGivenByName ?? 'staff'}'
              '${o.changeGivenAt != null ? ' · ${_fmt(o.changeGivenAt!)}' : ''}',
              AppColors.accent2));
      }
    }

    if (o.refundStatus == 'Pending') {
      rows.add(_line(Icons.undo_rounded,
          'Refund due ${pesoFmt(netReceived(o))} (cancelled paid order).', AppColors.danger));
      rows.add(_btn('Mark refunded', () => showMarkRefundedDialog(context, o)));
    } else if (o.refundStatus == 'Refunded') {
      rows.add(_line(Icons.check_circle_outline,
          'Refunded ${pesoFmt(o.refundAmount ?? 0)} via ${o.refundMethod ?? '—'}'
          '${o.refundRef != null ? ' (ref ${o.refundRef})' : ''} by ${o.refundedByName ?? 'staff'}'
          '${o.refundedAt != null ? ' · ${_fmt(o.refundedAt!)}' : ''}',
          AppColors.accent2));
    }
    if (rows.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [for (final r in rows) Padding(padding: const EdgeInsets.only(bottom: 6), child: r)],
      ),
    );
  }
}

String _fmt(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final m = d.minute.toString().padLeft(2, '0');
  return '${d.month}/${d.day} $h:$m ${d.hour < 12 ? 'AM' : 'PM'}';
}

/// "Mark refunded": method (Cash/GCash), GCash ref, amount.
Future<void> showMarkRefundedDialog(BuildContext context, OrderModel o) async {
  await showDialog<void>(
    context: context,
    builder: (_) => _RefundDialog(order: o),
  );
}

class _RefundDialog extends StatefulWidget {
  final OrderModel order;
  const _RefundDialog({required this.order});
  @override
  State<_RefundDialog> createState() => _RefundDialogState();
}

class _RefundDialogState extends State<_RefundDialog> {
  late String _method = widget.order.paymentMethod == 'GCash' ? 'GCash' : 'Cash';
  late final _amountCtrl = TextEditingController(
      text: netReceived(widget.order).toStringAsFixed(0));
  final _refCtrl = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _amountCtrl.dispose();
    _refCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final amount = double.tryParse(_amountCtrl.text.replaceAll(',', '')) ?? 0;
    final max = netReceived(widget.order);
    if (amount <= 0) return setState(() => _error = 'Enter the refunded amount.');
    if (amount > max + 0.005) {
      return setState(() => _error = 'More than was received (${pesoFmt(max)}).');
    }
    final ref = _refCtrl.text.trim();
    if (_method == 'GCash' && !RegExp(r'^\d{10,13}$').hasMatch(ref)) {
      return setState(() => _error = 'Enter the 10–13 digit GCash reference of the refund.');
    }
    setState(() { _saving = true; _error = null; });
    final (uid, name) = await _me();
    try {
      await FirestoreService.markRefunded(widget.order.id!,
          amount: amount, method: _method, gcashRef: _method == 'GCash' ? ref : null,
          byUid: uid, byName: name);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() { _saving = false; _error = friendlyError(e); });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: Text('Mark refunded · ${widget.order.displayId}',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
      content: SizedBox(
        width: 360,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Refund method', style: AppTextStyles.labelMd),
          const SizedBox(height: 6),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'Cash', label: Text('Cash')),
              ButtonSegment(value: 'GCash', label: Text('GCash')),
            ],
            selected: {_method},
            onSelectionChanged: _saving ? null : (v) => setState(() => _method = v.first),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _amountCtrl,
            keyboardType: TextInputType.number,
            inputFormatters: [const TenderInputFormatter()],
            decoration: const InputDecoration(labelText: 'Amount refunded', prefixText: '₱'),
          ),
          if (_method == 'GCash') ...[
            const SizedBox(height: 12),
            TextField(
              controller: _refCtrl,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              maxLength: 13,
              decoration: const InputDecoration(
                  labelText: 'GCash reference of the refund', counterText: ''),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(fontSize: 12, color: AppColors.danger)),
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Mark refunded'),
        ),
      ],
    );
  }
}

/// Admin/staff list of GCash overpayments and refunds, pending vs done.
Future<void> showGcashAdjustmentsDialog(BuildContext context) async {
  await showDialog<void>(context: context, builder: (_) => const _AdjustmentsDialog());
}

class _AdjustmentsDialog extends StatefulWidget {
  const _AdjustmentsDialog();
  @override
  State<_AdjustmentsDialog> createState() => _AdjustmentsDialogState();
}

class _AdjustmentsDialogState extends State<_AdjustmentsDialog> {
  final _byId = <String, OrderModel>{};
  final _pager = LocalPager<OrderModel>(pageSize: 10);
  final _subs = <StreamSubscription<QuerySnapshot>>[];
  bool _loaded = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    for (final s in [FirestoreService.streamOverpaidOrders(), FirestoreService.streamRefundOrders()]) {
      _subs.add(s.listen((snap) {
        if (!mounted) return;
        setState(() {
          for (final c in snap.docChanges) {
            if (c.type == DocumentChangeType.removed) {
              _byId.remove(c.doc.id);
            } else {
              _byId[c.doc.id] = OrderModel.fromMap(c.doc.id, c.doc.data() as Map<String, dynamic>);
            }
          }
          _loaded = true;
        });
      }, onError: (Object e) { if (mounted) setState(() => _error = friendlyError(e)); }));
    }
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _pager.dispose();
    super.dispose();
  }

  Widget _tile(OrderModel o) => Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${o.displayId} · ${o.customerName} · ${o.status}',
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      GcashOrderActions(key: ValueKey('adj-${o.id}'), order: o),
    ]),
  );

  @override
  Widget build(BuildContext context) {
    final all = _byId.values.where(hasGcashAdjustment).toList()
      ..sort((a, b) => (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)));
    final pending = all.where(isAdjustmentPending).toList();
    final done    = all.where((o) => !isAdjustmentPending(o)).toList();
    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: const Text('GCash adjustments',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      content: SizedBox(
        width: 520,
        child: _error != null
            ? Text(_error!, style: TextStyle(color: AppColors.danger))
            : !_loaded
                ? const SizedBox(height: 80, child: Center(child: CircularProgressIndicator()))
                : ListenableBuilder(listenable: _pager, builder: (context, _) {
                    // Pending first, then done — 10 per page.
                    _pager.setItems([...pending, ...done]);
                    final page = _pager.items;
                    final p = page.where(isAdjustmentPending).toList();
                    final d = page.where((o) => !isAdjustmentPending(o)).toList();
                    return Column(mainAxisSize: MainAxisSize.min, children: [
                      Flexible(child: ListView(shrinkWrap: true, children: [
                        if (p.isNotEmpty || _pager.page == 0) ...[
                          Text('Pending (${pending.length})', style: AppTextStyles.labelMd),
                          const SizedBox(height: 6),
                          if (pending.isEmpty)
                            Padding(padding: const EdgeInsets.only(bottom: 8),
                                child: Text('Nothing to do.', style: AppTextStyles.bodySmall)),
                          ...p.map(_tile),
                          const SizedBox(height: 8),
                        ],
                        if (d.isNotEmpty) ...[
                          Text('Done (${done.length})', style: AppTextStyles.labelMd),
                          const SizedBox(height: 6),
                          ...d.map(_tile),
                        ],
                      ])),
                      if (_pager.pageCount > 1) PageNav(pager: _pager, label: 'adjustments'),
                    ]);
                  }),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
      ],
    );
  }
}
