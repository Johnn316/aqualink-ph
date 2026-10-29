import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/services/branding_service.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/core/customer/customer_portal_state.dart';
import 'package:flutter_application_1/core/analytics/busy_time_helper.dart';
import 'package:flutter_application_1/core/orders/order_debt.dart';
import 'package:flutter_application_1/core/utils/money_input.dart';
import 'package:flutter_application_1/features/household/widgets/household_banners.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

class CustomerHomeScreen extends StatefulWidget {
  final VoidCallback? onPlaceOrder;
  final VoidCallback? onTrackOrder;
  final VoidCallback? onRewards;
  final VoidCallback? onMessage;
  final VoidCallback? onBalanceDetails;

  const CustomerHomeScreen({
    super.key,
    this.onPlaceOrder,
    this.onTrackOrder,
    this.onRewards,
    this.onMessage,
    this.onBalanceDetails,
  });

  @override
  State<CustomerHomeScreen> createState() => _CustomerHomeScreenState();
}

class _CustomerHomeScreenState extends State<CustomerHomeScreen> {
  String _name = '';
  int _stamps = 0;
  String _householdId = '';
  bool _customerLoaded = false;
  Object? _customerError;
  StreamSubscription<DocumentSnapshot>? _nameSub;
  StreamSubscription<DocumentSnapshot>? _customerSub;
  Stream<List<QueryDocumentSnapshot>>? _ordersStream;
  final Set<String> _cancellingIds = {};
  // Streams created once in initState to prevent listener churn on rebuild
  // (inline snapshots() in build() causes Firestore SDK assertion failures).
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _closureStream;
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _busyTimesStream;
  late final Stream<DocumentSnapshot> _faqStream;
  late final Stream<DocumentSnapshot> _trustStream;

  static const _cancelReasons = [
    'Changed my mind',
    'Ordered by mistake',
    'Wrong address or details',
    'Other',
  ];

  Future<String?> _showCancelDialog() {
    String? reason;
    final otherCtrl = TextEditingController();
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final isOther = reason == 'Other';
          final ok =
              reason != null && (!isOther || otherCtrl.text.trim().isNotEmpty);
          return Dialog(
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: AppColors.danger.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(
                            Icons.cancel_outlined,
                            size: 16,
                            color: AppColors.danger,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          'Cancel Order',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: AppColors.text,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
                          icon: Icon(
                            Icons.close,
                            size: 18,
                            color: AppColors.muted,
                          ),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Why are you cancelling this order?',
                      style: AppTextStyles.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    ..._cancelReasons.map((r) {
                      final selected = reason == r;
                      return InkWell(
                        onTap: () => setS(() => reason = r),
                        borderRadius: BorderRadius.circular(6),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              Container(
                                width: 18,
                                height: 18,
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
                                child: Text(
                                  r,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: AppColors.text,
                                  ),
                                ),
                              ),
                            ],
                          ),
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
                            horizontal: 12,
                            vertical: 10,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: AppColors.danger),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    Row(
                      children: [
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
                              backgroundColor: AppColors.danger,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              disabledBackgroundColor: AppColors.danger
                                  .withValues(alpha: 0.30),
                              disabledForegroundColor: Colors.white54,
                            ),
                            child: const Text(
                              'Cancel Order',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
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
      await FirestoreService.cancelOrderByCustomer(id, reason);
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(friendlyError(e)),
            backgroundColor: AppColors.danger,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _cancellingIds.remove(id));
    }
  }

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    FirestoreService.pricingNotifier.addListener(_onPricing);
    _closureStream = FirebaseFirestore.instance
        .doc('settings/closure')
        .snapshots();
    _busyTimesStream = FirebaseFirestore.instance
        .doc('stats/busyTimes')
        .snapshots();
    _faqStream = FirestoreService.streamFaq();
    _trustStream = FirestoreService.streamTrust();
    _listenName();
    _listenCustomer();
  }

