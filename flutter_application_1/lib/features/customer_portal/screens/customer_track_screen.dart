import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/core/orders/order_flow.dart';
import 'package:flutter_application_1/core/widgets/compact_pagination_bar.dart';

class CustomerTrackScreen extends StatefulWidget {
  final VoidCallback? onMessage;
  const CustomerTrackScreen({super.key, this.onMessage});
  @override
  State<CustomerTrackScreen> createState() => _CustomerTrackScreenState();
}

class _CustomerTrackScreenState extends State<CustomerTrackScreen> {
  Stream<List<QueryDocumentSnapshot>>? _activeOrdersStream;
  final Set<String> _cancellingIds   = {};
  final Set<String> _confirmingIds   = {};
  int _trackPage = 0;
  String _householdName = '';

  static const _activeStatuses = [
    'Pending', 'Confirmed', 'On the Way to Pick Up',
    'Gallons Collected', 'Refilling', 'In Transit', 'Ready for Pickup',
    'Delivered', 'Picked Up',
  ];

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _initStream();
  }

  Future<void> _initStream() async {
    final uid = AuthService.currentUser?.uid;
    if (uid == null) return;
    final custSnap = await FirebaseFirestore.instance
        .collection('customers').doc(uid).get();
    final householdId = custSnap.data()?['householdId'] as String? ?? '';
    if (householdId.isNotEmpty) {
      final hSnap = await FirebaseFirestore.instance
          .collection('households').doc(householdId).get();
      final name = hSnap.data()?['name'] as String? ?? '';
      if (mounted) setState(() => _householdName = name);
    }
    // Own orders + household orders — pre-join orders have no householdId.
    _activeOrdersStream = FirestoreService.streamOwnAndHousehold(
      'orders', uid, householdId,
      refine: (q) => q.where('status', whereIn: _activeStatuses),
    );
    if (mounted) setState(() {});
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
                          backgroundColor: AppColors.danger,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          disabledBackgroundColor:
                              AppColors.danger.withValues(alpha: 0.30),
                          disabledForegroundColor: Colors.white54,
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
      await FirestoreService.cancelOrderByCustomer(id, reason);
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

  Future<void> _doConfirm(String id) async {
    // Close the pre-rebuild window in which two rapid tap callbacks can run.
    if (_confirmingIds.contains(id)) return;
    setState(() => _confirmingIds.add(id));
    final messenger = ScaffoldMessenger.of(context);
    try {
      await FirestoreService.confirmOrderReceived(id);
      if (mounted) {
        messenger.showSnackBar(SnackBar(
          content: const Text('Order received. It is now in History.'),
          backgroundColor: AppColors.accent2,
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(
          content: Text(friendlyError(e)),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
        ));
      }
    } finally {
      if (mounted) setState(() => _confirmingIds.remove(id));
    }
  }

  // ── Step helpers (delegates to OrderFlow for single source of truth) ────────

  List<String> _stepsFor(String type, bool isRefill) =>
      OrderFlow.stepsFor(type, isRefill);

  int _stepIndex(String status, String type, bool isRefill) {
    final idx = _stepsFor(type, isRefill).indexOf(status);
    return idx < 0 ? 0 : idx;
  }

  String _stepLabel(String step, String orderCategory) =>
      OrderFlow.displayLabel(step, orderCategory: orderCategory);

  String _fmtTs(Timestamp ts) {
    final dt = ts.toDate();
    const mo = ['Jan','Feb','Mar','Apr','May','Jun',
                 'Jul','Aug','Sep','Oct','Nov','Dec'];
    final h    = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    final min  = dt.minute.toString().padLeft(2, '0');
    return '${mo[dt.month-1]} ${dt.day} $h:$min $ampm';
  }

  @override
  Widget build(BuildContext context) {
    final user = AuthService.currentUser;
    if (user == null) {
      return Center(
          child: Text('Not logged in.', style: TextStyle(color: AppColors.muted)));
    }

    if (_activeOrdersStream == null) {
      return Center(
          child: CircularProgressIndicator(color: AppColors.accent));
    }

    return StreamBuilder<List<QueryDocumentSnapshot>>(
      // No orderBy here — combining whereIn + orderBy requires a composite
      // Firestore index that may not exist and causes silent hangs.
      // The merged stream is already sorted newest-first client-side.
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
        // Delivered/Picked Up: only show while customer confirmation is pending.
        final docs = (snapshot.data ?? []).where((d) {
          final data  = d.data() as Map<String, dynamic>;
          final st    = data['status'] as String? ?? '';
          if (st == 'Delivered' || st == 'Picked Up') {
            return data['customerConfirmedAt'] == null;
          }
          return true;
        }).toList();

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Track Delivery',
                style: AppTextStyles.heading1),
            const SizedBox(height: 4),
            Text(
              _householdName.isNotEmpty
                  ? 'Showing orders for $_householdName.'
                  : 'Live status of your active orders.',
              style: AppTextStyles.bodySmall,
            ),
            const SizedBox(height: 20),
            if (docs.isEmpty)
              _emptyState()
            else ...[
              () {
                const pageSize = 10;
                final paginate  = docs.length > pageSize;
                final totalPages = paginate
                    ? ((docs.length + pageSize - 1) ~/ pageSize).clamp(1, 999)
                    : 1;
                final page  = paginate ? _trackPage.clamp(0, totalPages - 1) : 0;
                final start = page * pageSize;
                final end   = paginate
                    ? (start + pageSize).clamp(start, docs.length)
                    : docs.length;
                final pageDocs = docs.sublist(start, end);
                return Expanded(
                  child: Column(children: [
                    Expanded(
                      child: ListView.builder(
                        itemCount: pageDocs.length,
                        itemBuilder: (context, i) {
                          final data = pageDocs[i].data() as Map<String, dynamic>;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 16),
                            child: _trackCard(data, pageDocs[i].id),
                          );
                        },
                      ),
                    ),
                    CompactPaginationBar(
                      page: page,
                      totalPages: totalPages,
                      onPageChange: (p) => setState(() => _trackPage = p),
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

  Widget _trackCard(Map<String, dynamic> data, String id) {
    final status        = data['status']        as String? ?? 'Pending';
    final qty           = data['quantity']      as int?    ?? 1;
    final address       = data['address']       as String? ?? '—';
    final type          = data['type']          as String? ?? 'Delivery';
    final amount        = (data['amount']       as num?    ?? 0).toDouble();
    final orderCategory = data['orderCategory'] as String? ?? 'New Gallon';
    final queueNumber   = data['queueNumber']   as int?;
    final isRefill      = orderCategory == 'Refill';
    final gallonCodes   = (data['gallonCodes'] as List<dynamic>? ?? []).cast<String>();
    // Household orders placed by another member are view-only: the rules
    // only let the person who placed an order cancel or confirm it.
    final isOwn = (data['customerId'] as String? ?? '') ==
        AuthService.currentUser?.uid;
    // A paid GCash order (or one past Pending) needs a refund — staff only.
    final isGcash   = data['paymentMethod'] == 'GCash';
    final canCancel = status == 'Pending' &&
        !(isGcash && data['paymentStatus'] == 'Paid');
    final statusHistory = Map<String, dynamic>.from(
        data['statusHistory'] as Map? ?? {});
    final steps        = _stepsFor(type, isRefill);
    final currentStep  = _stepIndex(status, type, isRefill);
    final isCancelling  = _cancellingIds.contains(id);
    final isPhone       = MediaQuery.sizeOf(context).width < 600;

    Widget stepDot(int si) {
      final d = si < currentStep;
      final a = si == currentStep;
      return SizedBox(
        width: 32, height: 32,
        child: Stack(alignment: Alignment.center, children: [
          if (a)
            Container(
              width: 32, height: 32,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                    color: AppColors.accent.withValues(alpha: 0.3), width: 2),
              ),
            ),
          Container(
            width: 22, height: 22,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: d  ? AppColors.accent2
                   : a  ? AppColors.accent
                   : AppColors.surface2,
              border: d || a
                  ? null
                  : Border.all(color: AppColors.border, width: 1),
            ),
            child: d
                ? const Icon(Icons.check, size: 11, color: Colors.white)
                : null,
          ),
        ]),
      );
    }

    final Widget stepper;
    if (isPhone) {
      stepper = Column(children: List.generate(steps.length, (si) {
        final done   = si < currentStep;
        final active = si == currentStep;
        final ts     = statusHistory[steps[si]];
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 32, child: Column(children: [
            stepDot(si),
            if (si < steps.length - 1)
              Container(width: 2, height: 24,
                  color: done ? AppColors.accent : AppColors.border),
          ])),
          const SizedBox(width: 10),
          Expanded(child: Padding(
            padding: EdgeInsets.only(
              top: 6,
              bottom: si < steps.length - 1 ? 24 : 0,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _stepLabel(steps[si], orderCategory),
                  maxLines: 2,
                  style: TextStyle(
                    fontSize: 12,
                    color: active ? AppColors.accent
                         : done   ? AppColors.text
                         : AppColors.muted,
                    fontWeight: active ? FontWeight.w600 : FontWeight.normal,
                  ),
                ),
                if (ts is Timestamp) ...[
                  const SizedBox(height: 2),
                  Text(_fmtTs(ts),
                      style: TextStyle(fontSize: 10, color: AppColors.muted)),
                ],
              ],
            ),
          )),
        ]);
      }));
    } else {
      stepper = Row(children: List.generate(steps.length * 2 - 1, (i) {
        if (i.isOdd) {
          final done = (i ~/ 2) < currentStep;
          return Expanded(child: Container(
            height: 2,
            color: done ? AppColors.accent : AppColors.border,
          ));
        }
        final si     = i ~/ 2;
        final active = si == currentStep;
        final ts     = statusHistory[steps[si]];
        return Column(mainAxisSize: MainAxisSize.min, children: [
          stepDot(si),
          const SizedBox(height: 4),
          SizedBox(
            width: 72,
            child: Column(children: [
              Text(
                _stepLabel(steps[si], orderCategory),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: active ? AppColors.accent : AppColors.muted,
                  fontWeight: active ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
              if (ts is Timestamp) ...[
                const SizedBox(height: 2),
                Text(
                  _fmtTs(ts),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  style: TextStyle(fontSize: 9, color: AppColors.muted),
                ),
              ],
            ]),
          ),
        ]);
      }));
    }

    Widget inner = Container(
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
          if (queueNumber != null &&
              (status == 'Pending' || status == 'Confirmed')) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.accent2.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AppColors.accent2.withValues(alpha: 0.4)),
              ),
              child: Text('Queue #$queueNumber',
                  style: AppTextStyles.labelMd.copyWith(
                      color: AppColors.accent2, fontWeight: FontWeight.w600)),
            ),
          ],
        ]),
        const SizedBox(height: 4),
        if (isRefill && gallonCodes.isNotEmpty)
          Text(gallonCodes.join(', '),
              style: AppTextStyles.labelMd.copyWith(color: AppColors.text2,
                  fontFeatures: const [FontFeature('tnum')])),
        Text((data['isRewardRedemption'] == true || data['orderCategory'] == 'Reward')
            ? 'Reward · ${data['rewardItem'] ?? 'item'} · ₱0'
            : '$qty gallon${qty > 1 ? 's' : ''} · ₱${amount.toStringAsFixed(0)}',
            style: AppTextStyles.bodySmall),
        const SizedBox(height: 2),
        Text(address,
            style: AppTextStyles.bodySmall,
            maxLines: 1, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 16),

        // ── Progress steps ─────────────────────────────────────────────────
        stepper,

        // ── Friendly description for current step ────────────────────────
        if (status != 'Pending') ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.accent.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.accent.withValues(alpha: 0.2)),
            ),
            child: Row(children: [
              Icon(Icons.info_outline, size: 14, color: AppColors.accent),
              const SizedBox(width: 8),
              Expanded(child: Text(
                OrderFlow.friendlyStepLine(status, orderCategory: orderCategory),
                style: TextStyle(fontSize: 12, color: AppColors.text),
              )),
            ]),
          ),
        ],

        // ── Cancel / confirm / message row ────────────────────────────────
        const SizedBox(height: 12),
        Divider(color: AppColors.border, height: 1),
        const SizedBox(height: 10),
        if (canCancel && isOwn)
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
        else if (isOwn && (status == 'Delivered' || status == 'Picked Up'))
          _confirmationSection(id, status, data)
        else
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.chat_bubble_outline_rounded,
                size: 13, color: AppColors.muted),
            const SizedBox(width: 6),
            Flexible(child: Text(isGcash
                    ? 'GCash order — to cancel, please message the station. '
                    : 'Need to change this order? ',
                style: AppTextStyles.bodySmall)),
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
    return isPhone ? inner : Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 900),
      child: inner,
    ));
  }

  Widget _confirmationSection(
      String id, String status, Map<String, dynamic> data) {
    final isConfirming = _confirmingIds.contains(id);
    final verb = status == 'Picked Up' ? 'picked up' : 'delivered';
    final hasFeedback    = data['feedback'] != null;
    final feedbackSkip   = data['feedbackSkipped'] as bool? ?? false;
    final showFeedback   = !hasFeedback && !feedbackSkip;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.accent2.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.accent2.withValues(alpha: 0.3)),
        ),
        child: Row(children: [
          Icon(Icons.check_circle_outline_rounded,
              size: 16, color: AppColors.accent2),
          const SizedBox(width: 8),
          Expanded(
            child: Text('Your order has been $verb!',
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.text)),
          ),
        ]),
      ),
      const SizedBox(height: 10),
      SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          onPressed: isConfirming ? null : () => _doConfirm(id),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.accent2,
            foregroundColor: Colors.white,
            elevation: 0,
            padding: const EdgeInsets.symmetric(vertical: 12),
            disabledBackgroundColor: AppColors.accent2.withValues(alpha: 0.4),
          ),
          icon: isConfirming
              ? const SizedBox(
                  width: 14, height: 14,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.verified_outlined, size: 16),
          label: Text(
              isConfirming ? 'Confirming…' : 'Confirm order received',
              style: const TextStyle(
                  fontWeight: FontWeight.w600, fontSize: 13)),
        ),
      ),
      const SizedBox(height: 8),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(Icons.report_outlined, size: 13, color: AppColors.muted),
        const SizedBox(width: 6),
        Text('Have an issue? ', style: AppTextStyles.bodySmall),
        GestureDetector(
          onTap: widget.onMessage,
          child: Text('Report a problem',
              style: AppTextStyles.bodySmall.copyWith(
                  color: AppColors.danger,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.underline,
                  decorationColor: AppColors.danger)),
        ),
      ]),
      if (showFeedback) ...[
        const SizedBox(height: 12),
        _FeedbackPrompt(orderId: id),
      ],
    ]);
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

