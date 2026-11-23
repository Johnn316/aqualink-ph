import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_application_1/core/orders/order_filters.dart';
import 'package:flutter_application_1/core/models/staff_role.dart';
import 'package:flutter_application_1/core/paging/paged_query.dart';
import 'package:flutter_application_1/core/utils/date_format.dart';
import 'package:flutter_application_1/core/widgets/list_toolbar.dart';
import 'package:flutter_application_1/core/widgets/page_nav.dart';
import 'package:flutter_application_1/core/services/permissions.dart';
import 'package:flutter_application_1/core/services/current_user.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/services/new_order_service.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/services/delivery_finalization_service.dart';
import 'package:flutter_application_1/core/services/session_service.dart';
import 'package:flutter_application_1/core/services/pickup_verification_service.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/core/orders/order_debt.dart';
import 'package:flutter_application_1/core/utils/sms_utils.dart';
import 'package:flutter_application_1/core/utils/money_input.dart';
import 'package:flutter_application_1/core/widgets/collect_payment_dialog.dart';
import 'package:flutter_application_1/core/widgets/delivery_payment_dialog.dart';
import 'package:flutter_application_1/core/widgets/gcash_qr_dialog.dart';
import 'package:flutter_application_1/core/widgets/kpi_card.dart';
import 'package:flutter_application_1/core/widgets/payment_confirm_dialog.dart';
import 'package:flutter_application_1/core/widgets/receipt_dialog.dart';
import 'package:flutter_application_1/features/customers/models/customer_model.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';
import 'package:flutter_application_1/core/orders/order_flow.dart';
import 'package:flutter_application_1/core/utils/sort_utils.dart';
import 'package:flutter_application_1/core/widgets/gcash_adjustments.dart';
import 'package:flutter_application_1/core/widgets/order_note.dart';
import 'package:flutter_application_1/core/widgets/pickup_verification_dialog.dart';
import 'package:flutter_application_1/features/delivery/delivery_batching.dart';
import 'package:flutter_application_1/features/delivery/widgets/batch_delivery_review_dialog.dart';
import 'package:flutter_application_1/features/delivery/widgets/compact_delivery_summary.dart';

class DeliveryScreen extends StatefulWidget {
  const DeliveryScreen({super.key});
  @override
  State<DeliveryScreen> createState() => _DeliveryScreenState();
}

class _DeliveryScreenState extends State<DeliveryScreen> {
  final Map<String, dynamic> _customerMap = {};
  StreamSubscription<QuerySnapshot>? _customerSub;
  // Orders: only what this screen shows — in-progress orders plus orders
  // finished today — instead of every live order ever. Updated per changed
  // document so unchanged OrderModels keep their identity (card cache).
  final Map<String, OrderModel> _activeOrders = {};
  final Map<String, PickupOrderState> _pickupStates = {};
  final Map<String, OrderModel> _todayFinished = {};
  final Map<String, ValueNotifier<OrderModel?>> _openOrderUpdates = {};
  final List<StreamSubscription<QuerySnapshot>> _orderSubs = [];
  bool _ordersLoaded = false;
  Object? _ordersError;
  // Optimistic status shown while a status write is in flight.
  final Map<String, String> _optimistic = {};
  // Built cards, reused while nothing they depend on changed.
  final Map<String, (int, Widget)> _cardCache = {};
  final Set<String> _busyMarkPaid = {};
  final Set<String> _busySmsSend  = {};
  final Set<String> _busyStatus   = {};
  final DeliveryBatchSelection _batchSelection = DeliveryBatchSelection();
  final DeliveryBatchExecutor _batchExecutor = DeliveryBatchExecutor();
  final DeliveryBatchReviewStore _deliveryReviewStore = DeliveryBatchReviewStore();
  final Map<String, OrderModel> _deliveryReviewOrders = {};
  final DeliveryFinalizationSession _deliveryFinalization =
      DeliveryFinalizationSession(sessionId: () => SessionService.currentId);
  final DeliveryPickupRequestIds _pickupFinalizeRequestIds =
      DeliveryPickupRequestIds(create: newPickupRequestId);
  DeliveryBatchAction _batchAction = DeliveryBatchAction.dispatch;
  bool _batchRunning = false;
  int _batchProcessed = 0;
  int _batchTotal = 0;
  StreamSubscription<User?>? _reviewAuthSub;
  String? _reviewActorUid;
  bool _deliveryReviewOpen = false;

  // Toolbar filters (type is always Delivery here) and paging: 5 cards per
  // page on every screen size — the screen is used on tablets.
  static const _pageSize = 5;
  final _filters = OrderFilters()..type = 'Delivery';
  final _activePager = LocalPager<OrderModel>(pageSize: _pageSize);
  late final PagedQuery<OrderModel> _history = PagedQuery(
    query: _filters.query(kFinishedStatuses),
    map: (d) => OrderModel.fromMap(d.id, d.data()!),
    pageSize: _pageSize,
  );
  bool _historyEmpty = false;
  Timer? _historyRefresh;

  void _applyFilters() {
    final st = _filters.statusesWithin(kFinishedStatuses);
    _historyEmpty = st.isEmpty;
    if (!_historyEmpty) _history.setQuery(_filters.query(st));
    _activePager.page = 0;
    setState(() {});
  }

  List<DeliveryBatchAction> get _batchActions =>
      DeliveryBatchPolicy.actionsFor(CurrentUser.role, CurrentUser.staffRole);

  DeliveryBatchAction get _effectiveBatchAction {
    final actions = _batchActions;
    return actions.contains(_batchAction) ? _batchAction : actions.first;
  }

  List<OrderModel> get _selectedBatchOrders => [
        for (final id in _batchSelection.ids)
          if (_activeOrders.containsKey(id)) _activeOrders[id]!,
      ];

  String? _batchIneligibilityReason(
    OrderModel order,
    DeliveryBatchAction action,
  ) {
    if (_optimistic[order.id] == action.targetStatus) {
      return 'Already processed; waiting for the live status update';
    }
    return DeliveryBatchPolicy.ineligibilityReason(
      order,
      action,
      role: CurrentUser.role,
      staffRole: CurrentUser.staffRole,
      pickupState: _pickupEvidence(order.id),
    );
  }

  DeliveryPickupEvidence? _pickupEvidence(String? orderId) {
    final state = _pickupStates[orderId];
    if (state == null) return null;
    return DeliveryPickupEvidence(
      attemptId: state.attemptId,
      state: state.verificationState,
      expectedGallonIds: state.expectedGallonIds,
      verifiedGallonIds: state.verifiedIds,
      entryCount: state.entries.length,
    );
  }

  bool _isBatchEligible(OrderModel order) => _batchIneligibilityReason(
        order,
        _effectiveBatchAction,
      ) == null;

  bool _canJoinBatch(OrderModel order) =>
      DeliveryBatchPolicy.canJoinWorkingBatch(
        order,
        role: CurrentUser.role,
        staffRole: CurrentUser.staffRole,
      );

  Map<OrderModel, String> _blockedBatchOrders(
      Iterable<OrderModel> orders, DeliveryBatchAction action) {
    final blocked = <OrderModel, String>{};
    for (final order in orders) {
      final reason = _batchIneligibilityReason(order, action);
      if (reason != null) blocked[order] = reason;
    }
    return blocked;
  }

  bool _smsEnabled = false;
  Map<String, dynamic> _smsConfig = {};
  StreamSubscription<DocumentSnapshot>? _smsConfigSub;

