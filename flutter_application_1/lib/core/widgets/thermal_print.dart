import 'dart:convert';
import 'dart:js_interop';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/services/branding_service.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/core/widgets/order_note.dart';

@JS('printReceiptHtml')
external void _jsThermalPrintHtml(String html);

@JS('buildThermalReceiptPng')
external JSPromise<JSString> _jsBuildReceiptPng(String dataJson);

@JS('shareOrDownloadPng')
external JSPromise<JSAny?> _jsShareReceiptPng(String base64, String filename);

@JS('getThermalFormat')
external JSString? _jsGetThermalFormat();

@JS('setThermalFormat')
external void _jsSetThermalFormat(String val);

// ─── Public API ───────────────────────────────────────────────────────────────

Future<void> showThermalReceiptDialog(BuildContext ctx, OrderModel order) {
  return showDialog(
    context: ctx,
    builder: (_) => _ThermalReceiptDialog(order: order),
  );
}

// ─── Internal dialog ──────────────────────────────────────────────────────────

class _ThermalReceiptDialog extends StatefulWidget {
  final OrderModel order;
  const _ThermalReceiptDialog({required this.order});
  @override
  State<_ThermalReceiptDialog> createState() => _ThermalReceiptDialogState();
}

class _ThermalReceiptDialogState extends State<_ThermalReceiptDialog> {
  bool _usePng = false;
  bool _busy   = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_jsGetThermalFormat()?.toDart == 'png') _usePng = true;
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [

              // Title
              Row(children: [
                Icon(Icons.receipt_long_outlined, size: 18, color: AppColors.accent),
                const SizedBox(width: 8),
                Expanded(child: Text('Thermal Receipt (4×6)',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700,
                        color: AppColors.text))),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(Icons.close, size: 16, color: AppColors.muted),
                  padding: EdgeInsets.zero, visualDensity: VisualDensity.compact,
                ),
              ]),
              const SizedBox(height: 16),

              // Preview
              _ThermalReceiptPreview(order: widget.order),
              const SizedBox(height: 16),

              // Format selector
              _FormatTile(
                title: 'Browser print (USB / Windows driver)',
                subtitle: 'Opens Chrome print dialog · set paper size 100×150 mm',
                icon: Icons.print_outlined,
                selected: !_usePng,
                onTap: () => setState(() => _usePng = false),
              ),
              const SizedBox(height: 8),
              _FormatTile(
                title: 'Share PNG (ZLabel / phone)',
                subtitle: 'Shares 800×1200 px image · pick ZLabel from share sheet',
                icon: Icons.share_outlined,
                selected: _usePng,
                onTap: () => setState(() => _usePng = true),
              ),
              const SizedBox(height: 16),

              if (_error != null) ...[
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.danger.withValues(alpha: 0.1),
                    border: Border.all(color: AppColors.danger.withValues(alpha: 0.3)),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(_error!,
                      style: TextStyle(fontSize: 11, color: AppColors.danger)),
                ),
                const SizedBox(height: 12),
              ],

              Row(children: [
                Expanded(child: OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.muted,
                      side: BorderSide(color: AppColors.border),
                      padding: const EdgeInsets.symmetric(vertical: 12)),
                  child: const Text('Cancel'),
                )),
                const SizedBox(width: 12),
                Expanded(child: ElevatedButton.icon(
                  onPressed: _busy ? null : _doPrint,
                  style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12)),
                  icon: _busy
                      ? const SizedBox(width: 14, height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : Icon(_usePng ? Icons.share_outlined : Icons.print_outlined, size: 15),
                  label: Text(_usePng ? 'Share PNG' : 'Print',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                )),
              ]),
            ]),
          ),
        ),
      ),
    );
  }

  Future<void> _doPrint() async {
    setState(() { _busy = true; _error = null; });
    _jsSetThermalFormat(_usePng ? 'png' : 'browser');
    try {
      if (!_usePng) {
        _jsThermalPrintHtml(buildThermalReceiptHtml(widget.order));
        if (mounted) Navigator.pop(context);
      } else {
        final dataJson = buildThermalReceiptDataJson(widget.order);
        final result   = await _jsBuildReceiptPng(dataJson).toDart;
        final base64   = result.toDart;
        final filename = 'receipt-${widget.order.displayId}.png';
        await _jsShareReceiptPng(base64, filename).toDart;
        if (mounted) Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) setState(() { _error = 'Error: ${friendlyError(e)}'; });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

// ─── Thermal receipt preview widget ──────────────────────────────────────────

class _ThermalReceiptPreview extends StatelessWidget {
  final OrderModel order;
  const _ThermalReceiptPreview({required this.order});

  @override
  Widget build(BuildContext context) {
    final isPaid     = order.paymentStatus == 'Paid';
    final paidColor  = isPaid ? const Color(0xFF388E3C) : const Color(0xFFB71C1C);
    final date       = order.createdAt != null ? _fmtDate(order.createdAt!) : '—';
    final unitPrice  = order.quantity > 0 ? order.amount / order.quantity : 0.0;

    return Center(
      child: Container(
        width: 188,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: Colors.black26),
          borderRadius: BorderRadius.circular(3),
          boxShadow: const [
            BoxShadow(color: Colors.black12, blurRadius: 4, offset: Offset(0, 2))
          ],
        ),
        child: DefaultTextStyle(
          style: const TextStyle(fontFamily: 'monospace', color: Colors.black),
          child: Column(crossAxisAlignment: CrossAxisAlignment.center, mainAxisSize: MainAxisSize.min,
            children: [
            Text(BrandingService.stationName.toUpperCase(),
                maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false,
                style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w900,
                    letterSpacing: 1.0),
                textAlign: TextAlign.center),
            Text(BrandingService.stationTagline,
                maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false,
                style: const TextStyle(fontSize: 5.0, color: Colors.black54),
                textAlign: TextAlign.center),
            _dash(),
            Text('OFFICIAL RECEIPT',
                style: const TextStyle(fontSize: 7.5, fontWeight: FontWeight.bold),
                textAlign: TextAlign.center),
            const SizedBox(height: 3),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
              decoration: BoxDecoration(border: Border.all(color: paidColor, width: 1)),
              child: Text(isPaid ? '★ PAID ★' : '☐ UNPAID',
                  style: TextStyle(fontSize: 6, fontWeight: FontWeight.bold, color: paidColor),
                  textAlign: TextAlign.center),
            ),
            _dash(),
            _kv('Order', order.displayId),
            _kv('Date', date),
            _kv('Type', order.type),
            _dash(),
            _kv('Customer', order.customerName),
            _dash(),
            _kv(order.categoryLabel, '×${order.quantity}  ₱${order.amount.toStringAsFixed(0)}'),
            Text('  @ ₱${unitPrice.toStringAsFixed(2)} each',
                style: const TextStyle(fontSize: 5.5, color: Colors.black38)),
            if (customerNoteOf(order).isNotEmpty)
              Text('Note: ${printableNote(customerNoteOf(order))}',
                  style: const TextStyle(fontSize: 5.5, color: Colors.black87)),
            _dash(),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 2),
              decoration: BoxDecoration(border: Border.all(color: Colors.black, width: 1)),
              child: Text('TOTAL  ₱${order.amount.toStringAsFixed(2)}',
                  style: const TextStyle(fontSize: 8, fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center),
            ),
            _dash(),
            _kv('Method', order.paymentMethod),
            if (order.gcashRefNumber?.isNotEmpty ?? false)
              _kv('GCash', order.gcashRefNumber!),
            if (order.paidByName?.isNotEmpty ?? false)
              _kv('By', order.paidByName!),
            _dash(),
            Text('Thank you for choosing ${BrandingService.stationName}!',
                style: const TextStyle(fontSize: 5, color: Colors.black38),
                textAlign: TextAlign.center),
          ]),
        ),
      ),
    );
  }

  Widget _dash() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: SizedBox(
      width: double.infinity, height: 1,
      child: CustomPaint(painter: _DashedLinePainter()),
    ),
  );

  Widget _kv(String k, String v) => Padding(
    padding: const EdgeInsets.only(bottom: 1.5),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('$k ', style: const TextStyle(fontSize: 6, color: Colors.black45)),
      Expanded(child: Text(v,
          style: const TextStyle(fontSize: 6, fontWeight: FontWeight.w600),
          overflow: TextOverflow.ellipsis)),
    ]),
  );
}