  @override
  void dispose() {
    _nameSub?.cancel();
    _customerSub?.cancel();
    themeNotifier.removeListener(_onTheme);
    FirestoreService.pricingNotifier.removeListener(_onPricing);
    super.dispose();
  }

  void _onTheme() => setState(() {});
  void _onPricing() => setState(() {});

  void _listenName() {
    final user = AuthService.currentUser;
    if (user == null) return;
    _nameSub = FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .snapshots()
        .listen((snap) {
          if (!mounted) return;
          final n = snap.data()?['name'] as String? ?? '';
          if (n != _name) setState(() => _name = n);
        });
  }

  void _listenCustomer() {
    final user = AuthService.currentUser;
    if (user == null) return;
    _customerSub = FirebaseFirestore.instance
        .collection('customers')
        .doc(user.uid)
        .snapshots()
        .listen(
          (snap) {
            if (!mounted) return;
            final data = snap.data() ?? {};
            // Same balance field the Rewards screen shows.
            final stamps = (data['stamps'] as num?)?.toInt() ?? 0;
            final hid = data['householdId'] as String? ?? '';
            setState(() {
              _stamps = stamps;
              _customerLoaded = true;
              _customerError = null;
              // Own orders + household orders — pre-join orders have no householdId.
              if (_ordersStream == null || hid != _householdId) {
                _householdId = hid;
                _ordersStream = FirestoreService.streamOwnAndHousehold(
                  'orders',
                  user.uid,
                  hid,
                );
              }
            });
          },
          onError: (Object error) {
            if (mounted) setState(() => _customerError = error);
          },
        );
  }

  Widget _dashboardLoading() => SingleChildScrollView(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
    child: Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 150,
              decoration: BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: List.generate(
                3,
                (index) => Expanded(
                  child: Container(
                    height: 84,
                    margin: EdgeInsets.only(right: index == 2 ? 0 : 10),
                    decoration: BoxDecoration(
                      color: AppColors.surface2,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.border),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            const Center(child: CircularProgressIndicator(strokeWidth: 2.5)),
            const SizedBox(height: 10),
            Center(
              child: Text(
                'Loading your dashboard…',
                style: AppTextStyles.bodySmall.copyWith(color: AppColors.muted),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _dashboardState({
    required IconData icon,
    required String title,
    required String message,
    Widget? action,
  }) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 44, color: AppColors.accent),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: AppTextStyles.heading2.copyWith(color: AppColors.text),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: AppTextStyles.bodySmall,
          ),
          if (action != null) ...[const SizedBox(height: 12), action],
        ],
      ),
    ),
  );

  String get _greeting {
    final h = DateTime.now().hour;
    if (h < 12) return 'Good morning';
    if (h < 17) return 'Good afternoon';
    return 'Good evening';
  }

  String get _firstName =>
      _name.isNotEmpty ? _name.trim().split(' ').first : 'there';

