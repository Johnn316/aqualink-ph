import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';

/// Guides staff through scanning each gallon in a refill order before
/// advancing the order status. Returns scan log entries on completion, or
/// null if the user cancels.
class GallonScanDialog extends StatefulWidget {
  final String orderId;
  final List<String> gallonIds;

  /// Logical step name written to the scan log.
  /// One of: 'collected' | 'returned' | 'dropped_off' | 'picked_up'
  final String step;
  final String orderCustomerId;

  const GallonScanDialog({
    super.key,
    required this.orderId,
    required this.gallonIds,
    required this.step,
    required this.orderCustomerId,
  });

  static Future<List<Map<String, dynamic>>?> show(
    BuildContext context, {
    required String orderId,
    required List<String> gallonIds,
    required String step,
    required String orderCustomerId,
  }) =>
      showDialog<List<Map<String, dynamic>>>(
        context: context,
        barrierDismissible: false,
        builder: (_) => GallonScanDialog(
          orderId: orderId,
          gallonIds: gallonIds,
          step: step,
          orderCustomerId: orderCustomerId,
        ),
      );

  @override
  State<GallonScanDialog> createState() => _GallonScanDialogState();
}

class _GallonScanDialogState extends State<GallonScanDialog> {
  bool _loading = true;
  List<_GallonEntry> _gallons = [];
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _loadGallons();
  }

  Future<void> _loadGallons() async {
    try {
      final entries = <_GallonEntry>[];
      for (final id in widget.gallonIds) {
        final snap = await FirebaseFirestore.instance
            .collection('gallons')
            .doc(id)
            .get();
        if (snap.exists) {
          final data = snap.data()!;
          entries.add(_GallonEntry(
            id: id,
            gallonCode: data['gallonCode'] as String? ?? id,
            qrCode: data['qrCode'] as String? ?? '',
          ));
        } else {
          entries.add(_GallonEntry(id: id, gallonCode: id, qrCode: ''));
        }
      }
      if (mounted) setState(() { _gallons = entries; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _loadError = e.toString(); _loading = false; });
    }
  }

  int get _scannedCount => _gallons.where((g) => g.verified).length;
  bool get _allVerified => _gallons.isNotEmpty && _scannedCount == _gallons.length;

  Future<void> _openScanner() async {
    final raw = await showDialog<String>(
      context: context,
      builder: (_) => const _InlineScanDialog(),
    );
    if (raw == null || !mounted) return;
    _handleQr(raw);
  }

  void _handleQr(String raw) {
    // Parse 'AQUALINK:{gallonCode}:{uid}' — or fall back to raw as the code
    String code = raw.toUpperCase();
    final parts = raw.split(':');
    if (parts.length >= 2 && parts[0].toUpperCase() == 'AQUALINK') {
      code = parts[1].toUpperCase();
    }

    final idx = _gallons.indexWhere(
      (g) => g.gallonCode.toUpperCase() == code || g.qrCode == raw,
    );

    if (idx < 0) {
      _showWrongGallon(code);
      return;
    }
    if (_gallons[idx].verified) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${_gallons[idx].gallonCode} is already checked.'),
        duration: const Duration(seconds: 2),
      ));
      return;
    }
    setState(() {
      _gallons[idx] = _gallons[idx].copyWith(verified: true, manual: false);
    });
  }

  void _showWrongGallon(String code) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text('Wrong Gallon',
            style: TextStyle(
                color: AppColors.danger,
                fontSize: 15,
                fontWeight: FontWeight.bold)),
        content: Text(
          '"$code" is not on this order or belongs to a different customer.\n'
          'Only scan the gallons listed below.',
          style: TextStyle(color: AppColors.muted, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('OK', style: TextStyle(color: AppColors.accent)),
          ),
        ],
      ),
    );
  }

  Future<void> _manualOverride(int idx) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final ctrl = TextEditingController();
        return StatefulBuilder(
          builder: (ctx2, ss) => AlertDialog(
            backgroundColor: AppColors.surface,
            title: Text('Manual Override',
                style: TextStyle(
                    color: AppColors.text,
                    fontSize: 15,
                    fontWeight: FontWeight.bold)),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(
                'Mark ${_gallons[idx].gallonCode} as verified without scanning?\n'
                'A reason is required.',
                style: TextStyle(color: AppColors.muted, fontSize: 13),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                autofocus: true,
                maxLines: 2,
                style: TextStyle(color: AppColors.text, fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'e.g. QR sticker worn off',
                  hintStyle: TextStyle(color: AppColors.muted),
                  filled: true,
                  fillColor: AppColors.surface2,
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: BorderSide(color: AppColors.border)),
                  enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: BorderSide(color: AppColors.border)),
                  focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: BorderSide(color: AppColors.accent)),
                ),
                onChanged: (_) => ss(() {}),
              ),
            ]),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx2),
                child:
                    Text('Cancel', style: TextStyle(color: AppColors.muted)),
              ),
              TextButton(
                onPressed: ctrl.text.trim().isEmpty
                    ? null
                    : () => Navigator.pop(ctx2, ctrl.text.trim()),
                child: Text('Override',
                    style: TextStyle(
                        color: ctrl.text.trim().isEmpty
                            ? AppColors.muted
                            : AppColors.warn)),
              ),
            ],
          ),
        );
      },
    );
    if (reason != null && reason.isNotEmpty && mounted) {
      setState(() {
        _gallons[idx] = _gallons[idx].copyWith(
            verified: true, manual: true, manualReason: reason);
      });
    }
  }

  Future<void> _confirm() async {
    final user = AuthService.currentUser;
    final staffUid = user?.uid ?? '';
    String staffName = '';
    if (user != null) {
      try {
        final snap = await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .get();
        staffName =
            snap.data()?['name'] as String? ?? user.email ?? '';
      } catch (_) {
        staffName = user.email ?? '';
      }
    }
    final logs = _gallons.map((g) {
      final entry = <String, dynamic>{
        'gallonCode': g.gallonCode,
        'gallonId': g.id,
        'step': widget.step,
        'by': staffUid,
        'byName': staffName,
        'manual': g.manual,
      };
      if (g.manual && g.manualReason != null) entry['reason'] = g.manualReason!;
      return entry;
    }).toList();
    if (mounted) Navigator.pop(context, logs);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Dialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            CircularProgressIndicator(color: AppColors.accent),
            const SizedBox(height: 16),
            Text('Loading gallon details…',
                style: TextStyle(color: AppColors.muted, fontSize: 13)),
          ]),
        ),
      );
    }

    if (_loadError != null) {
      return Dialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.error_outline, color: AppColors.danger, size: 40),
            const SizedBox(height: 12),
            Text('Failed to load gallons',
                style: TextStyle(
                    color: AppColors.text, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text(_loadError!,
                style: TextStyle(color: AppColors.muted, fontSize: 12)),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () => Navigator.pop(context),
              style:
                  ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
              child:
                  const Text('Close', style: TextStyle(color: Colors.white)),
            ),
          ]),
        ),
      );
    }

    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
              // ── Header ───────────────────────────────────────────────
              Row(children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppColors.accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(Icons.qr_code_scanner_rounded,
                      color: AppColors.accent, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text('Scan Gallons',
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: AppColors.text)),
                    Text(
                      '$_scannedCount of ${_gallons.length} verified',
                      style: TextStyle(
                          fontSize: 12,
                          color: _allVerified
                              ? AppColors.accent2
                              : AppColors.muted),
                    ),
                  ]),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(Icons.close, color: AppColors.muted, size: 18),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ]),
              const SizedBox(height: 10),

              // ── Progress bar ─────────────────────────────────────────
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: _gallons.isEmpty
                      ? 0
                      : _scannedCount / _gallons.length,
                  backgroundColor: AppColors.border,
                  color: _allVerified ? AppColors.accent2 : AppColors.accent,
                  minHeight: 3,
                ),
              ),
              const SizedBox(height: 16),

              // ── Gallon checklist ─────────────────────────────────────
              for (var i = 0; i < _gallons.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _gallonRow(i),
                ),
              const SizedBox(height: 4),

              // ── Action ───────────────────────────────────────────────
              if (!_allVerified)
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                    ),
                    icon: const Icon(Icons.qr_code_scanner, size: 18),
                    label: const Text('Scan Next Gallon',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    onPressed: _openScanner,
                  ),
                )
              else ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppColors.accent2.withValues(alpha: 0.08),
                    border: Border.all(
                        color: AppColors.accent2.withValues(alpha: 0.3)),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(children: [
                    Icon(Icons.check_circle_outline,
                        color: AppColors.accent2, size: 16),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'All ${_gallons.length} '
                        'gallon${_gallons.length > 1 ? 's' : ''} verified!',
                        style: TextStyle(
                            color: AppColors.accent2,
                            fontSize: 13,
                            fontWeight: FontWeight.w600),
                      ),
                    ),
                  ]),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent2,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                    ),
                    onPressed: _confirm,
                    child: const Text('Confirm & Advance',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ]),
          ),
        ),
      ),
    );
  }

  Widget _gallonRow(int i) {
    final g = _gallons[i];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: g.verified
            ? AppColors.accent2.withValues(alpha: 0.07)
            : AppColors.surface2,
        border: Border.all(
            color: g.verified
                ? AppColors.accent2.withValues(alpha: 0.4)
                : AppColors.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(children: [
        Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            color: g.verified
                ? AppColors.accent2.withValues(alpha: 0.15)
                : AppColors.border.withValues(alpha: 0.3),
            shape: BoxShape.circle,
          ),
          child: Icon(
            g.verified ? Icons.check : Icons.radio_button_unchecked_rounded,
            size: 14,
            color: g.verified ? AppColors.accent2 : AppColors.muted,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Text(g.gallonCode,
                style: TextStyle(
                    fontSize: 13,
                    color: AppColors.text,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'monospace')),
            if (g.manual && g.manualReason != null)
              Text('Manual: ${g.manualReason}',
                  style: TextStyle(
                      fontSize: 10,
                      color: AppColors.warn,
                      fontStyle: FontStyle.italic)),
          ]),
        ),
        if (!g.verified)
          GestureDetector(
            onTap: () => _manualOverride(i),
            child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text('Manual',
                  style: TextStyle(
                      fontSize: 11,
                      color: AppColors.warn,
                      decoration: TextDecoration.underline,
                      decorationColor: AppColors.warn)),
            ),
          ),
      ]),
    );
  }
}

