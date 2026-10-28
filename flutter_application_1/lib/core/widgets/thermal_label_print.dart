import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/features/customers/models/customer_model.dart';
import 'package:flutter_application_1/features/qr_tracking/models/gallon_model.dart';
import 'gallon_label_print.dart';
import 'package:flutter_application_1/core/utils/errors.dart';

@JS('printReceiptHtml')
external void _jsThermalLabelPrintHtml(String html);

@JS('buildThermalLabelSheetPng')
external JSPromise<JSString> _jsBuildLabelPng(String labelsJson);

@JS('shareOrDownloadPng')
external JSPromise<JSAny?> _jsShareLabelPng(String base64, String filename);

@JS('getThermalFormat')
external JSString? _jsGetLabelFormat();

@JS('setThermalFormat')
external void _jsSetLabelFormat(String val);

// ─── Public API ───────────────────────────────────────────────────────────────

/// Shows a three-way format picker (A4 · Thermal Browser · Thermal PNG) then prints.
Future<void> showLabelFormatPicker(BuildContext ctx, List<GallonModel> gallons) {
  return showDialog(
    context: ctx,
    builder: (_) => _LabelFormatDialog(gallons: gallons),
  );
}

// ─── Thermal HTML builder (browser print) ────────────────────────────────────

Future<void> printGallonLabelsThermal(List<GallonModel> gallons) async {
  if (gallons.isEmpty) return;
  final limited   = gallons.take(6).toList();
  final qrImages  = await Future.wait(limited.map((g) => _qrBase64(g.qrCode)));

  final lb = StringBuffer();
  for (int i = 0; i < limited.length; i++) {
    final g      = limited[i];
    final aqCode = CustomerModel.codeFromId(g.customerId);
    final name   = g.customerName.length > 20
        ? '${g.customerName.substring(0, 19)}…'
        : g.customerName;
    lb.write('<div class="label">'
        '<img class="qr" src="data:image/png;base64,${qrImages[i]}" alt="QR">'
        '<div class="code">${_esc(g.gallonCode)}</div>'
        '<div class="name">${_esc(name)}</div>'
        '<div class="aq">${_esc(aqCode)}</div>'
        '</div>');
  }

  final html = '''<!DOCTYPE html><html lang="en"><head>
<meta charset="utf-8">
<title>Gallon Labels — Thermal 4×6</title>
<style>
@page{size:100mm 150mm;margin:0}
*,*::before,*::after{box-sizing:border-box;margin:0;padding:0}
body{font-family:Arial,Helvetica,sans-serif;background:#fff;color:#000;
  width:100mm;height:150mm;overflow:hidden}
.grid{display:grid;grid-template-columns:repeat(2,50mm);
  grid-template-rows:repeat(3,50mm);width:100mm;height:150mm}
.label{border:.4pt dashed #aaa;display:flex;flex-direction:column;
  align-items:center;justify-content:center;padding:2mm 1.5mm;text-align:center}
.qr{width:34mm;height:34mm;display:block;image-rendering:crisp-edges}
.code{font-size:7.5pt;font-weight:700;margin-top:1.5mm;letter-spacing:.3pt}
.name{font-size:6.5pt;font-weight:600;margin-top:.5mm;
  max-width:46mm;overflow:hidden;white-space:nowrap;text-overflow:ellipsis}
.aq{font-size:5.5pt;color:#555;margin-top:.5mm}
@media print{body{background:#fff!important}}
</style></head><body>
<div class="grid">${lb.toString()}</div>
</body></html>''';

  _jsThermalLabelPrintHtml(html);
  await _markPrinted(gallons);
}

// ─── PNG share builder ────────────────────────────────────────────────────────

Future<void> shareGallonLabelsPng(List<GallonModel> gallons) async {
  if (gallons.isEmpty) return;
  final limited   = gallons.take(6).toList();
  final qrImages  = await Future.wait(limited.map((g) => _qrBase64(g.qrCode)));

  final labelsData = List.generate(limited.length, (i) {
    final g = limited[i];
    return {
      'qrBase64':    qrImages[i],
      'gallonCode':  g.gallonCode,
      'customerName':g.customerName,
      'aqCode':      CustomerModel.codeFromId(g.customerId),
    };
  });

  final result   = await _jsBuildLabelPng(jsonEncode(labelsData)).toDart;
  final base64   = result.toDart;
  if (base64.isEmpty) return;

  final firstName = limited.first.customerName.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '-');
  await _jsShareLabelPng(base64, 'labels-$firstName.png').toDart;
  await _markPrinted(gallons);
}

// ─── Internal dialog ──────────────────────────────────────────────────────────

class _LabelFormatDialog extends StatefulWidget {
  final List<GallonModel> gallons;
  const _LabelFormatDialog({required this.gallons});
  @override
  State<_LabelFormatDialog> createState() => _LabelFormatDialogState();
}

