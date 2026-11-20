import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/utils/errors.dart';

/// Shows the "Order Delivered / Picked Up?" payment-choice dialog.
///
/// Desktop (≥ 600 px): centered Dialog, max 420 px, fade+scale entrance.
/// Phone  (< 600 px): modal bottom sheet, rounded top corners 24, drag handle.
///
/// [paymentMethod] optional — when 'GCash', shows a ref number input before
/// confirming payment. The collected ref is passed to [onPaidWithRef].
/// [onPaidWithRef] used instead of [onPaid] for GCash orders.
Future<void> showDeliveryPaymentDialog({
  required BuildContext context,
  required String customerName,
  required double amount,
  // 'Delivered' or 'Picked Up' — used in title and button labels
  required String paidStatus,
  required Future<void> Function() onPaid,
  required Future<void> Function() onPending,
  String paymentMethod = 'Cash',
  String orderId = '',
  Future<void> Function(String gcashRef)? onPaidWithRef,
  Future<void> Function(String gcashRef)? onPaidWithDuplicateRef,
  /// Called when staff marks the order complete but defers payment.
  Future<void> Function()? onPayLater,
  /// Customer's current unpaid order count — used to decide if Pay Later is allowed.
  int customerUnpaidCount = 0,
  /// Customer's current unpaid balance — used to decide if Pay Later is allowed.
  double customerUnpaidBalance = 0,
}) async {
  final isPhone = MediaQuery.sizeOf(context).width < 600;

  if (isPhone) {
    await showModalBottomSheet<void>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: const BorderRadius.only(
              topLeft:  Radius.circular(24),
              topRight: Radius.circular(24),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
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
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
                child: _DeliveryPaymentContent(
                  customerName: customerName,
                  amount: amount,
                  paidStatus: paidStatus,
                  paymentMethod: paymentMethod,
                  orderId: orderId,
                  onPaid: onPaid,
                  onPending: onPending,
                  onPaidWithRef: onPaidWithRef,
                  onPaidWithDuplicateRef: onPaidWithDuplicateRef,
                  onPayLater: onPayLater,
                  customerUnpaidCount: customerUnpaidCount,
                  customerUnpaidBalance: customerUnpaidBalance,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return;
  }

  await showGeneralDialog<void>(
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
          constraints: const BoxConstraints(maxWidth: 420),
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
            child: _DeliveryPaymentContent(
              customerName: customerName,
              amount: amount,
              paidStatus: paidStatus,
              paymentMethod: paymentMethod,
              orderId: orderId,
              onPaid: onPaid,
              onPending: onPending,
              onPaidWithRef: onPaidWithRef,
              onPaidWithDuplicateRef: onPaidWithDuplicateRef,
              onPayLater: onPayLater,
              customerUnpaidCount: customerUnpaidCount,
              customerUnpaidBalance: customerUnpaidBalance,
            ),
          ),
        ),
      ),
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────

class _DeliveryPaymentContent extends StatefulWidget {
  final String customerName;
  final double amount;
  final String paidStatus;
  final String paymentMethod;
  final String orderId;
  final Future<void> Function() onPaid;
  final Future<void> Function() onPending;
  final Future<void> Function(String gcashRef)? onPaidWithRef;
  final Future<void> Function(String gcashRef)? onPaidWithDuplicateRef;
  final Future<void> Function()? onPayLater;
  final int    customerUnpaidCount;
  final double customerUnpaidBalance;

  const _DeliveryPaymentContent({
    required this.customerName,
    required this.amount,
    required this.paidStatus,
    this.paymentMethod = 'Cash',
    this.orderId = '',
    required this.onPaid,
    required this.onPending,
    this.onPaidWithRef,
    this.onPaidWithDuplicateRef,
    this.onPayLater,
    this.customerUnpaidCount  = 0,
    this.customerUnpaidBalance = 0,
  });

  @override
  State<_DeliveryPaymentContent> createState() =>
      _DeliveryPaymentContentState();
}

class _DeliveryPaymentContentState extends State<_DeliveryPaymentContent> {
  bool    _working          = false;
  bool    _checking         = false;
  String? _duplicateOrderId;
  final   _refCtrl          = TextEditingController();
  bool    _refValid         = false;

  bool get _isGcash => widget.paymentMethod == 'GCash';

  @override
  void dispose() {
    _refCtrl.dispose();
    super.dispose();
  }

  bool _isRefValid(String v) => RegExp(r'^\d{10,13}$').hasMatch(v.trim());

  Future<void> _gcashPaidWithDupCheck() async {
    final ref = _refCtrl.text.trim();
    setState(() => _checking = true);
    final dup = await FirestoreService.findOrderByGcashRef(
        ref, excludeOrderId: widget.orderId);
    if (!mounted) return;
    if (dup != null) {
      setState(() { _checking = false; _duplicateOrderId = dup; });
      return;
    }
    setState(() { _checking = false; _working = true; });
    final nav       = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.onPaidWithRef!(ref);
      if (mounted) nav.pop();
    } catch (e) {
      if (mounted) {
        setState(() => _working = false);
        messenger.showSnackBar(SnackBar(
          content: Text(friendlyError(e)),
          backgroundColor: AppColors.danger,
        ));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isPickup = widget.paidStatus == 'Picked Up';
    final credit   = FirestoreService.creditNotifier.value;
    final atLimit  = credit.isAtLimit(
        widget.customerUnpaidCount, widget.customerUnpaidBalance);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // ── Header icon circle ─────────────────────────────────────────
        Container(
          width: 64, height: 64,
          decoration: BoxDecoration(
            color: AppColors.accent2.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.check_circle_outline_rounded,
            color: AppColors.accent2,
            size: 32,
          ),
        ),
        const SizedBox(height: 16),

        // ── Title ──────────────────────────────────────────────────────
        Text(
          'Order ${widget.paidStatus}?',
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 6),
        Text(
          isPickup
              ? 'Confirm pickup for ${widget.customerName}.'
              : 'Confirm delivery to ${widget.customerName}.',
          style: AppTextStyles.bodySmall.copyWith(color: AppColors.muted),
          textAlign: TextAlign.center,
        ),

        const SizedBox(height: 20),

        // ── Payment notice card ────────────────────────────────────────
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: AppColors.warn.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(children: [
            Container(
              width: 40, height: 40,
              decoration: BoxDecoration(
                color: AppColors.warn.withValues(alpha: 0.15),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.account_balance_wallet_outlined,
                  size: 20, color: AppColors.warn),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Unpaid',
                      style: AppTextStyles.labelMd
                          .copyWith(color: AppColors.warn)),
                  Text(
                    '₱${widget.amount.toStringAsFixed(0)}',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: AppColors.text,
                      fontFeatures: const [FontFeature('tnum')],
                    ),
                  ),
                  Text('Choose how to proceed',
                      style: AppTextStyles.labelMd
                          .copyWith(color: AppColors.muted)),
                ],
              ),
            ),
          ]),
        ),

        const SizedBox(height: 20),

        // ── GCash ref field (only for GCash orders) ────────────────────
        if (_isGcash) ...[
          const SizedBox(height: 4),
          Text('GCash Reference Number',
              style: TextStyle(fontSize: 11, color: AppColors.muted,
                  fontWeight: FontWeight.w600, letterSpacing: 0.3)),
          const SizedBox(height: 6),
          TextField(
            controller: _refCtrl,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            maxLength: 13,
            style: TextStyle(fontSize: 14, color: AppColors.text,
                fontFeatures: const [FontFeature('tnum')]),
            decoration: InputDecoration(
              hintText: '10–13 digit reference',
              hintStyle: TextStyle(color: AppColors.muted, fontSize: 12),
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
            onChanged: (v) => setState(() => _refValid = _isRefValid(v)),
          ),
          if (_refCtrl.text.isNotEmpty && !_refValid)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Must be 10–13 digits.',
                  style: TextStyle(fontSize: 11, color: AppColors.danger)),
            ),
          if (_duplicateOrderId != null) ...[
            const SizedBox(height: 8),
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
                          padding:
                              const EdgeInsets.symmetric(vertical: 8),
                        ),
                        onPressed: () async {
                          setState(() {
                            _duplicateOrderId = null;
                            _working = true;
                          });
                          final nav = Navigator.of(context);
                          final messenger = ScaffoldMessenger.of(context);
                          try {
                            await (widget.onPaidWithDuplicateRef ??
                                    widget.onPaidWithRef!)(
                                _refCtrl.text.trim());
                            if (mounted) nav.pop();
                          } catch (e) {
                            if (mounted) {
                              setState(() => _working = false);
                              messenger.showSnackBar(SnackBar(
                                content: Text(friendlyError(e)),
                                backgroundColor: AppColors.danger,
                              ));
                            }
                          }
                        },
                        child: const Text('Mark as Paid Anyway',
                            style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600)),
                      ),
                    ),
                  ]),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
        ],

        // ── Primary: Payment Received — Paid + {status} ────────────────
        SizedBox(
          width: double.infinity, height: 52,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.accent2,
              foregroundColor: Colors.white,
              disabledBackgroundColor: AppColors.accent2.withValues(alpha: 0.4),
              shape: const StadiumBorder(),
              elevation: 0,
            ),
            icon: (_working || _checking)
                ? const SizedBox(
                    width: 16, height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.check_circle_rounded, size: 18),
            label: Text(
              'Payment Received — Paid + ${widget.paidStatus}',
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
            onPressed: (_working || _checking ||
                    (_isGcash && !_refValid) ||
                    _duplicateOrderId != null)
                ? null
                : () async {
                    if (_isGcash && widget.onPaidWithRef != null) {
                      await _gcashPaidWithDupCheck();
                      return;
                    }
                    setState(() => _working = true);
                    final nav       = Navigator.of(context);
                    final messenger = ScaffoldMessenger.of(context);
                    try {
                      if (_isGcash && widget.onPaidWithRef != null) {
                        await widget.onPaidWithRef!(_refCtrl.text.trim());
                      } else {
                        await widget.onPaid();
                      }
                      if (mounted) nav.pop();
                    } catch (e) {
                      if (mounted) {
                        setState(() => _working = false);
                        messenger.showSnackBar(SnackBar(
                          content: Text(friendlyError(e)),
                          backgroundColor: AppColors.danger,
                        ));
                      }
                    }
                  },
          ),
        ),

        const SizedBox(height: 10),

        // ── Secondary: {status} — Keep Payment Pending ─────────────────
        SizedBox(
          width: double.infinity, height: 52,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.warn.withValues(alpha: 0.12),
              foregroundColor: AppColors.warn,
              disabledBackgroundColor: AppColors.warn.withValues(alpha: 0.06),
              shadowColor: Colors.transparent,
              elevation: 0,
              shape: const StadiumBorder(),
            ),
            icon: const Icon(Icons.pending_actions_rounded, size: 18),
            label: Text(
              '${widget.paidStatus} — Keep Payment Pending',
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
            onPressed: _working
                ? null
                : () async {
                    setState(() => _working = true);
                    final nav       = Navigator.of(context);
                    final messenger = ScaffoldMessenger.of(context);
                    try {
                      await widget.onPending();
                      if (mounted) nav.pop();
                    } catch (e) {
                      if (mounted) {
                        setState(() => _working = false);
                        messenger.showSnackBar(SnackBar(
                          content: Text(friendlyError(e)),
                          backgroundColor: AppColors.danger,
                        ));
                      }
                    }
                  },
          ),
        ),

        // ── Pay Later (utang) ──────────────────────────────────────────
        if (widget.onPayLater != null) ...[
          const SizedBox(height: 10),
          Tooltip(
            message: atLimit
                ? 'Customer has reached the credit limit. Collect unpaid orders first.'
                : '',
            child: SizedBox(
              width: double.infinity, height: 52,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.danger.withValues(alpha: 0.1),
                  foregroundColor: AppColors.danger,
                  disabledBackgroundColor:
                      AppColors.danger.withValues(alpha: 0.04),
                  shadowColor: Colors.transparent,
                  elevation: 0,
                  shape: const StadiumBorder(),
                ),
                icon: const Icon(Icons.watch_later_outlined, size: 18),
                label: Text(
                  atLimit
                      ? 'Pay Later — Credit Limit Reached'
                      : '${widget.paidStatus} — Pay Later (Unpaid)',
                  style: const TextStyle(
                      fontWeight: FontWeight.w600, fontSize: 13),
                ),
                onPressed: (_working || atLimit)
                    ? null
                    : () async {
                        setState(() => _working = true);
                        final nav       = Navigator.of(context);
                        final messenger = ScaffoldMessenger.of(context);
                        try {
                          await widget.onPayLater!();
                          if (mounted) nav.pop();
                        } catch (e) {
                          if (mounted) {
                            setState(() => _working = false);
                            messenger.showSnackBar(SnackBar(
                              content: Text(friendlyError(e)),
                              backgroundColor: AppColors.danger,
                            ));
                          }
                        }
                      },
              ),
            ),
          ),
        ],

        const SizedBox(height: 10),

        // ── Back ───────────────────────────────────────────────────────
        SizedBox(
          width: double.infinity, height: 52,
          child: TextButton(
            style: TextButton.styleFrom(
              foregroundColor: AppColors.muted,
              shape: const StadiumBorder(),
            ),
            onPressed: _working ? null : () => Navigator.pop(context),
            child: const Text('Back',
                style: TextStyle(fontWeight: FontWeight.w500, fontSize: 13)),
          ),
        ),
      ],
    );
  }
}
