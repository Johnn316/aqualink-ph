import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/constants/rewards_catalog.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/core/widgets/compact_pagination_bar.dart';

class CustomerRewardsScreen extends StatefulWidget {
  const CustomerRewardsScreen({super.key});

  @override
  State<CustomerRewardsScreen> createState() => _CustomerRewardsScreenState();
}

class _CustomerRewardsScreenState extends State<CustomerRewardsScreen> {
  StreamSubscription<DocumentSnapshot>? _customerSub;
  int  _stamps  = 0;
  bool _verified = false;
  bool _loaded   = false;
  Stream<QuerySnapshot>? _stampLogStream;
  int _stampsPage = 0;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    FirestoreService.pricingNotifier.addListener(_onNotifier);
    FirestoreService.stampsNotifier.addListener(_onNotifier);
    final uid = AuthService.currentUser?.uid;
    if (uid != null) {
      _stampLogStream = FirebaseFirestore.instance
          .collection('customers')
          .doc(uid)
          .collection('stampLog')
          .orderBy('at', descending: true)
          .limit(50)
          .snapshots();
    }
    _listenCustomer();
  }

  @override
  void dispose() {
    _customerSub?.cancel();
    themeNotifier.removeListener(_onTheme);
    FirestoreService.pricingNotifier.removeListener(_onNotifier);
    FirestoreService.stampsNotifier.removeListener(_onNotifier);
    super.dispose();
  }

  void _onTheme()    => setState(() {});
  void _onNotifier() => setState(() {});

  void _listenCustomer() {
    final user = AuthService.currentUser;
    if (user == null) return;
    _customerSub = FirebaseFirestore.instance
        .collection('customers')
        .doc(user.uid)
        .snapshots()
        .listen((snap) {
      if (!mounted) return;
      final data = snap.data() ?? {};
      setState(() {
        _stamps   = (data['stamps']   as num?)?.toInt() ?? 0;
        _verified = data['verified'] as bool? ?? false;
        _loaded   = true;
      });
    });
  }

  void _showRedeemSheet(BuildContext context, RewardItem reward, int stampCost) {
    final messenger = ScaffoldMessenger.of(context);
    showModalBottomSheet<String?>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _RedeemSheet(
        reward: reward,
        currentBalance: _stamps,
        stampCost: stampCost,
      ),
    ).then((message) {
      if (message != null) {
        messenger.showSnackBar(SnackBar(
          content: Text(message),
          backgroundColor: AppColors.accent2,
          behavior: SnackBarBehavior.floating,
        ));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final user = AuthService.currentUser;
    if (user == null) {
      return Center(
          child: Text('Not logged in.',
              style: TextStyle(color: AppColors.muted)));
    }

    final costs       = FirestoreService.stampsNotifier.value;
    final freeRefill  = costs.refill;
    final deficit     = freeRefill - _stamps;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

            // ── Header ────────────────────────────────────────────────
            Text('My Rewards', style: AppTextStyles.heading1),
            const SizedBox(height: 4),
            Text('Earn 1 stamp per gallon. $freeRefill stamps = 1 free refill.',
                style: AppTextStyles.bodySmall),
            const SizedBox(height: 16),

            // ── Stamp card ─────────────────────────────────────────────
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    AppColors.warn,
                    AppColors.warn.withValues(alpha: 0.75),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.warn.withValues(alpha: 0.3),
                    blurRadius: 12, offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Row(children: [
                Container(
                  width: 56, height: 56,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.25),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.star_rounded,
                      color: Colors.white, size: 28),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(
                      _loaded ? '$_stamps / $freeRefill stamps' : '— stamps',
                      style: const TextStyle(
                          fontSize: 26, fontWeight: FontWeight.bold,
                          color: Colors.white),
                    ),
                    const SizedBox(height: 2),
                    if (_loaded && deficit > 0)
                      Text(
                        '$deficit more for a FREE refill',
                        style: const TextStyle(fontSize: 13, color: Colors.white70),
                      )
                    else if (_loaded && deficit <= 0)
                      const Text(
                        'Ready to redeem a free refill!',
                        style: TextStyle(fontSize: 13, color: Colors.white70),
                      ),
                  ]),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(
                        alpha: _verified ? 0.25 : 0.15),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(
                      _verified
                          ? Icons.verified_outlined
                          : Icons.pending_outlined,
                      size: 12, color: Colors.white,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      _verified ? 'Verified' : 'Unverified',
                      style: const TextStyle(
                          fontSize: 10, color: Colors.white,
                          fontWeight: FontWeight.w600),
                    ),
                  ]),
                ),
              ]),
            ),
            const SizedBox(height: 8),

            // ── Verification warning ──────────────────────────────────
            if (!_verified && _loaded)
              Container(
                margin: const EdgeInsets.only(bottom: 16),
                padding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: AppColors.warn.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: AppColors.warn.withValues(alpha: 0.3)),
                ),
                child: Row(children: [
                  Icon(Icons.info_outline,
                      size: 14, color: AppColors.warn),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Account verification required to redeem. '
                      'Visit the station or contact staff.',
                      style: AppTextStyles.bodySmall
                          .copyWith(color: AppColors.warn),
                    ),
                  ),
                ]),
              )
            else
              const SizedBox(height: 8),

            // ── Catalog ───────────────────────────────────────────────
            Text('REDEEM REWARDS',
                style: AppTextStyles.labelMd
                    .copyWith(letterSpacing: 1.1)),
            const SizedBox(height: 10),
            ...kRewardCatalog.map((reward) {
              final stampCost = costs.costFor(reward.name);
              final canRedeem = _verified && _stamps >= stampCost;
              final itemDeficit = stampCost - _stamps;
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  border: Border.all(color: AppColors.border),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(children: [
                  Container(
                    width: 40, height: 40,
                    decoration: BoxDecoration(
                      color: AppColors.warn.withValues(alpha: 0.1),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.star_rounded,
                        size: 20, color: AppColors.warn),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(reward.name,
                          style: AppTextStyles.bodyCustomer
                              .copyWith(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Row(children: [
                        Text('$stampCost stamps',
                            style: TextStyle(
                                fontSize: 12,
                                color: AppColors.warn,
                                fontWeight: FontWeight.w700)),
                        const SizedBox(width: 6),
                        Text(
                            '· ₱${FirestoreService.pricingNotifier.value.priceForReward(reward.name).toStringAsFixed(0)} value',
                            style: AppTextStyles.bodySmall),
                      ]),
                      if (!_verified && _loaded) ...[
                        const SizedBox(height: 2),
                        Text('Verify account to redeem',
                            style: AppTextStyles.bodySmall.copyWith(
                                color: AppColors.warn, fontSize: 10)),
                      ] else if (_loaded && itemDeficit > 0) ...[
                        const SizedBox(height: 2),
                        Text('Need $itemDeficit more stamp${itemDeficit == 1 ? '' : 's'}',
                            style: AppTextStyles.bodySmall.copyWith(
                                color: AppColors.muted, fontSize: 10)),
                      ],
                    ]),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton(
                    onPressed: canRedeem
                        ? () => _showRedeemSheet(context, reward, stampCost)
                        : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.warn,
                      disabledBackgroundColor: AppColors.border,
                      foregroundColor: Colors.white,
                      disabledForegroundColor: AppColors.muted,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      elevation: 0,
                    ),
                    child: const Text('Redeem',
                        style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w700)),
                  ),
                ]),
              );
            }),

            const SizedBox(height: 20),

            // ── Stamp history ──────────────────────────────────────────
            Text('STAMP HISTORY',
                style: AppTextStyles.labelMd
                    .copyWith(letterSpacing: 1.1)),
            const SizedBox(height: 10),
            StreamBuilder<QuerySnapshot>(
              stream: _stampLogStream!,
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return Center(
                      child: CircularProgressIndicator(
                          color: AppColors.accent));
                }
                final docs = snap.data?.docs ?? [];
                if (docs.isEmpty) {
                  return Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      border: Border.all(color: AppColors.border),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Center(
                      child: Text(
                        'No stamps yet. Complete your first refill to earn!',
                        style: AppTextStyles.bodySmall,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  );
                }
                const pageSize = 5;
                final totalPages = ((docs.length + pageSize - 1) ~/ pageSize).clamp(1, 999);
                final page  = _stampsPage.clamp(0, totalPages - 1);
                final start = page * pageSize;
                final end   = (start + pageSize).clamp(start, docs.length);
                final pageDocs = docs.sublist(start, end);
                return Column(
                  children: [
                    Container(
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    children: pageDocs.asMap().entries.map((entry) {
                      final i    = entry.key;
                      final d    = entry.value.data() as Map<String, dynamic>;
                      final type       = d['type']       as String? ?? '';
                      final stamps     = (d['stamps']    as num?)?.toInt() ?? 0;
                      final orderId    = d['orderId']    as String? ?? '';
                      final rewardItem = d['rewardItem'] as String? ?? '';
                      final ts         = d['at']         as Timestamp?;
                      final dateStr    = ts != null ? _fmtDate(ts.toDate()) : '—';

                      final (IconData icon, String label, Color color, String sign) =
                        switch (type) {
                          'earned' => (
                            Icons.add_circle_outline,
                            orderId.isNotEmpty
                                ? 'Earned · ${_shortId(orderId)}'
                                : 'Earned',
                            AppColors.accent2,
                            '+',
                          ),
                          'redeemed' => (
                            Icons.redeem_rounded,
                            rewardItem.isNotEmpty
                                ? 'Redeemed · $rewardItem'
                                : 'Redeemed',
                            AppColors.danger,
                            '−',
                          ),
                          'migration' => (
                            Icons.history_rounded,
                            'Migration balance',
                            AppColors.accent,
                            '+',
                          ),
                          _ => (
                            Icons.circle_outlined,
                            type,
                            AppColors.muted,
                            '',
                          ),
                        };

                      return Column(
                        children: [
                          if (i > 0)
                            Divider(color: AppColors.border, height: 1),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 11),
                            child: Row(children: [
                              Container(
                                width: 32, height: 32,
                                decoration: BoxDecoration(
                                  color: color.withValues(alpha: 0.1),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(icon, size: 15, color: color),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                  Text(label,
                                      style: AppTextStyles.bodySmall
                                          .copyWith(
                                              color: AppColors.text,
                                              fontWeight: FontWeight.w500),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis),
                                  Text(dateStr,
                                      style: AppTextStyles.bodySmall
                                          .copyWith(
                                              fontFeatures: const [FontFeature('tnum')])),
                                ]),
                              ),
                              Text(
                                '$sign${stamps.abs()} stamp${stamps.abs() == 1 ? '' : 's'}',
                                style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: color),
                              ),
                            ]),
                          ),
                        ],
                      );
                    }).toList(),
                  ),
                ),
                    CompactPaginationBar(
                      page: page,
                      totalPages: totalPages,
                      onPageChange: (p) => setState(() => _stampsPage = p),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 24),
          ]),
        ),
      ),
    );
  }

  String _shortId(String id) => id.length >= 6
      ? 'ORD-${id.substring(0, 6).toUpperCase()}'
      : id.toUpperCase();

  String _fmtDate(DateTime dt) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
  }
}

