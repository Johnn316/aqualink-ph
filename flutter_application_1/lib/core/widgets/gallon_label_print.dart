import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter/material.dart' show Color;
import 'package:qr_flutter/qr_flutter.dart';

import 'package:flutter_application_1/core/services/branding_service.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/widgets/gallon_label_html.dart';
import 'package:flutter_application_1/features/customers/models/customer_model.dart';
import 'package:flutter_application_1/features/qr_tracking/models/gallon_model.dart';

@JS('printReceiptHtml')
external void _printReceiptHtml(String html);

/// Generates A4 label sheet (3×4 = 12 per sheet) from [gallons], opens the
/// browser print dialog via the shared JS helper, then marks all gallons as
/// printed in Firestore.
Future<void> printGallonLabels(List<GallonModel> gallons) async {
  if (gallons.isEmpty) return;

  // Render each QR code to a base64 PNG (level H — high error correction).
  final qrImages = await Future.wait(gallons.map((g) => _qrBase64(g.qrCode)));

  final labelHtml = StringBuffer();
  final brandHtml = buildGallonLabelBrandHtml(
    stationName: BrandingService.stationName,
    stationTagline: BrandingService.stationTagline,
  );
  for (int i = 0; i < gallons.length; i++) {
    final g      = gallons[i];
    final aqCode = CustomerModel.codeFromId(g.customerId);
    labelHtml.write('''
<div class="label">
  <img class="qr" src="data:image/png;base64,${qrImages[i]}" alt="QR">
  <div class="code">${_esc(g.gallonCode)}</div>
  <div class="name">${_esc(g.customerName)}</div>
  <div class="cust">${_esc(aqCode)}</div>
  <div class="brand">$brandHtml</div>
</div>
''');
  }

  final html = '''<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Gallon QR Labels</title>
<style>
  @page { size: A4 portrait; margin: 8mm; }
  *, *::before, *::after { box-sizing: border-box; margin: 0; padding: 0; }
  body { font-family: Arial, Helvetica, sans-serif; background: #fff; color: #000; }
  .grid {
    display: grid;
    grid-template-columns: repeat(3, 1fr);
    gap: 4mm;
  }
  .label {
    border: 0.5pt dashed #aaa;
    border-radius: 2mm;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    padding: 4mm 3mm;
    page-break-inside: avoid;
    text-align: center;
    background: #fff;
  }
  .qr {
    width: 40mm;
    height: 40mm;
    display: block;
    image-rendering: crisp-edges;
  }
  .code  { font-size: 10pt; font-weight: 700; margin-top: 2.5mm; letter-spacing: 0.4pt; }
  .name  { font-size: 8pt;  font-weight: 600; margin-top: 1mm; }
  .cust  { font-size: 7pt;  color: #444; margin-top: 0.5mm; }
  .brand {
    font-size: 5.5pt;
    color: #888;
    margin-top: 1.5mm;
    border-top: 0.3pt solid #ddd;
    padding-top: 1mm;
    width: 100%;
    text-align: center;
  }
  @media print {
    body { background: #fff !important; }
  }
</style>
</head>
<body>
<div class="grid">
${labelHtml.toString()}
</div>
</body>
</html>''';

  _printReceiptHtml(html);

  // Mark each gallon as printed in Firestore.
  final ids = gallons
      .where((g) => g.id != null && g.id!.isNotEmpty)
      .map((g) => g.id!)
      .toList();
  await FirestoreService.markGallonsPrinted(ids);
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
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');
