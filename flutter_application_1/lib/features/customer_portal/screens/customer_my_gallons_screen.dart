import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';

class CustomerMyGallonsScreen extends StatefulWidget {
  const CustomerMyGallonsScreen({super.key});
  @override
  State<CustomerMyGallonsScreen> createState() => _CustomerMyGallonsScreenState();
}

class _CustomerMyGallonsScreenState extends State<CustomerMyGallonsScreen> {
  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    super.dispose();
  }

  void _onTheme() => setState(() {});

  // Gallon status from QR tracking: 'Available' | 'In Use' | 'In Transit'
  Color _statusColor(String status) => switch (status) {
    'Available'  => AppColors.accent2,
    'In Use'     => AppColors.accent,
    'In Transit' => AppColors.warn,
    _            => AppColors.muted,
  };

  IconData _statusIcon(String status) => switch (status) {
    'Available'  => Icons.check_circle_outline,
    'In Use'     => Icons.water_drop,
    'In Transit' => Icons.local_shipping_outlined,
    _            => Icons.help_outline,
  };

  @override
  Widget build(BuildContext context) {
    final user = AuthService.currentUser;
    if (user == null) {
      return Center(
          child: Text('Not logged in.', style: TextStyle(color: AppColors.muted)));
    }

    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('gallons')
          .where('customerId', isEqualTo: user.uid)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return Center(
              child: CircularProgressIndicator(color: AppColors.accent));
        }
        final docs = snapshot.data?.docs ?? [];

        final available = docs.where((d) =>
            (d.data() as Map)['status'] == 'Available').length;
        final inUse = docs.where((d) =>
            (d.data() as Map)['status'] == 'In Use').length;
        final inTransit = docs.where((d) =>
            (d.data() as Map)['status'] == 'In Transit').length;

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('My Gallons',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold,
                    color: AppColors.text)),
            const SizedBox(height: 4),
            Text('Gallons registered under your account.',
                style: TextStyle(fontSize: 13, color: AppColors.muted)),
            const SizedBox(height: 16),

            if (docs.isNotEmpty) ...[
              Wrap(spacing: 8, children: [
                _statChip('Available', available, AppColors.accent2),
                _statChip('In Use', inUse, AppColors.accent),
                _statChip('In Transit', inTransit, AppColors.warn),
              ]),
              const SizedBox(height: 16),
            ],

            if (docs.isEmpty)
              _emptyState()
            else
              Expanded(
                child: ListView.separated(
                  itemCount: docs.length,
                  separatorBuilder: (context, i) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final data = docs[i].data() as Map<String, dynamic>;
                    return _gallonCard(data, docs[i].id);
                  },
                ),
              ),
          ]),
        );
      },
    );
  }

  Widget _statChip(String label, int count, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.1),
      border: Border.all(color: color.withValues(alpha: 0.3)),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Container(width: 7, height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
      const SizedBox(width: 6),
      Text('$count $label',
          style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w600)),
    ]),
  );

  Widget _gallonCard(Map<String, dynamic> data, String id) {
    final status    = data['status']     as String? ?? 'Available';
    final qrCode    = data['qrCode']     as String? ?? '';
    final galCode   = data['gallonCode'] as String? ?? '';
    final fillCount = data['fillCount']  as int?    ?? 0;
    final condition = data['condition']  as String? ?? 'Good';
    final color     = _statusColor(status);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(children: [
        Container(
          width: 44, height: 44,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: color.withValues(alpha: 0.3)),
          ),
          child: Icon(_statusIcon(status), color: color, size: 22),
        ),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(galCode.isNotEmpty
                  ? galCode
                  : 'GAL-${id.substring(0, 6).toUpperCase()}',
              style: TextStyle(fontSize: 13, color: AppColors.text,
                  fontWeight: FontWeight.w600, fontFamily: 'monospace')),
          const SizedBox(height: 2),
          if (qrCode.isNotEmpty)
            Text('QR: $qrCode',
                style: TextStyle(fontSize: 11, color: AppColors.muted),
                maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 3),
          Text(
            'Fills: $fillCount  ·  Condition: $condition',
            style: TextStyle(
                fontSize: 10,
                color: condition == 'Good' ? AppColors.muted : AppColors.warn),
          ),
        ])),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: color.withValues(alpha: 0.3)),
          ),
          child: Text(status,
              style: TextStyle(fontSize: 10, color: color,
                  fontWeight: FontWeight.w600)),
        ),
      ]),
    );
  }

  Widget _emptyState() => Expanded(
    child: Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 64, height: 64,
          decoration: BoxDecoration(
            color: AppColors.surface2, shape: BoxShape.circle),
          child: Icon(Icons.water_drop_outlined, size: 30,
              color: AppColors.muted.withValues(alpha: 0.5)),
        ),
        const SizedBox(height: 16),
        Text('No gallons registered yet.',
            style: TextStyle(color: AppColors.text, fontSize: 15,
                fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Text('Visit the station to register your gallon container.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.muted, fontSize: 13)),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            border: Border.all(color: AppColors.border),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.location_on_outlined, size: 14, color: AppColors.muted),
            const SizedBox(width: 6),
            Text('Esguerra St., Caloocan City',
                style: TextStyle(fontSize: 12, color: AppColors.muted)),
          ]),
        ),
      ]),
    ),
  );
}
