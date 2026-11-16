import 'dart:convert';
import 'dart:js_interop';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/widgets/order_note.dart';
import 'package:flutter_application_1/core/services/branding_service.dart';
import 'package:flutter_application_1/core/widgets/thermal_print.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

// Calls printReceiptHtml() defined in web/index.html.
// Opens a new window containing only the receipt so the Flutter app UI
// (navigation, etc.) is never included in the printout.
@JS('printReceiptHtml')
external void _printReceiptHtml(String html);

class ReceiptDialog extends StatelessWidget {
  final OrderModel order;
  const ReceiptDialog({super.key, required this.order});

  @override
  Widget build(BuildContext context) {
    final isPaid     = order.paymentStatus == 'Paid';
    final isDelivery = order.type == 'Delivery';

    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [

                // ── Header ────────────────────────────────────────────────
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [AppColors.accent, AppColors.accent2],
                      begin: Alignment.topLeft, end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(children: [
                    Container(
                      width: 44, height: 44,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      padding: const EdgeInsets.all(5),
                      child: Image.asset('assets/edelycalie-mark.png',
                          fit: BoxFit.contain),
                    ),
                    const SizedBox(height: 6),
                    Text(BrandingService.stationName.toUpperCase(),
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        softWrap: false, textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white, fontSize: 15,
                            fontWeight: FontWeight.w800, letterSpacing: 2.0)),
                    Text(BrandingService.stationTagline.toUpperCase(),
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        softWrap: false, textAlign: TextAlign.center,
                        style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.8),
                            fontSize: 8, letterSpacing: 1.5,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text('Esguerra St., Caloocan City',
                        style: TextStyle(
                            color: AppColors.onAccent.withValues(alpha: 0.6),
                            fontSize: 10)),
                  ]),
                ),
                const SizedBox(height: 16),