class _DashedLinePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.black26..strokeWidth = 0.5;
    double x = 0;
    while (x < size.width) {
      canvas.drawLine(Offset(x, 0), Offset((x + 4).clamp(0, size.width), 0), paint);
      x += 8;
    }
  }
  @override
  bool shouldRepaint(covariant CustomPainter _) => false;
}

// ─── Format tile ──────────────────────────────────────────────────────────────

class _FormatTile extends StatelessWidget {
  final String title, subtitle;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  const _FormatTile({required this.title, required this.subtitle,
                     required this.icon, required this.selected,
                     required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.accent.withValues(alpha: 0.08)
              : AppColors.surface2,
          border: Border.all(
              color: selected ? AppColors.accent : AppColors.border,
              width: selected ? 1.5 : 1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(children: [
          Icon(icon, size: 18,
              color: selected ? AppColors.accent : AppColors.muted),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: TextStyle(
                fontSize: 12, fontWeight: FontWeight.w600,
                color: selected ? AppColors.accent : AppColors.text)),
            Text(subtitle, style: TextStyle(fontSize: 10, color: AppColors.muted)),
          ])),
          if (selected)
            Icon(Icons.check_circle, size: 16, color: AppColors.accent),
        ]),
      ),
    );
  }
}

// ─── HTML builder (browser print 100×150 mm) ─────────────────────────────────