// ── Feedback prompt — self-contained stateful widget ──────────────────────────

class _FeedbackPrompt extends StatefulWidget {
  final String orderId;
  const _FeedbackPrompt({required this.orderId});
  @override
  State<_FeedbackPrompt> createState() => _FeedbackPromptState();
}

class _FeedbackPromptState extends State<_FeedbackPrompt> {
  int? _rating;
  final _commentCtrl = TextEditingController();
  bool _submitting   = false;

  @override
  void dispose() {
    _commentCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_rating == null || _submitting) return;
    setState(() => _submitting = true);
    try {
      await FirestoreService.submitOrderFeedback(
          widget.orderId, _rating!, _commentCtrl.text);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(friendlyError(e)),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
        ));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _skip() async {
    try {
      await FirestoreService.skipOrderFeedback(widget.orderId);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.star_rate_rounded, size: 16, color: AppColors.accent),
          const SizedBox(width: 6),
          Text('Rate your experience',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
                  color: AppColors.text)),
          const Spacer(),
          GestureDetector(
            onTap: _submitting ? null : _skip,
            child: Text('Skip',
                style: TextStyle(fontSize: 12, color: AppColors.muted,
                    decoration: TextDecoration.underline,
                    decorationColor: AppColors.muted)),
          ),
        ]),
        const SizedBox(height: 10),
        // Star row
        Row(children: List.generate(5, (i) {
          final filled = (_rating ?? 0) > i;
          return GestureDetector(
            onTap: _submitting ? null : () => setState(() => _rating = i + 1),
            child: Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Icon(
                filled ? Icons.star_rounded : Icons.star_outline_rounded,
                size: 32,
                color: filled ? AppColors.accent : AppColors.border,
              ),
            ),
          );
        })),
        const SizedBox(height: 10),
        TextField(
          controller: _commentCtrl,
          enabled: !_submitting,
          maxLength: 300,
          maxLines: 3,
          onChanged: (_) => setState(() {}),
          style: TextStyle(fontSize: 13, color: AppColors.text),
          decoration: InputDecoration(
            hintText: 'Any comments? (optional)',
            hintStyle: TextStyle(fontSize: 13, color: AppColors.muted),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
                horizontal: 12, vertical: 10),
            counterStyle: TextStyle(fontSize: 10, color: AppColors.muted),
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: AppColors.border)),
            enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: AppColors.border)),
            focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: AppColors.accent)),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: (_rating == null || _submitting) ? null : _submit,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.accent,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(vertical: 11),
              disabledBackgroundColor:
                  AppColors.accent.withValues(alpha: 0.35),
              disabledForegroundColor: Colors.white70,
            ),
            child: _submitting
                ? const SizedBox(width: 16, height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white))
                : const Text('Submit Feedback',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          ),
        ),
      ]),
    );
  }
}
