import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

class CompactDeliverySummary extends StatelessWidget {
  const CompactDeliverySummary({
    super.key,
    required this.order,
    required this.stopNumber,
    required this.selected,
    required this.selectionEnabled,
    required this.onSelectionChanged,
    required this.onViewDetails,
    this.sameStop = false,
    this.blockedReason,
    this.warnings = const [],
  });

  final OrderModel order;
  final int stopNumber;
  final bool selected;
  final bool selectionEnabled;
  final ValueChanged<bool?> onSelectionChanged;
  final VoidCallback onViewDetails;
  final bool sameStop;
  final String? blockedReason;
  final List<String> warnings;

  Color get _statusColor => switch (order.status) {
    'Pending' || 'Confirmed' => AppColors.warn,
    'Delivered' => AppColors.accent2,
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
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );

  Widget get _selectionControl => Tooltip(
    message: blockedReason == null
        ? 'Add ${order.displayId} to the temporary working batch'
        : '${order.displayId} is selected but blocked: $blockedReason',
    child: Checkbox(
      key: ValueKey('select-delivery-${order.id}'),
      value: selected,
      onChanged: selectionEnabled ? onSelectionChanged : null,
      visualDensity: VisualDensity.compact,
    ),
  );

  Widget get _identity => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Tooltip(
        message: order.customerName,
        child: Text(
          order.customerName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: AppColors.text,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      const SizedBox(height: 2),
      Text(
        order.displayId,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: AppColors.accent,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          fontFeatures: const [FontFeature('tnum')],
        ),
      ),
    ],
  );

  Widget get _address => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(Icons.location_on_outlined, size: 14, color: AppColors.muted),
      const SizedBox(width: 4),
      Expanded(
        child: Tooltip(
          message: order.address,
          child: Text(
            order.address.isEmpty ? 'No delivery address' : order.address,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: AppColors.text2),
          ),
        ),
      ),
    ],
  );

  Widget _badges({bool includeStatus = true}) => Wrap(
    spacing: 6,
    runSpacing: 5,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      _badge(
        '${order.categoryLabel} x${order.quantity}',
        AppColors.text2,
        icon: Icons.water_drop_outlined,
      ),
      if (includeStatus) _badge(order.status, _statusColor),
      if (sameStop)
        _badge('Same stop', AppColors.warn, icon: Icons.share_location),
      for (final warning in warnings)
        _badge(
          warning,
          warning == 'Account blocked' || warning == 'Gallon conflict'
              ? AppColors.danger
              : AppColors.warn,
          icon: Icons.warning_amber_rounded,
        ),
    ],
  );

  Widget get _detailsButton => OutlinedButton.icon(
    key: ValueKey('view-delivery-${order.id}'),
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

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label:
        'Stop $stopNumber, ${order.displayId}, ${order.customerName}, '
        '${order.categoryLabel}, ${order.quantity} gallons, ${order.status}'
        '${warnings.isEmpty ? '' : ', ${warnings.join(', ')}'}',
    child: Material(
      color: selected
          ? AppColors.accent.withValues(alpha: 0.04)
          : AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: selected
              ? AppColors.accent.withValues(alpha: 0.55)
              : AppColors.border,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth >= 800) {
              return ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 52),
                child: Row(
                  children: [
                    _selectionControl,
                    Container(
                      width: 28,
                      height: 28,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: _statusColor.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        '$stopNumber',
                        style: TextStyle(
                          color: _statusColor,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(width: 180, child: _identity),
                    const SizedBox(width: 12),
                    Expanded(flex: 2, child: _badges()),
                    const SizedBox(width: 12),
                    Expanded(child: _address),
                    const SizedBox(width: 12),
                    _detailsButton,
                  ],
                ),
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    _selectionControl,
                    Expanded(child: _identity),
                    const SizedBox(width: 8),
                    Container(
                      constraints: const BoxConstraints(maxWidth: 130),
                      child: _badge(order.status, _statusColor),
                    ),
                  ],
                ),
                const SizedBox(height: 7),
                _address,
                const SizedBox(height: 7),
                _badges(includeStatus: false),
                const SizedBox(height: 8),
                Align(alignment: Alignment.centerRight, child: _detailsButton),
              ],
            );
          },
        ),
      ),
    ),
  );
}

class DeliveryDetailsDialogFrame extends StatelessWidget {
  const DeliveryDetailsDialogFrame({
    super.key,
    required this.title,
    required this.onClose,
    required this.child,
  });

  final String title;
  final VoidCallback onClose;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 600;
    return Dialog(
      insetPadding: EdgeInsets.all(compact ? 8 : 24),
      backgroundColor: AppColors.bg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 760,
          maxHeight: size.height - (compact ? 16 : 48),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Material(
              color: AppColors.surface,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 8, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppColors.text,
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close delivery details',
                      onPressed: onClose,
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.all(12),
                child: child,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
