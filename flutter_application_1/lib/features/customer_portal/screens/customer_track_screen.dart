import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/utils/errors.dart';

class CustomerTrackScreen extends StatefulWidget {
  final VoidCallback? onMessage;
  const CustomerTrackScreen({super.key, this.onMessage});
  @override
  State<CustomerTrackScreen> createState() => _CustomerTrackScreenState();
}

class _CustomerTrackScreenState extends State<CustomerTrackScreen> {
  Stream<QuerySnapshot>? _activeOrdersStream;
  final Set<String> _cancellingIds = {};

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    final uid = AuthService.currentUser?.uid;
    if (uid != null) {
      _activeOrdersStream = FirebaseFirestore.instance
          .collection('orders')
          .where('customerId', isEqualTo: uid)
          .where('status', whereIn: [
            'Pending', 'Confirmed', 'On the Way to Pick Up',
            'Gallons Collected', 'Refilling', 'In Transit', 'Ready for Pickup',
          ])
          .snapshots();
    }
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    super.dispose();
  }

  void _onTheme() => setState(() {});

  static const _cancelReasons = [
    'Changed my mind',
    'Ordered by mistake',
    'Wrong address or details',
    'Other',
  ];

  // Returns the chosen reason string, or null if the customer dismissed.
  Future<String?> _showCancelDialog() {
    String? reason;
    final otherCtrl = TextEditingController();
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final isOther = reason == 'Other';
          final ok = reason != null &&
              (!isOther || otherCtrl.text.trim().isNotEmpty);
          return Dialog(
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14)),
            child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: AppColors.danger.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.cancel_outlined,
                          size: 16, color: AppColors.danger),
                    ),
                    const SizedBox(width: 10),
                    Text('Cancel Order',
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: AppColors.text)),
                    const Spacer(),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon:
                          Icon(Icons.close, size: 18, color: AppColors.muted),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ]),
                  const SizedBox(height: 4),
                  Text('Why are you cancelling this order?',
                      style: AppTextStyles.bodySmall),
                  const SizedBox(height: 8),
                  ..._cancelReasons.map((r) {
                    final selected = reason == r;
                    return InkWell(
                      onTap: () => setS(() => reason = r),
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(children: [
                          Container(
                            width: 18, height: 18,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: selected
                                    ? AppColors.danger
                                    : AppColors.border,
                                width: selected ? 5 : 2,
                              ),
                              color: AppColors.surface,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(r,
                                style: TextStyle(
                                    fontSize: 13, color: AppColors.text)),
                          ),
                        ]),
                      ),
                    );
                  }),
                  if (isOther) ...[
                    const SizedBox(height: 4),
                    TextField(
                      controller: otherCtrl,
                      onChanged: (_) => setS(() {}),
                      maxLines: 2,
                      maxLength: 200,
                      decoration: InputDecoration(
                        hintText: 'Describe your reason…',
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8)),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: AppColors.danger),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Row(children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(ctx),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.muted,
                          side: BorderSide(color: AppColors.border),
                        ),
                        child: const Text('Go Back'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: ok
                            ? () {
                                final r = isOther
                                    ? otherCtrl.text.trim()
                                    : reason!;
                                Navigator.pop(ctx, r);
                              }
                            : null,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.danger.withValues(alpha: 0.08),
                          foregroundColor: AppColors.danger,
                          shadowColor: Colors.transparent,
                          elevation: 0,
                          side: BorderSide(color: AppColors.danger.withValues(alpha: 0.30)),
                          disabledBackgroundColor:
                              AppColors.danger.withValues(alpha: 0.04),
                          disabledForegroundColor:
                              AppColors.danger.withValues(alpha: 0.4),
                        ),
                        child: const Text('Cancel Order',
                            style: TextStyle(fontWeight: FontWeight.w600)),
                      ),
                    ),
                  ]),
                ],
              ),
            )),
          );
        },
      ),
    );
  }

  Future<void> _doCancel(Map<String, dynamic> data, String id) async {
    final reason = await _showCancelDialog();
    if (reason == null || !mounted) return;
    setState(() => _cancellingIds.add(id));
    final messenger = ScaffoldMessenger.of(context);
    try {
      final isRefill =
          (data['orderCategory'] as String?) == 'Refill';
      final qty = data['quantity'] as int? ?? 1;
      await FirestoreService.cancelOrderByCustomer(
        id,
        reason,
        inventoryItemName: isRefill
            ? null
            : (data['inventoryItemName'] as String? ?? '5-Gallon Container'),
        qty: qty,
      );
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(
          content: Text(friendlyError(e)),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
        ));
      }
    } finally {
      if (mounted) setState(() => _cancellingIds.remove(id));
    }
  }

  // ── Step arrays ─────────────────────────────────────────────────────────────

  static const _deliverySteps       = ['Pending', 'Confirmed', 'In Transit', 'Delivered'];
  static const _pickupSteps         = ['Pending', 'Ready for Pickup', 'Picked Up'];
  static const _refillDeliverySteps = [
    'Pending', 'Confirmed', 'On the Way to Pick Up',
    'Gallons Collected', 'Refilling', 'In Transit', 'Delivered'
  ];
  static const _refillPickupSteps   = [
    'Pending', 'Refilling', 'Ready for Pickup', 'Picked Up'
  ];

  static const _refillDeliveryLabels = [
    'Placed', 'Confirmed', 'On the Way', 'Collected', 'Refilling', 'Returning', 'Returned!'
  ];
  static const _refillPickupLabels   = [
    'Placed', 'Refilling', 'Ready!', 'Done!'
  ];
  static const _deliveryLabels       = ['Placed', 'Confirmed', 'In Transit', 'Delivered'];
  static const _pickupLabels         = ['Placed', 'Ready!', 'Done!'];

  List<String> _stepsFor(String type, bool isRefill) {
    if (isRefill && type == 'Pick-up') return _refillPickupSteps;
    if (isRefill) return _refillDeliverySteps;
    if (type == 'Pick-up') return _pickupSteps;
    return _deliverySteps;
  }

  List<String> _labelsFor(String type, bool isRefill) {
    if (isRefill && type == 'Pick-up') return _refillPickupLabels;
    if (isRefill) return _refillDeliveryLabels;
    if (type == 'Pick-up') return _pickupLabels;
    return _deliveryLabels;
  }

  int _stepIndex(String status, String type, bool isRefill) {
    final steps = _stepsFor(type, isRefill);
    final idx   = steps.indexOf(status);
    return idx < 0 ? 0 : idx;
  }

  @override
  Widget build(BuildContext context) {
    final user = AuthService.currentUser;
    if (user == null) {
      return Center(
          child: Text('Not logged in.', style: TextStyle(color: AppColors.muted)));
    }

    return StreamBuilder<QuerySnapshot>(
      // No orderBy here — combining whereIn + orderBy requires a composite
      // Firestore index that may not exist and causes silent hangs.
      // We sort client-side instead (active orders are few).
      stream: _activeOrdersStream!,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return Center(
              child: CircularProgressIndicator(color: AppColors.accent));
        }
        if (snapshot.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.cloud_off_outlined, size: 48,
                    color: AppColors.muted.withValues(alpha: 0.5)),
                const SizedBox(height: 12),
                Text('Could not load tracking data.',
                    style: TextStyle(color: AppColors.text,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text('Please check your connection and try again.',
                    style: TextStyle(color: AppColors.muted, fontSize: 12),
                    textAlign: TextAlign.center),
              ]),
            ),
          );
        }
        // Sort newest-first client-side.
        final docs = [...(snapshot.data?.docs ?? [])]
          ..sort((a, b) {
            final aTs = (a.data() as Map<String, dynamic>)['createdAt']
                as Timestamp?;
            final bTs = (b.data() as Map<String, dynamic>)['createdAt']
                as Timestamp?;
            if (aTs == null) return 1;
            if (bTs == null) return -1;
            return bTs.compareTo(aTs);
          });

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Track Delivery',
                style: AppTextStyles.heading1),
            const SizedBox(height: 4),
            Text('Live status of your active orders.',
                style: AppTextStyles.bodySmall),
            const SizedBox(height: 20),
            if (docs.isEmpty)
              _emptyState()
            else
              Expanded(
                child: ListView.builder(
                  itemCount: docs.length,
                  itemBuilder: (context, i) {
                    final data = docs[i].data() as Map<String, dynamic>;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: _trackCard(data, docs[i].id),
                    );
                  },
                ),
              ),
          ]),
        );
      },
    );
  }

  Widget _trackCard(Map<String, dynamic> data, String id) {
    final status   = data['status']        as String? ?? 'Pending';
    final qty      = data['quantity']      as int?    ?? 1;
    final address  = data['address']       as String? ?? '—';
    final type     = data['type']          as String? ?? 'Delivery';
    final amount   = (data['amount']       as num?    ?? 0).toDouble();
    final isRefill = (data['orderCategory'] as String?) == 'Refill';
    final steps       = _stepsFor(type, isRefill);
    final labels      = _labelsFor(type, isRefill);
    final currentStep = _stepIndex(status, type, isRefill);
    final isCancelling = _cancellingIds.contains(id);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text('ORD-${id.substring(0, 6).toUpperCase()}',
                style: TextStyle(fontSize: 13, color: AppColors.accent,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature('tnum')])),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: AppColors.accent.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: AppColors.accent.withValues(alpha: 0.3)),
            ),
            child: Text(type,
                style: AppTextStyles.labelMd.copyWith(color: AppColors.accent)),
          ),
        ]),
        const SizedBox(height: 4),
        Text('$qty gallon${qty > 1 ? 's' : ''} · ₱${amount.toStringAsFixed(0)}',
            style: AppTextStyles.bodySmall),
        const SizedBox(height: 2),
        Text(address,
            style: AppTextStyles.bodySmall,
            maxLines: 1, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 16),

        // ── Progress steps ─────────────────────────────────────────────────
        Row(children: List.generate(steps.length * 2 - 1, (i) {
          if (i.isOdd) {
            final lineIndex = i ~/ 2;
            final done = lineIndex < currentStep;
            return Expanded(child: Container(
              height: 2,
              color: done ? AppColors.accent : AppColors.border,
            ));
          }
          final stepIndex = i ~/ 2;
          final done   = stepIndex < currentStep;
          final active = stepIndex == currentStep;
          return Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 28, height: 28,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: done
                    ? AppColors.accent2
                    : active ? AppColors.accent : AppColors.surface2,
                border: Border.all(
                    color: done || active ? AppColors.accent : AppColors.border,
                    width: active ? 2 : 1),
              ),
              child: done
                  ? const Icon(Icons.check, size: 14, color: Colors.white)
                  : null,
            ),
            const SizedBox(height: 4),
            SizedBox(
              width: 72,
              child: Text(
                labels[stepIndex],
                textAlign: TextAlign.center,
                maxLines: 2,
                style: TextStyle(
                    fontSize: 12,
                    color: active ? AppColors.accent : AppColors.muted,
                    fontWeight: active ? FontWeight.w600 : FontWeight.normal),
              ),
            ),
          ]);
        })),

        // ── Cancel / message row ───────────────────────────────────────────
        const SizedBox(height: 12),
        Divider(color: AppColors.border, height: 1),
        const SizedBox(height: 10),
        if (status == 'Pending')
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: isCancelling ? null : () => _doCancel(data, id),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.danger,
                backgroundColor: AppColors.danger.withValues(alpha: 0.08),
                side: BorderSide(
                    color: AppColors.danger.withValues(alpha: 0.4)),
                padding: const EdgeInsets.symmetric(vertical: 10),
              ),
              icon: isCancelling
                  ? SizedBox(
                      width: 14, height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: AppColors.danger))
                  : const Icon(Icons.cancel_outlined, size: 16),
              label: Text(
                  isCancelling ? 'Cancelling…' : 'Cancel Order',
                  style: const TextStyle(
                      fontWeight: FontWeight.w600, fontSize: 13)),
            ),
          )
        else
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.chat_bubble_outline_rounded,
                size: 13, color: AppColors.muted),
            const SizedBox(width: 6),
            Text('Need to change this order? ',
                style: AppTextStyles.bodySmall),
            GestureDetector(
              onTap: widget.onMessage,
              child: Text('Message the station',
                  style: AppTextStyles.bodySmall.copyWith(
                      color: AppColors.accent,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.underline,
                      decorationColor: AppColors.accent)),
            ),
          ]),
      ]),
    );
  }

  Widget _emptyState() => Expanded(
    child: Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.inventory_2_outlined, size: 48,
            color: AppColors.muted.withValues(alpha: 0.5)),
        const SizedBox(height: 12),
        Text('No active orders.',
            style: AppTextStyles.bodyCustomer),
        const SizedBox(height: 4),
        Text('Place a delivery or pick-up order to start tracking.',
            style: AppTextStyles.bodySmall),
      ]),
    ),
  );
}