String buildThermalReceiptHtml(OrderModel o, {
  String? stationName,
  String? stationTagline,
}) {
  final isPaid    = o.paymentStatus == 'Paid';
  final paidColor = isPaid ? '#388e3c' : '#b71c1c';
  final dateStr   = o.createdAt != null ? _fmtDate(o.createdAt!) : '—';
  final resolvedStationName = stationName ?? BrandingService.stationName;
  final resolvedStationTagline = stationTagline ?? BrandingService.stationTagline;
  final safeStationName = _esc(resolvedStationName);
  final safeStationNameUpper = _esc(resolvedStationName.toUpperCase());
  final safeStationTaglineUpper = _esc(resolvedStationTagline.toUpperCase());

  // Items
  final ib = StringBuffer();
  if (o.type == 'Walk-in' && (o.notes?.isNotEmpty ?? false)) {
    for (final s in o.notes!.split(' | ').where((x) => x.trim().isNotEmpty)) {
      final qIdx = s.lastIndexOf('×');
      final pIdx = s.lastIndexOf('₱');
      if (qIdx == -1 || pIdx == -1) {
        ib.write('<tr><td class="desc">${_esc(s)}</td><td></td>'
            '<td class="amt">—</td></tr>');
        continue;
      }
      final name  = _esc(s.substring(0, qIdx).trim());
      final qty   = int.tryParse(s.substring(qIdx + 1, pIdx).trim()) ?? 0;
      final total = double.tryParse(s.substring(pIdx + 1).trim()) ?? 0.0;
      final unit  = qty > 0 ? total / qty : 0.0;
      ib.write('<tr><td class="desc">$name</td>'
          '<td class="qty">×$qty</td>'
          '<td class="amt">₱${total.toStringAsFixed(2)}</td></tr>'
          '<tr><td colspan="3" class="subp">@ ₱${unit.toStringAsFixed(2)} each</td></tr>');
    }
  } else {
    final unit = o.quantity > 0 ? o.amount / o.quantity : 0.0;
    ib.write('<tr><td class="desc">${_esc(o.categoryLabel)}</td>'
        '<td class="qty">×${o.quantity}</td>'
        '<td class="amt">₱${o.amount.toStringAsFixed(2)}</td></tr>'
        '<tr><td colspan="3" class="subp">@ ₱${unit.toStringAsFixed(2)} each</td></tr>');
  }

  final tendered = (o.cashTendered ?? 0) > 0
      ? '<div class="row"><span>Tendered</span>'
        '<span>₱${(o.cashTendered ?? 0).toStringAsFixed(2)}</span></div>'
        '<div class="row"><span>Change</span>'
        '<span style="color:#388e3c;">₱${(o.change ?? 0).toStringAsFixed(2)}</span></div>'
      : '';
  final gcash = (o.gcashRefNumber?.isNotEmpty ?? false)
      ? '<div class="row"><span>GCash Ref</span>'
        '<span class="bold">${_esc(o.gcashRefNumber!)}</span></div>'
      : '';
  final verified = (o.paidByName?.isNotEmpty ?? false)
      ? '<div class="row"><span>Verified by</span>'
        '<span class="bold">${_esc(o.paidByName!)}</span></div>'
        '${o.paidAt != null ? '<div class="row"><span>at</span>'
          '<span>${_esc(_fmtDate(o.paidAt!))}</span></div>' : ''}'
      : '';
  final addr = (o.type == 'Delivery' && o.address.isNotEmpty)
      ? '<div class="row"><span>Address</span>'
        '<span>${_esc(o.address)}</span></div>'
      : '';

  return '''<!DOCTYPE html><html><head><meta charset="UTF-8">
<title>Receipt — ${o.displayId}</title>
<style>
@page{size:100mm 150mm;margin:0}
*,*::before,*::after{box-sizing:border-box;margin:0;padding:0}
body{font-family:"Courier New",Courier,monospace;background:#fff;color:#000;
  width:100mm;padding:3mm;font-size:8pt;line-height:1.3}
.c{text-align:center}.bold{font-weight:700}
.big{font-size:12.5pt;font-weight:700;overflow-wrap:anywhere}.med{font-size:9pt;font-weight:700}
.dash{border:none;border-top:1px dashed #000;margin:2mm 0}
.sbox{border:2px solid $paidColor;padding:1mm 3mm;text-align:center;font-size:9pt;
  font-weight:700;color:$paidColor;margin:1.5mm auto;display:table;letter-spacing:1pt}
.row{display:flex;justify-content:space-between;margin-bottom:1mm;gap:2mm}
.row>span:first-child{color:#555;flex-shrink:0;min-width:18mm}
.tbox{border:2.5px solid #000;padding:1.5mm 3mm;text-align:center;font-size:10.5pt;
  font-weight:700;margin:1.5mm 0;letter-spacing:.5pt}
.sh{font-size:7pt;font-weight:700;letter-spacing:1pt;margin-bottom:1.5mm}
table{width:100%;border-collapse:collapse}
td{padding:.8mm 0;font-size:7.5pt;vertical-align:top}
.qty{text-align:center;width:10mm}.amt{text-align:right;font-weight:700;
  width:18mm;font-variant-numeric:tabular-nums}
.subp{font-size:6.5pt;color:#555;padding-bottom:1.5mm}
.foot{text-align:center;font-size:6.5pt;color:#666;margin-top:1.5mm}
@media print{body{background:#fff!important}}
</style></head><body>
<div class="c" style="margin-bottom:1.5mm;"><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 240" width="12mm" height="14.4mm"><path d="M100 8 C 92 22,32 98,32 146 A 68 68 0 0 0 168 146 C 168 98,108 22,100 8 Z" fill="#FFF" stroke="#000" stroke-width="11" stroke-linejoin="round"/><path d="M100 58 C 70 88,58 122,62 150 C 66 176,84 192,100 198 C 116 192,134 176,138 150 C 142 122,130 88,100 58 Z" fill="none" stroke="#000" stroke-width="8" stroke-linejoin="round"/><g fill="none" stroke="#000" stroke-width="5" stroke-linecap="round"><path d="M100 104 L100 196"/><path d="M100 150 C 92 140,86 132,82 120"/><path d="M100 150 C 108 140,114 132,118 120"/><path d="M100 176 C 92 170,86 164,82 156"/><path d="M100 176 C 108 170,114 164,118 156"/></g></svg></div>
<div class="c big">$safeStationNameUpper</div>
<div class="c" style="font-size:6pt;letter-spacing:1.5pt;overflow-wrap:anywhere;">$safeStationTaglineUpper</div>
<div class="c" style="font-size:6pt;">Esguerra St., Caloocan City</div>
<hr class="dash">
<div class="c med">OFFICIAL RECEIPT</div>
<div class="sbox">${isPaid ? '★ PAID ★' : '□ UNPAID'}</div>
<hr class="dash">
<div class="row"><span>Order</span><span class="bold">${_esc(o.displayId)}</span></div>
<div class="row"><span>Date</span><span>$dateStr</span></div>
<div class="row"><span>Type</span><span>${_esc(o.type)}</span></div>
<hr class="dash">
<div class="row"><span>Customer</span><span>${_esc(o.customerName)}</span></div>
<div class="row"><span>Contact</span><span>${_esc(o.customerContact)}</span></div>
$addr
<hr class="dash">
<div class="sh">ITEMS</div>
<table>${ib.toString()}</table>
${customerNoteOf(o).isNotEmpty ? '<div class="row"><span>Note: ${_esc(printableNote(customerNoteOf(o)))}</span></div>' : ''}
<hr class="dash">
<div class="row"><span>Subtotal</span><span>₱${o.amount.toStringAsFixed(2)}</span></div>
<div class="tbox">TOTAL  ₱${o.amount.toStringAsFixed(2)}</div>
<hr class="dash">
<div class="row"><span>Method</span><span>${_esc(o.paymentMethod)}</span></div>
$tendered$gcash$verified
<hr class="dash">
<div class="foot">
<div>Thank you for choosing $safeStationName!</div>
<div>Mon–Fri  8:00 AM – 5:00 PM</div>
<div>This receipt serves as proof of purchase.</div>
<div style="margin-top:1mm;">Powered by <b>AquaLink PH</b></div>
</div>
</body></html>''';
}

