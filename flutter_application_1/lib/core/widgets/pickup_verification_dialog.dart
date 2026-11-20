import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/services/pickup_verification_service.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/core/widgets/gallon_qr_scanner_dialog.dart';

typedef PickupScannerLauncher = Future<String?> Function(BuildContext context);

Future<bool?> showPickupVerificationDialog({
  required BuildContext context,
  required String orderId,
  bool allowFinalize = true,
}) => showDialog<bool>(
  context: context,
  barrierDismissible: false,
  builder: (_) =>
      PickupVerificationDialog(orderId: orderId, allowFinalize: allowFinalize),
);

class PickupVerificationDialog extends StatefulWidget {
  final String orderId;
  final bool allowFinalize;
  final PickupVerificationGateway? gateway;
  final PickupScannerLauncher? scannerLauncher;
  final Stream<String?>? authUidChanges;
  final String? signedInUid;

  const PickupVerificationDialog({
    super.key,
    required this.orderId,
    this.allowFinalize = true,
    this.gateway,
    this.scannerLauncher,
    this.authUidChanges,
    this.signedInUid,
  });

  @override
  State<PickupVerificationDialog> createState() =>
      _PickupVerificationDialogState();
}

class _PendingVerification {
  final String gallonId;
  final String method;
  final String requestId;
  final String? qrValue;
  final String? manualReason;

  const _PendingVerification({
    required this.gallonId,
    required this.method,
    required this.requestId,
    this.qrValue,
    this.manualReason,
  });
}