                // ── Title + status ────────────────────────────────────────
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('OFFICIAL RECEIPT',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800,
                            color: AppColors.text, letterSpacing: 1)),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: (isPaid ? AppColors.accent2 : AppColors.warn)
                            .withValues(alpha: 0.12),
                        border: Border.all(
                            color: (isPaid ? AppColors.accent2 : AppColors.warn)
                                .withValues(alpha: 0.4)),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(isPaid ? Icons.check_circle : Icons.pending,
                            size: 11,
                            color: isPaid ? AppColors.accent2 : AppColors.warn),
                        const SizedBox(width: 4),
                        Text(isPaid ? 'PAID' : 'UNPAID',
                            style: TextStyle(
                                fontSize: 10, fontWeight: FontWeight.w700,
                                color: isPaid ? AppColors.accent2 : AppColors.warn)),
                      ]),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _divider(),
                const SizedBox(height: 12),

                // ── Order info ────────────────────────────────────────────
                _section('ORDER INFORMATION'),
                const SizedBox(height: 8),
                _row('Order ID', order.displayId, mono: true, color: AppColors.accent),
                if (order.createdAt != null)
                  _row('Date', _formatDate(order.createdAt!)),
                _row('Order Type', order.type),
                const SizedBox(height: 12),

                // ── Customer info ─────────────────────────────────────────
                _section('CUSTOMER INFORMATION'),
                const SizedBox(height: 8),
                _row('Name', order.customerName),
                _row('Contact', order.customerContact),
                if (isDelivery && order.address.isNotEmpty)
                  _row('Delivery Address', order.address),
                const SizedBox(height: 12),
                _divider(),

                // ── Items ─────────────────────────────────────────────────
                const SizedBox(height: 12),
                _section('ITEMS'),
                const SizedBox(height: 8),
                if (order.type == 'Walk-in' && (order.notes?.isNotEmpty ?? false))
                  ..._parseWalkinItems(order.notes!)
                else ...[
                  Row(children: [
                    Expanded(child: Text(order.isReward ? order.categoryLabel : 'Purified Water Gallon',
                        style: TextStyle(fontSize: 13, color: AppColors.text))),
                    Text('x${order.quantity}',
                        style: TextStyle(fontSize: 12, color: AppColors.muted)),
                    const SizedBox(width: 12),
                    Text('₱${order.amount.toStringAsFixed(2)}',
                        style: TextStyle(fontSize: 13, color: AppColors.text,
                            fontWeight: FontWeight.w600, fontFeatures: const [FontFeature('tnum')])),
                  ]),
                  const SizedBox(height: 4),
                  Row(children: [
                    Expanded(child: Text(
                        '  ₱${(order.quantity > 0 ? order.amount / order.quantity : 0).toStringAsFixed(2)} per unit',
                        style: TextStyle(fontSize: 11, color: AppColors.muted))),
                  ]),
                ],
                if (customerNoteOf(order).isNotEmpty) ...[
                  const SizedBox(height: 8),
                  OrderNoteLine(order: order),
                ],
                const SizedBox(height: 12),
                _divider(),
                const SizedBox(height: 12),

                // ── Totals ────────────────────────────────────────────────
                _totalRow('Subtotal', order.amount),
                const SizedBox(height: 4),
                _totalRow('Delivery Fee', 0.0, muted: true),
                const SizedBox(height: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppColors.accent.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: _totalRow('TOTAL', order.amount, bold: true,
                      color: AppColors.accent),
                ),
                const SizedBox(height: 12),
                _divider(),
                const SizedBox(height: 12),

                // ── Payment ───────────────────────────────────────────────
                _section('PAYMENT'),
                const SizedBox(height: 8),
                _row('Method', order.paymentMethod),
                _row('Status', order.paymentStatus,
                    color: isPaid ? AppColors.accent2 : AppColors.warn),
                if (order.cashTendered != null && order.cashTendered! > 0) ...[
                  _row('Amount Tendered',
                      '₱${order.cashTendered!.toStringAsFixed(2)}',
                      color: AppColors.text),
                  _row('Change',
                      '₱${(order.change ?? 0).toStringAsFixed(2)}',
                      color: AppColors.accent2),
                ],
                const SizedBox(height: 16),
                _divider(),
                const SizedBox(height: 12),

                // ── Footer ────────────────────────────────────────────────
                Text('Thank you for choosing ${BrandingService.stationName}!',
                    style: TextStyle(fontSize: 12, color: AppColors.muted,
                        fontStyle: FontStyle.italic, fontWeight: FontWeight.w500),
                    textAlign: TextAlign.center),
                const SizedBox(height: 4),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(Icons.access_time, size: 11, color: AppColors.muted),
                  const SizedBox(width: 4),
                  Text('Business Hours: Mon–Fri  8:00 AM – 5:00 PM',
                      style: TextStyle(fontSize: 10, color: AppColors.muted)),
                ]),
                const SizedBox(height: 2),
                Text('This receipt serves as proof of purchase.',
                    style: TextStyle(fontSize: 10, color: AppColors.border),
                    textAlign: TextAlign.center),
                const SizedBox(height: 20),

                // ── Actions ───────────────────────────────────────────────
                Row(children: [
                  Expanded(child: OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.muted,
                        side: BorderSide(color: AppColors.border),
                        padding: const EdgeInsets.symmetric(vertical: 12)),
                    child: const Text('Close'),
                  )),
                  const SizedBox(width: 12),
                  Expanded(child: ElevatedButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      _printReceiptHtml(buildReceiptHtml(order));
                    },
                    style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.accent,
                        foregroundColor: AppColors.onAccent,
                        padding: const EdgeInsets.symmetric(vertical: 12)),
                    icon: const Icon(Icons.print_outlined, size: 16),
                    label: const Text('Print Receipt',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                  )),
                ]),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      showThermalReceiptDialog(context, order);
                    },
                    style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.muted,
                        side: BorderSide(color: AppColors.border),
                        padding: const EdgeInsets.symmetric(vertical: 12)),
                    icon: const Icon(Icons.receipt_long_outlined, size: 15),
                    label: const Text('Thermal 4×6  (Vozy U9)',
                        style: TextStyle(fontWeight: FontWeight.w500)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── Print helpers ─────────────────────────────────────────────────────────

  /// Builds a standalone HTML string for the receipt print window.
  static String buildReceiptHtml(OrderModel o, {
    String? stationName,
    String? stationTagline,
  }) {
    final isPaid = o.paymentStatus == 'Paid';
    final dateStr = o.createdAt != null ? _formatDateStatic(o.createdAt!) : '—';
    final paidColor = isPaid ? '#388e3c' : '#f57c00';
    const htmlEscape = HtmlEscape();
    final resolvedStationName = stationName ?? BrandingService.stationName;
    final resolvedStationTagline = stationTagline ?? BrandingService.stationTagline;
    final safeStationName = htmlEscape.convert(resolvedStationName);
    final safeStationNameUpper = htmlEscape.convert(resolvedStationName.toUpperCase());
    final safeStationTaglineUpper = htmlEscape.convert(resolvedStationTagline.toUpperCase());

    String items;
    if (o.type == 'Walk-in' && (o.notes?.isNotEmpty ?? false)) {
      items = o.notes!.split(' | ')
          .where((s) => s.trim().isNotEmpty)
          .map((s) => '<tr><td colspan="3" style="padding:4px 0;font-size:12px;">$s</td></tr>')
          .join();
    } else {
      final unitPrice = o.quantity > 0 ? o.amount / o.quantity : 0.0;
      items = '''<tr>
        <td style="padding:4px 0;font-size:12px;">${o.isReward ? o.categoryLabel : 'Purified Water Gallon'}</td>
        <td style="text-align:center;font-size:12px;">×${o.quantity}</td>
        <td style="text-align:right;font-size:12px;font-family:monospace;">₱${o.amount.toStringAsFixed(2)}</td>
      </tr>
      <tr><td colspan="3" style="font-size:10px;color:#888;">₱${unitPrice.toStringAsFixed(2)} per unit</td></tr>''';
    }

    final tendered = (o.cashTendered ?? 0) > 0
        ? '<tr><td style="color:#555;">Amount Tendered</td>'
          '<td></td><td style="text-align:right;font-family:monospace;">₱${(o.cashTendered ?? 0).toStringAsFixed(2)}</td></tr>'
          '<tr><td style="color:#388e3c;">Change</td>'
          '<td></td><td style="text-align:right;font-family:monospace;color:#388e3c;">₱${(o.change ?? 0).toStringAsFixed(2)}</td></tr>'
        : '';

    return '''<!DOCTYPE html><html><head><meta charset="UTF-8">
<title>Receipt — ${o.displayId}</title>
<style>
  body{font-family:sans-serif;max-width:400px;margin:20px auto;padding:20px;color:#212121;}
  @media print{body{margin:0;}}
  .hdr{background:linear-gradient(135deg,#1565c0,#2e7d32);color:#fff;padding:14px;border-radius:8px;text-align:center;margin-bottom:14px;overflow-wrap:anywhere;}
  .section{font-size:9px;color:#9e9e9e;text-transform:uppercase;letter-spacing:1px;font-weight:700;margin:10px 0 4px;}
  .divider{border:none;border-top:1px solid #e0e0e0;margin:10px 0;}
  table{width:100%;border-collapse:collapse;}
  td{padding:3px 0;font-size:11px;vertical-align:top;}
  .lbl{color:#757575;width:120px;}
  .footer{text-align:center;font-size:10px;color:#9e9e9e;margin-top:14px;}
</style></head><body>
<div class="hdr">
  <div style="background:#fff;border-radius:8px;width:44px;height:44px;display:inline-flex;align-items:center;justify-content:center;margin-bottom:6px;"><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 240" width="30" height="36"><defs><linearGradient id="dg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#2E86D6"/><stop offset="1" stop-color="#3B3A9E"/></linearGradient></defs><ellipse cx="100" cy="212" rx="92" ry="17" fill="none" stroke="#5BA7E0" stroke-width="4"/><ellipse cx="100" cy="208" rx="66" ry="11" fill="none" stroke="#2E86D6" stroke-width="4"/><path d="M100 8 C 92 22,32 98,32 146 A 68 68 0 0 0 168 146 C 168 98,108 22,100 8 Z" fill="#FFF" stroke="url(#dg)" stroke-width="11" stroke-linejoin="round"/><path d="M100 58 C 70 88,58 122,62 150 C 66 176,84 192,100 198 C 116 192,134 176,138 150 C 142 122,130 88,100 58 Z" fill="none" stroke="#4E9A3E" stroke-width="8" stroke-linejoin="round"/><g fill="none" stroke="#4E9A3E" stroke-width="5" stroke-linecap="round"><path d="M100 104 L100 196"/><path d="M100 150 C 92 140,86 132,82 120"/><path d="M100 150 C 108 140,114 132,118 120"/><path d="M100 176 C 92 170,86 164,82 156"/><path d="M100 176 C 108 170,114 164,118 156"/></g></svg></div>
  <div style="font-size:16px;font-weight:800;letter-spacing:2px;">$safeStationNameUpper</div>
  <div style="font-size:9px;letter-spacing:1.5px;opacity:.85;">$safeStationTaglineUpper</div>
  <div style="font-size:10px;opacity:.6;margin-top:2px;">Esguerra St., Caloocan City</div>
</div>
<div style="display:flex;justify-content:space-between;align-items:center;">
  <span style="font-size:13px;font-weight:800;letter-spacing:1px;">OFFICIAL RECEIPT</span>
  <span style="font-size:11px;font-weight:700;color:$paidColor;">${isPaid ? '✓ PAID' : '⏳ UNPAID'}</span>
</div>
<hr class="divider">
<div class="section">Order Information</div>
<table><tr><td class="lbl">Order ID</td><td style="font-family:monospace;color:#1565c0;">${o.displayId}</td></tr>
<tr><td class="lbl">Date</td><td>$dateStr</td></tr>
<tr><td class="lbl">Order Type</td><td>${o.type}</td></tr></table>
<div class="section">Customer</div>
<table><tr><td class="lbl">Name</td><td>${o.customerName}</td></tr>
<tr><td class="lbl">Contact</td><td>${o.customerContact}</td></tr>
${o.type == 'Delivery' && o.address.isNotEmpty ? '<tr><td class="lbl">Address</td><td>${o.address}</td></tr>' : ''}
</table>
<hr class="divider">
<div class="section">Items</div>
<table>$items</table>
${customerNoteOf(o).isNotEmpty ? '<div style="font-size:11px;margin-top:4px;"><b>Note:</b> ${const HtmlEscape().convert(printableNote(customerNoteOf(o)))}</div>' : ''}
<hr class="divider">
<table>
<tr><td>Subtotal</td><td></td><td style="text-align:right;font-family:monospace;">₱${o.amount.toStringAsFixed(2)}</td></tr>
<tr><td>Delivery Fee</td><td></td><td style="text-align:right;font-family:monospace;color:#9e9e9e;">₱0.00</td></tr>
<tr><td style="font-weight:700;">TOTAL</td><td></td><td style="text-align:right;font-family:monospace;font-weight:700;color:#1565c0;">₱${o.amount.toStringAsFixed(2)}</td></tr>
</table>
<hr class="divider">
<div class="section">Payment</div>
<table>
<tr><td class="lbl">Method</td><td>${o.paymentMethod}</td></tr>
<tr><td class="lbl">Status</td><td style="color:$paidColor;">${o.paymentStatus}</td></tr>
$tendered
</table>
<div class="footer">
  <p>Thank you for choosing $safeStationName!</p>
  <p>Business Hours: Mon–Fri  8:00 AM – 5:00 PM</p>
  <p>This receipt serves as proof of purchase.</p>
  <p style="margin-top:6px;">Powered by <strong>AquaLink PH</strong></p>
</div>
</body></html>''';
  }

  static String _formatDateStatic(DateTime dt) {
    const months = ['Jan','Feb','Mar','Apr','May','Jun',
                    'Jul','Aug','Sep','Oct','Nov','Dec'];
    final h    = dt.hour > 12 ? dt.hour - 12 : (dt.hour == 0 ? 12 : dt.hour);
    final m    = dt.minute.toString().padLeft(2, '0');
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year}  $h:$m $ampm';
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  /// Parses Walk-in notes like "5-Gallon ×2 ₱60 | Slim Gallon ×1 ₱20"
  /// into individual item rows.
  List<Widget> _parseWalkinItems(String notes) {
    final items = notes.split(' | ').where((s) => s.trim().isNotEmpty).toList();
    final widgets = <Widget>[];
    for (final item in items) {
      // Expected format: "ProductName ×qty ₱total"
      final qtyIdx   = item.lastIndexOf('×');
      final priceIdx = item.lastIndexOf('₱');
      if (qtyIdx == -1 || priceIdx == -1 || qtyIdx >= priceIdx) {
        widgets.add(Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(item, style: TextStyle(fontSize: 12, color: AppColors.text)),
        ));
        continue;
      }
      final name     = item.substring(0, qtyIdx).trim();
      final qtyStr   = item.substring(qtyIdx + 1, priceIdx).trim();
      final priceStr = item.substring(priceIdx + 1).trim();
      final qty      = int.tryParse(qtyStr) ?? 0;
      final total    = double.tryParse(priceStr) ?? 0.0;
      final unitPrice = qty > 0 ? total / qty : 0.0;

      widgets.add(Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(name,
                style: TextStyle(fontSize: 13, color: AppColors.text))),
            Text('×$qty',
                style: TextStyle(fontSize: 12, color: AppColors.muted)),
            const SizedBox(width: 12),
            Text('₱${total.toStringAsFixed(2)}',
                style: TextStyle(fontSize: 13, color: AppColors.text,
                    fontWeight: FontWeight.w600, fontFeatures: const [FontFeature('tnum')])),
          ]),
          Text('  ₱${unitPrice.toStringAsFixed(2)} each',
              style: TextStyle(fontSize: 11, color: AppColors.muted)),
        ]),
      ));
    }
    return widgets;
  }

  Widget _divider() => Divider(
      color: AppColors.border, height: 1, thickness: 1);

  Widget _section(String label) => Align(
    alignment: Alignment.centerLeft,
    child: Text(label,
        style: TextStyle(fontSize: 9, color: AppColors.muted,
            fontWeight: FontWeight.w700, letterSpacing: 1.2)),
  );

  Widget _row(String label, String value,
      {bool mono = false, Color? color}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 130,
            child: Text(label,
                style: TextStyle(fontSize: 11, color: AppColors.muted)),
          ),
          Expanded(child: Text(value,
              style: TextStyle(
                  fontSize: 11,
                  color: color ?? AppColors.text,
                  fontWeight: FontWeight.w500,
                  fontFeatures: mono ? const [FontFeature('tnum')] : null))),
        ]),
      );

  Widget _totalRow(String label, double amount,
      {bool bold = false, bool muted = false, Color? color}) =>
      Row(children: [
        Expanded(child: Text(label,
            style: TextStyle(
                fontSize: bold ? 13 : 12,
                color: muted ? AppColors.muted : (color ?? AppColors.text),
                fontWeight: bold ? FontWeight.w700 : FontWeight.normal))),
        Text('₱${amount.toStringAsFixed(2)}',
            style: TextStyle(
                fontSize: bold ? 14 : 12,
                color: color ?? (muted ? AppColors.muted : AppColors.text),
                fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
                fontFeatures: const [FontFeature('tnum')])),
      ]);

  String _formatDate(DateTime dt) {
    const months = ['Jan','Feb','Mar','Apr','May','Jun',
                    'Jul','Aug','Sep','Oct','Nov','Dec'];
    final h    = dt.hour > 12 ? dt.hour - 12 : (dt.hour == 0 ? 12 : dt.hour);
    final m    = dt.minute.toString().padLeft(2, '0');
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year}  $h:$m $ampm';
  }
}