// ─── JSON data for canvas PNG builder ─────────────────────────────────────────

String buildThermalReceiptDataJson(OrderModel o, {
  String? stationName,
  String? stationTagline,
}) {
  final items = <Map<String, dynamic>>[];
  if (o.type == 'Walk-in' && (o.notes?.isNotEmpty ?? false)) {
    for (final s in o.notes!.split(' | ').where((x) => x.trim().isNotEmpty)) {
      final qIdx = s.lastIndexOf('×');
      final pIdx = s.lastIndexOf('₱');
      if (qIdx == -1 || pIdx == -1) {
        items.add({'desc': s, 'qty': '1', 'unitPrice': '0.00', 'total': '0.00'});
        continue;
      }
      final qty   = int.tryParse(s.substring(qIdx + 1, pIdx).trim()) ?? 0;
      final total = double.tryParse(s.substring(pIdx + 1).trim()) ?? 0.0;
      items.add({
        'desc':      s.substring(0, qIdx).trim(),
        'qty':       qty.toString(),
        'unitPrice': (qty > 0 ? total / qty : 0.0).toStringAsFixed(2),
        'total':     total.toStringAsFixed(2),
      });
    }
  } else {
    final unit = o.quantity > 0 ? o.amount / o.quantity : 0.0;
    items.add({
      'desc':      o.categoryLabel,
      'qty':       o.quantity.toString(),
      'unitPrice': unit.toStringAsFixed(2),
      'total':     o.amount.toStringAsFixed(2),
    });
  }
  return jsonEncode({
    'stationName': stationName ?? BrandingService.stationName,
    'stationTagline': stationTagline ?? BrandingService.stationTagline,
    'orderId':      o.displayId,
    'date':         o.createdAt != null ? _fmtDate(o.createdAt!) : '—',
    'type':         o.type,
    'customerName': o.customerName,
    'contact':      o.customerContact,
    'address':      o.address,
    'items':        items,
    'note':         printableNote(customerNoteOf(o)),
    'total':        o.amount.toStringAsFixed(2),
    'paymentMethod':o.paymentMethod,
    'isPaid':       o.paymentStatus == 'Paid',
    'gcashRef':     o.gcashRefNumber ?? '',
    'paidByName':   o.paidByName ?? '',
    'paidAt':       o.paidAt != null ? _fmtDate(o.paidAt!) : '',
  });
}

// ─── Shared private helpers ───────────────────────────────────────────────────

String _esc(String s) => s
    .replaceAll('&', '&amp;').replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;').replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');

String _fmtDate(DateTime dt) {
  const m = ['Jan','Feb','Mar','Apr','May','Jun',
              'Jul','Aug','Sep','Oct','Nov','Dec'];
  final h  = dt.hour > 12 ? dt.hour - 12 : (dt.hour == 0 ? 12 : dt.hour);
  final mi = dt.minute.toString().padLeft(2, '0');
  final ap = dt.hour >= 12 ? 'PM' : 'AM';
  return '${m[dt.month - 1]} ${dt.day}, ${dt.year}  $h:$mi $ap';
}
