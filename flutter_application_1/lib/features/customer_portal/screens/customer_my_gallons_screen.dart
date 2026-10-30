import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/orders/gallon_state.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/widgets/compact_pagination_bar.dart';

class CustomerMyGallonsScreen extends StatefulWidget {
  const CustomerMyGallonsScreen({super.key});
  @override
  State<CustomerMyGallonsScreen> createState() => _CustomerMyGallonsScreenState();
}

class _CustomerMyGallonsScreenState extends State<CustomerMyGallonsScreen> {
  Stream<List<QueryDocumentSnapshot>>? _gallonsStream;
  int    _gallonsPage = 0;
  String _householdId = '';
  bool   _loadingHousehold = true;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _initStream();
  }

  Future<void> _initStream() async {
    final uid = AuthService.currentUser?.uid;
    if (uid == null) {
      if (mounted) setState(() => _loadingHousehold = false);
      return;
    }
    // Look up the customer doc to see if they belong to a household.
    final custSnap = await FirebaseFirestore.instance
        .collection('customers')
        .doc(uid)
        .get();
    final hid = (custSnap.data()?['householdId'] as String?) ?? '';

    // Own gallons + household gallons — gallons registered before joining
    // have no householdId, so the household query alone misses them.
    final stream = FirestoreService.streamOwnAndHousehold(
      'gallons', uid, hid,
      refine: (q) => q.limit(100),
    );
    if (mounted) {
      setState(() {
        _householdId      = hid;
        _gallonsStream    = stream;
        _loadingHousehold = false;
      });
    }
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    super.dispose();
  }

  void _onTheme() => setState(() {});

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

  Color _locationColor(String location) => switch (location) {
    'At station · Refilling' => AppColors.accent,
    'Out for delivery'       => AppColors.warn,
    _                        => AppColors.muted, // 'With customer'
  };

  IconData _locationIcon(String location) => switch (location) {
    'At station · Refilling' => Icons.water_drop_outlined,
    'Out for delivery'       => Icons.local_shipping_outlined,
    _                        => Icons.home_outlined,
  };

  @override
  Widget build(BuildContext context) {
    if (AuthService.currentUser == null) {
      return Center(
          child: Text('Not logged in.', style: TextStyle(color: AppColors.muted)));
    }

    if (_loadingHousehold) {
      return Center(child: CircularProgressIndicator(color: AppColors.accent));
    }

    if (_gallonsStream == null) {
      return Center(
          child: Text('Not logged in.', style: TextStyle(color: AppColors.muted)));
    }

    return StreamBuilder<List<QueryDocumentSnapshot>>(
      stream: _gallonsStream!,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.error_outline, color: AppColors.danger, size: 36),
                const SizedBox(height: 12),
                Text('Could not load your gallons.',
                    style: AppTextStyles.bodyCustomer
                        .copyWith(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Text('Check your connection and try again.',
                    textAlign: TextAlign.center,
                    style: AppTextStyles.bodySmall),
              ]),
            ),
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting) {
          return Center(
              child: CircularProgressIndicator(color: AppColors.accent));
        }
        // Already merged, deduped and sorted newest first.
        final docs = snapshot.data ?? [];

        final available  = docs.where((d) => (d.data() as Map)['status'] == 'Available').length;
        final inUse      = docs.where((d) => (d.data() as Map)['status'] == 'In Use').length;
        final inTransit  = docs.where((d) => (d.data() as Map)['status'] == 'In Transit').length;
        final atHome     = docs.where((d) {
          final m = d.data() as Map;
          final loc = m['location'] as String? ?? 'With customer';
          return loc == 'With customer' || loc.isEmpty;
        }).length;

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('My Gallons', style: AppTextStyles.heading1),
            const SizedBox(height: 4),
            Text(
              _householdId.isNotEmpty
                  ? 'Gallons registered across your household.'
                  : 'Gallons registered under your account.',
              style: AppTextStyles.bodySmall,
            ),
            const SizedBox(height: 16),

            if (docs.isNotEmpty) ...[
              Wrap(spacing: 8, runSpacing: 6, children: [
                _statChip('Available', available, AppColors.accent2),
                _statChip('In Use', inUse, AppColors.accent),
                _statChip('In Transit', inTransit, AppColors.warn),
                if (atHome > 0)
                  _statChip('At home', atHome, AppColors.muted),
              ]),
              const SizedBox(height: 16),
            ],

            if (docs.isEmpty)
              _emptyState()
            else ...[
              () {
                const pageSize = 10;
                final totalPages = ((docs.length + pageSize - 1) ~/ pageSize).clamp(1, 999);
                final page     = _gallonsPage.clamp(0, totalPages - 1);
                final start    = page * pageSize;
                final end      = (start + pageSize).clamp(start, docs.length);
                final pageDocs = docs.sublist(start, end);
                return Expanded(
                  child: Column(children: [
                    Expanded(
                      child: ListView.separated(
                        itemCount: pageDocs.length,
                        separatorBuilder: (_, i) => const SizedBox(height: 8),
                        itemBuilder: (context, i) {
                          final data = pageDocs[i].data() as Map<String, dynamic>;
                          return _gallonCard(data, pageDocs[i].id);
                        },
                      ),
                    ),
                    CompactPaginationBar(
                      page: page,
                      totalPages: totalPages,
                      onPageChange: (p) => setState(() => _gallonsPage = p),
                    ),
                  ]),
                );
              }(),
            ],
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
          style: AppTextStyles.bodySmall.copyWith(
              color: color, fontWeight: FontWeight.w600)),
    ]),
  );

  Widget _gallonCard(Map<String, dynamic> data, String id) {
    final storedStatus  = data['status']        as String? ?? 'Available';
    final qrCode        = data['qrCode']        as String? ?? '';
    final galCode       = data['gallonCode']    as String? ?? '';
    final fillCount     = data['fillCount']     as int?    ?? 0;
    final condition     = data['condition']     as String? ?? 'Good';
    final activeOrderId = data['activeOrderId'] as String? ?? '';
    final location      = data['location']      as String? ?? 'With customer';
    final status        = effectiveGallonStatus(
      status: storedStatus,
      location: location,
      activeOrderId: activeOrderId,
    );
    final color         = _statusColor(status);
    final showLocation  = activeOrderId.isNotEmpty;
    final locColor      = _locationColor(location);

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
                  fontWeight: FontWeight.w600, fontFeatures: const [FontFeature('tnum')])),
          const SizedBox(height: 2),
          if (qrCode.isNotEmpty)
            Text('QR: $qrCode',
                style: AppTextStyles.bodySmall,
                maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 3),
          Text(
            'Fills: $fillCount  ·  Condition: $condition',
            style: AppTextStyles.labelMd.copyWith(
                color: condition == 'Good' ? AppColors.muted : AppColors.warn),
          ),
          if (showLocation) ...[
            const SizedBox(height: 4),
            Row(children: [
              Icon(_locationIcon(location), size: 12, color: locColor),
              const SizedBox(width: 4),
              Flexible(child: Text(location,
                  style: AppTextStyles.labelMd.copyWith(color: locColor))),
            ]),
          ],
        ])),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: color.withValues(alpha: 0.3)),
          ),
          child: Text(status,
              style: AppTextStyles.labelMd.copyWith(color: color)),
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
            style: AppTextStyles.bodyCustomer.copyWith(
                fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Text('Visit the station to register your gallon container.',
            textAlign: TextAlign.center,
            style: AppTextStyles.bodyCustomer),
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
                style: AppTextStyles.bodySmall),
          ]),
        ),
      ]),
    ),
  );
}