// ── Redeem confirmation bottom sheet ────────────────────────────────────────

class _RedeemSheet extends StatefulWidget {
  final RewardItem reward;
  final int currentBalance;
  final int stampCost;

  const _RedeemSheet({
    required this.reward,
    required this.currentBalance,
    required this.stampCost,
  });

  @override
  State<_RedeemSheet> createState() => _RedeemSheetState();
}

class _RedeemSheetState extends State<_RedeemSheet> {
  String _orderType = 'Delivery';
  final _addressCtrl = TextEditingController();
  final _notesCtrl   = TextEditingController();
  bool _redeeming = false;

  @override
  void initState() {
    super.initState();
    _prefillAddress();
  }

  @override
  void dispose() {
    _addressCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _prefillAddress() async {
    final user = AuthService.currentUser;
    if (user == null) return;
    final snap = await FirebaseFirestore.instance
        .collection('customers')
        .doc(user.uid)
        .get();
    final addr = snap.data()?['address'] as String? ?? '';
    if (mounted && addr.isNotEmpty) _addressCtrl.text = addr;
  }

  Future<void> _confirm() async {
    if (_redeeming) return;
    final user = AuthService.currentUser;
    if (user == null) return;

    if (_orderType == 'Delivery' && _addressCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Please enter a delivery address.'),
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }

    setState(() => _redeeming = true);
    try {
      await FirestoreService.redeemRewardOrder(
        rewardItem:      widget.reward.name,
        orderType:       _orderType,
        deliveryAddress: _orderType == 'Delivery'
            ? _addressCtrl.text.trim()
            : 'Pick-up at station',
        notes:           _notesCtrl.text.trim(),
      );

      if (mounted) {
        Navigator.pop(context,
            'Redeemed! Staff will fulfill your ${widget.reward.name}.');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _redeeming = false);
        final msg = e is FirebaseFunctionsException
            ? (e.message ?? 'Redemption failed. Please try again.')
            : friendlyError(e);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(msg),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final newBalance = widget.currentBalance - widget.stampCost;
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius:
            const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: EdgeInsets.fromLTRB(
          20, 20, 20,
          MediaQuery.of(context).viewInsets.bottom + 24),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
        // Handle
        Center(
          child: Container(
            width: 40, height: 4,
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(
              color: AppColors.border,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),

        Text('Redeem Reward', style: AppTextStyles.heading2),
        const SizedBox(height: 12),

        // Reward summary + balance preview
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.warn.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
                color: AppColors.warn.withValues(alpha: 0.3)),
          ),
          child: Row(children: [
            Icon(Icons.card_giftcard_rounded,
                size: 20, color: AppColors.warn),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(widget.reward.name,
                    style: AppTextStyles.bodyCustomer
                        .copyWith(fontWeight: FontWeight.w600)),
                Text('${widget.stampCost} stamps',
                    style: TextStyle(
                        fontSize: 12,
                        color: AppColors.warn,
                        fontWeight: FontWeight.w700)),
              ]),
            ),
            Column(crossAxisAlignment: CrossAxisAlignment.end,
                children: [
              Text('Balance after',
                  style: AppTextStyles.bodySmall),
              Text('$newBalance stamp${newBalance == 1 ? '' : 's'}',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: newBalance >= 0
                          ? AppColors.text
                          : AppColors.danger)),
            ]),
          ]),
        ),
        const SizedBox(height: 16),

        // Order type
        Text('FULFILLMENT',
            style: AppTextStyles.labelMd
                .copyWith(letterSpacing: 1.0)),
        const SizedBox(height: 8),
        Row(children: [
          _typeToggle('Delivery', Icons.delivery_dining),
          const SizedBox(width: 10),
          _typeToggle('Pick-up', Icons.storefront_outlined),
        ]),
        const SizedBox(height: 12),

        // Address (delivery only)
        if (_orderType == 'Delivery') ...[
          Text('DELIVERY ADDRESS',
              style: AppTextStyles.labelMd
                  .copyWith(letterSpacing: 1.0)),
          const SizedBox(height: 6),
          _textField(_addressCtrl, 'Enter delivery address',
              maxLines: 1),
          const SizedBox(height: 12),
        ],

        // Notes
        Text('NOTES (OPTIONAL)',
            style: AppTextStyles.labelMd
                .copyWith(letterSpacing: 1.0)),
        const SizedBox(height: 6),
        _textField(_notesCtrl,
            'e.g. Please include with my delivery today',
            maxLines: 2),
        const SizedBox(height: 20),

        // Actions
        Row(children: [
          Expanded(
            child: TextButton(
              onPressed: _redeeming ? null : () => Navigator.pop(context),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.muted,
                padding:
                    const EdgeInsets.symmetric(vertical: 13),
              ),
              child: const Text('Cancel'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: ElevatedButton(
              onPressed: _redeeming ? null : _confirm,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.warn,
                disabledBackgroundColor: AppColors.border,
                foregroundColor: Colors.white,
                padding:
                    const EdgeInsets.symmetric(vertical: 13),
                elevation: 0,
              ),
              child: _redeeming
                  ? const SizedBox(
                      width: 18, height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Text('Confirm Redemption',
                      style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ),
        ]),
      ]),
    );
  }

  Widget _typeToggle(String label, IconData icon) {
    final active = _orderType == label;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _orderType = label),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: active
                ? AppColors.accent.withValues(alpha: 0.1)
                : AppColors.surface,
            border: Border.all(
                color: active ? AppColors.accent : AppColors.border),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
            Icon(icon, size: 14,
                color: active ? AppColors.accent : AppColors.muted),
            const SizedBox(width: 6),
            Text(label,
                style: TextStyle(
                    fontSize: 12,
                    color: active ? AppColors.accent : AppColors.muted,
                    fontWeight: active
                        ? FontWeight.w600
                        : FontWeight.normal)),
          ]),
        ),
      ),
    );
  }

  Widget _textField(
    TextEditingController ctrl,
    String hint, {
    int maxLines = 1,
  }) =>
      TextField(
        controller: ctrl,
        maxLines: maxLines,
        style: TextStyle(fontSize: 13, color: AppColors.text),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(color: AppColors.muted, fontSize: 13),
          filled: true,
          fillColor: AppColors.bg,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: AppColors.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: AppColors.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: AppColors.accent),
          ),
          contentPadding: const EdgeInsets.symmetric(
              horizontal: 12, vertical: 10),
        ),
      );
}
