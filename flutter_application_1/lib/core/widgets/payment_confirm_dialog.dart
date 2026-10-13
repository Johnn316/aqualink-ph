import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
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