  String? _currentUid;
  String? _currentUserName;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _listenReviewAuthentication();
    _listenOrders();
    _listenCustomers();
    _listenSmsConfig();
    _loadCurrentUser();
    _history.first();
  }

  Future<void> _loadCurrentUser() async {
    final user = AuthService.currentUser;
    if (user == null) return;
    final name = await AuthService.getDisplayName();
    if (mounted) {
      setState(() {
        _currentUid      = user.uid;
        _currentUserName = name ?? '';
      });
    }
  }

  @override
  void dispose() {
    _reviewAuthSub?.cancel();
    _deliveryReviewStore.clear();
    _deliveryReviewOrders.clear();
    _deliveryFinalization.clear();
    themeNotifier.removeListener(_onTheme);
    _customerSub?.cancel();
    _smsConfigSub?.cancel();
    for (final sub in _orderSubs) {
      sub.cancel();
    }
    _historyRefresh?.cancel();
    _history.dispose();
    _activePager.dispose();
    for (final notifier in _openOrderUpdates.values) {
      notifier.value = null;
    }
    _openOrderUpdates.clear();
    super.dispose();
  }

  void _listenReviewAuthentication() {
    _reviewActorUid = AuthService.currentUser?.uid;
    _reviewAuthSub = AuthService.authStateChanges.listen((user) {
      if (user?.uid == _reviewActorUid) return;
      _reviewActorUid = user?.uid;
      _deliveryReviewStore.clear();
      _deliveryReviewOrders.clear();
      _deliveryFinalization.clear();
      if (!mounted) return;
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Navigator.of(context, rootNavigator: true)
            .popUntil((route) => route.isFirst);
      });
    });
  }

  void _listenSmsConfig() {
    _smsConfigSub = FirestoreService.streamSmsConfig().listen((snap) {
      final config  = snap.data() as Map<String, dynamic>? ?? {};
      final enabled = config['enabled'] as bool? ?? false;
      if (mounted) setState(() { _smsEnabled = enabled; _smsConfig = config; });
    });
  }

  void _onTheme() => setState(_cardCache.clear);

  void _listenOrders() {
    final now = DateTime.now();
    void apply(QuerySnapshot snap, Map<String, OrderModel> into, String label) {
      for (final c in snap.docChanges) {
        if (c.type == DocumentChangeType.removed) {
          into.remove(c.doc.id);
          if (identical(into, _activeOrders)) {
            _pickupStates.remove(c.doc.id);
            _pickupFinalizeRequestIds.remove(c.doc.id);
          }
          _openOrderUpdates[c.doc.id]?.value = identical(into, _activeOrders)
              ? _todayFinished[c.doc.id]
              : _activeOrders[c.doc.id];
          // Left the in-progress list (delivered/cancelled) → history page.
          if (identical(into, _activeOrders)) {
            _historyRefresh?.cancel();
            _historyRefresh = Timer(const Duration(seconds: 2), () {
              if (mounted && !_historyEmpty) _history.refresh();
            });
          }
          continue;
        }
        final data = c.doc.data() as Map<String, dynamic>;
        final o = OrderModel.fromMap(c.doc.id, data);
        if (o.isHistorical) {
          into.remove(c.doc.id);
          if (identical(into, _activeOrders)) {
            _pickupStates.remove(c.doc.id);
            _pickupFinalizeRequestIds.remove(c.doc.id);
          }
          _openOrderUpdates[c.doc.id]?.value = null;
          continue;
        }
        into[c.doc.id] = o;
        if (identical(into, _activeOrders)) {
          _pickupStates[c.doc.id] = PickupOrderState.fromMap(c.doc.id, data);
        }
        _openOrderUpdates[c.doc.id]?.value = o;
        final want = _optimistic[c.doc.id];
        if (want != null && o.status == want) {
          _optimistic.remove(c.doc.id);
        }
      }
      if (!mounted) return;
      final removed = _batchSelection.reconcileActive(_activeOrders.values);
      for (final entry in _deliveryReviewStore.reviews.entries.toList(
        growable: false,
      )) {
        final current = _activeOrders[entry.key];
        if (current == null || removed.contains(entry.key)) {
          final retainResult =
              entry.value.state == DeliveryReviewState.finalized ||
              entry.value.state == DeliveryReviewState.ambiguous ||
              entry.value.state == DeliveryReviewState.failed;
          if (!_deliveryReviewOpen && !retainResult) {
            _deliveryReviewStore.remove(entry.key);
            _deliveryReviewOrders.remove(entry.key);
          }
        } else {
          _deliveryReviewOrders[entry.key] = current;
          _deliveryReviewStore.save(entry.value.reconcile(
            order: current,
            role: CurrentUser.role,
            staffRole: CurrentUser.staffRole,
          ));
        }
      }
      setState(() => _ordersLoaded = true);
      if (removed.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
            content: Text(
              '${removed.length} order${removed.length == 1 ? '' : 's'} '
              'left active delivery and was removed from the working batch.',
            ),
          ));
        });
      }
    }
    _orderSubs
      ..add(FirestoreService.streamActiveOrders().listen(
          (s) => apply(s, _activeOrders, 'active'),
          onError: (Object e) { if (mounted) setState(() => _ordersError = e); }))
      ..add(FirestoreService.streamRecentFinishedOrders(
              since: DateTime(now.year, now.month, now.day)).listen(
          (s) => apply(s, _todayFinished, 'today'),
          onError: (Object e) { if (mounted) setState(() => _ordersError = e); }));
  }

  // Only the fields the cards read; a customer change that does not touch
  // them (e.g. stamps) no longer rebuilds the screen.
  static Map<String, dynamic> _cardFields(Map<String, dynamic> d) => {
    'blocked':       d['blocked'],
    'verified':      d['verified'],
    'unpaidCount':   d['unpaidCount'],
    'unpaidBalance': d['unpaidBalance'],
    'fullName':      d['fullName'],
    'contact':       d['contact'],
  };

  void _listenCustomers() {
    _customerSub = FirestoreService.streamCustomers().listen((snap) {
      if (!mounted) return;
      var changed = _customerMap.isEmpty;
      for (final c in snap.docChanges) {
        final next = c.type == DocumentChangeType.removed
            ? null : _cardFields(c.doc.data() as Map<String, dynamic>);
        final prev = _customerMap[c.doc.id] as Map<String, dynamic>?;
        if (next == null) {
          if (prev != null) { _customerMap.remove(c.doc.id); changed = true; }
        } else if (prev == null || !mapEquals(prev, next)) {
          _customerMap[c.doc.id] = next;
          changed = true;
        }
      }
      if (changed) setState(() {});
    });
  }

  // Relative for ≤24 h ("5m ago", "2h ago"), absolute for older ("Oct 2, 3:45 PM").
  String _relTime(DateTime? dt) {
    if (dt == null) return '—';
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1)  return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours   < 24) return '${diff.inHours}h ago';
    const mo = ['Jan','Feb','Mar','Apr','May','Jun',
                 'Jul','Aug','Sep','Oct','Nov','Dec'];
    final h    = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    final min  = dt.minute.toString().padLeft(2, '0');
    return '${mo[dt.month - 1]} ${dt.day}, $h:$min $ampm';
  }

  Widget _newPill() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
    decoration: BoxDecoration(
      color: AppColors.accent,
      borderRadius: BorderRadius.circular(4),
    ),
    child: const Text('NEW',
        style: TextStyle(fontSize: 9, color: Colors.white,
            fontWeight: FontWeight.w800, letterSpacing: 0.5)),
  );


  Widget _streamError() => Container(
    color: AppColors.bg,
    child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.cloud_off_outlined, size: 48,
          color: AppColors.muted.withValues(alpha: 0.5)),
      const SizedBox(height: 12),
      Text('Could not load delivery queue.',
          style: TextStyle(color: AppColors.text, fontWeight: FontWeight.w600)),
      const SizedBox(height: 4),
      Text('Check your connection and try refreshing.',
          style: TextStyle(color: AppColors.muted, fontSize: 12)),
    ])),
  );

  @override
  Widget build(BuildContext context) {
    return Builder(
      builder: (context) {
        if (_ordersError != null) return _streamError();
        if (!_ordersLoaded) {
          return Container(color: AppColors.bg,
              child: const Center(child: CircularProgressIndicator()));
        }
        final allOrders = {..._todayFinished, ..._activeOrders}.values.toList()
          ..sort(sortOrdersNewestFirst);

        final allActive = allOrders
            .where((o) =>
                o.type == 'Delivery' &&
                o.status != 'Delivered' &&
                o.status != 'Cancelled')
            .toList();

        // Stop numbers follow the full queue; the toolbar narrows what shows.
        final stopOf = {for (var i = 0; i < allActive.length; i++) allActive[i].id: i + 1};
        final active = allActive
            .where((o) => _filters.matches(o,
                contact: (_customerMap[o.customerId]?['contact'] as String?) ?? ''))
            .toList()
          ..sort(_filters.compare);
        _activePager.setItems(active);
        // Addresses shared by 2+ active orders — used to show "Same stop" badge.
        final addrCount = <String, int>{};
        for (final o in allActive) {
          final a = o.address.trim().toLowerCase();
          if (a.isNotEmpty) addrCount[a] = (addrCount[a] ?? 0) + 1;
        }
        final sameStopAddresses = {
          for (final e in addrCount.entries)
            if (e.value > 1) e.key,
        };

        final now = DateTime.now();
        final completedToday = allOrders.where((o) {
          if (o.status != 'Delivered' || o.type != 'Delivery') return false;
          final d = o.createdAt;
          return d != null &&
              d.year == now.year &&
              d.month == now.month &&
              d.day == now.day;
        }).length;

        final totalGallonsToday = allOrders
            .where((o) {
              if (o.status == 'Cancelled' || o.type != 'Delivery') return false;
              final d = o.createdAt;
              return d != null &&
                  d.year == now.year &&
                  d.month == now.month &&
                  d.day == now.day;
            })
            .fold(0, (s, o) => s + o.quantity);

        return Container(
          color: AppColors.bg,
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                sliver: SliverToBoxAdapter(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    // ── Header ─────────────────────────────────────────────
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          Text('Delivery Queue', style: AppTextStyles.pageTitle),
                          Text('Active deliveries for today',
                              style: TextStyle(
                                  fontSize: 12, color: AppColors.muted)),
                        ]),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 7),
                          decoration: BoxDecoration(
                            color: AppColors.accent2.withValues(alpha: 0.1),
                            border: Border.all(
                                color: AppColors.accent2.withValues(alpha: 0.3)),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.access_time,
                                size: 13, color: AppColors.accent2),
                            const SizedBox(width: 6),
                            Text('Open: Mon–Fri  8 AM – 5 PM',
                                style: TextStyle(
                                    fontSize: 11,
                                    color: AppColors.accent2,
                                    fontWeight: FontWeight.w600)),
                          ]),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // ── KPI cards ───────────────────────────────────────────
                    LayoutBuilder(builder: (_, c) {
                      final isNarrow = c.maxWidth < 500;
                      final kpis = [
                        KpiCard(
                            label: "Today's Total",
                            value: '${allActive.length + completedToday}',
                            accentColor: AppColors.text),
                        KpiCard(
                            label: 'To Deliver',
                            value: '${allActive.length}',
                            accentColor: AppColors.warn),
                        KpiCard(
                            label: 'Done Today',
                            value: '$completedToday',
                            accentColor: AppColors.accent2),
                        KpiCard(
                            label: 'Gallons Out',
                            value: '$totalGallonsToday',
                            accentColor: AppColors.accent),
                      ];
                      if (isNarrow) {
                        return Column(children: [
                          Row(children: [
                            Expanded(child: kpis[0]),
                            const SizedBox(width: 10),
                            Expanded(child: kpis[1]),
                          ]),
                          const SizedBox(height: 10),
                          Row(children: [
                            Expanded(child: kpis[2]),
                            const SizedBox(width: 10),
                            Expanded(child: kpis[3]),
                          ]),
                        ]);
                      }
                      return Row(children: [
                        for (int i = 0; i < kpis.length; i++) ...[
                          if (i > 0) const SizedBox(width: 12),
                          Expanded(child: kpis[i]),
                        ],
                      ]);
                    }),
                    const SizedBox(height: 12),

                    // ── Toolbar ─────────────────────────────────────────────
                    ListToolbar(
                      searchHint: 'Search name, ORD-…, phone, gallon',
                      search: _filters.search,
                      onSearch: (v) { _filters.search = v; _applyFilters(); },
                      sortOptions: OrderFilters.sortOptions,
                      sort: _filters.sort,
                      onSort: (v) { _filters.sort = v; _applyFilters(); },
                      filters: OrderFilters.toolbarFilters(statuses: const [
                        'Pending', 'Confirmed', 'On the Way to Pick Up', 'Gallons Collected',
                        'Refilling', 'In Transit', 'Delivered', 'Cancelled',
                      ]).where((f) => f.key != 'type').toList(),
                      values: _filters.values,
                      onFilter: (k, v) { _filters.set(k, v); _applyFilters(); },
                      showDate: true,
                      date: _filters.date,
                      onDate: (d) { _filters.date = d; _applyFilters(); },
                      onClearAll: () {
                        _filters.clear();
                        _filters.type = 'Delivery';
                        _applyFilters();
                      },
                    ),
                    if (_batchActions.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      _batchToolbar(active),
                    ],
                    const SizedBox(height: 14),
                    Row(children: [
                      Text('To deliver', style: AppTextStyles.cardTitle.copyWith(fontSize: 15)),
                      const SizedBox(width: 6),
                      Text('(${active.length})', style: AppTextStyles.bodySmall),
                      const SizedBox(width: 8),
                      Icon(Icons.circle, size: 8, color: AppColors.accent2),
                      const SizedBox(width: 4),
                      Text('Live', style: AppTextStyles.labelMd.copyWith(color: AppColors.accent2)),
                    ]),
                    const SizedBox(height: 8),

                    // ── Empty state ─────────────────────────────────────────
                    if (active.isEmpty)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          border: Border.all(color: AppColors.border),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(children: [
                          Icon(Icons.local_shipping_outlined,
                              size: 24,
                              color: AppColors.muted.withValues(alpha: 0.4)),
                          const SizedBox(width: 12),
                          Expanded(child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_filters.search.isEmpty && _filters.status.isEmpty &&
                                      _filters.payment.isEmpty && _filters.date == null
                                      ? 'No active deliveries'
                                      : 'No active deliveries match these filters',
                                  style: TextStyle(
                                      fontSize: 14,
                                      color: AppColors.muted,
                                      fontWeight: FontWeight.w500)),
                              const SizedBox(height: 2),
                              Text('All caught up for today!',
                                  style: TextStyle(
                                      fontSize: 12, color: AppColors.muted)),
                            ],
                          )),
                        ]),
                      ),
                  ]),
                ),
              ),

              // ── Delivery cards — 5 per page ───────────────────────────────
              if (active.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                  sliver: SliverToBoxAdapter(
                    child: ListenableBuilder(
                      listenable: _activePager,
                      builder: (context, _) => Column(children: [
                        for (final o in _activePager.items)
                          _cachedCard(context, stopOf[o.id] ?? 0, o,
                            sameStop: sameStopAddresses.contains(
                                o.address.trim().toLowerCase())),
                        if (_activePager.pageCount > 1)
                          PageNav(pager: _activePager, label: 'deliveries'),
                      ]),
                    ),
                  ),
                ),

              // ── Finished deliveries — server pages of 5 ───────────────────
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                sliver: SliverToBoxAdapter(child: _historySection()),
              ),

              const SliverPadding(padding: EdgeInsets.only(bottom: 20)),
            ],
          ),
        );
      },
    );
  }

  Widget _batchToolbar(List<OrderModel> visibleOrders) {
    final actions = _batchActions;
    final action = _effectiveBatchAction;
    final selected = _selectedBatchOrders;
    final eligibleSelected = selected.where(_isBatchEligible).length;
    final blocked = _blockedBatchOrders(selected, action);
    final ineligibleSelected = blocked.length;
    final visibleEligible = visibleOrders.where(_isBatchEligible).length;
    final gallons = selected.fold<int>(0, (total, order) => total + order.quantity);
    final refills = selected.where((order) => order.isRefill).length;
    final newGallons = selected
        .where((order) => order.orderCategory == 'New Gallon')
        .length;
    final canReviewDelivery = DeliveryBatchPolicy.canReviewDelivery(
      CurrentUser.role, CurrentUser.staffRole);
    final readyForDelivery = _deliveryReviewStore.reviews.values.where(
      (review) => review.state == DeliveryReviewState.ready).length;
    final reviewedDeliveryCount = _deliveryReviewStore.reviews.length;
    final reviewDialogCount = {
      ...selected.map((order) => order.id).whereType<String>(),
      ..._deliveryReviewStore.reviews.keys,
    }.length;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.accent.withValues(alpha: 0.3)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(Icons.route_outlined, size: 20, color: AppColors.accent),
          Text('Working batch', style: AppTextStyles.labelMd),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: AppColors.surface2,
              border: Border.all(color: AppColors.border),
              borderRadius: BorderRadius.circular(7),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<DeliveryBatchAction>(
                value: action,
                dropdownColor: AppColors.surface,
                style: TextStyle(color: AppColors.text, fontSize: 12),
                items: [
                  for (final action in actions)
                    DropdownMenuItem(
                      value: action,
                      child: Text(action.label),
                    ),
                ],
                onChanged: _batchRunning
                    ? null
                    : (action) {
                        if (action == null) return;
                        setState(() => _batchAction = action);
                      },
              ),
            ),
          ),
          Text(
            '${selected.length} selected · $gallons gallon${gallons == 1 ? '' : 's'} '
            '· $refills refill · $newGallons new',
            style: AppTextStyles.bodySmall,
          ),
          Text(
            '$eligibleSelected eligible for ${action.label.toLowerCase()} '
            '· $ineligibleSelected skipped',
            style: AppTextStyles.micro.copyWith(
              color: ineligibleSelected == 0 ? AppColors.muted : AppColors.warn,
            ),
          ),
          if (blocked.isNotEmpty)
            OutlinedButton.icon(
              onPressed: _batchRunning
                  ? null
                  : () => _showBlockedBatchReasons(action, blocked),
              icon: const Icon(Icons.info_outline, size: 16),
              label: Text('Why blocked ($ineligibleSelected)'),
            ),
          if (action == DeliveryBatchAction.collectVerifiedPickup &&
              selected.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: _pickupVerificationBatchPanel(selected),
            ),
          TextButton(
            onPressed: _batchRunning ||
                    visibleEligible == 0 ||
                    _batchSelection.count >= DeliveryBatchPolicy.maxOrders
                ? null
                : () => setState(() => _batchSelection.selectAll(
                      visibleOrders,
                      action,
                      role: CurrentUser.role,
                      staffRole: CurrentUser.staffRole,
                      eligibilityOverride: _isBatchEligible,
                    )),
            child: Text('Add All Eligible ($visibleEligible)'),
          ),
          TextButton(
            onPressed: _batchRunning ||
                    (_batchSelection.count == 0 && reviewedDeliveryCount == 0)
                ? null
                : () => setState(() {
                    _batchSelection.clear();
                    _deliveryReviewStore.clear();
                    _deliveryReviewOrders.clear();
                  }),
            child: const Text('Clear Batch'),
          ),
          ElevatedButton.icon(
            onPressed: _batchRunning || eligibleSelected == 0
                ? null
                : _confirmAndRunBatch,
            icon: _batchRunning
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.playlist_add_check_rounded, size: 18),
            label: Text(_batchRunning
                ? 'Processing $_batchProcessed/$_batchTotal'
                : action.label),
          ),
          if (canReviewDelivery)
            OutlinedButton.icon(
              key: const Key('open-batch-delivery-review'),
              onPressed: _batchRunning ||
                      (selected.isEmpty && reviewedDeliveryCount == 0)
                  ? null : _openBatchDeliveryReview,
              icon: const Icon(Icons.fact_check_outlined, size: 18),
              label: Text(
                'Review Delivery ($readyForDelivery/$reviewDialogCount)'),
            ),
          Text(
            'Up to ${DeliveryBatchPolicy.maxOrders} orders · selection is temporary '
            'and clears on refresh · '
            'each Ready order is finalized separately by the trusted service',
            style: AppTextStyles.micro.copyWith(color: AppColors.muted),
          ),
        ],
      ),
    );
  }

  Future<void> _openBatchDeliveryReview() async {
    final selected = _selectedBatchOrders;
    if ((selected.isEmpty && _deliveryReviewStore.reviews.isEmpty) ||
        !DeliveryBatchPolicy.canReviewDelivery(
        CurrentUser.role, CurrentUser.staffRole)) {
      return;
    }
    for (final order in selected) {
      final id = order.id;
      if (id == null || id.isEmpty) continue;
      _deliveryReviewOrders[id] = order;
      final review = _deliveryReviewStore.forOrder(id);
      if (review != null) {
        _deliveryReviewStore.save(review.reconcile(
          order: order,
          role: CurrentUser.role,
          staffRole: CurrentUser.staffRole,
        ));
      }
    }
    final dialogOrders = <OrderModel>[
      ...selected,
      for (final entry in _deliveryReviewStore.reviews.entries)
        if (!selected.any((order) => order.id == entry.key) &&
            _deliveryReviewOrders.containsKey(entry.key))
          _deliveryReviewOrders[entry.key]!,
    ];
    _deliveryReviewOpen = true;
    try {
      await showBatchDeliveryReviewDialog(
        context: context,
        orders: dialogOrders,
        reviews: _deliveryReviewStore.reviews,
        role: CurrentUser.role,
        staffRole: CurrentUser.staffRole,
        currentSessionId: () => SessionService.currentId,
        loadOrder: DeliveryFinalizationService.instance.loadOrder,
        submitPrepared: _deliveryFinalization.submitPrepared,
        findDuplicateGcashReference: (reference, excludeOrderId) =>
            FirestoreService.findOrderByGcashRef(
              reference, excludeOrderId: excludeOrderId),
        createRequestId: newDeliveryRequestId,
        onReviewSaved: (review) {
          _deliveryReviewStore.save(review);
          if (mounted) setState(() {});
        },
      );
    } finally {
      _deliveryReviewOpen = false;
    }
    if (mounted) setState(() {});
  }

  Widget _pickupVerificationBatchPanel(List<OrderModel> selected) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: AppColors.surface2,
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Pickup verification', style: AppTextStyles.labelMd),
      const SizedBox(height: 3),
      Text('Verify every physical gallon per order. There is no bulk manual verification.',
          style: AppTextStyles.micro.copyWith(color: AppColors.muted)),
      const SizedBox(height: 8),
      for (final order in selected) _pickupVerificationBatchRow(order),
    ]),
  );

  Widget _pickupVerificationBatchRow(OrderModel order) {
    final basicReason = DeliveryBatchPolicy.ineligibilityReason(
      order,
      DeliveryBatchAction.collectVerifiedPickup,
      role: CurrentUser.role,
      staffRole: CurrentUser.staffRole,
      requirePickupEvidence: false,
    );
    final evidence = DeliveryBatchPolicy.pickupVerificationSummary(
      order, _pickupEvidence(order.id));
    final blocked = basicReason != null;
    final label = blocked ? 'Blocked' : switch (evidence.kind) {
      DeliveryPickupVerificationKind.verified => 'Verified',
      DeliveryPickupVerificationKind.incomplete => 'Incomplete',
      DeliveryPickupVerificationKind.invalid => 'Invalid',
    };
    final message = blocked ? basicReason : evidence.message ?? 'Ready to finalize';
    final color = switch (label) {
      'Verified' => AppColors.accent2,
      'Incomplete' => AppColors.warn,
      _ => AppColors.danger,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${order.displayId} · $label',
              style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700)),
          Text(message,
              style: AppTextStyles.micro.copyWith(color: AppColors.text2)),
        ])),
        if (!blocked && evidence.kind != DeliveryPickupVerificationKind.verified)
          TextButton.icon(
            key: Key('batch-verify-${order.id}'),
            onPressed: _batchRunning ? null : () => showPickupVerificationDialog(
              context: context,
              orderId: order.id!,
              allowFinalize: false,
            ),
            icon: const Icon(Icons.fact_check_outlined, size: 16),
            label: const Text('Open Verify Pickup'),
          ),
      ]),
    );
  }

  Future<void> _showBlockedBatchReasons(
      DeliveryBatchAction action, Map<OrderModel, String> blocked) =>
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          constraints: const BoxConstraints(maxWidth: 500),
          title: Text(
            'Blocked for ${action.label.toLowerCase()}',
            style: TextStyle(color: AppColors.text, fontSize: 17),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final entry in blocked.entries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      '${entry.key.displayId}: ${entry.value}',
                      style: TextStyle(color: AppColors.text2, fontSize: 13),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Done'),
            ),
          ],
        ),
      );

  Future<void> _confirmAndRunBatch({
    DeliveryBatchAction? retryAction,
    Set<String>? retryIds,
  }) async {
    if (_batchRunning || _batchExecutor.running) return;
    final action = retryAction ?? _effectiveBatchAction;
    final selected = retryIds == null
        ? _selectedBatchOrders
        : [for (final id in retryIds)
            if (_activeOrders.containsKey(id)) _activeOrders[id]!];
    if (selected.isEmpty) return;
    final eligible = selected
        .where((order) => _batchIneligibilityReason(order, action) == null)
        .toList(growable: false);
    final skipped = <OrderModel, String>{};
    for (final order in selected) {
      final reason = _batchIneligibilityReason(order, action);
      if (reason != null) skipped[order] = reason;
    }
    if (eligible.isEmpty && retryIds == null) return;
    final confirmed = retryIds != null ? true : await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        constraints: const BoxConstraints(maxWidth: 460),
        title: Text(
          '${action.label} (${eligible.length})?',
          style: TextStyle(color: AppColors.text, fontSize: 17),
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(action.confirmation,
                  style: TextStyle(color: AppColors.text2, fontSize: 13)),
              const SizedBox(height: 12),
              Text('Will process (${eligible.length})',
                  style: TextStyle(color: AppColors.accent2,
                      fontWeight: FontWeight.w700)),
              Text(eligible.map((order) => order.displayId).join(', '),
                  style: TextStyle(color: AppColors.text2, fontSize: 13)),
              if (skipped.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('Will skip (${skipped.length})',
                    style: TextStyle(color: AppColors.warn,
                        fontWeight: FontWeight.w700)),
                for (final entry in skipped.entries)
                  Text('${entry.key.displayId}: ${entry.value}',
                      style: TextStyle(color: AppColors.text2, fontSize: 12)),
              ],
            ],
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action.label),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    // The confirmation dialog is asynchronous. Re-resolve each selected ID so
    // eligibility/counts reflect any realtime status or verification changes
    // that arrived while it was open. Keep the prior model only when an order
    // disappeared so the executor can report it instead of silently dropping it.
    final executionOrders = [
      for (final order in selected) _activeOrders[order.id] ?? order,
    ];
    final executionEligible = executionOrders.where(
      (order) => _batchIneligibilityReason(order, action) == null,
    );

    setState(() {
      _batchRunning = true;
      _batchProcessed = 0;
      _batchTotal = executionEligible.length;
    });
    final result = await _batchExecutor.run(
      action: action,
      orders: executionOrders,
      role: CurrentUser.role,
      staffRole: CurrentUser.staffRole,
      eligibilityOverride: _batchIneligibilityReason,
      transition: (order, targetStatus) async {
        if (!mounted) throw StateError('Delivery screen closed');
        setState(() {
          _busyStatus.add(order.id!);
          _optimistic[order.id!] = targetStatus;
        });
        try {
          if (action == DeliveryBatchAction.collectVerifiedPickup) {
            final attemptId = _pickupStates[order.id]?.attemptId;
            if (attemptId == null || attemptId.isEmpty) {
              throw StateError('Pickup verification is no longer current');
            }
            final requestId = _pickupFinalizeRequestIds.forOrder(order.id!);
            await PickupVerificationService.instance.finalize(
              orderId: order.id!,
              attemptId: attemptId,
              requestId: requestId,
            );
          } else {
            await FirestoreService.updateOrderStatusTx(
              order.id!,
              targetStatus,
              expectedStatus: action.sourceStatus,
              byUid: _currentUid ?? '',
              byName: _currentUserName ?? 'Staff',
            );
          }
        } catch (_) {
          _optimistic.remove(order.id);
          rethrow;
        } finally {
          if (mounted) setState(() => _busyStatus.remove(order.id!));
        }
      },
      onProgress: (processed, total) {
        if (mounted) {
          setState(() {
            _batchProcessed = processed;
            _batchTotal = total;
          });
        }
      },
    );
    if (!mounted) return;
    setState(() => _batchRunning = false);
    if (result != null) {
      final retry = await _showBatchResult(result, executionOrders);
      if (retry && mounted) {
        await _confirmAndRunBatch(
          retryAction: action,
          retryIds: result.failures.keys.toSet(),
        );
      }
    }
  }

  Future<bool> _showBatchResult(
    DeliveryBatchResult result,
    List<OrderModel> selected,
  ) async {
    final displayIds = {
      for (final order in selected) order.id!: order.displayId,
    };
    Widget group(String title, Iterable<String> lines, Color color) {
      final items = lines.toList(growable: false);
      if (items.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: TextStyle(color: color, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            for (final item in items)
              Text('• $item', style: TextStyle(color: AppColors.text2)),
          ],
        ),
      );
    }

    return await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        constraints: const BoxConstraints(maxWidth: 500),
        title: Text(
          result.fullySuccessful ? 'Batch completed' : 'Batch completed with issues',
          style: TextStyle(color: AppColors.text, fontSize: 17),
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${result.successes.length} succeeded · '
                '${result.failures.length} failed · '
                '${result.skipped.length} skipped',
                style: AppTextStyles.bodySmall,
              ),
              const SizedBox(height: 12),
              group(
                'Succeeded',
                result.successes.map((id) => displayIds[id] ?? id),
                AppColors.accent2,
              ),
              group(
                'Failed',
                result.failures.entries.map((entry) =>
                    '${displayIds[entry.key] ?? entry.key}: ${friendlyError(entry.value)}'),
                AppColors.danger,
              ),
              group(
                'Skipped',
                result.skipped.entries.map((entry) =>
                    '${displayIds[entry.key] ?? entry.key}: ${entry.value}'),
                AppColors.warn,
              ),
            ],
          ),
        ),
        actions: [
          if (result.failures.isNotEmpty)
            OutlinedButton.icon(
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(Icons.refresh, size: 16),
              label: Text('Retry Failed (${result.failures.length})'),
            ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Done'),
          ),
        ],
      ),
    ) ?? false;
  }

  Widget _historySection() {
    Widget box(String t) => Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
      decoration: BoxDecoration(color: AppColors.surface,
          border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(12)),
      child: Text(t, textAlign: TextAlign.center,
          style: AppTextStyles.bodySmall.copyWith(color: AppColors.muted)),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Delivered & cancelled', style: AppTextStyles.cardTitle.copyWith(fontSize: 15)),
      const SizedBox(height: 8),
      if (_historyEmpty)
        box('These filters only match deliveries in progress.')
      else
        ListenableBuilder(listenable: _history, builder: (context, _) {
          if (_history.loading && _history.items.isEmpty) {
            return const PageSkeleton(rows: 3, rowHeight: 72);
          }
          if (_history.error != null) return box(friendlyError(_history.error!));
          if (_history.items.isEmpty) return box('No finished deliveries match these filters.');
          return Column(children: [
            for (final o in _history.items) _historyRow(o),
            PageNav(pager: _history, label: 'finished deliveries'),
          ]);
        }),
    ]);
  }

  Widget _historyRow(OrderModel o) {
    final paid = o.paymentStatus == 'Paid';
    final cancelled = o.status == 'Cancelled';
    final c = cancelled ? AppColors.danger : AppColors.accent2;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(color: AppColors.surface,
          border: Border.all(color: c.withValues(alpha: 0.3)),
          borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text(o.displayId, style: TextStyle(fontSize: 13, color: AppColors.accent,
              fontWeight: FontWeight.w700)),
          const SizedBox(width: 10),
          Expanded(child: Text(o.customerName, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text))),
          Text(o.status, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c)),
          const SizedBox(width: 12),
          Text(pesoFmt(o.amount), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700,
              color: AppColors.text, fontFeatures: const [FontFeature('tnum')])),
        ]),
        const SizedBox(height: 6),
        Text('${o.categoryLabel} ×${o.quantity} · '
            '${paid ? 'Paid' : paymentLabel(o)} (${o.paymentMethod}) · '
            '${o.createdAt != null ? fmtDateTime(o.createdAt) : '—'}'
            '${o.address.isNotEmpty ? ' · ${o.address}' : ''}',
            style: AppTextStyles.bodySmall.copyWith(color: AppColors.muted),
            maxLines: 2, overflow: TextOverflow.ellipsis),
      ]),
    );
  }

  // Rebuild a card only when its order, busy flags, optimistic status or
  // customer fields changed — a tap or an update on one order leaves every
  // other card's widget (and element subtree) untouched.
  Widget _cachedCard(BuildContext context, int stopNum, OrderModel o,
      {bool sameStop = false}) {
    final id = o.id!;
    final sig = Object.hash(
      identityHashCode(o), stopNum, sameStop,
      _busyStatus.contains(id), _busyMarkPaid.contains(id), _busySmsSend.contains(id),
      _optimistic[id], identityHashCode(_customerMap[o.customerId]),
      _smsEnabled, _currentUid, NewOrderService.instance.isNew(o),
      _batchAction, _batchSelection.contains(id), _batchRunning,
      DateTime.now().minute ~/ 5, // relative times ("5m ago")
    );
    final hit = _cardCache[id];
    if (hit != null && hit.$1 == sig) return hit.$2;
    final w = Padding(
      key: ValueKey('delivery-$id'),
      padding: const EdgeInsets.only(bottom: 12),
      child: RepaintBoundary(
          child: _deliveryCard(context, stopNum, o, sameStop: sameStop)),
    );
    _cardCache[id] = (sig, w);
    return w;
  }

  List<String> _compactWarnings(OrderModel o) {
    final customer = _customerMap[o.customerId];
    final warnings = <String>[];
    if (customer?['blocked'] as bool? ?? false) {
      warnings.add('Account blocked');
    } else if (!(customer?['verified'] as bool? ?? false)) {
      warnings.add('Unverified customer');
    }
    if (o.gallonConflict) warnings.add('Gallon conflict');
    if (o.overpaid) {
      warnings.add('Overpayment attention');
    } else if (o.paymentStatus != 'Paid') {
      warnings.add('Payment attention');
    }
    final unpaidCount = (customer?['unpaidCount'] as num?)?.toInt() ?? 0;
    if (unpaidCount > 0) warnings.add('Other balance');
    return warnings;
  }

  Widget _deliveryCard(BuildContext context, int stopNum, OrderModel o,
      {bool sameStop = false}) {
    final selected = _batchSelection.contains(o.id!);
    final canJoin = _canJoinBatch(o);
    return CompactDeliverySummary(
      order: o,
      stopNumber: stopNum,
      selected: selected,
      selectionEnabled: !_batchRunning && (canJoin || selected),
      blockedReason:
          selected ? _batchIneligibilityReason(o, _effectiveBatchAction) : null,
      warnings: _compactWarnings(o),
      sameStop: sameStop,
      onSelectionChanged: (value) {
        final changed = _batchSelection.toggle(o.id!, value ?? false);
        if (changed) {
          if (value != true) {
            _deliveryReviewStore.remove(o.id!);
            _deliveryReviewOrders.remove(o.id!);
          }
          setState(() {});
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('A working batch can contain up to 10 orders.'),
            ),
          );
        }
      },
      onViewDetails: () =>
          _showDeliveryDetails(context, stopNum, o, sameStop: sameStop),
    );
  }

  Future<void> _showDeliveryDetails(
    BuildContext context,
    int stopNum,
    OrderModel order, {
    required bool sameStop,
  }) async {
    final id = order.id;
    if (id == null || id.isEmpty) return;
    final notifier = ValueNotifier<OrderModel?>(_activeOrders[id] ?? order);
    _openOrderUpdates[id]?.dispose();
    _openOrderUpdates[id] = notifier;
    final signedInUid = AuthService.currentUser?.uid;
    StreamSubscription<User?>? authSub;
    BuildContext? dialogContext;
    var open = true;
    if (signedInUid != null) {
      authSub = AuthService.authStateChanges.listen((user) {
        if (user?.uid == signedInUid || !open) return;
        _deliveryFinalization.clear();
        final ctx = dialogContext;
        if (ctx != null && ctx.mounted) {
          Navigator.of(ctx, rootNavigator: true).popUntil((route) => route.isFirst);
        }
      });
    }
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        dialogContext = ctx;
        return StatefulBuilder(
          builder: (ctx, refreshDetails) => ValueListenableBuilder<OrderModel?>(
            valueListenable: notifier,
            builder: (ctx, current, _) => DeliveryDetailsDialogFrame(
              title: current == null
                  ? 'Delivery unavailable'
                  : '${current.displayId} - ${current.customerName}',
              onClose: () => Navigator.of(ctx).pop(),
              child: current == null
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 40),
                      child: Center(
                        child: Text(
                          'This order is no longer available in the delivery queue.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: AppColors.muted),
                        ),
                      ),
                    )
                  : _deliveryDetails(
                      ctx,
                      stopNum,
                      current,
                      sameStop: sameStop,
                      refreshDetails: () => refreshDetails(() {}),
                    ),
            ),
          ),
        );
      },
    );
    open = false;
    await authSub?.cancel();
    if (identical(_openOrderUpdates[id], notifier)) {
      _openOrderUpdates.remove(id);
    }
    notifier.dispose();
  }

  // ── Delivery card — simplified, big-button design for staff ───────────────

  Widget _deliveryDetails(BuildContext context, int stopNum, OrderModel o,
      {bool sameStop = false, VoidCallback? refreshDetails}) {
    final isNew       = NewOrderService.instance.isNew(o);
    final isPhone     = MediaQuery.sizeOf(context).width < 600;
    final isRefill    = o.isRefill;
    final isInTransit = o.status == 'In Transit';
    final isPaid      = o.paymentStatus == 'Paid';
    final statusColor = switch (o.status) {
      'In Transit'            => AppColors.accent,
      'On the Way to Pick Up' => AppColors.accent,
      'Gallons Collected'     => AppColors.accent,
      'Refilling'             => AppColors.accent,
      _                       => AppColors.warn,
    };
    final cData          = _customerMap[o.customerId];
    final isBlocked      = cData?['blocked']  as bool? ?? false;
    final isVerified     = cData?['verified'] as bool? ?? false;
    final unpaidCount    = (cData?['unpaidCount']   as num?)?.toInt()    ?? 0;
    final unpaidBalance  = (cData?['unpaidBalance'] as num?)?.toDouble() ?? 0.0;
    final hasOtherUnpaid = unpaidCount > 0;
    final canVerifyCustomer = StaffRole.canVerifyCustomer(
      CurrentUser.role,
      CurrentUser.staffRole,
    );
    void updateUi(VoidCallback change) {
      if (!mounted) return;
      setState(change);
      refreshDetails?.call();
    }
    return Container(
      decoration: BoxDecoration(
        color: isNew ? AppColors.accent.withValues(alpha: 0.03) : AppColors.surface,
        border: isNew
            ? Border(
                left:   BorderSide(color: AppColors.accent, width: 3),
                right:  BorderSide(color: statusColor.withValues(alpha: 0.35), width: 1.5),
                top:    BorderSide(color: statusColor.withValues(alpha: 0.35), width: 1.5),
                bottom: BorderSide(color: statusColor.withValues(alpha: 0.35), width: 1.5),
              )
            : Border.all(color: statusColor.withValues(alpha: 0.35), width: 1.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

        // ── Card header ──────────────────────────────────────────────
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: statusColor.withValues(alpha: 0.07),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(11)),
          ),
          child: Row(children: [
            // Stop number badge
            Container(
              width: 30, height: 30,
              decoration: BoxDecoration(
                color: statusColor.withValues(alpha: 0.15),
                shape: BoxShape.circle,
                border: Border.all(color: statusColor.withValues(alpha: 0.5)),
              ),
              child: Center(
                child: Text('$stopNum',
                    style: TextStyle(fontSize: 13, color: statusColor,
                        fontWeight: FontWeight.w800)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(o.customerName,
                  style: TextStyle(fontSize: 15, color: AppColors.text,
                      fontWeight: FontWeight.bold)),
              if (!isPhone)
                Text(CustomerModel.subLine(
                        o.customerId,
                        (_customerMap[o.customerId]?['contact'] as String?) ?? o.customerContact),
                    style: AppTextStyles.labelMd.copyWith(
                        color: AppColors.text2)),
              if (o.householdId.isNotEmpty) ...[
                const SizedBox(height: 2),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.accent.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: AppColors.accent.withValues(alpha: 0.3)),
                  ),
                  child: Text('👥 Household',
                      style: TextStyle(fontSize: 10, color: AppColors.accent,
                          fontWeight: FontWeight.w600)),
                ),
              ],
              if (sameStop) ...[
                const SizedBox(height: 2),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.warn.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: AppColors.warn.withValues(alpha: 0.3)),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.share_location_outlined, size: 10, color: AppColors.warn),
                    const SizedBox(width: 3),
                    Text('Same stop',
                        style: TextStyle(fontSize: 10, color: AppColors.warn,
                            fontWeight: FontWeight.w600)),
                  ]),
                ),
              ],
              Text('Placed ${_relTime(o.createdAt)}',
                  style: TextStyle(
                      fontSize: 11,
                      color: statusColor.withValues(alpha: 0.8))),
            ])),
            // Status pill + stage chip + NEW badge + ⋮ menu
            Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
              if (isNew) ...[
                _newPill(),
                const SizedBox(height: 4),
              ],
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: statusColor.withValues(alpha: 0.4)),
                ),
                child: Text(_optimistic[o.id] ?? o.status,
                    style: TextStyle(fontSize: 11, color: statusColor,
                        fontWeight: FontWeight.w700)),
              ),
              if (OrderFlow.stageChip(o) != null) ...[
                const SizedBox(height: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.surface2,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Text(OrderFlow.stageChip(o)!,
                      style: TextStyle(fontSize: 10, color: AppColors.muted,
                          fontWeight: FontWeight.w600)),
                ),
              ],
            ]),
            // "Handled by Ana" chip — shown when another staff acted last
            if (o.handledByName.isNotEmpty && o.handledBy != _currentUid)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.surface2,
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.person_outline, size: 11, color: AppColors.muted),
                    const SizedBox(width: 3),
                    Text(o.handledByName,
                        style: TextStyle(fontSize: 10, color: AppColors.muted,
                            fontWeight: FontWeight.w600)),
                  ]),
                ),
              ),
            if (OrderFlow.prevStatus(o) != null &&
                OrderFlow.prevStatus(o) != 'Gallons Collected' &&
                Can.setStatus(OrderFlow.prevStatus(o)!))
              PopupMenuButton<String>(
                icon: Icon(Icons.more_vert, size: 18, color: AppColors.muted),
                padding: EdgeInsets.zero,
                onSelected: (_) => _confirmBackStep(context, o),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'back',
                    child: Row(children: [
                      Icon(Icons.undo, size: 16, color: AppColors.warn),
                      const SizedBox(width: 8),
                      Flexible(child: Text(
                          'Step back to "${OrderFlow.prevStatus(o)}"',
                          style: TextStyle(fontSize: 13, color: AppColors.text))),
                    ]),
                  ),
                ],
              ),
          ]),
        ),

        // ── Delivery info ────────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // Address
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.location_on_outlined, size: 16, color: AppColors.muted),
              const SizedBox(width: 6),
              Expanded(child: Text(o.address,
                  style: TextStyle(fontSize: 13, color: AppColors.text,
                      fontWeight: FontWeight.w500),
                  maxLines: 2, overflow: TextOverflow.ellipsis)),
            ]),
            if (o.landmark.isNotEmpty) ...[
              const SizedBox(height: 6),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.place_outlined, size: 16, color: AppColors.muted),
                const SizedBox(width: 6),
                Expanded(child: Text(o.landmark,
                    style: TextStyle(fontSize: 12, color: AppColors.text2))),
              ]),
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: o.address));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Address copied.')),
                  );
                },
                icon: const Icon(Icons.copy_outlined, size: 16),
                label: const Text('Copy Address'),
              ),
            ),
            OrderNoteLine(order: o),
            if (Can.takePayment)
              GcashOrderActions(key: ValueKey('gcash-${o.id}'), order: o),
            const SizedBox(height: 8),
            // Order details row
            Wrap(spacing: 8, runSpacing: 6, children: [
              _infoPill(o.isReward ? Icons.card_giftcard_rounded : Icons.water_drop_outlined,
                  o.isReward
                      ? o.categoryLabel
                      : '${o.quantity} Gallon${o.quantity > 1 ? 's' : ''}',
                  o.isReward ? AppColors.warn : AppColors.accent),
              if (o.gallonCodes.isNotEmpty) ...[
                for (final c in o.gallonCodes)
                  _infoPill(Icons.water_drop_outlined, c, AppColors.text2),
              ],
              _infoPill(Icons.payments_outlined,
                  '₱${o.amount.toStringAsFixed(0)}',
                  AppColors.accent2),
              _infoPill(
                  isPaid ? Icons.check_circle_outline : Icons.pending_outlined,
                  isPaid ? 'Paid' : '${paymentLabel(o)} (${o.paymentMethod})',
                  isPaid ? AppColors.accent2 : AppColors.warn),
              if (_smsEnabled)
                _infoPill(
                  o.smsTotal > 0 ? Icons.check_circle_outline : Icons.sms_outlined,
                  o.smsTotal > 0 ? 'SMS ✓' : 'SMS not sent',
                  o.smsTotal > 0 ? AppColors.accent2 : AppColors.muted,
                ),
            ]),
          ]),
        ),

        // ── Customer verification status ─────────────────────────────
        if (isBlocked) ...[
          _verifyBanner(
            color: AppColors.danger,
            icon: Icons.block_rounded,
            text: 'Account flagged as fake by staff.',
          ),
          if (canVerifyCustomer) Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: _smallBtn(
              label: 'Unblock Account',
              icon: Icons.lock_open_outlined,
              color: AppColors.warn,
              onTap: () => _confirmUnblock(context, o),
            ),
          ),
          const SizedBox(height: 4),
        ] else if (!isVerified) ...[
          _verifyBanner(
            color: AppColors.warn,
            icon: Icons.new_releases_outlined,
            text: 'Unverified customer — check ID and verify at the door.',
          ),
          if (canVerifyCustomer) Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Row(children: [
              Expanded(child: _smallBtn(
                label: 'Verify Customer',
                icon: Icons.verified_user_outlined,
                color: AppColors.accent2,
                onTap: () => _confirmVerify(context, o),
              )),
              const SizedBox(width: 8),
              Expanded(child: _smallBtn(
                label: 'Flag as Fake',
                icon: Icons.flag_outlined,
                color: AppColors.danger,
                onTap: () => _confirmFlagFake(context, o),
              )),
            ]),
          ),
          const SizedBox(height: 4),
        ],

        // ── Also-unpaid amber banner ─────────────────────────────────
        if (hasOtherUnpaid) ...[
          Container(
            margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.warn.withValues(alpha: 0.08),
              border: Border.all(color: AppColors.warn.withValues(alpha: 0.35)),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(children: [
              Icon(Icons.receipt_long_outlined, size: 14, color: AppColors.warn),
              const SizedBox(width: 6),
              Expanded(child: Text(
                'Also unpaid: $unpaidCount ${unpaidCount == 1 ? 'order' : 'orders'} · ${pesoFmt(unpaidBalance)}',
                style: TextStyle(fontSize: 11, color: AppColors.warn,
                    fontWeight: FontWeight.w600),
              )),
              if (Can.takePayment) GestureDetector(
                onTap: () async {
                  List<QueryDocumentSnapshot> docs;
                  try {
                    docs = await FirestoreService.fetchCustomerDebtOrders(
                      o.customerId,
                      householdId: o.householdId,
                    );
                  } catch (e) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: Text(friendlyError(e)),
                        backgroundColor: AppColors.danger,
                      ));
                    }
                    return;
                  }
                  if (!context.mounted) return;
                  final unpaidOrders = eligibleCollectionOrders(
                    docs.map((d) => OrderModel.fromMap(
                      d.id,
                      d.data() as Map<String, dynamic>,
                    )),
                    authorized: Can.takePayment,
                  );
                  if (unpaidOrders.isEmpty) return;
                  await showCollectPaymentDialog(
                    context: context,
                    customerName: o.customerName,
                    orders: unpaidOrders,
                  );
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.warn,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text('Collect',
                      style: TextStyle(fontSize: 11, color: Colors.white,
                          fontWeight: FontWeight.w700)),
                ),
              ),
            ]),
          ),
        ],

        // ── Action buttons ───────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(children: [
            // Primary action — driven by OrderFlow
            Builder(builder: (_) {
              final nextSt  = OrderFlow.nextStatus(o);
              if (nextSt == null || !Can.setStatus(nextSt)) return const SizedBox.shrink();
              final isBusy  = _busyStatus.contains(o.id);
              final othersHandled = o.handledBy.isNotEmpty && o.handledBy != _currentUid;

              Future<void> runStatusTx(Future<void> Function() action) async {
                if (isBusy) return;
                final messenger = ScaffoldMessenger.of(context);
                // Optimistic: the card shows the next status right away.
                updateUi(() {
                  _busyStatus.add(o.id!);
                  _optimistic[o.id!] = nextSt;
                });
                try {
                  await action();
                } on StaleOrderException catch (e) {
                  _optimistic.remove(o.id);
                  if (mounted) {
                    messenger.showSnackBar(SnackBar(
                      content: Text(friendlyError(e)),
                      backgroundColor: AppColors.warn,
                    ));
                  }
                } catch (e) {
                  _optimistic.remove(o.id);
                  if (mounted) {
                    messenger.showSnackBar(SnackBar(
                      content: Text(friendlyError(e)),
                      backgroundColor: AppColors.danger,
                    ));
                  }
                } finally {
                  updateUi(() => _busyStatus.remove(o.id!));
                }
              }

              void launchAction({
                required String title,
                required String message,
                required String confirmLabel,
                required Color confirmColor,
                required Future<void> Function() onConfirm,
              }) {
                if (othersHandled) {
                  // Pre-confirm: another staff member last acted on this order.
                  _confirmAction(
                    context, o,
                    title: '${o.handledByName} is handling this order. Continue anyway?',
                    message: message,
                    confirmLabel: confirmLabel,
                    confirmColor: confirmColor,
                    onConfirm: () => runStatusTx(onConfirm),
                  );
                } else {
                  _confirmAction(
                    context, o,
                    title: title,
                    message: message,
                    confirmLabel: confirmLabel,
                    confirmColor: confirmColor,
                    onConfirm: () => runStatusTx(onConfirm),
                  );
                }
              }

              if (nextSt == 'Delivered') {
                return _bigBtn(
                  label: 'Mark as Delivered',
                  icon: Icons.check_circle_rounded,
                  color: AppColors.accent2,
                  busy: isBusy,
                  onTap: isPaid
                      ? () => launchAction(
                            title: 'Order Delivered?',
                            message: isRefill
                                ? 'Confirm delivery of refilled gallons to ${o.customerName}?'
                                : 'Confirm delivery to ${o.customerName}?\nGallon(s) will be registered automatically.',
                            confirmLabel: 'Delivered',
                            confirmColor: AppColors.accent2,
                            onConfirm: () async {
                              await _finalizeDelivery(
                                o,
                                DeliveryPaymentDecision.alreadyPaid,
                              );
                            },
                          )
                      : () => _confirmDeliveryWithPayment(context, o),
                );
              }
              final (label, icon, color) = switch (nextSt) {
                'Confirmed'             => ('Confirm Order',           Icons.thumb_up_outlined,       AppColors.accent),
                'On the Way to Pick Up' => ('Head Out for Pickup',      Icons.directions_outlined,    AppColors.warn),
                'Gallons Collected'     => ('Mark Gallons Collected',   Icons.inventory_2_outlined,   AppColors.accent),
                'Refilling'             => (isRefill ? 'Start Refilling' : 'Start Preparing',
                                           Icons.water_drop_outlined, AppColors.accent),
                'In Transit'            => ('Out for Delivery',
                                           Icons.local_shipping_rounded, AppColors.accent),
                _                       => ('Advance', Icons.arrow_forward, AppColors.accent),
              };
              if (nextSt == 'Gallons Collected') {
                return _bigBtn(
                  label: label,
                  icon: icon,
                  color: color,
                  busy: isBusy,
                  onTap: () async {
                    if (isBusy) return;
                    await showPickupVerificationDialog(
                      context: context,
                      orderId: o.id!,
                    );
                  },
                );
              }
              return _bigBtn(
                label: label,
                icon: icon,
                color: color,
                busy: isBusy,
                onTap: () => launchAction(
                  title: '$label?',
                  message: 'Advance ${o.displayId} to "$nextSt" for ${o.customerName}?',
                  confirmLabel: label,
                  confirmColor: color,
                  onConfirm: () async {
                    await FirestoreService.updateOrderStatusTx(
                        o.id!, nextSt,
                        expectedStatus: o.status,
                        byUid: _currentUid ?? '',
                        byName: _currentUserName ?? 'Staff');
                  },
                ),
              );
            }),

            // Secondary row — Mark Paid / GCash QR + Receipt
            const SizedBox(height: 8),
            Row(children: [
              if (!isPaid && o.paymentMethod != 'GCash' && Can.takePayment) ...[
                Expanded(child: _smallBtn(
                  label: 'Mark Paid',
                  icon: Icons.payments_outlined,
                  color: AppColors.warn,
                  busy: _busyMarkPaid.contains(o.id),
                  onTap: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    final ok = await confirmPaymentToggle(context, o, 'Paid');
                    if (ok != true || !mounted) return;
                    updateUi(() => _busyMarkPaid.add(o.id!));
                    try {
                      await FirestoreService.updateOrderPayment(o.id!, 'Paid',
                          byUid: _currentUid ?? '', byName: _currentUserName ?? '');
                    } catch (e) {
                      messenger.showSnackBar(SnackBar(
                        content: Text(friendlyError(e)),
                        backgroundColor: AppColors.danger,
                      ));
                    } finally {
                      updateUi(() => _busyMarkPaid.remove(o.id!));
                    }
                  },
                )),
                const SizedBox(width: 8),
              ],
              // Show GCash QR for any unpaid order — customer may switch at door
              if (!isPaid && Can.takePayment)
                Expanded(child: _smallBtn(
                  label: 'Show GCash QR',
                  icon: Icons.qr_code_outlined,
                  color: AppColors.accent,
                  onTap: () => showGcashQrDialog(context, amount: o.amount),
                )),
              if (!isPaid && Can.takePayment) const SizedBox(width: 8),
              if (isInTransit || o.status == 'Delivered')
                Expanded(child: _smallBtn(
                  label: 'Print Receipt',
                  icon: Icons.receipt_outlined,
                  color: AppColors.muted,
                  onTap: () => showDialog(
                    context: context,
                    builder: (_) => ReceiptDialog(order: o),
                  ),
                )),
            ]),
            // Verify GCash for any unpaid order — customer may switch to GCash at door
            if (!isPaid && !o.overpaid && Can.takePayment) ...[
              const SizedBox(height: 8),
              _smallBtn(
                label: 'Verify GCash',
                icon: Icons.verified_outlined,
                color: AppColors.accent,
                busy: _busyMarkPaid.contains(o.id),
                onTap: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  final ref = await confirmGcashPayment(context, o);
                  if (ref == null || !mounted) return;
                  updateUi(() => _busyMarkPaid.add(o.id!));
                  try {
                    await FirestoreService.updateOrderPayment(o.id!, 'Paid',
                        byUid: _currentUid ?? '',
                        byName: _currentUserName ?? '',
                        gcashRefNumber: ref,
                        paymentMethod: 'GCash');
                  } catch (e) {
                    messenger.showSnackBar(SnackBar(
                      content: Text(friendlyError(e)),
                      backgroundColor: AppColors.danger,
                    ));
                  } finally {
                    updateUi(() => _busyMarkPaid.remove(o.id!));
                  }
                },
              ),
            ],

            // SMS send button — shown when SMS is enabled and status has a template
            if (_smsEnabled && smsEligibleStatus(o.status)) ...[
              const SizedBox(height: 8),
              _smallBtn(
                label: _busySmsSend.contains(o.id) ? 'Sending…' : 'Send Update SMS',
                icon: Icons.sms_outlined,
                color: AppColors.accent,
                busy: _busySmsSend.contains(o.id),
                onTap: () => _handleSmsSend(
                  context,
                  o,
                  refreshDetails: refreshDetails,
                ),
              ),
            ],
          ]),
        ),
      ]),
    );
  }

  Future<void> _handleSmsSend(
    BuildContext context,
    OrderModel o, {
    VoidCallback? refreshDetails,
  }) async {
    if (o.id == null || _busySmsSend.contains(o.id)) return;
    final preview   = buildSmsPreview(o, _smsConfig);
    if (preview == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final firstName = o.customerName.split(' ').first;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: AppColors.border),
        ),
        constraints: const BoxConstraints(maxWidth: 420),
        title: Text('Send SMS to $firstName?',
            style: TextStyle(
                fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Message that will be sent:',
                style: TextStyle(fontSize: 12, color: AppColors.muted)),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.border),
              ),
              child: Text(preview,
                  style: TextStyle(
                      fontSize: 12, color: AppColors.text, height: 1.5)),
            ),
            const SizedBox(height: 8),
            Text('Max 2 SMS per order. Respects daily phone limit.',
                style: TextStyle(fontSize: 11, color: AppColors.muted)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel',
                style: TextStyle(color: AppColors.muted, fontSize: 12)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.accent,
                foregroundColor: AppColors.onAccent),
            child: const Text('Send',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || o.id == null) return;

    setState(() => _busySmsSend.add(o.id!));
    refreshDetails?.call();
    try {
      final result = await FirestoreService.notifyCustomerSms(o.id!);
      if (!mounted) return;
      final sent   = result['smsSent'] as bool? ?? false;
      final reason = result['reason']  as String?;
      if (sent) {
        messenger.showSnackBar(const SnackBar(content: Text('SMS sent successfully.')));
      } else {
        messenger.showSnackBar(SnackBar(
          content: Text(smsBlockReason(reason)),
          backgroundColor: AppColors.warn,
        ));
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text('SMS failed: ${friendlyError(e)}')));
      }
    } finally {
      if (mounted) {
        setState(() => _busySmsSend.remove(o.id!));
        refreshDetails?.call();
      }
    }
  }

  // ── Payment-gate dialog for delivering an unpaid order ────────────────────

  void _confirmDeliveryWithPayment(BuildContext context, OrderModel o) {
    final cData         = _customerMap[o.customerId];
    final unpaidCount   = (cData?['unpaidCount']   as num?)?.toInt()    ?? 0;
    final unpaidBalance = (cData?['unpaidBalance'] as num?)?.toDouble() ?? 0.0;
    showDeliveryPaymentDialog(
      context: context,
      customerName: o.customerName,
      amount: o.amount,
      paidStatus: 'Delivered',
      paymentMethod: o.paymentMethod,
      orderId: o.id ?? '',
      customerUnpaidCount:   unpaidCount,
      customerUnpaidBalance: unpaidBalance,
      onPayLater: () async {
        await _finalizeDelivery(
          o,
          DeliveryPaymentDecision.keepPending,
        );
      },
      onPaid: () async {
        await _finalizeDelivery(
          o,
          DeliveryPaymentDecision.collectRemaining,
          paymentMethod: o.paymentMethod == 'COD' ? 'Cash' : o.paymentMethod,
        );
      },
      onPaidWithRef: (ref) async {
        await _finalizeDelivery(
          o,
          DeliveryPaymentDecision.collectRemaining,
          paymentMethod: 'GCash',
          gcashRef: ref,
        );
      },
      onPaidWithDuplicateRef: (ref) async {
        await _finalizeDelivery(
          o,
          DeliveryPaymentDecision.collectRemaining,
          paymentMethod: 'GCash',
          gcashRef: ref,
          duplicateGcashAcknowledged: true,
        );
      },
      onPending: () async {
        await _finalizeDelivery(
          o,
          DeliveryPaymentDecision.keepPending,
        );
      },
    );
  }

  Future<DeliveryFinalizationResult> _finalizeDelivery(
    OrderModel order,
    DeliveryPaymentDecision decision, {
    String? paymentMethod,
    String? gcashRef,
    bool duplicateGcashAcknowledged = false,
  }) async {
    final orderId = order.id!;
    final pending = _deliveryFinalization.uncertainAttempt(orderId);
    final current = pending == null
        ? await DeliveryFinalizationService.instance.loadOrder(orderId)
        : order;
    if (current == null) {
      throw StateError('The order is no longer available.');
    }
    try {
      return await _deliveryFinalization.submit(
        order: current,
        paymentDecision: decision,
        paymentMethod: paymentMethod,
        gcashRefNumber: gcashRef,
        duplicateGcashAcknowledged: duplicateGcashAcknowledged,
      );
    } catch (error) {
      if (isAmbiguousDeliveryFailure(error)) {
        throw StateError(
          'The connection ended before confirmation. Retry the same delivery action; it is safe and will not duplicate the result.',
        );
      }
      rethrow;
    }
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  Widget _infoPill(IconData icon, String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: color.withValues(alpha: 0.3)),
    ),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 12, color: color),
      const SizedBox(width: 4),
      Text(label, style: TextStyle(fontSize: 11, color: color,
          fontWeight: FontWeight.w600)),
    ]),
  );

  Widget _bigBtn({
    required String label,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
    bool busy = false,
  }) =>
      GestureDetector(
        onTap: busy ? null : onTap,
        child: Opacity(
          opacity: busy ? 0.7 : 1.0,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(8),
              boxShadow: [
                BoxShadow(
                  color: color.withValues(alpha: 0.3),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              if (busy)
                const SizedBox(width: 20, height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2,
                        color: Colors.white))
              else
                Icon(icon, size: 20, color: Colors.white),
              const SizedBox(width: 10),
              Text(label,
                  style: const TextStyle(fontSize: 14, color: Colors.white,
                      fontWeight: FontWeight.bold)),
            ]),
          ),
        ),
      );

  Widget _smallBtn({
    required String label,
    required IconData icon,
    required Color color,
    VoidCallback? onTap,
    bool busy = false,
  }) =>
      GestureDetector(
        onTap: busy ? null : onTap,
        child: Opacity(
          opacity: busy ? 0.6 : 1.0,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 13),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.08),
              border: Border.all(color: color.withValues(alpha: 0.4)),
              borderRadius: BorderRadius.circular(7),
            ),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              if (busy)
                SizedBox(width: 14, height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2,
                        color: color))
              else
                Icon(icon, size: 14, color: color),
              const SizedBox(width: 6),
              Text(label, style: TextStyle(fontSize: 12, color: color,
                  fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      );

  Widget _verifyBanner({
    required Color color,
    required IconData icon,
    required String text,
  }) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.08),
            border: Border.all(color: color.withValues(alpha: 0.4)),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 8),
            Expanded(child: Text(text,
                style: TextStyle(fontSize: 12, color: color,
                    fontWeight: FontWeight.w600))),
          ]),
        ),
      );

  void _confirmVerify(BuildContext context, OrderModel o) {
    showDialog(
      context: context,
      builder: (ctx) {
        var working = false;
        return StatefulBuilder(
          builder: (ctx, setS) => AlertDialog(
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            constraints: const BoxConstraints(maxWidth: 420),
            title: Text('Verify Customer?',
                style: TextStyle(color: AppColors.text, fontSize: 16,
                    fontWeight: FontWeight.bold)),
            content: Text(
              'Mark ${o.customerName} as a verified customer?\n\n'
              'This confirms their identity was checked in person at delivery.',
              style: TextStyle(color: AppColors.muted, fontSize: 13),
            ),
            actions: [
              TextButton(
                onPressed: working ? null : () => Navigator.pop(ctx),
                child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.accent2,
                    foregroundColor: Colors.white),
                onPressed: working ? null : () async {
                  setS(() => working = true);
                  try {
                    await FirestoreService.verifyCustomer(
                        o.customerId, verified: true);
                  } finally {
                    if (ctx.mounted) Navigator.pop(ctx);
                  }
                },
                child: working
                    ? const SizedBox(width: 16, height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2,
                            color: Colors.white))
                    : const Text('Verify Customer',
                        style: TextStyle(fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        );
      },
    );
  }

  void _confirmUnblock(BuildContext context, OrderModel o) {
    showDialog(
      context: context,
      builder: (ctx) {
        var working = false;
        return StatefulBuilder(
          builder: (ctx, setS) => AlertDialog(
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            constraints: const BoxConstraints(maxWidth: 420),
            title: Row(children: [
              Icon(Icons.lock_open_outlined, color: AppColors.warn, size: 18),
              const SizedBox(width: 8),
              Text('Unblock Account?',
                  style: TextStyle(color: AppColors.text, fontSize: 16,
                      fontWeight: FontWeight.bold)),
            ]),
            content: Text(
              'Remove the fake/blocked flag from ${o.customerName}\'s account?\n\n'
              'The red badge will stop appearing on their future orders.',
              style: TextStyle(color: AppColors.muted, fontSize: 13),
            ),
            actions: [
              TextButton(
                onPressed: working ? null : () => Navigator.pop(ctx),
                child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.accent2,
                    foregroundColor: Colors.white,
                    elevation: 0),
                onPressed: working ? null : () async {
                  setS(() => working = true);
                  try {
                    await FirestoreService.unblockCustomer(o.customerId);
                  } finally {
                    if (ctx.mounted) Navigator.pop(ctx);
                  }
                },
                child: working
                    ? const SizedBox(width: 16, height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2,
                            color: Colors.white))
                    : const Text('Unblock Account',
                        style: TextStyle(fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        );
      },
    );
  }

  void _confirmFlagFake(BuildContext context, OrderModel o) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        var working = false;
        return StatefulBuilder(
          builder: (ctx, setS) => AlertDialog(
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            constraints: const BoxConstraints(maxWidth: 420),
            title: Row(children: [
              Icon(Icons.flag_rounded, color: AppColors.danger, size: 18),
              const SizedBox(width: 8),
              Text('Flag as Fake?',
                  style: TextStyle(color: AppColors.text, fontSize: 16,
                      fontWeight: FontWeight.bold)),
            ]),
            content: Column(mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Flag ${o.customerName}\'s account as fake?',
                  style: TextStyle(color: AppColors.text, fontSize: 13,
                      fontWeight: FontWeight.w600)),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.danger.withValues(alpha: 0.07),
                  border: Border.all(
                      color: AppColors.danger.withValues(alpha: 0.35)),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Text(
                  'The account will be marked Blocked. A red badge will '
                  'appear on all future orders from this customer, alerting '
                  'staff immediately.',
                  style: TextStyle(fontSize: 12, color: AppColors.danger),
                ),
              ),
            ]),
            actions: [
              TextButton(
                onPressed: working ? null : () => Navigator.pop(ctx),
                child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.danger,
                    foregroundColor: Colors.white,
                    elevation: 0),
                onPressed: working ? null : () async {
                  setS(() => working = true);
                  try {
                    await FirestoreService.blockCustomer(o.customerId);
                  } finally {
                    if (ctx.mounted) Navigator.pop(ctx);
                  }
                },
                child: working
                    ? const SizedBox(width: 16, height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2,
                            color: Colors.white))
                    : const Text('Flag as Fake — Block Account',
                        style: TextStyle(fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        );
      },
    );
  }

  void _confirmAction(
    BuildContext context,
    OrderModel o, {
    required String title,
    required String message,
    required String confirmLabel,
    required Color confirmColor,
    required Future<void> Function() onConfirm,
  }) {
    showDialog(
      context: context,
      builder: (ctx) {
        var working = false;
        return StatefulBuilder(
          builder: (ctx, setS) => AlertDialog(
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            constraints: const BoxConstraints(maxWidth: 420),
            title: Text(title,
                style: TextStyle(color: AppColors.text, fontSize: 16,
                    fontWeight: FontWeight.bold)),
            content: Text(message,
                style: TextStyle(color: AppColors.muted, fontSize: 13)),
            actions: [
              OutlinedButton(
                onPressed: working ? null : () => Navigator.pop(ctx),
                style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.muted,
                    side: BorderSide(color: AppColors.border),
                    shape: const StadiumBorder()),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: confirmColor,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: const StadiumBorder()),
                onPressed: working ? null : () async {
                  setS(() => working = true);
                  try {
                    await onConfirm();
                  } on StaleOrderException catch (e) {
                    if (ctx.mounted) {
                      Navigator.pop(ctx);
                      ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
                        content: Text(friendlyError(e)),
                        backgroundColor: AppColors.warn,
                      ));
                    }
                    return;
                  } catch (e) {
                    if (ctx.mounted) {
                      Navigator.pop(ctx);
                      ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
                        content: Text(friendlyError(e)),
                        backgroundColor: AppColors.danger,
                      ));
                    }
                    return;
                  } finally {
                    if (ctx.mounted) setS(() => working = false);
                  }
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: working
                    ? const SizedBox(width: 16, height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2,
                            color: Colors.white))
                    : Text(confirmLabel,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        );
      },
    );
  }

  void _confirmBackStep(BuildContext context, OrderModel o) {
    final prev = OrderFlow.prevStatus(o);
    if (prev == null || prev == 'Gallons Collected' || !Can.setStatus(prev)) {
      return;
    }
    _confirmAction(
      context, o,
      title: 'Step Back?',
      message: 'Move ${o.displayId} back to "$prev"?\nThis cannot be undone automatically.',
      confirmLabel: 'Step Back',
      confirmColor: AppColors.warn,
      onConfirm: () async {
        await FirestoreService.updateOrderStatusTx(
            o.id!, prev,
            expectedStatus: o.status,
            byUid: _currentUid ?? '',
            byName: _currentUserName ?? 'Staff');
      },
    );
  }
}
