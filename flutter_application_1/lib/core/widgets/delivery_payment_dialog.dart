import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';

/// Shows the "Order Delivered / Picked Up?" payment-choice dialog.
///
/// Desktop (≥ 600 px): centered Dialog, max 420 px, fade+scale entrance.
/// Phone  (< 600 px): modal bottom sheet, rounded top corners 24, drag handle.
///
/// The two callbacks ([onPaid] / [onPending]) execute the Firestore work.
/// The dialog handles its own loading state and dismissal (always pops in
/// finally so it can never be left open on error).
Future<void> showDeliveryPaymentDialog({
  required BuildContext context,
  required String customerName,
  required double amount,
  // 'Delivered' or 'Picked Up' — used in title and button labels
  required String paidStatus,
  required Future<void> Function() onPaid,
  required Future<void> Function() onPending,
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
                  onPaid: onPaid,
                  onPending: onPending,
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
    transitionBuilder: (_, anim, _, child) => FadeTransition(
      opacity: anim,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.92, end: 1.0).animate(
          CurvedAnimation(parent: anim, curve: Curves.easeOutCubic),
        ),
        child: child,
      ),
    ),
    pageBuilder: (_, _, _) => Center(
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
              onPaid: onPaid,
              onPending: onPending,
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
  final Future<void> Function() onPaid;
  final Future<void> Function() onPending;

  const _DeliveryPaymentContent({
    required this.customerName,
    required this.amount,
    required this.paidStatus,
    required this.onPaid,
    required this.onPending,
  });

  @override
  State<_DeliveryPaymentContent> createState() =>
      _DeliveryPaymentContentState();
}

class _DeliveryPaymentContentState extends State<_DeliveryPaymentContent> {
  bool _working = false;

  @override
  Widget build(BuildContext context) {
    final isPickup = widget.paidStatus == 'Picked Up';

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
            icon: _working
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
            onPressed: _working
                ? null
                : () async {
                    setState(() => _working = true);
                    final nav = Navigator.of(context);
                    try {
                      await widget.onPaid();
                    } finally {
                      nav.pop();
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
                    final nav = Navigator.of(context);
                    try {
                      await widget.onPending();
                    } finally {
                      nav.pop();
                    }
                  },
          ),
        ),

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
