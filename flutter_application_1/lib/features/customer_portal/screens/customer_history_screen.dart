import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/widgets/compact_pagination_bar.dart';
import 'package:flutter_application_1/core/widgets/receipt_dialog.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

class CustomerHistoryScreen extends StatefulWidget {
  final VoidCallback? onTrackOrder;
  const CustomerHistoryScreen({super.key, this.onTrackOrder});
  @override
  State<CustomerHistoryScreen> createState() => _CustomerHistoryScreenState();
}

class _CustomerHistoryScreenState extends State<CustomerHistoryScreen> {
  String _filter = 'All';
  final _filters = ['All', 'Delivered', 'Picked Up', 'Cancelled'];
  int _historyPage = 0;
  Stream<QuerySnapshot>? _ordersStream;
  Stream<QuerySnapshot>? _activeOrdersStream;
  Stream<QuerySnapshot>? _householdOrdersStream;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    final uid = AuthService.currentUser?.uid;
    if (uid != null) {
      _ordersStream = FirebaseFirestore.instance
          .collection('orders')
          .where('customerId', isEqualTo: uid)
          .limit(100)
          .snapshots();
      _activeOrdersStream = FirebaseFirestore.instance
          .collection('orders')
          .where('customerId', isEqualTo: uid)
          .where('status', whereIn: [
            'Pending', 'Confirmed', 'On the Way to Pick Up',
            'Gallons Collected', 'Refilling', 'In Transit', 'Ready for Pickup'
          ])
          .snapshots();
      // Load household orders if the customer is a household member.
      FirebaseFirestore.instance.collection('customers').doc(uid).get().then((snap) {
        final hid = snap.data()?['householdId'] as String? ?? '';
        if (hid.isNotEmpty && mounted) {
          setState(() {
            _householdOrdersStream = FirebaseFirestore.instance
                .collection('orders')
                .where('householdId', isEqualTo: hid)
                .limit(100)
                .snapshots();
          });
        }
      }).catchError((_) {});
    }
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    super.dispose();
  }

  void _onTheme() => setState(() {});

  Color _statusColor(String status) => switch (status) {
    'Delivered'             => AppColors.accent2,
    'Picked Up'             => AppColors.accent2,
    'Cancelled'             => AppColors.danger,
    'Ready for Pickup'      => AppColors.warn,
    'In Transit'            => AppColors.accent,
    'Confirmed'             => AppColors.accent,
    'On the Way to Pick Up' => AppColors.accent,
    'Gallons Collected'     => AppColors.accent,
    'Refilling'             => AppColors.accent,
    _                       => AppColors.warn,
  };

  @override
  Widget build(BuildContext context) {
    final user = AuthService.currentUser;
    if (user == null) {
      return Center(child: Text('Not logged in.',
          style: TextStyle(color: AppColors.muted)));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── Header ────────────────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Order History',
                style: AppTextStyles.heading1),
            const SizedBox(height: 4),
            Text('Your completed orders and receipts.',
                style: AppTextStyles.bodySmall),
            const SizedBox(height: 16),

            // ── Filter chips ─────────────────────────────────────────
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: _filters.map((f) {
                  final active = _filter == f;
                  return GestureDetector(
                    onTap: () => setState(() { _filter = f; _historyPage = 0; }),
                    child: Container(
                      margin: const EdgeInsets.only(right: 6),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: active ? AppColors.accent : AppColors.surface,
                        border: Border.all(
                            color: active
                                ? AppColors.accent
                                : AppColors.border),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(f,
                          style: AppTextStyles.labelMd.copyWith(
                              color: active ? Colors.white : AppColors.muted,
                              fontWeight: active
                                  ? FontWeight.w600
                                  : FontWeight.normal)),
                    ),
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 12),
          ]),
        ),

        // ── Order list ─────────────────────────────────────────────────
        Expanded(
          child: StreamBuilder<QuerySnapshot>(
            stream: _ordersStream!,
            builder: (context, snapshot) {
              // Loading
              if (snapshot.connectionState == ConnectionState.waiting) {
                return Center(
                    child: CircularProgressIndicator(
                        color: AppColors.accent));
              }

              // Error
              if (snapshot.hasError) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.cloud_off_outlined,
                          size: 48,
                          color: AppColors.muted.withValues(alpha: 0.5)),
                      const SizedBox(height: 12),
                      Text('Could not load orders.',
                          style: TextStyle(color: AppColors.text,
                              fontWeight: FontWeight.w600)),
                      const SizedBox(height: 4),
                      Text('Please check your connection and try again.',
                          style: TextStyle(
                              color: AppColors.muted, fontSize: 12),
                          textAlign: TextAlign.center),
                    ]),
                  ),
                );
              }

              // Merge own orders + household orders (deduplicated by doc ID).
              // isHistorical excluded; only completed orders shown.
              return StreamBuilder<QuerySnapshot>(
                stream: _householdOrdersStream ?? const Stream.empty(),
                builder: (context, hSnap) {
                  final ownDocs  = snapshot.data?.docs ?? [];
                  final ownIds   = ownDocs.map((d) => d.id).toSet();
                  final houseDocs = (hSnap.data?.docs ?? [])
                      .where((d) => !ownIds.contains(d.id));
                  final allRaw = [...ownDocs, ...houseDocs];

              // Only completed orders — sort newest first client-side.
              final allDocs = allRaw.where((d) {
                final data = d.data() as Map<String, dynamic>;
                if (data['isHistorical'] == true) return false;
                final s = data['status'] as String? ?? '';
                return s == 'Delivered' || s == 'Picked Up' || s == 'Cancelled';
              }).toList()
                ..sort((a, b) {
                  final aTs = (a.data() as Map<String, dynamic>)['createdAt'] as Timestamp?;
                  final bTs = (b.data() as Map<String, dynamic>)['createdAt'] as Timestamp?;
                  if (aTs == null) return 1;
                  if (bTs == null) return -1;
                  return bTs.compareTo(aTs);
                });
              final docs = _filter == 'All'
                  ? allDocs
                  : allDocs.where((d) {
                      final data = d.data() as Map<String, dynamic>;
                      return data['status'] == _filter;
                    }).toList();

              // Empty
              if (docs.isEmpty) {
                // For "All" filter, check if there's an in-progress order.
                if (_filter == 'All' && _activeOrdersStream != null) {
                  return StreamBuilder<QuerySnapshot>(
                    stream: _activeOrdersStream,
                    builder: (context, activeSnap) {
                      final hasActive =
                          (activeSnap.data?.docs ?? []).isNotEmpty;
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.all(28),
                          child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                            Icon(
                              hasActive
                                  ? Icons.local_shipping_outlined
                                  : Icons.receipt_long_outlined,
                              size: 48,
                              color: AppColors.muted.withValues(alpha: 0.4)),
                            const SizedBox(height: 12),
                            Text(
                              hasActive
                                  ? 'Your order is in progress'
                                  : 'No completed orders yet.',
                              style: TextStyle(
                                  color: AppColors.text,
                                  fontWeight: FontWeight.w600)),
                            const SizedBox(height: 4),
                            Text(
                              hasActive
                                  ? 'Completed orders and receipts appear here.'
                                  : 'Delivered orders and receipts will appear here.',
                              style: TextStyle(
                                  color: AppColors.muted, fontSize: 12),
                              textAlign: TextAlign.center,
                            ),
                            if (hasActive && widget.onTrackOrder != null) ...[
                              const SizedBox(height: 16),
                              GestureDetector(
                                onTap: widget.onTrackOrder,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 20, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: AppColors.accent
                                        .withValues(alpha: 0.1),
                                    border: Border.all(
                                        color: AppColors.accent
                                            .withValues(alpha: 0.4)),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                    Icon(Icons.local_shipping_outlined,
                                        size: 15, color: AppColors.accent),
                                    const SizedBox(width: 7),
                                    Text('Track My Order',
                                        style: AppTextStyles.bodySmall
                                            .copyWith(
                                                color: AppColors.accent,
                                                fontWeight:
                                                    FontWeight.w600)),
                                  ]),
                                ),
                              ),
                            ],
                          ]),
                        ),
                      );
                    },
                  );
                }
                return Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.receipt_long_outlined, size: 48,
                        color: AppColors.muted.withValues(alpha: 0.4)),
                    const SizedBox(height: 12),
                    Text(
                      'No $_filter orders.',
                      style: TextStyle(color: AppColors.text,
                          fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text(
                      'Try selecting a different filter.',
                      style: TextStyle(color: AppColors.muted,
                          fontSize: 12),
                      textAlign: TextAlign.center,
                    ),
                  ]),
                );
              }

              // Paginate
              const pageSize = 5;
              final totalPages = ((docs.length + pageSize - 1) ~/ pageSize).clamp(1, 999);
              final page      = _historyPage.clamp(0, totalPages - 1);
              final start     = page * pageSize;
              final end       = (start + pageSize).clamp(start, docs.length);
              final pageDocs  = docs.sublist(start, end);

              return Column(children: [
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                    itemCount: pageDocs.length,
                    separatorBuilder: (_, i) => const SizedBox(height: 10),
                    itemBuilder: (context, i) {
                      final data = pageDocs[i].data() as Map<String, dynamic>;
                      return _orderCard(data, pageDocs[i].id);
                    },
                  ),
                ),
                CompactPaginationBar(
                  page: page,
                  totalPages: totalPages,
                  onPageChange: (p) => setState(() => _historyPage = p),
                ),
              ]);
                }, // inner StreamBuilder builder
              );  // inner StreamBuilder
            },
          ),
        ),
      ],
    );
  }

  Widget _orderCard(Map<String, dynamic> data, String id) {
    final status    = data['status']        as String? ?? 'Pending';
    final qty       = data['quantity']      as int?    ?? 1;
    final address   = data['address']       as String? ?? '—';
    final type      = data['type']          as String? ?? 'Delivery';
    final amount    = (data['amount']       as num?    ?? 0).toDouble();
    final payStatus = data['paymentStatus'] as String? ?? 'Unpaid';
    final payMethod = data['paymentMethod'] as String? ?? '';
    final notes     = data['notes']         as String? ?? '';
    final ts        = data['createdAt']     as Timestamp?;

    final dateStr = ts != null
        ? _fmtDate(ts.toDate())
        : '—';
    final color = _statusColor(status);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

        // ── Top row: ID + status badge ─────────────────────────────
        Row(children: [
          Expanded(
            child: Text('ORD-${id.substring(0, 6).toUpperCase()}',
                style: TextStyle(fontSize: 13, color: AppColors.accent,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature('tnum')])),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: color.withValues(alpha: 0.3)),
            ),
            child: Text(status.toUpperCase(),
                style: AppTextStyles.labelMd.copyWith(color: color)),
          ),
        ]),
        const SizedBox(height: 10),

        // ── Details row ────────────────────────────────────────────
        Row(children: [
          _chip(Icons.water_drop_outlined,
              '$qty gallon${qty > 1 ? 's' : ''}', AppColors.accent),
          const SizedBox(width: 8),
          _chip(type == 'Delivery'
              ? Icons.delivery_dining
              : Icons.storefront_outlined,
              type, AppColors.muted),
          const SizedBox(width: 8),
          _chip(Icons.payments_outlined,
              '₱${amount.toStringAsFixed(0)}', AppColors.accent2),
        ]),
        const SizedBox(height: 8),

        // ── Address ────────────────────────────────────────────────
        if (type == 'Delivery') ...[
          Row(children: [
            Icon(Icons.location_on_outlined, size: 12,
                color: AppColors.muted),
            const SizedBox(width: 4),
            Expanded(child: Text(address,
                style: TextStyle(fontSize: 12, color: AppColors.muted),
                maxLines: 1, overflow: TextOverflow.ellipsis)),
          ]),
          const SizedBox(height: 4),
        ],

        // ── Date + payment ─────────────────────────────────────────
        Row(children: [
          Icon(Icons.access_time, size: 12, color: AppColors.muted),
          const SizedBox(width: 4),
          Text(dateStr,
              style: AppTextStyles.bodySmall.copyWith(fontFeatures: const [FontFeature('tnum')])),
          const Spacer(),
          if (payStatus == 'Paid')
            Row(children: [
              Icon(Icons.check_circle_outline, size: 12,
                  color: AppColors.accent2),
              const SizedBox(width: 3),
              Text('Paid${payMethod.isNotEmpty ? ' · $payMethod' : ''}',
                  style: AppTextStyles.bodySmall.copyWith(
                      color: AppColors.accent2, fontWeight: FontWeight.w600)),
            ])
          else if (status != 'Cancelled')
            Row(children: [
              Icon(
                (payMethod == 'GCash' &&
                    (status == 'Delivered' || status == 'Picked Up'))
                    ? Icons.hourglass_top_rounded
                    : Icons.pending_outlined,
                size: 12,
                color: AppColors.warn,
              ),
              const SizedBox(width: 3),
              Text(
                (payMethod == 'GCash' &&
                    (status == 'Delivered' || status == 'Picked Up'))
                    ? 'Payment being verified'
                    : 'Unpaid${payMethod.isNotEmpty ? ' · $payMethod' : ''}',
                style: AppTextStyles.bodySmall.copyWith(
                    color: AppColors.warn, fontWeight: FontWeight.w600),
              ),
            ]),
        ]),

        // ── Points earned indicator ────────────────────────────────
        if ((data['pointsAwarded'] as bool? ?? false) &&
            payStatus == 'Paid' &&
            (data['isRewardRedemption'] as bool? ?? false) == false) ...[
          const SizedBox(height: 6),
          Row(children: [
            Icon(Icons.star_rounded, size: 12, color: AppColors.warn),
            const SizedBox(width: 4),
            Text(
              '+${(data['amount'] as num? ?? 0).toInt()} pts earned',
              style: AppTextStyles.bodySmall.copyWith(
                  color: AppColors.warn, fontWeight: FontWeight.w600),
            ),
          ]),
        ],

        // ── Notes ─────────────────────────────────────────────────
        if (notes.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text('Note: $notes',
              style: AppTextStyles.bodySmall.copyWith(
                  fontStyle: FontStyle.italic),
              maxLines: 2, overflow: TextOverflow.ellipsis),
        ],

        // ── View Receipt — Delivered or Picked Up ─────────────────
        if (status == 'Delivered' || status == 'Picked Up') ...[
          const SizedBox(height: 12),
          GestureDetector(
            onTap: () => showDialog(
              context: context,
              builder: (_) => ReceiptDialog(
                order: OrderModel.fromMap(id, data),
              ),
            ),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 9),
              decoration: BoxDecoration(
                color: AppColors.accent2.withValues(alpha: 0.07),
                border: Border.all(
                    color: AppColors.accent2.withValues(alpha: 0.35)),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                Icon(Icons.receipt_outlined,
                    size: 14, color: AppColors.accent2),
                const SizedBox(width: 6),
                Text('View Receipt',
                    style: AppTextStyles.bodySmall.copyWith(
                        color: AppColors.accent2,
                        fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
        ],
      ]),
    );
  }

  Widget _chip(IconData icon, String label, Color color) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 12, color: color),
      const SizedBox(width: 3),
      Text(label, style: AppTextStyles.bodySmall.copyWith(
          color: color, fontWeight: FontWeight.w500)),
    ],
  );

  String _fmtDate(DateTime dt) {
    const months = ['Jan','Feb','Mar','Apr','May','Jun',
                    'Jul','Aug','Sep','Oct','Nov','Dec'];
    final h    = dt.hour > 12 ? dt.hour - 12 : (dt.hour == 0 ? 12 : dt.hour);
    final m    = dt.minute.toString().padLeft(2, '0');
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year}  $h:$m $ampm';
  }

}