// 0 = A4, 1 = Thermal browser, 2 = Thermal PNG
class _LabelFormatDialogState extends State<_LabelFormatDialog> {
  int _format = 0;
  bool _busy  = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final saved = _jsGetLabelFormat()?.toDart;
    if (saved == 'thermal_browser') {
      _format = 1;
    } else if (saved == 'thermal_png') {
      _format = 2;
    }
  }

  int get _thermalCount => widget.gallons.length.clamp(0, 6);

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [

              // Title
              Row(children: [
                Icon(Icons.qr_code_2, size: 18, color: AppColors.accent),
                const SizedBox(width: 8),
                Expanded(child: Text('Print Gallon Labels',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700,
                        color: AppColors.text))),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(Icons.close, size: 16, color: AppColors.muted),
                  padding: EdgeInsets.zero, visualDensity: VisualDensity.compact,
                ),
              ]),
              const SizedBox(height: 16),

              // Format options
              _FmtTile(
                title: 'A4 sheet (12 labels)',
                subtitle: 'Browser print · 3×4 grid on A4 paper',
                icon: Icons.picture_as_pdf_outlined,
                preview: _GridPreview(cols: 3, rows: 4),
                selected: _format == 0,
                onTap: () => setState(() => _format = 0),
              ),
              const SizedBox(height: 8),
              _FmtTile(
                title: 'Thermal 4×6 — Browser  ($_thermalCount labels)',
                subtitle: 'Opens print dialog · 2×3 on 100×150 mm',
                icon: Icons.print_outlined,
                preview: _GridPreview(cols: 2, rows: 3, accent: true),
                selected: _format == 1,
                onTap: () => setState(() => _format = 1),
              ),
              const SizedBox(height: 8),
              _FmtTile(
                title: 'Thermal 4×6 — Share PNG  ($_thermalCount labels)',
                subtitle: 'Shares 800×1200 px image · ZLabel / phone',
                icon: Icons.share_outlined,
                preview: _GridPreview(cols: 2, rows: 3, accent: true),
                selected: _format == 2,
                onTap: () => setState(() => _format = 2),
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
                      : Icon(_format == 2 ? Icons.share_outlined : Icons.print_outlined, size: 15),
                  label: Text(_format == 2 ? 'Share PNG' : 'Print',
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
    switch (_format) {
      case 0: _jsSetLabelFormat('a4'); break;
      case 1: _jsSetLabelFormat('thermal_browser'); break;
      default: _jsSetLabelFormat('thermal_png');
    }
    try {
      if (_format == 0) {
        await printGallonLabels(widget.gallons);
      } else if (_format == 1) {
        await printGallonLabelsThermal(widget.gallons);
      } else {
        await shareGallonLabelsPng(widget.gallons);
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() { _error = 'Error: ${friendlyError(e)}'; });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class _FmtTile extends StatelessWidget {
  final String title, subtitle;
  final IconData icon;
  final Widget preview;
  final bool selected;
  final VoidCallback onTap;
  const _FmtTile({required this.title, required this.subtitle, required this.icon,
                  required this.preview, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(10),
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
          preview,
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600,
                color: selected ? AppColors.accent : AppColors.text)),
            const SizedBox(height: 2),
            Text(subtitle, style: TextStyle(fontSize: 10, color: AppColors.muted)),
          ])),
          if (selected)
            Icon(Icons.check_circle, size: 16, color: AppColors.accent),
        ]),
      ),
    );
  }
}

class _GridPreview extends StatelessWidget {
  final int cols, rows;
  final bool accent;
  const _GridPreview({required this.cols, required this.rows, this.accent = false});

  @override
  Widget build(BuildContext context) {
    const cellSize = 11.0;
    const gap      = 1.0;
    final w = cols * cellSize + (cols - 1) * gap;
    final h = rows * cellSize + (rows - 1) * gap;
    return SizedBox(
      width: w, height: h,
      child: GridView.builder(
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          crossAxisSpacing: gap,
          mainAxisSpacing: gap,
        ),
        itemCount: cols * rows,
        itemBuilder: (context, i) => Container(
          decoration: BoxDecoration(
            color: accent
                ? AppColors.accent.withValues(alpha: 0.1)
                : AppColors.surface2,
            border: Border.all(
                color: accent
                    ? AppColors.accent.withValues(alpha: 0.4)
                    : AppColors.border,
                width: 0.5),
          ),
          child: Icon(Icons.qr_code, size: 6,
              color: accent ? AppColors.accent.withValues(alpha: 0.6) : Colors.black26),
        ),
      ),
    );
  }
}

// ─── Private helpers ──────────────────────────────────────────────────────────

Future<void> _markPrinted(List<GallonModel> gallons) async {
  final ids = gallons
      .where((g) => g.id != null && g.id!.isNotEmpty)
      .map((g) => g.id!)
      .toList();
  if (ids.isNotEmpty) await FirestoreService.markGallonsPrinted(ids);
}

Future<String> _qrBase64(String data) async {
  final painter = QrPainter(
    data: data,
    version: QrVersions.auto,
    errorCorrectionLevel: QrErrorCorrectLevel.H,
    eyeStyle: const QrEyeStyle(
        eyeShape: QrEyeShape.square, color: Color(0xFF000000)),
    dataModuleStyle: const QrDataModuleStyle(
        dataModuleShape: QrDataModuleShape.square, color: Color(0xFF000000)),
  );
  final byteData = await painter.toImageData(600);
  if (byteData == null) return '';
  final bytes = byteData.buffer.asUint8List(
      byteData.offsetInBytes, byteData.lengthInBytes);
  return base64Encode(bytes);
}

String _esc(String s) => s
    .replaceAll('&', '&amp;').replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;').replaceAll('"', '&quot;');
