import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';

/// Full-screen GCash QR dialog — shows QR, account info, amount due, and
/// a "Save QR" download button.  Lazy-loads the QR from Firestore.
///
/// [amount] optional — when given, displays it prominently (staff/delivery use).
/// [customerInstruction] — when true shows the customer scan instruction line.
Future<void> showGcashQrDialog(
  BuildContext context, {
  double? amount,
  bool customerInstruction = false,
}) =>
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: Colors.black.withValues(alpha: 0.70),
      transitionDuration: const Duration(milliseconds: 200),
      transitionBuilder: (ctx2, anim, sec, child) => FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1.0).animate(
            CurvedAnimation(parent: anim, curve: Curves.easeOutCubic),
          ),
          child: child,
        ),
      ),
      pageBuilder: (ctx3, a1, a2) => _GcashQrDialogBody(
        amount: amount,
        customerInstruction: customerInstruction,
      ),
    );

// ─────────────────────────────────────────────────────────────────────────────

class _GcashQrDialogBody extends StatefulWidget {
  const _GcashQrDialogBody({this.amount, required this.customerInstruction});
  final double? amount;
  final bool   customerInstruction;

  @override
  State<_GcashQrDialogBody> createState() => _GcashQrDialogBodyState();
}

Uint8List _dataUrlBytes(String dataUrl) {
  final comma = dataUrl.indexOf(',');
  return base64Decode(dataUrl.substring(comma + 1));
}

// GCash account + QR image, cached for the session: the dialog opens
// instantly after the first load and refreshes in the background.
({String name, String number, String? qr})? _gcashCache;