// ── Data model ───────────────────────────────────────────────────────────────

class _GallonEntry {
  final String id;
  final String gallonCode;
  final String qrCode;
  final bool verified;
  final bool manual;
  final String? manualReason;

  const _GallonEntry({
    required this.id,
    required this.gallonCode,
    required this.qrCode,
    this.verified = false,
    this.manual = false,
    this.manualReason,
  });

  _GallonEntry copyWith({bool? verified, bool? manual, String? manualReason}) =>
      _GallonEntry(
        id: id,
        gallonCode: gallonCode,
        qrCode: qrCode,
        verified: verified ?? this.verified,
        manual: manual ?? this.manual,
        manualReason: manualReason ?? this.manualReason,
      );
}

// ── Embedded QR scanner dialog ───────────────────────────────────────────────

class _InlineScanDialog extends StatefulWidget {
  const _InlineScanDialog();
  @override
  State<_InlineScanDialog> createState() => _InlineScanDialogState();
}

class _InlineScanDialogState extends State<_InlineScanDialog> {
  final MobileScannerController _ctrl = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    facing: CameraFacing.back,
  );
  bool _detected = false;
  bool _torchOn = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_detected) return;
    final raw = capture.barcodes.firstOrNull?.rawValue;
    if (raw != null && raw.isNotEmpty) {
      _detected = true;
      Navigator.pop(context, raw);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.black,
      insetPadding: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: SizedBox(
        width: double.infinity,
        height: 360,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Stack(children: [
            MobileScanner(controller: _ctrl, onDetect: _onDetect),
            Positioned(
              top: 14, left: 0, right: 0,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Text(
                    'Point camera at gallon QR code',
                    style: TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
              ),
            ),
            Positioned(
              bottom: 14, left: 0, right: 0,
              child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                IconButton(
                  icon: Icon(
                    _torchOn ? Icons.flashlight_off : Icons.flashlight_on,
                    color: Colors.white,
                    size: 28,
                  ),
                  onPressed: () {
                    _ctrl.toggleTorch();
                    setState(() => _torchOn = !_torchOn);
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.close,
                      color: Colors.white, size: 28),
                  onPressed: () => Navigator.pop(context),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