  @override
  Widget build(BuildContext context) {
    final user = AuthService.currentUser;
    if (user == null) {
      return Center(
        child: Text('Not logged in.', style: TextStyle(color: AppColors.muted)),
      );
    }

    if (_customerError != null) {
      return _dashboardState(
        icon: Icons.cloud_off_outlined,
        title: 'Couldn’t load your dashboard',
        message: friendlyError(_customerError!),
        action: TextButton(
          onPressed: () {
            _customerSub?.cancel();
            setState(() {
              _customerError = null;
              _customerLoaded = false;
            });
            _listenCustomer();
          },
          child: const Text('Retry'),
        ),
      );
    }
    if (!_customerLoaded || _ordersStream == null) {
      return _dashboardLoading();
    }

    return StreamBuilder<List<QueryDocumentSnapshot>>(
      stream: _ordersStream,
      builder: (context, snapshot) {
        final financialState = CustomerFinancialState.resolve(
          hasData: snapshot.hasData,
          hasError: snapshot.hasError,
        );
        if (financialState == CustomerFinancialLoadState.error) {
          return _dashboardState(
            icon: Icons.cloud_off_outlined,
            title: 'Couldn’t load your orders',
            message: friendlyError(snapshot.error!),
          );
        }
        if (financialState == CustomerFinancialLoadState.loading) {
          return _dashboardLoading();
        }
        // Already merged, deduped and sorted newest first.
        final docs = snapshot.data!;
        const doneStatuses = [
          'Delivered',
          'Picked Up',
          'Completed',
          'Cancelled',
        ];
        final filteredDocs = docs
            .where(
              (d) => (d.data() as Map<String, dynamic>)['isHistorical'] != true,
            )
            .toList();

        final stats = CustomerDashboardStats.resolve(
          profileResolved: true,
          ordersResolved: true,
          stamps: _stamps,
          orderStatuses: filteredDocs.map(
            (d) =>
                (d.data() as Map<String, dynamic>)['status'] as String? ?? '',
          ),
        )!;
        final totalOrders = stats.totalOrders;
        final activeOrderDocs = filteredDocs
            .where(
              (d) => !doneStatuses.contains(
                (d.data() as Map<String, dynamic>)['status'] as String? ?? '',
              ),
            )
            .toList();
        final activeOrders = stats.activeOrders;
        final debtSummary = DebtSummary.fromOrders(
          docs.map(
            (doc) => OrderModel.fromMap(
              doc.id,
              Map<String, dynamic>.from(doc.data() as Map),
            ),
          ),
        );
        final activeDocOrNull = activeOrderDocs.firstOrNull;
        final hasActive = activeDocOrNull != null;

        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          child: Center(
            child: Container(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ── Household: owner's join requests / requester's status ──
                  const HouseholdRequestsBanner(),
                  const JoinRequestBanner(),

                  // ── Item 7: Closure announcement banner ─────────────────
                  StreamBuilder<DocumentSnapshot>(
                    stream: _closureStream,
                    builder: (ctx, snap) {
                      if (!snap.hasData) return const SizedBox.shrink();
                      final d =
                          snap.data!.data() as Map<String, dynamic>? ?? {};
                      if (d['active'] != true) return const SizedBox.shrink();
                      final msg = (d['message'] as String?)?.trim() ?? '';
                      return Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.danger.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: AppColors.danger.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.lock_outline,
                              size: 18,
                              color: AppColors.danger,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Store Temporarily Closed',
                                    style: AppTextStyles.bodySmall.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.danger,
                                    ),
                                  ),
                                  if (msg.isNotEmpty) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      msg,
                                      style: AppTextStyles.bodySmall.copyWith(
                                        color: AppColors.text,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),

                  // ── Hero banner ──────────────────────────────────────────
                  Container(
                    width: double.infinity,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          const Color(0xFF0B6CE0),
                          AppColors.accent,
                          const Color(0xFF00B4D8),
                        ],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Stack(
                      children: [
                        // Decorative circles
                        Positioned(
                          top: -30,
                          right: -20,
                          child: Container(
                            width: 120,
                            height: 120,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.06),
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                        Positioned(
                          bottom: -40,
                          right: 40,
                          child: Container(
                            width: 90,
                            height: 90,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.05),
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),

                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 22, 20, 22),
                          child: Row(
                            children: [
                              // Left: text + button
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '$_greeting, $_firstName!',
                                      style: const TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.white,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    const Text(
                                      'Fresh purified water, delivered to your door.',
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: Colors.white70,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      '₱${FirestoreService.pricingNotifier.value.refillPrice.toStringAsFixed(0)} per gallon · Caloocan City',
                                      style: const TextStyle(
                                        fontSize: 13,
                                        color: Colors.white60,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    const SizedBox(height: 16),
                                    // Primary CTA
                                    GestureDetector(
                                      onTap: widget.onPlaceOrder,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 20,
                                          vertical: 11,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          borderRadius: BorderRadius.circular(
                                            30,
                                          ),
                                          boxShadow: [
                                            BoxShadow(
                                              color: Colors.black.withValues(
                                                alpha: 0.18,
                                              ),
                                              blurRadius: 12,
                                              offset: const Offset(0, 4),
                                            ),
                                          ],
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.shopping_cart_rounded,
                                              size: 15,
                                              color: AppColors.accent,
                                            ),
                                            const SizedBox(width: 7),
                                            Text(
                                              'Order Now',
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.bold,
                                                color: AppColors.accent,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),

                              const SizedBox(width: 16),

                              // Right: big water drop icon
                              Container(
                                width: 72,
                                height: 72,
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.15),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.water_drop_rounded,
                                  color: Colors.white,
                                  size: 36,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // ── Stats row ──────────────────────────────────────────
                  Row(
                    children: [
                      _statCard(
                        'Orders',
                        '$totalOrders',
                        Icons.receipt_long_outlined,
                        AppColors.accent,
                      ),
                      const SizedBox(width: 10),
                      _statCard(
                        'Active',
                        '$activeOrders',
                        Icons.local_shipping_outlined,
                        AppColors.warn,
                      ),
                      const SizedBox(width: 10),
                      _statCard(
                        'Stamps',
                        '$_stamps',
                        Icons.star_rounded,
                        AppColors.warn,
                        onTap: widget.onRewards,
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),

                  _balanceSummaryCard(debtSummary),
                  const SizedBox(height: 20),

                  // ── Active order card ──────────────────────────────────
                  if (hasActive) ...[
                    _sectionLabel('Active Order'),
                    const SizedBox(height: 8),
                    _activeOrderCard(
                      activeDocOrNull.data() as Map<String, dynamic>,
                      activeDocOrNull.id,
                    ),
                    const SizedBox(height: 20),
                  ],

                  // ── Quick actions ──────────────────────────────────────
                  _sectionLabel('Quick Actions'),
                  const SizedBox(height: 10),
                  _primaryAction(),
                  const SizedBox(height: 10),
                  _secondaryAction(),
                  const SizedBox(height: 24),

                  // ── How it works ───────────────────────────────────────
                  _sectionLabel('How It Works'),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      border: Border.all(color: AppColors.border),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      children: [
                        _step(
                          '1',
                          Icons.shopping_cart_outlined,
                          'Place Your Order',
                          'Choose delivery or pick-up, set quantity and payment.',
                        ),
                        _divider(),
                        _step(
                          '2',
                          Icons.local_drink_outlined,
                          'We Fill Your Gallons',
                          'The station confirms and purifies your order.',
                        ),
                        _divider(),
                        _step(
                          '3',
                          Icons.delivery_dining_outlined,
                          'Receive & Pay',
                          'Delivery arrives or pick up at the station.',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // ── Best time to order ─────────────────────────────────
                  StreamBuilder<DocumentSnapshot>(
                    stream: _busyTimesStream,
                    builder: (ctx, snap) {
                      if (!snap.hasData) return const SizedBox.shrink();
                      final raw = Map<String, dynamic>.from(
                        snap.data!.data() as Map? ?? {},
                      );
                      final hourly = <String, int>{
                        for (final e in raw.entries)
                          if (e.key.startsWith('h'))
                            e.key: (e.value as num).toInt(),
                      };
                      if (hourly.isEmpty) return const SizedBox.shrink();
                      final off = BusyTimeHelper.offPeakHours(hourly);
                      final label = BusyTimeHelper.hoursToLabel(off);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _sectionLabel('Best Time to Order'),
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              border: Border.all(color: AppColors.border),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: AppColors.accent2.withValues(
                                      alpha: 0.1,
                                    ),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    Icons.access_time_outlined,
                                    size: 18,
                                    color: AppColors.accent2,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Shorter wait: $label',
                                        style: AppTextStyles.bodySmall.copyWith(
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.text,
                                        ),
                                      ),
                                      Text(
                                        'Based on past order patterns',
                                        style: AppTextStyles.labelMd.copyWith(
                                          color: AppColors.muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 20),
                        ],
                      );
                    },
                  ),

                  // ── FAQ ───────────────────────────────────────────────
                  StreamBuilder<DocumentSnapshot>(
                    stream: _faqStream,
                    builder: (ctx, snap) {
                      if (!snap.hasData) return const SizedBox.shrink();
                      final data =
                          snap.data!.data() as Map<String, dynamic>? ?? {};
                      final rawItems = data['items'] as List<dynamic>? ?? [];
                      final items = rawItems
                          .whereType<Map>()
                          .where(
                            (m) =>
                                (m['q'] as String? ?? '').trim().isNotEmpty &&
                                (m['a'] as String? ?? '').trim().isNotEmpty,
                          )
                          .toList();
                      if (items.isEmpty) return const SizedBox.shrink();
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _sectionLabel('FAQ'),
                          const SizedBox(height: 10),
                          Container(
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              border: Border.all(color: AppColors.border),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              children: [
                                for (int i = 0; i < items.length; i++)
                                  _FaqItem(
                                    question: (items[i]['q'] as String? ?? '')
                                        .trim(),
                                    answer: (items[i]['a'] as String? ?? '')
                                        .trim(),
                                    isLast: i == items.length - 1,
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 20),
                        ],
                      );
                    },
                  ),

                  // ── Water quality & permits ────────────────────────────
                  StreamBuilder<DocumentSnapshot>(
                    stream: _trustStream,
                    builder: (ctx, snap) {
                      if (!snap.hasData) return const SizedBox.shrink();
                      final data =
                          snap.data!.data() as Map<String, dynamic>? ?? {};
                      const labels = <String, String>{
                        'tdsLevel': 'TDS Level',
                        'phLevel': 'pH Level',
                        'turbidity': 'Turbidity',
                        'permitNo': 'Sanitary Permit No.',
                        'permitExpiry': 'Permit Expiry',
                        'lastInspection': 'Last DOH Inspection',
                        'certNotes': 'Certification Notes',
                      };
                      final rows = [
                        for (final e in labels.entries)
                          if ((data[e.key] as String? ?? '').trim().isNotEmpty)
                            (e.value, (data[e.key] as String).trim()),
                      ];
                      if (rows.isEmpty) return const SizedBox.shrink();
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _sectionLabel('Water Quality & Permits'),
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              border: Border.all(color: AppColors.border),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              children: [
                                for (int i = 0; i < rows.length; i++) ...[
                                  if (i > 0)
                                    Divider(
                                      height: 14,
                                      color: AppColors.border,
                                    ),
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        flex: 5,
                                        child: Text(
                                          rows[i].$1,
                                          style: AppTextStyles.bodySmall
                                              .copyWith(color: AppColors.muted),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        flex: 7,
                                        child: Text(
                                          rows[i].$2,
                                          style: AppTextStyles.bodySmall
                                              .copyWith(
                                                color: AppColors.text,
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 20),
                        ],
                      );
                    },
                  ),

                  // ── Business hours ─────────────────────────────────────
                  _sectionLabel('Business Hours'),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      border: Border.all(color: AppColors.border),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: AppColors.accent2.withValues(alpha: 0.1),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.store_outlined,
                                size: 18,
                                color: AppColors.accent2,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ListenableBuilder(
                                  listenable: BrandingService.notifier,
                                  builder: (ctx, x) => Text(
                                    BrandingService.fullName,
                                    style: AppTextStyles.bodySmall.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.text,
                                    ),
                                  ),
                                ),
                                Text(
                                  'Esguerra St., Caloocan City',
                                  style: AppTextStyles.bodySmall,
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        _hourRow('Mon – Fri', '8:00 AM – 5:00 PM', open: true),
                        const SizedBox(height: 6),
                        _hourRow('Saturday', 'Closed', open: false),
                        const SizedBox(height: 6),
                        _hourRow('Sunday', 'Closed', open: false),
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.accent2.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: AppColors.accent2.withValues(alpha: 0.25),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.info_outline,
                                size: 13,
                                color: AppColors.accent2,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Orders placed outside business hours will be '
                                  'processed the next business day.',
                                  style: AppTextStyles.bodySmall.copyWith(
                                    color: AppColors.accent2,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // ── Widgets ───────────────────────────────────────────────────────────────

  Widget _balanceSummaryCard(DebtSummary summary) {
    if (summary.remaining <= 0.005) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: AppColors.accent2.withValues(alpha: 0.07),
          border: Border.all(color: AppColors.accent2.withValues(alpha: 0.22)),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(
              Icons.check_circle_outline,
              size: 18,
              color: AppColors.accent2,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                'No outstanding balance',
                style: AppTextStyles.bodySmall.copyWith(
                  color: AppColors.text,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.warn.withValues(alpha: 0.07),
        border: Border.all(color: AppColors.warn.withValues(alpha: 0.32)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: AppColors.warn.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.account_balance_wallet_outlined,
                  size: 19,
                  color: AppColors.warn,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Outstanding balance',
                      style: AppTextStyles.bodySmall.copyWith(
                        color: AppColors.text,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      pesoFmt(summary.remaining),
                      style: TextStyle(
                        color: AppColors.warn,
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: widget.onBalanceDetails,
                child: const Text('View details'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final items = [
                _balanceMetric('Order total', summary.orderTotal),
                _balanceMetric('Confirmed paid', summary.confirmedPayments),
                _balanceMetric('Remaining', summary.remaining),
              ];
              if (constraints.maxWidth < 390) {
                return Column(
                  children: [
                    for (var i = 0; i < items.length; i++) ...[
                      items[i],
                      if (i < items.length - 1) const SizedBox(height: 6),
                    ],
                  ],
                );
              }
              return Row(
                children: [
                  for (var i = 0; i < items.length; i++) ...[
                    Expanded(child: items[i]),
                    if (i < items.length - 1) const SizedBox(width: 8),
                  ],
                ],
              );
            },
          ),
          const SizedBox(height: 8),
          Text(
            '${summary.orderCount} handed-over unpaid '
            'order${summary.orderCount == 1 ? '' : 's'}'
            '${_householdId.isNotEmpty ? ' across your household' : ''}',
            style: AppTextStyles.labelMd.copyWith(color: AppColors.muted),
          ),
        ],
      ),
    );
  }

  Widget _balanceMetric(String label, double amount) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(
      color: AppColors.surface.withValues(alpha: 0.72),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(child: Text(label, style: AppTextStyles.labelMd)),
        const SizedBox(width: 6),
        Text(
          pesoFmt(amount),
          style: AppTextStyles.labelMd.copyWith(
            color: AppColors.text,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );

  Widget _statCard(
    String label,
    String value,
    IconData icon,
    Color color, {
    VoidCallback? onTap,
  }) => Expanded(
    child: GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(
            color: onTap != null
                ? color.withValues(alpha: 0.35)
                : AppColors.border,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 16, color: color),
            ),
            const SizedBox(height: 8),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: AppColors.text,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              textAlign: TextAlign.center,
              style: AppTextStyles.labelMd,
            ),
          ],
        ),
      ),
    ),
  );

  // Full-width "Place Order" primary CTA
  Widget _primaryAction() => GestureDetector(
    onTap: widget.onPlaceOrder,
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [AppColors.accent, const Color(0xFF0B8CE0)],
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
        ),
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: AppColors.accent.withValues(alpha: 0.3),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.add_shopping_cart_rounded,
              size: 22,
              color: Colors.white,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Place an Order',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Delivery or pick-up · ₱${FirestoreService.pricingNotifier.value.refillPrice.toStringAsFixed(0)}/gallon',
                  style: const TextStyle(fontSize: 13, color: Colors.white70),
                ),
              ],
            ),
          ),
          const Icon(
            Icons.arrow_forward_ios_rounded,
            size: 14,
            color: Colors.white70,
          ),
        ],
      ),
    ),
  );

  // Smaller "Track Order" secondary action
  Widget _secondaryAction() => GestureDetector(
    onTap: widget.onTrackOrder,
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: AppColors.accent2.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.local_shipping_rounded,
              size: 20,
              color: AppColors.accent2,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Track My Order',
                  style: AppTextStyles.bodyCustomer.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'See live delivery status',
                  style: AppTextStyles.bodySmall,
                ),
              ],
            ),
          ),
          Icon(
            Icons.arrow_forward_ios_rounded,
            size: 14,
            color: AppColors.muted,
          ),
        ],
      ),
    ),
  );

  Widget _activeOrderCard(Map<String, dynamic> order, String orderId) {
    final status = order['status'] as String? ?? 'Pending';
    // Another household member's order is view-only (rules: own orders only).
    final isOwn =
        (order['customerId'] as String? ?? '') == AuthService.currentUser?.uid;
    // A paid GCash order (or one past Pending) needs a refund — staff only.
    final isGcash = order['paymentMethod'] == 'GCash';
    final canCancel =
        status == 'Pending' && !(isGcash && order['paymentStatus'] == 'Paid');
    final qty = order['quantity'] as int? ?? 1;
    final amount = (order['amount'] as num? ?? 0).toDouble();
    final type = order['type'] as String? ?? 'Delivery';
    final shortCode = 'ORD-${orderId.substring(0, 6).toUpperCase()}';
    final isCancelling = _cancellingIds.contains(orderId);

    final Color statusColor = switch (status) {
      'Confirmed' => AppColors.accent,
      'On the Way to Pick Up' => AppColors.accent,
      'Gallons Collected' => AppColors.accent,
      'Refilling' => AppColors.accent,
      'In Transit' => AppColors.accent2,
      'Ready for Pickup' => AppColors.accent2,
      _ => AppColors.warn,
    };

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(
          color: statusColor.withValues(alpha: 0.4),
          width: 1.5,
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: statusColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                status,
                style: AppTextStyles.bodySmall.copyWith(
                  color: statusColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 8),
              Text('· $type', style: AppTextStyles.bodySmall),
              const Spacer(),
              Text(
                shortCode,
                style: AppTextStyles.bodySmall.copyWith(
                  color: AppColors.accent,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature('tnum')],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(Icons.water_drop, size: 14, color: AppColors.accent),
              const SizedBox(width: 4),
              Text(
                (order['isRewardRedemption'] == true ||
                        order['orderCategory'] == 'Reward')
                    ? 'Reward · ${order['rewardItem'] ?? 'item'} · ₱0'
                    : '$qty gallon${qty > 1 ? 's' : ''} · ₱${amount.toStringAsFixed(0)}',
                style: AppTextStyles.bodySmall.copyWith(color: AppColors.text),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            order['address'] as String? ?? '—',
            style: AppTextStyles.bodySmall,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (const {
            'In Transit',
            'Ready for Pickup',
            'Gallons Collected',
            'Refilling',
            'On the Way to Pick Up',
          }.contains(status)) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: AppColors.accent2.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: AppColors.accent2.withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    switch (status) {
                      'Ready for Pickup' => Icons.store_outlined,
                      'On the Way to Pick Up' => Icons.directions_outlined,
                      'Gallons Collected' => Icons.local_shipping_outlined,
                      'Refilling' => Icons.water_drop_outlined,
                      _ => Icons.local_shipping_outlined,
                    },
                    size: 14,
                    color: AppColors.accent2,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      switch (status) {
                        'Ready for Pickup' =>
                          'Your order is ready! Visit the station to pick up.',
                        'On the Way to Pick Up' =>
                          'Our rider is on the way to pick up your empty gallons.',
                        'Gallons Collected' =>
                          'Your gallons were picked up — being refilled soon.',
                        'Refilling' =>
                          'Your gallons are being refilled at the station.',
                        _ => 'Your order is on the way!',
                      },
                      style: AppTextStyles.bodySmall.copyWith(
                        color: AppColors.accent2,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          // Track button
          GestureDetector(
            onTap: widget.onTrackOrder,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 9),
              decoration: BoxDecoration(
                color: statusColor.withValues(alpha: 0.08),
                border: Border.all(color: statusColor.withValues(alpha: 0.4)),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.local_shipping_outlined,
                    size: 14,
                    color: statusColor,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Track Order',
                    style: AppTextStyles.bodySmall.copyWith(
                      color: statusColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          // Cancel (Pending only) / Message station (post-Pending)
          if (canCancel && isOwn)
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: isCancelling
                    ? null
                    : () => _doCancel(order, orderId),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.danger,
                  backgroundColor: AppColors.danger.withValues(alpha: 0.08),
                  side: BorderSide(
                    color: AppColors.danger.withValues(alpha: 0.4),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 9),
                ),
                icon: isCancelling
                    ? SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.danger,
                        ),
                      )
                    : const Icon(Icons.cancel_outlined, size: 15),
                label: Text(
                  isCancelling ? 'Cancelling…' : 'Cancel Order',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
            )
          else
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.chat_bubble_outline_rounded,
                  size: 13,
                  color: AppColors.muted,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    isGcash
                        ? 'GCash order — to cancel, please message the station. '
                        : 'Need to change this order? ',
                    style: AppTextStyles.bodySmall,
                  ),
                ),
                GestureDetector(
                  onTap: widget.onMessage,
                  child: Text(
                    'Message the station',
                    style: AppTextStyles.bodySmall.copyWith(
                      color: AppColors.accent,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.underline,
                      decorationColor: AppColors.accent,
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _sectionLabel(String label) => Text(
    label.toUpperCase(),
    style: AppTextStyles.labelMd.copyWith(letterSpacing: 1.1),
  );

  Widget _step(String num, IconData icon, String title, String desc) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: AppColors.accent.withValues(alpha: 0.1),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 18, color: AppColors.accent),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: AppTextStyles.bodySmall.copyWith(
                  color: AppColors.text,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(desc, style: AppTextStyles.bodySmall),
            ],
          ),
        ),
        Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: AppColors.surface2,
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.border),
          ),
          child: Center(child: Text(num, style: AppTextStyles.labelMd)),
        ),
      ],
    ),
  );

  Widget _divider() => Divider(color: AppColors.border, height: 1);

  Widget _hourRow(String day, String hours, {required bool open}) => Row(
    children: [
      Icon(
        open ? Icons.check_circle_outline : Icons.cancel_outlined,
        size: 14,
        color: open ? AppColors.accent2 : AppColors.muted,
      ),
      const SizedBox(width: 8),
      Text(
        day,
        style: AppTextStyles.bodySmall.copyWith(
          color: AppColors.text,
          fontWeight: FontWeight.w500,
        ),
      ),
      const Spacer(),
      Text(
        hours,
        style: AppTextStyles.bodySmall.copyWith(
          color: open ? AppColors.accent2 : AppColors.muted,
          fontWeight: open ? FontWeight.w600 : FontWeight.normal,
        ),
      ),
    ],
  );
}

class _FaqItem extends StatefulWidget {
  final String question;
  final String answer;
  final bool isLast;
  const _FaqItem({
    required this.question,
    required this.answer,
    required this.isLast,
  });
  @override
  State<_FaqItem> createState() => _FaqItemState();
}

class _FaqItemState extends State<_FaqItem> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() => _expanded = !_expanded),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(11),
            topRight: const Radius.circular(11),
            bottomLeft: Radius.circular(widget.isLast && !_expanded ? 11 : 0),
            bottomRight: Radius.circular(widget.isLast && !_expanded ? 11 : 0),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.question,
                    style: AppTextStyles.bodySmall.copyWith(
                      color: AppColors.text,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Icon(
                  _expanded
                      ? Icons.keyboard_arrow_up
                      : Icons.keyboard_arrow_down,
                  size: 18,
                  color: AppColors.muted,
                ),
              ],
            ),
          ),
        ),
        if (_expanded) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: Text(
              widget.answer,
              style: AppTextStyles.bodySmall.copyWith(height: 1.5),
            ),
          ),
        ],
        if (!widget.isLast) Divider(height: 1, color: AppColors.border),
      ],
    );
  }
}
