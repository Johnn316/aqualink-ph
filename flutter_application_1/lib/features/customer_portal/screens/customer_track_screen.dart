import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';

class CustomerTrackScreen extends StatefulWidget {
  const CustomerTrackScreen({super.key});
  @override
  State<CustomerTrackScreen> createState() => _CustomerTrackScreenState();
}

class _CustomerTrackScreenState extends State<CustomerTrackScreen> {
  Stream<QuerySnapshot>? _activeOrdersStream;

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
                    fontWeight: FontWeight.w600, fontFeatures: const [FontFeature('tnum')])),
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

        // Progress steps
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
