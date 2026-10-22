import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

/// Shows a confirmation dialog before any payment-status toggle.
/// Returns [true] if the user confirmed, [false] or [null] if they cancelled.
Future<bool?> confirmPaymentToggle(
    BuildContext context, OrderModel o, String newStatus) =>
  showDialog<bool>(
    context: context,
    builder: (_) => AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      title: Row(children: [
        Icon(
          newStatus == 'Paid' ? Icons.check_circle_outline : Icons.undo,
          color: newStatus == 'Paid' ? AppColors.accent2 : AppColors.warn,
          size: 20,
        ),
        const SizedBox(width: 8),
        Text(
          newStatus == 'Paid' ? 'Mark as Paid?' : 'Mark as Unpaid?',
          style: TextStyle(color: AppColors.text, fontSize: 16,
              fontWeight: FontWeight.bold),
        ),
      ]),
      content: Column(mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(o.displayId,
            style: TextStyle(color: AppColors.accent, fontFeatures: const [FontFeature('tnum')],
                fontWeight: FontWeight.w700, fontSize: 14)),
        const SizedBox(height: 4),
        Text('₱${o.amount.toStringAsFixed(0)} · ${o.paymentMethod}',
            style: TextStyle(color: AppColors.text, fontSize: 15,
                fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Text(
          newStatus == 'Paid'
              ? 'Confirm that payment has been received.'
              : 'Revert this order to Unpaid. This change will be logged.',
          style: TextStyle(color: AppColors.muted, fontSize: 13),
        ),
      ]),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
              backgroundColor: newStatus == 'Paid' ? AppColors.accent2 : AppColors.warn,
              foregroundColor: Colors.white),
          onPressed: () => Navigator.pop(context, true),
          child: Text(
            newStatus == 'Paid' ? 'Confirm Paid' : 'Mark Unpaid',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );

/// GCash variant: shows order info + a required reference number field.
/// Returns the entered ref number on confirm, or null on cancel.
Future<String?> confirmGcashPayment(
    BuildContext context, OrderModel o) =>
  showDialog<String>(
    context: context,
    builder: (_) => _GcashPayConfirmDialog(order: o),
  );

class _GcashPayConfirmDialog extends StatefulWidget {
  const _GcashPayConfirmDialog({required this.order});
  final OrderModel order;

  @override
  State<_GcashPayConfirmDialog> createState() => _GcashPayConfirmDialogState();
}

class _GcashPayConfirmDialogState extends State<_GcashPayConfirmDialog> {
  final _refCtrl = TextEditingController();
  bool    _valid           = false;
  bool    _checking        = false;
  String? _duplicateOrderId;  // set when a duplicate ref is found

  @override
  void dispose() {
    _refCtrl.dispose();
    super.dispose();
  }

  bool _isValid(String v) => RegExp(r'^\d{10,13}$').hasMatch(v.trim());

  Future<void> _confirmWithDupCheck() async {
    final ref = _refCtrl.text.trim();
    setState(() => _checking = true);
    final dup = await FirestoreService.findOrderByGcashRef(
        ref, excludeOrderId: widget.order.id ?? '');
    if (!mounted) return;
    if (dup != null) {
      setState(() { _checking = false; _duplicateOrderId = dup; });
      return;
    }
    setState(() => _checking = false);
    Navigator.pop(context, ref);
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.order;
    return AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      title: Row(children: [
        Icon(Icons.phone_android_outlined,
            color: AppColors.accent, size: 20),
        const SizedBox(width: 8),
        Text('Verify GCash Payment',
            style: TextStyle(color: AppColors.text, fontSize: 16,
                fontWeight: FontWeight.bold)),
      ]),
      content: Column(mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(o.displayId,
            style: TextStyle(color: AppColors.accent,
                fontFeatures: const [FontFeature('tnum')],
                fontWeight: FontWeight.w700, fontSize: 14)),
        const SizedBox(height: 2),
        Text('₱${o.amount.toStringAsFixed(0)} · GCash',
            style: TextStyle(color: AppColors.text, fontSize: 15,
                fontWeight: FontWeight.bold)),
        const SizedBox(height: 14),
        Text('GCash Reference Number',
            style: TextStyle(fontSize: 11, color: AppColors.muted,
                fontWeight: FontWeight.w600, letterSpacing: 0.3)),
        const SizedBox(height: 6),
        TextField(
          controller: _refCtrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          maxLength: 13,
          style: TextStyle(fontSize: 15, color: AppColors.text,
              fontFeatures: const [FontFeature('tnum')]),
          decoration: InputDecoration(
            hintText: '10–13 digit reference',
            hintStyle: TextStyle(color: AppColors.muted, fontSize: 13),
            counterText: '',
            filled: true,
            fillColor: AppColors.surface2,
            border: OutlineInputBorder(
              borderSide: BorderSide(color: AppColors.border),
              borderRadius: BorderRadius.circular(8),
            ),
            enabledBorder: OutlineInputBorder(
              borderSide: BorderSide(color: AppColors.border),
              borderRadius: BorderRadius.circular(8),
            ),
            focusedBorder: OutlineInputBorder(
              borderSide: BorderSide(color: AppColors.accent, width: 1.5),
              borderRadius: BorderRadius.circular(8),
            ),
            contentPadding: const EdgeInsets.symmetric(
                horizontal: 12, vertical: 10),
          ),
          onChanged: (v) => setState(() => _valid = _isValid(v)),
        ),
        if (_refCtrl.text.isNotEmpty && !_valid)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('Must be 10–13 digits.',
                style: TextStyle(fontSize: 11, color: AppColors.danger)),
          ),
        if (_duplicateOrderId != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.warn.withValues(alpha: 0.1),
              border: Border.all(
                  color: AppColors.warn.withValues(alpha: 0.5)),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'This reference was already used on $_duplicateOrderId.',
                  style: TextStyle(fontSize: 12, color: AppColors.warn,
                      fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                    child: TextButton(
                      style: TextButton.styleFrom(
                          foregroundColor: AppColors.muted,
                          padding: EdgeInsets.zero),
                      onPressed: () =>
                          setState(() => _duplicateOrderId = null),
                      child: const Text('Go Back',
                          style: TextStyle(fontSize: 12)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.warn,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                      ),
                      onPressed: () => Navigator.pop(
                          context, _refCtrl.text.trim()),
                      child: const Text('Mark as Paid Anyway',
                          style: TextStyle(
                              fontSize: 11, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ]),
              ],
            ),
          ),
        ],
      ]),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Cancel',
              style: TextStyle(color: AppColors.muted)),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
              backgroundColor: _valid ? AppColors.accent2 : AppColors.border,
              foregroundColor: Colors.white,
              elevation: 0),
          onPressed: (_valid && !_checking && _duplicateOrderId == null)
              ? _confirmWithDupCheck
              : null,
          child: _checking
              ? const SizedBox(
                  width: 14, height: 14,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white))
              : const Text('Confirm Paid',
                  style: TextStyle(fontWeight: FontWeight.w600)),
        ),
      ],
    );
  }
}