class _PickupVerificationDialogState extends State<PickupVerificationDialog> {
  late final PickupVerificationGateway _gateway;
  late final PickupScannerLauncher _scannerLauncher;
  late final String _beginRequestId;
  late final String _finalizeRequestId;
  StreamSubscription<PickupOrderState?>? _orderSub;
  StreamSubscription<String?>? _authSub;
  PickupOrderState? _order;
  Object? _streamError;
  String? _actionError;
  _PendingVerification? _pendingVerification;
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _gateway = widget.gateway ?? PickupVerificationService.instance;
    _scannerLauncher = widget.scannerLauncher ?? showGallonQrScanner;
    _beginRequestId = newPickupRequestId();
    _finalizeRequestId = newPickupRequestId();
    _orderSub = _gateway
        .watchOrder(widget.orderId)
        .listen(
          (order) {
            if (!mounted) return;
            setState(() {
              _order = order;
              _loading = false;
              _streamError = null;
              final pending = _pendingVerification;
              if (pending != null &&
                  order?.verifiedIds.contains(pending.gallonId) == true) {
                _pendingVerification = null;
                _actionError = null;
              }
            });
          },
          onError: (Object error) {
            if (!mounted) return;
            setState(() {
              _loading = false;
              _streamError = error;
            });
          },
        );
    final signedInUid =
        widget.signedInUid ?? FirebaseAuth.instance.currentUser?.uid;
    if (signedInUid != null) {
      final authUids =
          widget.authUidChanges ??
          FirebaseAuth.instance.authStateChanges().map((user) => user?.uid);
      _authSub = authUids.listen((uid) {
        if (uid == signedInUid || !mounted) return;
        Navigator.of(
          context,
          rootNavigator: true,
        ).popUntil((route) => route.isFirst);
      });
    }
  }

  @override
  void dispose() {
    _orderSub?.cancel();
    _authSub?.cancel();
    super.dispose();
  }

  bool _ambiguous(Object error) {
    final unwrapped = unwrapError(error);
    if (unwrapped is! FirebaseException) return false;
    return const {
      'unavailable',
      'deadline-exceeded',
      'internal',
      'unknown',
    }.contains(unwrapped.code);
  }

  Future<void> _begin() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await _gateway.begin(orderId: widget.orderId, requestId: _beginRequestId);
    } catch (error) {
      if (mounted) {
        setState(() {
          _actionError = _ambiguous(error)
              ? '${friendlyError(error)} The request may have completed; retry uses the same request ID.'
              : friendlyError(error);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scan(String gallonId) async {
    if (_busy) return;
    final raw = await _scannerLauncher(context);
    if (raw == null || raw.isEmpty || !mounted) return;
    final pending = _PendingVerification(
      gallonId: gallonId,
      method: 'qr',
      requestId: newPickupRequestId(),
      qrValue: raw,
    );
    await _verify(pending);
  }

  Future<void> _manual(String gallonId) async {
    if (_busy) return;
    final reason = await _manualReason();
    if (reason == null || !mounted) return;
    await _verify(
      _PendingVerification(
        gallonId: gallonId,
        method: 'manual',
        requestId: newPickupRequestId(),
        manualReason: reason,
      ),
    );
  }

  Future<String?> _manualReason() async {
    final controller = TextEditingController();
    String? error;
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: const Text('Manual verification'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Use only when the physical QR label cannot be scanned. The reason is saved with your account.',
                  style: TextStyle(color: AppColors.text2, fontSize: 12),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('pickup-manual-reason'),
                  controller: controller,
                  autofocus: true,
                  maxLength: 200,
                  maxLines: 3,
                  decoration: InputDecoration(
                    labelText: 'Required reason',
                    errorText: error,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              key: const Key('pickup-manual-submit'),
              onPressed: () {
                final value = controller.text.trim();
                if (value.length < 5) {
                  setDialogState(() {
                    error = 'Enter at least 5 characters.';
                  });
                  return;
                }
                Navigator.pop(dialogContext, value);
              },
              child: const Text('Verify manually'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    return result;
  }

  Future<void> _verify(_PendingVerification pending) async {
    final attemptId = _order?.attemptId;
    if (_busy || attemptId == null) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _pendingVerification = pending;
    });
    try {
      await _gateway.verify(
        orderId: widget.orderId,
        attemptId: attemptId,
        gallonId: pending.gallonId,
        method: pending.method,
        requestId: pending.requestId,
        qrValue: pending.qrValue,
        manualReason: pending.manualReason,
      );
      if (mounted) setState(() => _pendingVerification = null);
    } catch (error) {
      if (!mounted) return;
      final ambiguous = _ambiguous(error);
      setState(() {
        _actionError = ambiguous
            ? '${friendlyError(error)} Verification may have completed. Retry safely or wait for the live status.'
            : friendlyError(error);
        if (!ambiguous) _pendingVerification = null;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _finalize() async {
    final attemptId = _order?.attemptId;
    if (_busy || attemptId == null) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await _gateway.finalize(
        orderId: widget.orderId,
        attemptId: attemptId,
        requestId: _finalizeRequestId,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _actionError = _ambiguous(error)
              ? '${friendlyError(error)} Finalization may have completed. Retry uses the same request ID.'
              : friendlyError(error);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final compact = media.size.width < 600;
    final maxHeight = media.size.height - media.padding.vertical - 16;
    return SafeArea(
      child: AnimatedPadding(
        duration: const Duration(milliseconds: 150),
        padding: media.viewInsets + const EdgeInsets.all(8),
        child: Dialog(
          insetPadding: EdgeInsets.zero,
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(compact ? 12 : 16),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 640, maxHeight: maxHeight),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _header(),
                Flexible(
                  child: SingleChildScrollView(
                    key: const Key('pickup-verification-scroll'),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.all(compact ? 16 : 24),
                    child: _content(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header() => Container(
    padding: const EdgeInsets.fromLTRB(20, 16, 10, 16),
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: AppColors.border)),
    ),
    child: Row(
      children: [
        Icon(Icons.fact_check_outlined, color: AppColors.accent),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'Verify Gallons Collected',
            style: TextStyle(
              color: AppColors.text,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        IconButton(
          tooltip: 'Close verification',
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          icon: const Icon(Icons.close),
        ),
      ],
    ),
  );

  Widget _content() {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_streamError != null) {
      return _message(
        Icons.cloud_off_outlined,
        friendlyError(_streamError!),
        AppColors.danger,
      );
    }
    final order = _order;
    if (order == null) {
      return _message(
        Icons.search_off_outlined,
        'This order is no longer available.',
        AppColors.warn,
      );
    }
    if (order.isFinalized) {
      return Column(
        children: [
          _message(
            Icons.check_circle_outline,
            'Pickup is verified and the gallons are marked Collected.',
            AppColors.accent,
          ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Done'),
          ),
        ],
      );
    }
    if (order.status != 'On the Way to Pick Up') {
      return _message(
        Icons.sync_problem_outlined,
        'This order changed to ${order.status}. Close and review its current status.',
        AppColors.warn,
      );
    }

    final expected =
        order.isDraft ? order.expectedGallonIds : order.gallonIds.toList()
          ..sort();
    final verified = order.verifiedIds;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${_displayId(order.orderId)} · ${order.customerName}',
          style: TextStyle(
            color: AppColors.text,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '${order.quantity} expected gallon${order.quantity == 1 ? '' : 's'} · '
          '${verified.length} verified',
          key: const Key('pickup-progress'),
          style: TextStyle(color: AppColors.text2, fontSize: 12),
        ),
        const SizedBox(height: 14),
        if (!order.isDraft)
          _startPanel(order)
        else ...[
          for (final gallonId in expected)
            _gallonCard(order, gallonId, verified.contains(gallonId)),
          if (expected.isEmpty)
            _message(
              Icons.warning_amber_outlined,
              'No linked gallon IDs are available for verification.',
              AppColors.warn,
            ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: widget.allowFinalize
                ? ElevatedButton.icon(
                    key: const Key('pickup-finalize'),
                    onPressed:
                        !_busy &&
                            expected.isNotEmpty &&
                            verified.length == expected.length
                        ? _finalize
                        : null,
                    icon: _busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.inventory_2_outlined),
                    label: const Text('Finalize Gallons Collected'),
                  )
                : ElevatedButton.icon(
                    key: const Key('pickup-verification-done'),
                    onPressed:
                        !_busy &&
                            expected.isNotEmpty &&
                            verified.length == expected.length
                        ? () => Navigator.of(context).pop(true)
                        : null,
                    icon: const Icon(Icons.check_circle_outline),
                    label: const Text('Return to Batch'),
                  ),
          ),
        ],
        if (_actionError != null) ...[
          const SizedBox(height: 12),
          _message(Icons.error_outline, _actionError!, AppColors.danger),
          if (_pendingVerification != null) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('pickup-retry-verification'),
              onPressed: _busy ? null : () => _verify(_pendingVerification!),
              icon: const Icon(Icons.refresh),
              label: const Text('Retry same verification'),
            ),
          ],
        ],
      ],
    );
  }

  Widget _startPanel(PickupOrderState order) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.accent.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: AppColors.accent.withValues(alpha: 0.3)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Verify each physical gallon before collection.',
          style: TextStyle(color: AppColors.text, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        Text(
          order.gallonIds.map(order.labelFor).join(' · '),
          style: TextStyle(color: AppColors.text2, fontSize: 12),
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            key: const Key('pickup-start'),
            onPressed: _busy ? null : _begin,
            icon: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.play_arrow_rounded),
            label: const Text('Start verification'),
          ),
        ),
      ],
    ),
  );

  Widget _gallonCard(PickupOrderState order, String gallonId, bool verified) {
    PickupVerificationEntry? entry;
    for (final item in order.entries) {
      if (item.gallonId == gallonId) entry = item;
    }
    return Container(
      key: Key('pickup-gallon-$gallonId'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: verified
            ? AppColors.accent.withValues(alpha: 0.06)
            : AppColors.surface2,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: verified
              ? AppColors.accent.withValues(alpha: 0.4)
              : AppColors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  order.labelFor(gallonId),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppColors.text,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (verified)
                Semantics(
                  label: entry?.method == 'manual'
                      ? 'Manually verified'
                      : 'QR verified',
                  child: Chip(
                    avatar: Icon(
                      entry?.method == 'manual'
                          ? Icons.edit_note_outlined
                          : Icons.qr_code_2,
                      size: 15,
                    ),
                    label: Text(
                      entry?.method == 'manual' ? 'Manual' : 'QR verified',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                ),
            ],
          ),
          Text(
            gallonId,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: AppColors.muted, fontSize: 10),
          ),
          if (verified) ...[
            const SizedBox(height: 4),
            Text(
              'Verified by ${entry?.verifiedByName ?? 'Staff'}'
              '${entry?.manualReason == null ? '' : ' · ${entry!.manualReason}'}',
              style: TextStyle(color: AppColors.text2, fontSize: 11),
            ),
          ] else ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton.icon(
                  key: Key('pickup-scan-$gallonId'),
                  onPressed: _busy ? null : () => _scan(gallonId),
                  icon: const Icon(Icons.qr_code_scanner, size: 17),
                  label: const Text('Scan QR'),
                ),
                OutlinedButton.icon(
                  key: Key('pickup-manual-$gallonId'),
                  onPressed: _busy ? null : () => _manual(gallonId),
                  icon: const Icon(Icons.edit_note_outlined, size: 17),
                  label: const Text('Manual'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _message(IconData icon, String text, Color color) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: color.withValues(alpha: 0.3)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color, size: 19),
        const SizedBox(width: 9),
        Expanded(
          child: Text(text, style: TextStyle(color: AppColors.text2)),
        ),
      ],
    ),
  );

  String _displayId(String id) =>
      'ORD-${id.substring(0, id.length < 6 ? id.length : 6).toUpperCase()}';
}