class _GcashQrDialogBodyState extends State<_GcashQrDialogBody> {
  String? _qrDataUrl;
  String  _accountName   = '';
  String  _accountNumber = '';
  bool    _loading       = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    final c = _gcashCache;
    if (c != null) {
      _accountName   = c.name;
      _accountNumber = c.number;
      _qrDataUrl     = c.qr;
      _loading       = false;
    }
    _load();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        FirestoreService.getAppConfig(),
        FirestoreService.getGcashQr(),
      ]);
      final appData = results[0].data() as Map<String, dynamic>?;
      final qrData  = results[1].data() as Map<String, dynamic>?;
      _gcashCache = (
        name:   appData?['gcashAccountName']   as String? ?? '',
        number: appData?['gcashAccountNumber'] as String? ?? '',
        qr:     qrData?['image']               as String?,
      );
      if (mounted) {
        setState(() {
          _accountName   = appData?['gcashAccountName']   as String? ?? '';
          _accountNumber = appData?['gcashAccountNumber'] as String? ?? '';
          _qrDataUrl     = qrData?['image']               as String?;
          _loading       = false;
        });
      }
    } catch (e) {
      // Keep showing cached details if a background refresh fails.
      if (mounted && _gcashCache == null) {
        setState(() { _loading = false; _error = 'Could not load GCash details.'; });
      }
    }
  }

  String _formatNumber(String n) {
    if (n.length == 11 && n.startsWith('09')) {
      return '${n.substring(0, 4)} ${n.substring(4, 7)} ${n.substring(7)}';
    }
    return n;
  }

  void _saveQr() {
    final dataUrl = _qrDataUrl;
    if (dataUrl == null) return;
    final anchor = web.document.createElement('a') as web.HTMLAnchorElement
      ..href = dataUrl
      ..setAttribute('download', 'gcash_qr.jpg')
      ..click();
    web.URL.revokeObjectURL(anchor.href);
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400, minWidth: 300),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: _loading
                ? const SizedBox(
                    height: 200,
                    child: Center(child: CircularProgressIndicator()))
                : _error != null
                    ? _errorView()
                    : _content(),
          ),
        ),
      ),
    );
  }

  Widget _errorView() => Column(mainAxisSize: MainAxisSize.min, children: [
    const Icon(Icons.cloud_off_outlined, size: 36, color: Colors.grey),
    const SizedBox(height: 12),
    Text(_error!, style: const TextStyle(color: Colors.black54, fontSize: 13)),
    const SizedBox(height: 16),
    TextButton(
      onPressed: () => Navigator.pop(context),
      child: const Text('Close'),
    ),
  ]);

  Widget _content() {
    final hasQr     = _qrDataUrl != null;
    final hasName   = _accountName.isNotEmpty;
    final hasNumber = _accountNumber.isNotEmpty;

    return Column(mainAxisSize: MainAxisSize.min, children: [
      // Title row
      Row(children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: AppColors.accent.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(Icons.phone_android_outlined,
              size: 20, color: AppColors.accent),
        ),
        const SizedBox(width: 10),
        Text('GCash Payment',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700,
                color: Colors.black87)),
        const Spacer(),
        IconButton(
          icon: const Icon(Icons.close, size: 18, color: Colors.black54),
          onPressed: () => Navigator.pop(context),
          style: IconButton.styleFrom(
            minimumSize: const Size(32, 32),
            fixedSize: const Size(32, 32),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
      ]),

      if (widget.amount != null) ...[
        const SizedBox(height: 16),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            color: AppColors.accent.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(children: [
            Text('Amount Due',
                style: TextStyle(fontSize: 11, color: AppColors.accent,
                    fontWeight: FontWeight.w600, letterSpacing: 0.5)),
            const SizedBox(height: 4),
            Text('₱${widget.amount!.toStringAsFixed(0)}',
                style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800,
                    color: AppColors.accent,
                    fontFeatures: const [FontFeature('tnum')])),
          ]),
        ),
      ],

      if (hasQr) ...[
        const SizedBox(height: 16),
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.memory(
            _dataUrlBytes(_qrDataUrl!),
            width: 220, height: 220,
            fit: BoxFit.contain,
            errorBuilder: (ctx5, err5, st5) =>
                const Icon(Icons.broken_image, size: 80, color: Colors.grey),
          ),
        ),
      ] else ...[
        const SizedBox(height: 16),
        Container(
          width: 220, height: 120,
          decoration: BoxDecoration(
            color: Colors.grey.shade100,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.grey.shade300),
          ),
          child: const Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
            Icon(Icons.qr_code_2, size: 40, color: Colors.grey),
            SizedBox(height: 6),
            Text('No QR uploaded yet',
                style: TextStyle(fontSize: 11, color: Colors.grey)),
          ]),
        ),
      ],

      const SizedBox(height: 14),

      // Account info
      if (hasName || hasNumber)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.grey.shade50,
            border: Border.all(color: Colors.grey.shade200),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Send payment to:',
                style: TextStyle(fontSize: 10, color: Colors.grey.shade600)),
            const SizedBox(height: 4),
            if (hasName)
              Text(_accountName,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700,
                      color: Colors.black87)),
            if (hasNumber)
              Text(_formatNumber(_accountNumber),
                  style: const TextStyle(fontSize: 13, color: Colors.black54,
                      fontFeatures: [FontFeature('tnum')])),
          ]),
        ),

      if (widget.customerInstruction) ...[
        const SizedBox(height: 10),
        Text(
          'Scan or upload this QR in GCash, pay, then enter the reference number below.',
          style: AppTextStyles.labelMd.copyWith(color: AppColors.muted),
          textAlign: TextAlign.center,
        ),
      ],

      if (!widget.customerInstruction && widget.amount != null) ...[
        const SizedBox(height: 10),
        Text(
          'Ask the customer for the reference number after paying.',
          style: AppTextStyles.labelMd.copyWith(color: Colors.black54),
          textAlign: TextAlign.center,
        ),
      ],

      const SizedBox(height: 16),

      // Save QR button
      if (hasQr)
        SizedBox(
          width: double.infinity, height: 44,
          child: ElevatedButton.icon(
            icon: const Icon(Icons.download_rounded, size: 16),
            label: const Text('Save QR',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.accent,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: const StadiumBorder(),
            ),
            onPressed: _saveQr,
          ),
        ),

      const SizedBox(height: 8),
      SizedBox(
        width: double.infinity, height: 44,
        child: TextButton(
          onPressed: () => Navigator.pop(context),
          style: TextButton.styleFrom(
            foregroundColor: Colors.black54,
            shape: const StadiumBorder(),
          ),
          child: const Text('Close',
              style: TextStyle(fontWeight: FontWeight.w500, fontSize: 13)),
        ),
      ),
    ]);
  }
}
