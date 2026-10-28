import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

/// The customer's note for an order, or '' when there is none. Walk-in
/// "notes" hold the itemised cart, not a customer note — skipped.
String customerNoteOf(OrderModel o) =>
    o.type == 'Walk-in' ? '' : (o.notes ?? '').trim();

/// Printed slips have no tap: long notes are cut with an ellipsis.
String printableNote(String note, {int max = 80}) =>
    note.length <= max ? note : '${note.substring(0, max).trimRight()}…';

void showOrderNoteDialog(BuildContext context, OrderModel o) {
  showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.surface,
      title: Text('Note · ${o.displayId}',
          style: TextStyle(fontSize: 15, color: AppColors.text)),
      content: SelectableText(customerNoteOf(o),
          style: TextStyle(fontSize: 14, color: AppColors.text)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
      ],
    ),
  );
}

/// Two-line note with "View note" for the full text (staff cards).
class OrderNoteLine extends StatelessWidget {
  final OrderModel order;
  const OrderNoteLine({super.key, required this.order});

  @override
  Widget build(BuildContext context) {
    final note = customerNoteOf(order);
    if (note.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, c) {
      final style = TextStyle(fontSize: 13, color: AppColors.text,
          fontStyle: FontStyle.italic);
      final tp = TextPainter(
        text: TextSpan(text: note, style: style),
        maxLines: 2, textDirection: TextDirection.ltr,
      )..layout(maxWidth: (c.maxWidth - 22).clamp(0, double.infinity));
      final overflow = tp.didExceedMaxLines;
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.sticky_note_2_outlined, size: 16, color: AppColors.warn),
          const SizedBox(width: 6),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(note, maxLines: 2, overflow: TextOverflow.ellipsis, style: style),
            if (overflow)
              TextButton(
                onPressed: () => showOrderNoteDialog(context, order),
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(0, 44),
                  foregroundColor: AppColors.accent,
                ),
                child: const Text('View note',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              ),
          ])),
        ]),
      );
    });
  }
}

/// Compact icon for dense table rows: tooltip preview, tap for the full note.
class OrderNoteIcon extends StatelessWidget {
  final OrderModel order;
  const OrderNoteIcon({super.key, required this.order});

  @override
  Widget build(BuildContext context) {
    final note = customerNoteOf(order);
    if (note.isEmpty) return const SizedBox.shrink();
    return Tooltip(
      message: printableNote(note, max: 120),
      child: InkWell(
        onTap: () => showOrderNoteDialog(context, order),
        child: Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.sticky_note_2_outlined, size: 12, color: AppColors.warn),
            const SizedBox(width: 3),
            Text('Note', style: TextStyle(fontSize: 12, color: AppColors.warn,
                fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }
}
