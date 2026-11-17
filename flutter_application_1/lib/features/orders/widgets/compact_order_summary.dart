import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/utils/money_input.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

class CompactOrderSummary extends StatelessWidget {
  const CompactOrderSummary({
    super.key,
    required this.order,
    required this.onViewDetails,
    this.attentionLabel,
    this.attentionColor,
  });

  final OrderModel order;
  final VoidCallback onViewDetails;
  final String? attentionLabel;
  final Color? attentionColor;

  Color _statusColor(String status) => switch (status) {
    'Pending' || 'Confirmed' || 'Ready for Pickup' => AppColors.warn,
    'Delivered' || 'Picked Up' || 'Completed' => AppColors.accent2,
    'Cancelled' => AppColors.danger,
    _ => AppColors.accent,
  };

  Widget _badge(String label, Color color, {IconData? icon}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.10),
      border: Border.all(color: color.withValues(alpha: 0.32)),
      borderRadius: BorderRadius.circular(5),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
        ],
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11,
            color: color,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final statusColor = _statusColor(order.status);
    final warning = attentionLabel;
    final warningColor = attentionColor ?? AppColors.warn;

    final identity = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: order.customerName,
          child: Text(
            order.customerName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              color: AppColors.text,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: 3),
        Text(
          order.displayId,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11,
            color: AppColors.accent,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature('tnum')],
          ),
        ),
      ],
    );

    final badges = Wrap(
      spacing: 6,
      runSpacing: 5,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _badge(
          '${order.categoryLabel} ×${order.quantity}',
          AppColors.text2,
          icon: Icons.water_drop_outlined,
        ),
        _badge(order.status, statusColor),
        if (warning != null)
          _badge(warning, warningColor, icon: Icons.warning_amber_rounded),
      ],
    );

    final total = Text(
      pesoFmt(order.amount),
      maxLines: 1,
      style: TextStyle(
        fontSize: 14,
        color: AppColors.text,
        fontWeight: FontWeight.w700,
        fontFeatures: const [FontFeature('tnum')],
      ),
    );

    final detailsButton = OutlinedButton.icon(
      key: ValueKey('view-order-${order.id}'),
      onPressed: onViewDetails,
      icon: const Icon(Icons.open_in_new_rounded, size: 15),
      label: const Text('View Details'),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 40),
        foregroundColor: AppColors.accent,
        side: BorderSide(color: AppColors.accent.withValues(alpha: 0.45)),
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
    );

    return Semantics(
      container: true,
      label:
          '${order.displayId}, ${order.customerName}, ${order.categoryLabel}, '
          '${order.quantity} gallons, ${order.status}, ${pesoFmt(order.amount)}'
          '${warning == null ? '' : ', $warning'}',
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: AppColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onViewDetails,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth >= 760) {
                  return SizedBox(
                    height: 48,
                    child: Row(
                      children: [
                        SizedBox(width: 220, child: identity),
                        const SizedBox(width: 14),
                        Expanded(child: badges),
                        const SizedBox(width: 14),
                        total,
                        const SizedBox(width: 14),
                        detailsButton,
                      ],
                    ),
                  );
                }

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(child: identity),
                        const SizedBox(width: 10),
                        total,
                      ],
                    ),
                    const SizedBox(height: 9),
                    badges,
                    const SizedBox(height: 9),
                    Align(
                      alignment: Alignment.centerRight,
                      child: detailsButton,
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
