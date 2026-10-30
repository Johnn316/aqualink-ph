import 'dart:async';
import 'dart:js_interop';
import 'package:web/web.dart' as web;
import 'package:flutter_application_1/core/widgets/archive_dialog.dart';
import 'package:flutter_application_1/core/widgets/collect_payment_dialog.dart';
import 'package:flutter_application_1/core/orders/order_filters.dart';
import 'package:flutter_application_1/core/paging/paged_query.dart';
import 'package:flutter_application_1/core/widgets/list_toolbar.dart';
import 'package:flutter_application_1/core/widgets/page_nav.dart';
import 'package:flutter_application_1/core/services/permissions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/widgets/receipt_dialog.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';
import 'package:flutter_application_1/features/customers/models/customer_model.dart';
import 'package:flutter_application_1/core/widgets/delivery_payment_dialog.dart';
import 'package:flutter_application_1/core/widgets/payment_confirm_dialog.dart';
import 'package:flutter_application_1/core/orders/order_debt.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/core/utils/sms_utils.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/utils/date_format.dart';
import 'package:flutter_application_1/core/services/new_order_service.dart';
import 'package:flutter_application_1/core/utils/peso_input_formatter.dart';
import 'package:flutter_application_1/core/utils/money_input.dart';
import 'package:flutter_application_1/core/orders/order_flow.dart';
import 'package:flutter_application_1/core/utils/csv.dart';
import 'package:flutter_application_1/core/utils/ph_phone.dart';
import 'package:flutter_application_1/core/widgets/phone_field.dart';
import 'package:flutter_application_1/core/widgets/gcash_adjustments.dart';
import 'package:flutter_application_1/core/widgets/order_note.dart';
import 'package:flutter_application_1/core/widgets/gallon_label_print.dart';
import 'package:flutter_application_1/features/qr_tracking/models/gallon_model.dart';
// ── Order flow helpers (shared by list cards + detail dialog) ─────────────────

// '' when there is no next step or the staff role may not make it.
String _orderNextStatus(OrderModel o) {
  final next = OrderFlow.nextStatus(o) ?? '';
  return next.isNotEmpty && Can.setStatus(next) ? next : '';
}

String _orderNextLabel(OrderModel o, String nextStatus) => switch (nextStatus) {
  'Confirmed'             => 'Confirm Order',
  'On the Way to Pick Up' => 'Head Out for Pickup',
  'Gallons Collected'     => 'Mark Gallons Collected',
  'Refilling'             => o.isRefill ? 'Start Refilling' : 'Start Preparing',
  'In Transit'            => 'Out for Delivery',
  'Ready for Pickup'      => 'Ready for Pickup',
  'Delivered'             => 'Mark Delivered',
  'Picked Up'             => 'Mark Picked Up',
  _                       => '',
};

Color _orderNextColor(String currentStatus) => switch (currentStatus) {
  'Pending'               => AppColors.accent,
  'Confirmed'             => AppColors.warn,
  'On the Way to Pick Up' => AppColors.accent,
  'Gallons Collected'     => AppColors.accent,
  'Refilling'             => AppColors.warn,
  'Ready for Pickup'      => AppColors.accent2,
  'In Transit'            => AppColors.accent2,
  _                       => AppColors.muted,
};

bool _orderGallonsToStation(OrderModel o, String nextStatus) {
  if (!o.isRefill) return false;
  return nextStatus == 'Gallons Collected' ||
      (o.type == 'Pick-up' && nextStatus == 'Refilling');
}

Future<String?> _pickCancelReason(BuildContext context) async {
  final otherCtrl = TextEditingController();
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) {
      String? localSelected;
      return StatefulBuilder(
        builder: (ctx, setS) => Dialog(
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('Cancel Reason',
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: AppColors.text)),
              const SizedBox(height: 4),
              Text('Select the reason for cancellation:',
                  style: TextStyle(fontSize: 12, color: AppColors.muted)),
              const SizedBox(height: 12),
              RadioGroup<String>(
                groupValue: localSelected,
                onChanged: (v) => setS(() => localSelected = v),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final r in [
                      'Customer not home',
                      'Customer refused',
                      'Wrong address',
                      'Customer request',
                      'Other',
                    ])
                      RadioListTile<String>(
                        value: r,
                        title: Text(r,
                            style: TextStyle(
                                fontSize: 13, color: AppColors.text)),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        activeColor: AppColors.danger,
                      ),
                  ],
                ),
              ),
              if (localSelected == 'Other') ...[
                const SizedBox(height: 8),
                TextField(
                  controller: otherCtrl,
                  autofocus: true,
                  style: TextStyle(fontSize: 13, color: AppColors.text),
                  decoration: InputDecoration(
                    hintText: 'Describe the reason…',
                    hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
                    filled: true,
                    fillColor: AppColors.bg,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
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
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(ctx),
                    style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.muted,
                        side: BorderSide(color: AppColors.border)),
                    child: const Text('Back'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton(
                    onPressed: localSelected == null
                        ? null
                        : () {
                            final r = localSelected == 'Other'
                                ? (otherCtrl.text.trim().isEmpty
                                    ? 'Other'
                                    : 'Other: ${otherCtrl.text.trim()}')
                                : localSelected!;
                            Navigator.pop(ctx, r);
                          },
                    style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.danger,
                        foregroundColor: Colors.white,
                        elevation: 0),
                    child: const Text('Continue'),
                  ),
                ),
              ]),
            ]),
          )),
        ),
      );
    },
  );
  otherCtrl.dispose();
  return result;
}

class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});
  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  // Every admin/staff list shows 10 rows per page.
  static const _pageSize = 10;
  final _filters = OrderFilters();

  // SMS config — streamed live so flipping enabled:true activates UI instantly.
  bool _smsEnabled = false;
  Map<String, dynamic> _smsConfig = {};
  StreamSubscription<DocumentSnapshot>? _smsConfigSub;

  // Current user — for cancel metadata
  String? _currentUid;
  String? _currentRole;
  String? _currentUserName;

  // Customer map — keyed by doc ID; used for verified/blocked badges with zero per-row reads.
  Map<String, dynamic> _customerMap = {};
  StreamSubscription<QuerySnapshot>?  _customerSub;

  // ── In progress: live, bounded listener, paged in memory ──────────────────
  StreamSubscription<QuerySnapshot>? _activeSub;
  List<OrderModel> _activeOrders = [];
  final _activePager = LocalPager<OrderModel>(pageSize: _pageSize);
  bool _loading = true;
  bool _hasError = false;
  // Ids of in-progress Refill orders sharing a gallon with another one
  // (duplicates from before server-side placement, or staff-created).
  Set<String> _dupGallonOrderIds = {};

  // ── History (finished orders): true server-side pagination ────────────────
  late final PagedQuery<OrderModel> _history = PagedQuery(
    query: _filters.query(kFinishedStatuses),
    map: (d) => OrderModel.fromMap(d.id, d.data()!),
    pageSize: _pageSize,
  );
  bool _historyEmpty = false; // filters exclude every finished status

  // ── Totals for the current filters (aggregate queries, never the page) ──
  int _totCount = 0;
  double _totSales = 0, _totUnpaid = 0;
  bool _totLoading = false;
  int _totGen = 0;

  // ── Store-wide KPI counts ─────────────────────────────────────────────────
  int _trueTotal = 0, _truePending = 0, _trueTransit = 0, _trueDelivered = 0, _trueUnpaid = 0;
  Timer? _kpiDebounce;

  // ── Optimistic save indicator ─────────────────────────────────────────────
  final Set<String> _collectingPaymentIds = {};

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    try {
      final s = web.window.localStorage.getItem('aq_ord_sort_v2');
      if (s == 'oldest' || s == 'amount') _filters.sort = s!;
    } catch (_) {}
    _listenSmsConfig();
    _listenCustomers();
    _listenActive();
    _applyFilters(initial: true);
    _refreshKpis();
    _loadCurrentUser();
  }

  Future<void> _loadCurrentUser() async {
    final user = AuthService.currentUser;
    if (user == null) return;
    final name = await AuthService.getDisplayName();
    final role = await AuthService.getRole();
    if (mounted) {
      setState(() {
        _currentUid      = user.uid;
        _currentUserName = name ?? '';
        _currentRole     = role ?? 'staff';
      });
    }
  }

  Future<void> _refreshKpis() async {
    try {
      final counts = await FirestoreService.fetchOrderKpis();
      if (!mounted) return;
      setState(() {
        _trueTotal     = counts[0];
        _truePending   = counts[1];
        _trueTransit   = counts[2];
        _trueDelivered = counts[3];
        _trueUnpaid    = counts[4];
      });
    } catch (_) {}
  }

  // Debounced refresh of counts/totals — max once every 3 s.
  void _scheduleKpiRefresh() {
    _kpiDebounce?.cancel();
    _kpiDebounce = Timer(const Duration(seconds: 3), () {
      _refreshKpis();
      _refreshTotals();
      _history.refresh();
    });
  }

  void _listenActive() {
    _activeSub = FirestoreService.streamActiveOrders().listen(
      (snap) {
        if (!mounted) return;
        setState(() {
          _activeOrders = snap.docs
              .map((d) => OrderModel.fromMap(d.id, d.data() as Map<String, dynamic>))
              .where((o) => !o.isHistorical)
              .toList();
          _dupGallonOrderIds = _findDuplicateGallonOrders();
          _loading = false;
          _syncActivePage();
        });
        _scheduleKpiRefresh();
      },
      onError: (_) {
        if (mounted) setState(() { _loading = false; _hasError = true; });
      },
    );
  }

  /// In-progress rows for the current filters (in memory: the listener is
  /// bounded to unfinished orders).
  void _syncActivePage({bool reset = false}) {
    final rows = _activeOrders
        .where((o) => _filters.matches(o,
            contact: (_customerMap[o.customerId]?['contact'] as String?) ?? ''))
        .toList()
      ..sort(_filters.compare);
    _activePager.setItems(rows, resetPage: reset);
  }

  /// Filters / sort / search changed: back to page 1 everywhere.
  void _applyFilters({bool initial = false}) {
    final statuses = _filters.statusesWithin(kFinishedStatuses);
    _historyEmpty = statuses.isEmpty;
    if (!_historyEmpty) {
      if (initial) {
        _history.setQuery(_filters.query(statuses));
      } else {
        _history.setQuery(_filters.query(statuses));
      }
    }
    _syncActivePage(reset: true);
    _refreshTotals();
    if (!initial) setState(() {});
  }

  /// Totals for the current filters across active + finished orders, from
  /// count()/sum() aggregates (not the loaded page).
  Future<void> _refreshTotals() async {
    final gen = ++_totGen;
    setState(() => _totLoading = true);
    try {
      final all = _filters.statusesWithin([...kActiveStatuses, ...kFinishedStatuses]);
      final sales = all.where((s) => s != 'Cancelled').toList();
      final debtFilters = OrderFilters()
        ..search = _filters.search
        ..status = _filters.status
        ..type = _filters.type
        ..date = _filters.date
        ..payment = _filters.payment == 'partial' ? 'partial' : 'unpaid';
      final debt = (_filters.payment.isEmpty ||
              _filters.payment == 'unpaid' ||
              _filters.payment == 'partial')
          ? debtFilters.statusesWithin(kFinishedStatuses)
          : const <String>[];
      final results = await Future.wait([
        all.isEmpty ? Future.value(null)
            : _filters.query(all, includeSort: false).count().get(),
        sales.isEmpty ? Future.value(null)
            : _filters.query(sales, includeSort: false).aggregate(sum('amount')).get(),
        debt.isEmpty ? Future.value(null)
            : debtFilters.query(debt, includeSort: false)
                .aggregate(sum('amount'), sum('amountPaid')).get(),
      ]);
      if (!mounted || gen != _totGen) return;
      final c = results[0];
      final s = results[1];
      final d = results[2];
      setState(() {
        _totCount  = c?.count ?? 0;
        _totSales  = s?.getSum('amount') ?? 0;
        _totUnpaid = (d?.getSum('amount') ?? 0) - (d?.getSum('amountPaid') ?? 0);
        _totLoading = false;
      });
    } catch (e) {
      debugPrint('order totals: $e');
      if (mounted && gen == _totGen) setState(() => _totLoading = false);
    }
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    _kpiDebounce?.cancel();
    _smsConfigSub?.cancel();
    _customerSub?.cancel();
    _activeSub?.cancel();
    _history.dispose();
    _activePager.dispose();
    super.dispose();
  }

  void _onTheme() => setState(() {});

  @override
  Widget build(BuildContext context) {
    if (_hasError) return _streamError();
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = width < 700;
    final pad = isPhone ? 16.0 : 20.0;
    return Container(
      color: AppColors.bg,
      child: ListView(
        padding: EdgeInsets.fromLTRB(pad, pad, pad, 24),
        children: [
          _header(isPhone),
          const SizedBox(height: 14),
          _kpiGrid(),
          const SizedBox(height: 14),
          ListToolbar(
            searchHint: 'Search name, ORD-…, AQ-…, phone, gallon',
            search: _filters.search,
            onSearch: (v) { _filters.search = v; _applyFilters(); },
            sortOptions: OrderFilters.sortOptions,
            sort: _filters.sort,
            onSort: (v) {
              _filters.sort = v;
              try { web.window.localStorage.setItem('aq_ord_sort_v2', v); } catch (_) {}
              if (v == 'amount' && _filters.date != null) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text('Amount sort is not available with a date filter — sorted by newest.')));
              }
              _applyFilters();
            },
            filters: OrderFilters.toolbarFilters(),
            values: _filters.values,
            onFilter: (k, v) { _filters.set(k, v); _applyFilters(); },
            showDate: true,
            date: _filters.date,
            onDate: (d) { _filters.date = d; _applyFilters(); },
            counts: _optionCounts,
            onClearAll: () { _filters.clear(); _applyFilters(); },
          ),
          const SizedBox(height: 10),
          _totalsLine(),
          const SizedBox(height: 14),
          _sectionTitle('In progress', _activePager.total, live: true),
          const SizedBox(height: 8),
          ListenableBuilder(
            listenable: _activePager,
            builder: (context, _) {
              if (_loading) return const PageSkeleton(rows: 3, rowHeight: 76);
              if (_activePager.total == 0) {
                return _emptyBox(_filters.isEmpty
                    ? 'No orders in progress.'
                    : 'No orders in progress match these filters.');
              }
              return Column(children: [
                for (final o in _activePager.items) _orderRow(context, o),
                if (_activePager.pageCount > 1)
                  PageNav(pager: _activePager, label: 'in progress'),
              ]);
            },
          ),
          const SizedBox(height: 20),
          _sectionTitle('History', _historyEmpty ? 0 : null),
          const SizedBox(height: 8),
          if (_historyEmpty)
            _emptyBox('These filters only match orders in progress.')
          else
            ListenableBuilder(
              listenable: _history,
              builder: (context, _) {
                if (_history.loading && _history.items.isEmpty) {
                  return const PageSkeleton(rows: 4, rowHeight: 76);
                }
                if (_history.error != null) {
                  return _emptyBox(friendlyError(_history.error!));
                }
                if (_history.items.isEmpty) {
                  return _emptyBox('No finished orders match these filters.');
                }
                return Column(children: [
                  AnimatedOpacity(
                    opacity: _history.loading ? 0.5 : 1,
                    duration: const Duration(milliseconds: 150),
                    child: Column(children: [
                      for (final o in _history.items) _orderRow(context, o),
                    ]),
                  ),
                  PageNav(pager: _history, label: 'finished orders'),
                ]);
              },
            ),
        ],
      ),
    );
  }

  // ── Header / KPIs / totals ──────────────────────────────────────────────

  Widget _header(bool isPhone) {
    final title = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Order Management', style: AppTextStyles.pageTitle),
      Text('Create, track, and manage customer orders',
          style: TextStyle(fontSize: 12, color: AppColors.muted)),
    ]);
    final actions = Wrap(spacing: 8, runSpacing: 8, children: [
      if (Can.sell)
        _headerBtn('Quick Sale', Icons.point_of_sale_outlined, AppColors.accent2,
            () => _showQuickSaleDialog(context)),
      if (Can.sell)
        _headerBtn('New Order', Icons.add, AppColors.accent,
            () => _showNewOrderDialog(context)),
      _exportCsvButton(),
      _gcashAdjButton(),
    ]);
    return Wrap(
      spacing: 16, runSpacing: 12,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [title, actions],
    );
  }

  Widget _headerBtn(String label, IconData icon, Color color, VoidCallback onTap) =>
      SizedBox(
        height: 44,
        child: ElevatedButton.icon(
          onPressed: onTap,
          style: ElevatedButton.styleFrom(
            backgroundColor: color,
            foregroundColor: Colors.white,
            elevation: 0,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          icon: Icon(icon, size: 16),
          label: Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ),
      );

  Widget _kpiGrid() {
    final tiles = [
      _kpi('Total orders', '$_trueTotal', AppColors.text, Icons.receipt_long_outlined),
      _kpi('Pending', '$_truePending', AppColors.warn, Icons.hourglass_top_rounded),
      _kpi('Out for delivery', '$_trueTransit', AppColors.accent, Icons.local_shipping_outlined),
      _kpi('Delivered', '$_trueDelivered', AppColors.accent2, Icons.check_circle_outline),
      _kpi('Unpaid', '$_trueUnpaid', AppColors.danger, Icons.money_off_csred_outlined),
    ];
    return LayoutBuilder(builder: (context, c) {
      final perRow = c.maxWidth < 520 ? 2 : c.maxWidth < 900 ? 3 : 5;
      const gap = 10.0;
      final w = (c.maxWidth - gap * (perRow - 1)) / perRow;
      return Wrap(spacing: gap, runSpacing: gap, children: [
        for (final t in tiles) SizedBox(width: w, child: t),
      ]);
    });
  }

  Widget _totalsLine() => Row(children: [
    Icon(Icons.functions, size: 15, color: AppColors.muted),
    const SizedBox(width: 6),
    Expanded(child: Text(
      _totLoading && _totCount == 0
          ? 'Counting…'
          : '${_filters.isEmpty ? 'All live orders' : 'Matching filters'}: '
            '$_totCount order${_totCount == 1 ? '' : 's'} · '
            'Sales ${pesoFmt(_totSales)} · Unpaid ${pesoFmt(_totUnpaid)}',
      style: AppTextStyles.bodySmall.copyWith(color: AppColors.text2),
    )),
    if (_totLoading)
      const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
  ]);

  Widget _sectionTitle(String text, int? count, {bool live = false}) => Row(children: [
    Text(text, style: AppTextStyles.cardTitle.copyWith(fontSize: 15)),
    if (count != null) ...[
      const SizedBox(width: 6),
      Text('($count)', style: AppTextStyles.bodySmall),
    ],
    if (live) ...[
      const SizedBox(width: 8),
      Icon(Icons.circle, size: 8, color: AppColors.accent2),
      const SizedBox(width: 4),
      Text('Live', style: AppTextStyles.labelMd.copyWith(color: AppColors.accent2)),
    ],
  ]);

  Widget _emptyBox(String text) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
    decoration: BoxDecoration(
      color: AppColors.surface,
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(text, textAlign: TextAlign.center,
        style: AppTextStyles.bodySmall.copyWith(color: AppColors.muted)),
  );

  /// Option counts inside the dropdowns (count() per option, other filters kept).
  Future<Map<String, int>> _optionCounts(String key) async {
    final opts = OrderFilters.toolbarFilters().firstWhere((f) => f.key == key).options;
    final out = <String, int>{};
    await Future.wait(opts.map((o) async {
      final f = OrderFilters()
        ..search = _filters.search
        ..status = _filters.status
        ..payment = _filters.payment
        ..type = _filters.type
        ..date = _filters.date;
      f.set(key, o.value);
      final st = f.statusesWithin([...kActiveStatuses, ...kFinishedStatuses]);
      if (st.isEmpty) {
        out[o.value] = 0;
        return;
      }
      final snap = await f.query(st, includeSort: false).count().get();
      out[o.value] = snap.count ?? 0;
    }));
    return out;
  }

  // ── Two-line order row (all screen sizes) ──────────────────────────────

  Color _statusColor(String s) => switch (s) {
    'Pending'           => AppColors.warn,
    'Ready for Pickup' || 'Delivered' || 'Picked Up' || 'Completed' => AppColors.accent2,
    'Cancelled'         => AppColors.danger,
    _                   => AppColors.accent,
  };

  Widget _chip(String text, Color color, {IconData? icon}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(5),
      border: Border.all(color: color.withValues(alpha: 0.30)),
    ),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      if (icon != null) ...[Icon(icon, size: 12, color: color), const SizedBox(width: 4)],
      Text(text, style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w600)),
    ]),
  );

  Widget _orderRow(BuildContext context, OrderModel o) {
    final nextStatus = _orderNextStatus(o);
    final nextLabel  = _orderNextLabel(o, nextStatus);
    final isComplete = kFinishedStatuses.contains(o.status);
    final canAdvance = nextStatus.isNotEmpty && !isComplete;
    final isPaid     = o.paymentStatus == 'Paid';
    final isNew      = NewOrderService.instance.isNew(o);
    final note       = customerNoteOf(o);
    final sc         = _statusColor(o.status);
    final payColor = isPaid ? AppColors.accent2
        : o.status == 'Cancelled' ? AppColors.muted
        : isPayOnDelivery(o) ? AppColors.warn : AppColors.danger;
    final codes = o.gallonCodes;

    final line1 = Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      Text(o.displayId, style: TextStyle(fontSize: 13, color: AppColors.accent,
          fontWeight: FontWeight.w700, fontFeatures: const [FontFeature('tnum')])),
      const SizedBox(width: 10),
      Expanded(child: Text(o.customerName,
          style: TextStyle(fontSize: 15, color: AppColors.text, fontWeight: FontWeight.w700),
          overflow: TextOverflow.ellipsis)),
      if (isNew) ...[_newPill(), const SizedBox(width: 6)],
      _statusBadge(o.status),
      const SizedBox(width: 12),
      Text(pesoFmt(o.amount), style: TextStyle(fontSize: 15, color: AppColors.text,
          fontWeight: FontWeight.w700, fontFeatures: const [FontFeature('tnum')])),
    ]);

    final line2 = Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      _chip('${o.type} · ${o.categoryLabel} ×${o.quantity}',
          o.type == 'Delivery' ? AppColors.accent : AppColors.accent2,
          icon: o.type == 'Delivery' ? Icons.delivery_dining
              : o.type == 'Pick-up' ? Icons.shopping_bag_outlined : Icons.storefront_outlined),
      for (final c in codes.take(3)) _chip(c, AppColors.text2, icon: Icons.water_drop_outlined),
      if (codes.length > 3) _chip('+${codes.length - 3}', AppColors.text2),
      _chip(isPaid ? 'Paid · ${o.paymentMethod}' : '${paymentLabel(o)} · ${o.paymentMethod}',
          payColor, icon: isPaid ? Icons.check_circle_outline : Icons.pending_outlined),
      if (o.amountPaid > 0 && !isPaid)
        _chip('Paid ${pesoFmt(o.amountPaid)} of ${pesoFmt(o.amount)}', AppColors.warn),
      if (_hasGallonConflict(o)) _gallonConflictChip(),
      if (o.householdId.isNotEmpty) _householdChip(),
      _customerStatusChip(o.customerId),
      _balanceChip(o.customerId),
      if (_isWaiting(o)) _waitingTag(),
      if (note.isNotEmpty)
        InkWell(
          onTap: () => showOrderNoteDialog(context, o),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.sticky_note_2_outlined, size: 14, color: AppColors.warn),
              const SizedBox(width: 4),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260),
                child: Text('“${printableNote(note, max: 40)}”',
                    style: TextStyle(fontSize: 12, color: AppColors.text2,
                        fontStyle: FontStyle.italic),
                    overflow: TextOverflow.ellipsis),
              ),
            ]),
          ),
        ),
      Text(_relTime(o.createdAt), style: TextStyle(fontSize: 12, color: AppColors.muted)),
    ]);

    final actions = Row(mainAxisSize: MainAxisSize.min, children: [
      if (canAdvance)
        SizedBox(
          height: 44,
          child: ElevatedButton(
            onPressed: () => _advanceWithScanCheck(context, o, nextStatus, nextLabel),
            style: ElevatedButton.styleFrom(
              backgroundColor: _orderNextColor(o.status),
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            child: Text(nextLabel, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          ),
        ),
      _rowMenu(context, o),
    ]);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: isNew ? AppColors.accent.withValues(alpha: 0.03) : AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: sc.withValues(alpha: 0.35), width: 1.2),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _showOrderDetail(context, o),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
            child: LayoutBuilder(builder: (context, c) {
              final wide = c.maxWidth >= 860;
              final body = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                line1,
                const SizedBox(height: 8),
                line2,
                GcashOrderActions(key: ValueKey('gcash-${o.id}'), order: o),
              ]);
              if (wide) {
                return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                  Expanded(child: body),
                  const SizedBox(width: 12),
                  actions,
                ]);
              }
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                body,
                const SizedBox(height: 8),
                Align(alignment: Alignment.centerRight, child: actions),
              ]);
            }),
          ),
        ),
      ),
    );
  }

  Widget _rowMenu(BuildContext context, OrderModel o) {
    final isComplete  = kFinishedStatuses.contains(o.status);
    final canCollect = canCollectPayment(o, authorized: Can.takePayment);
    final canCancel   = !isComplete && Can.setStatus('Cancelled');
    final showReceipt = o.status == 'Delivered' || o.status == 'Picked Up' ||
        o.status == 'Completed' || o.paymentStatus == 'Paid';
    PopupMenuItem<String> item(String v, IconData i, String t, [Color? c]) => PopupMenuItem(
      value: v,
      height: 44,
      child: Row(children: [
        Icon(i, size: 16, color: c ?? AppColors.text2),
        const SizedBox(width: 10),
        Text(t, style: TextStyle(fontSize: 13, color: c ?? AppColors.text)),
      ]),
    );
    return PopupMenuButton<String>(
      tooltip: 'More actions',
      icon: Icon(Icons.more_vert, color: AppColors.muted),
      color: AppColors.surface,
      onSelected: (v) {
        switch (v) {
          case 'details': _showOrderDetail(context, o);
          case 'collect': _collectOrderPayment(context, o);
          case 'notify':  _notifyCustomer(context, o);
          case 'receipt': showDialog(context: context, builder: (_) => ReceiptDialog(order: o));
          case 'cancel':  _confirmCancel(context, o);
          case 'archive': _confirmDelete(context, o);
        }
      },
      itemBuilder: (_) => [
        item('details', Icons.open_in_new, 'Details'),
        if (canCollect && !_collectingPaymentIds.contains(o.id))
          item('collect', Icons.payments_outlined, 'Collect Payment', AppColors.accent2),
        if (_smsEnabled && _hasNotifyableStatus(o))
          item('notify', Icons.sms_outlined, 'Notify customer'),
        if (showReceipt) item('receipt', Icons.receipt_outlined, 'Receipt'),
        if (canCancel) item('cancel', Icons.close, 'Cancel order', AppColors.danger),
        if (Can.archive) item('archive', Icons.archive_outlined, 'Archive', AppColors.danger),
      ],
    );
  }

  Future<void> _collectOrderPayment(BuildContext context, OrderModel o) async {
    if (o.id == null || !canCollectPayment(o, authorized: Can.takePayment)) return;
    setState(() => _collectingPaymentIds.add(o.id!));
    try {
      await _collectOrders(context, o.customerName, [o]);
    } finally {
      if (mounted) setState(() => _collectingPaymentIds.remove(o.id!));
    }
  }

  Future<void> _collectOrders(
      BuildContext context, String customerName, List<OrderModel> orders) async {
    final eligible = eligibleCollectionOrders(
      orders,
      authorized: Can.takePayment,
    );
    if (eligible.isEmpty || !context.mounted) return;
    final collected = await showCollectPaymentDialog(
      context: context,
      customerName: customerName,
      orders: eligible,
    );
    if (!collected || !mounted) return;
    await Future.wait([_history.refresh(), _refreshTotals(), _refreshKpis()]);
  }

  /// Exports what the toolbar shows (all pages, not just this one).
  Future<void> _exportOrdersCsv() async {
    if (_exportLoading) return;
    setState(() => _exportLoading = true);
    try {
      final all = _filters.statusesWithin([...kActiveStatuses, ...kFinishedStatuses]);
      final now = DateTime.now();
      final f = OrderFilters()
        ..search = _filters.search
        ..status = _filters.status
        ..payment = _filters.payment
        ..type = _filters.type
        // No date filter: this month (as before), else the chosen range.
        ..date = _filters.date ?? DateFilterValue.of(DatePreset.thisMonth);
      final snap = all.isEmpty ? null
          : await f.query(all).limit(5000).get();
      final rows = (snap?.docs ?? const [])
          .map((d) => OrderModel.fromMap(d.id, d.data()))
          .where((o) => f.matches(o))
          .toList();
      final buf = StringBuffer();
      buf.writeln('Date,Order ID,Customer,Type,Category,Qty,Amount (PHP),'
          'Payment Method,Payment Status,Status,Note');
      for (final o in rows) {
        buf.writeln([
          csvDate(o.createdAt),
          csvCell(o.displayId),
          csvCell(o.customerName),
          csvCell(o.type),
          csvCell(o.categoryLabel),
          '${o.quantity}',
          o.amount.toStringAsFixed(2),
          csvCell(o.paymentMethod),
          csvCell(o.paymentStatus),
          csvCell(o.status),
          csvCell(customerNoteOf(o)),
        ].join(','));
      }
      final csv = '\u{FEFF}${buf.toString()}';
      final blob = web.Blob(
        [csv.toJS].toJS,
        web.BlobPropertyBag(type: 'text/csv;charset=utf-8'),
      );
      final url      = web.URL.createObjectURL(blob);
      final filename = 'aqualink-orders-${now.year}-'
          '${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}.csv';
      web.HTMLAnchorElement()
        ..href = url
        ..setAttribute('download', filename)
        ..click();
      web.URL.revokeObjectURL(url);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Export failed — please try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _exportLoading = false);
    }
  }

  bool _exportLoading = false;

  // Relative for ≤24 h ("5m ago", "2h ago"), absolute for older via shared formatter.
  String _relTime(DateTime? dt) {
    if (dt == null) return '—';
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1)  return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours   < 24) return '${diff.inHours}h ago';
    return fmtDateTime(dt);
  }

  void _listenSmsConfig() {
    _smsConfigSub = FirestoreService.streamSmsConfig().listen((snap) {
      final config  = snap.data() as Map<String, dynamic>? ?? {};
      final enabled = config['enabled'] as bool? ?? false;
      if (mounted) setState(() { _smsEnabled = enabled; _smsConfig = config; });
    });
  }

  void _listenCustomers() {
    _customerSub = FirestoreService.streamCustomers().listen((snap) {
      if (mounted) {
        setState(() {
          _customerMap = {
            for (final d in snap.docs)
              d.id: d.data() as Map<String, dynamic>
          };
        });
      }
    });
  }

  Widget _customerStatusChip(String customerId) {
    final data = _customerMap[customerId];
    if (data == null) return const SizedBox.shrink();
    final blocked  = data['blocked']  as bool? ?? false;
    final verified = data['verified'] as bool? ?? false;
    if (blocked)   return _miniChip(Icons.block_rounded,        'Blocked',     AppColors.danger);
    if (!verified) return _miniChip(Icons.new_releases_outlined, 'Unverified', AppColors.warn);
    return const SizedBox.shrink();
  }

  Widget _miniChip(IconData icon, String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.1),
      border: Border.all(color: color.withValues(alpha: 0.4)),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 9, color: color),
      const SizedBox(width: 3),
      Text(label, style: TextStyle(fontSize: 9, color: color,
          fontWeight: FontWeight.w700, letterSpacing: 0.2)),
    ]),
  );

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

  Widget _waitingTag() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
    decoration: BoxDecoration(
      color: AppColors.warn.withValues(alpha: 0.12),
      border: Border.all(color: AppColors.warn.withValues(alpha: 0.4)),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text('Waiting 15+ min',
        style: TextStyle(fontSize: 9, color: AppColors.warn,
            fontWeight: FontWeight.w700)),
  );

  bool _isWaiting(OrderModel o) =>
      o.status == 'Pending' &&
      o.createdAt != null &&
      DateTime.now().difference(o.createdAt!).inMinutes >= 15;

  // Returns true for statuses that have an SMS template.
  bool _hasNotifyableStatus(OrderModel o) =>
      const {'In Transit', 'Ready for Pickup', 'Delivered', 'Picked Up'}
          .contains(o.status);

  Future<void> _notifyCustomer(BuildContext context, OrderModel o) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(const SnackBar(
      content: Text('Sending SMS notification…'),
      duration: Duration(seconds: 2),
    ));
    try {
      final result = await FirestoreService.notifyCustomerSms(o.id!);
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
      messenger.showSnackBar(SnackBar(content: Text('SMS failed: ${friendlyError(e)}')));
    }
  }

  Widget _streamError() => Container(
    color: AppColors.bg,
    child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.cloud_off_outlined, size: 48,
          color: AppColors.muted.withValues(alpha: 0.5)),
      const SizedBox(height: 12),
      Text('Could not load orders.',
          style: TextStyle(color: AppColors.text, fontWeight: FontWeight.w600)),
      const SizedBox(height: 4),
      Text('Check your connection and try refreshing.',
          style: TextStyle(color: AppColors.muted, fontSize: 12)),
    ])),
  );

  Set<String> _findDuplicateGallonOrders() {
    final byGallon = <String, List<String>>{};
    for (final o in _activeOrders) {
      if (!o.isRefill || o.id == null) continue;
      for (final g in o.gallonIds) {
        (byGallon[g] ??= []).add(o.id!);
      }
    }
    return {
      for (final ids in byGallon.values)
        if (ids.length > 1) ...ids,
    };
  }

  bool _hasGallonConflict(OrderModel o) =>
      o.gallonConflict || _dupGallonOrderIds.contains(o.id);

  /// Overpayments + refunds list. [compact] = icon only (header rows).
  Widget _gcashAdjButton({bool compact = false}) => compact
      ? Tooltip(
          message: 'GCash adjustments (overpayments & refunds)',
          child: SizedBox(
            width: 44, height: 44,
            child: OutlinedButton(
              onPressed: () => showGcashAdjustmentsDialog(context),
              style: OutlinedButton.styleFrom(
                padding: EdgeInsets.zero,
                shape: const CircleBorder(),
                side: BorderSide(color: AppColors.border),
                foregroundColor: AppColors.text2,
              ),
              child: const Icon(Icons.account_balance_wallet_outlined, size: 16),
            ),
          ),
        )
      : OutlinedButton.icon(
        onPressed: () => showGcashAdjustmentsDialog(context),
        icon: const Icon(Icons.account_balance_wallet_outlined, size: 14),
        label: const Text('GCash adjustments'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 44),
          shape: const StadiumBorder(),
          side: BorderSide(color: AppColors.border),
          foregroundColor: AppColors.text2,
        ),
      );

  Widget _exportCsvButton() => OutlinedButton.icon(
        onPressed: _exportLoading ? null : _exportOrdersCsv,
        icon: _exportLoading
            ? const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.download_outlined, size: 14),
        label: const Text('Export CSV'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 44),
          shape: const StadiumBorder(),
          side: BorderSide(color: AppColors.border),
          foregroundColor: AppColors.text2,
        ),
      );

  void _advanceWithScanCheck(BuildContext context, OrderModel o,
      String nextStatus, String nextLabel) {
    _confirmAdvance(context, o, nextStatus, nextLabel,
        gallonsToAtStation: _orderGallonsToStation(o, nextStatus));
  }

  Widget _kpi(String label, String value, Color color, IconData icon) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: AppColors.surface,
        border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(10)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(icon, size: 13, color: color.withValues(alpha: 0.7)),
        const SizedBox(width: 5),
        Expanded(child: Text(label.toUpperCase(),
            style: TextStyle(fontSize: 9, color: AppColors.muted, letterSpacing: 0.5),
            overflow: TextOverflow.ellipsis)),
      ]),
      const SizedBox(height: 6),
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(value, style: TextStyle(fontSize: 22,
            fontWeight: FontWeight.w700, color: color, fontFeatures: const [FontFeature('tnum')])),
      ),
    ]),
  );

  /// Stored customers.unpaidBalance (maintained server-side with the debt
  /// definition). Tap for the live breakdown, e.g. "₱35 · 1 order".
  Widget _balanceChip(String customerId) {
    final data    = _customerMap[customerId];
    final balance = (data?['unpaidBalance'] as num?)?.toDouble() ?? 0;
    if (balance <= 0) return const SizedBox.shrink();
    return GestureDetector(
      onTap: () => _showBalanceBreakdown(customerId, balance),
      child: Container(
        margin: const EdgeInsets.only(top: 2),
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(
          color: AppColors.danger.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          'Balance ₱${balance.toStringAsFixed(0)}',
          style: TextStyle(
              fontSize: 9, color: AppColors.danger,
              fontWeight: FontWeight.w600),
        ),
      ),
    );
  }

  Future<void> _showBalanceBreakdown(String customerId, double stored) async {
    final name = (_customerMap[customerId]?['fullName'] as String?) ?? 'Customer';
    List<OrderModel> debt;
    try {
      final householdId =
          (_customerMap[customerId]?['householdId'] as String?) ?? '';
      final docs = await FirestoreService.fetchCustomerDebtOrders(
        customerId,
        householdId: householdId,
      );
      debt = docs
          .map((d) => OrderModel.fromMap(d.id, d.data() as Map<String, dynamic>))
          .toList();
      debt = eligibleCollectionOrders(debt, authorized: Can.takePayment);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(friendlyError(e)), backgroundColor: AppColors.danger));
      }
      return;
    }
    if (!mounted) return;
    final summary = DebtSummary.fromOrders(debt);
    final total = summary.remaining;
    final outOfDate = (summary.remaining - stored).abs() >= 0.005;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text('$name — balance',
            style: TextStyle(fontSize: 15, color: AppColors.text)),
        content: SizedBox(
          width: 360,
          child: Column(mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('₱${total.toStringAsFixed(0)} · ${debt.length} '
                'order${debt.length == 1 ? '' : 's'}',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700,
                    color: AppColors.danger)),
            const SizedBox(height: 4),
            Text('Unpaid orders that were delivered, picked up or completed.',
                style: TextStyle(fontSize: 12, color: AppColors.muted)),
            const SizedBox(height: 10),
            ...debt.map((o) => Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(children: [
                Expanded(child: Text('${o.displayId} · ${o.status}',
                    style: TextStyle(fontSize: 12, color: AppColors.text2))),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(pesoFmt(o.balanceDue),
                      style: TextStyle(fontSize: 12, color: AppColors.text,
                          fontWeight: FontWeight.w600)),
                  if (o.amountPaid > 0)
                    Text('${pesoFmt(o.amount)} − ${pesoFmt(o.amountPaid)} paid',
                        style: TextStyle(fontSize: 10, color: AppColors.muted)),
                ]),
              ]),
            )),
            if (outOfDate) ...[
              const SizedBox(height: 10),
              Text('The stored balance (₱${stored.toStringAsFixed(0)}) is out of '
                  'date. An admin can fix it with Settings → Recompute balances.',
                  style: TextStyle(fontSize: 12, color: AppColors.warn)),
            ],
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx),
              child: const Text('Close')),
          if (debt.isNotEmpty && Can.takePayment)
            ElevatedButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                _collectOrders(context, name, debt);
              },
              icon: const Icon(Icons.payments_outlined, size: 16),
              label: const Text('Collect Payment'),
            ),
        ],
      ),
    );
  }


  Widget _householdChip() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: AppColors.accent.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(4),
      border: Border.all(color: AppColors.accent.withValues(alpha: 0.3)),
    ),
    child: Text('👥 Household',
        style: TextStyle(fontSize: 10, color: AppColors.accent,
            fontWeight: FontWeight.w600)),
  );

  Widget _gallonConflictChip() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: AppColors.danger.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(4),
      border: Border.all(color: AppColors.danger.withValues(alpha: 0.3)),
    ),
    child: Text('⚠ Gallon conflict',
        style: TextStyle(fontSize: 10, color: AppColors.danger,
            fontWeight: FontWeight.w600)),
  );

  Widget _statusBadge(String status) {
    final color = switch (status) {
      'Delivered'             => AppColors.accent2,
      'Picked Up'             => AppColors.accent2,
      'Completed'             => AppColors.accent2,
      'In Transit'            => AppColors.accent,
      'On the Way to Pick Up' => AppColors.accent,
      'Gallons Collected'     => AppColors.accent,
      'Refilling'             => AppColors.accent,
      'Confirmed'             => AppColors.warn,
      'Ready for Pickup'      => AppColors.warn,
      'Cancelled'             => AppColors.danger,
      _                       => AppColors.muted,
    };
    final icon = switch (status) {
      'Delivered'             => Icons.check_circle_outline,
      'Picked Up'             => Icons.shopping_bag_outlined,
      'Completed'             => Icons.point_of_sale_outlined,
      'In Transit'            => Icons.local_shipping_outlined,
      'On the Way to Pick Up' => Icons.directions_outlined,
      'Gallons Collected'     => Icons.inventory_2_outlined,
      'Refilling'             => Icons.water_drop_outlined,
      'Confirmed'             => Icons.thumb_up_outlined,
      'Ready for Pickup'      => Icons.store_outlined,
      'Cancelled'             => Icons.cancel_outlined,
      _                       => Icons.schedule,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        border: Border.all(color: color.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 10, color: color),
        const SizedBox(width: 4),
        Text(status, style: TextStyle(fontSize: 10, color: color, fontWeight: FontWeight.w600)),
      ]),
    );
  }



  // ── Dialogs ───────────────────────────────────────────────────────────────

  void _confirmAdvance(
    BuildContext context,
    OrderModel o,
    String nextStatus,
    String nextLabel, {
    bool gallonsToAtStation = false,
  }) {
    final showPayOption = (nextStatus == 'Delivered' || nextStatus == 'Picked Up') && o.paymentStatus == 'Unpaid';

    // Unpaid delivery/pickup → redesigned shared payment-choice dialog.
    if (showPayOption) {
      showDeliveryPaymentDialog(
        context: context,
        customerName: o.customerName,
        amount: o.amount,
        paidStatus: nextStatus,
        onPaid: () async {
          try {
            await FirestoreService.completeDeliveryAndPay(
              o.id!, nextStatus,
              byUid: _currentUid ?? '', byName: _currentUserName ?? '',
              expectedStatus: o.status);
          } on StaleOrderException catch (e) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(friendlyError(e)),
                backgroundColor: AppColors.warn,
              ));
            }
            return;
          }
          if (gallonsToAtStation && o.gallonIds.isNotEmpty) {
            await FirestoreService.updateGallonsAtStation(o.gallonIds);
          }
          if (o.isRefill) {
            await FirestoreService.refillGallons(o.gallonIds);
          } else {
            await FirestoreService.autoRegisterGallons(
              orderId: o.id!, customerId: o.customerId,
              customerName: o.customerName, quantity: o.quantity,
            );
          }
        },
        onPending: () async {
          try {
            await FirestoreService.completeDeliveryPaymentPending(
              o.id!, nextStatus,
              byUid: _currentUid ?? '', byName: _currentUserName ?? '',
              expectedStatus: o.status);
          } on StaleOrderException catch (e) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(friendlyError(e)),
                backgroundColor: AppColors.warn,
              ));
            }
            return;
          }
          if (gallonsToAtStation && o.gallonIds.isNotEmpty) {
            await FirestoreService.updateGallonsAtStation(o.gallonIds);
          }
          if (o.isRefill) {
            await FirestoreService.refillGallons(o.gallonIds);
          } else {
            await FirestoreService.autoRegisterGallons(
              orderId: o.id!, customerId: o.customerId,
              customerName: o.customerName, quantity: o.quantity,
            );
          }
        },
      );
      return;
    }

    // Paid or non-terminal status → generic advance confirmation.
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setS) => Dialog(
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(
                (nextStatus == 'Delivered' || nextStatus == 'Picked Up')
                    ? Icons.check_circle_outline
                    : Icons.arrow_circle_right_outlined,
                color: (nextStatus == 'Delivered' || nextStatus == 'Picked Up')
                    ? AppColors.accent2
                    : AppColors.accent,
                size: 40,
              ),
              const SizedBox(height: 12),
              Text('Advance Order Status?', style: TextStyle(
                  color: AppColors.text, fontSize: 16,
                  fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Text('Mark ${o.displayId} as "$nextStatus"?',
                  style: TextStyle(color: AppColors.muted, fontSize: 13),
                  textAlign: TextAlign.center),
              const SizedBox(height: 20),
              Row(children: [
                Expanded(child: OutlinedButton(
                  onPressed: () => Navigator.pop(ctx),
                  style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.muted,
                      side: BorderSide(color: AppColors.border)),
                  child: const Text('Back'),
                )),
                const SizedBox(width: 12),
                Expanded(child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent,
                      foregroundColor: Colors.white),
                  onPressed: () async {
                    final nav       = Navigator.of(ctx);
                    final messenger = ScaffoldMessenger.of(ctx);
                    try {
                      await FirestoreService.updateOrderStatusTx(
                          o.id!, nextStatus,
                          expectedStatus: o.status,
                          byUid: _currentUid ?? '',
                          byName: _currentUserName ?? 'Staff');
                      if (gallonsToAtStation && o.gallonIds.isNotEmpty) {
                        await FirestoreService.updateGallonsAtStation(o.gallonIds);
                      }
                      if (nextStatus == 'Delivered' || nextStatus == 'Picked Up') {
                        if (o.isRefill) {
                          await FirestoreService.refillGallons(o.gallonIds);
                        } else {
                          await FirestoreService.autoRegisterGallons(
                            orderId:      o.id!,
                            customerId:   o.customerId,
                            customerName: o.customerName,
                            quantity:     o.quantity,
                          );
                        }
                      }
                      if (ctx.mounted) nav.pop();
                    } on StaleOrderException catch (e) {
                      if (ctx.mounted) {
                        nav.pop();
                        messenger.showSnackBar(SnackBar(
                          content: Text(friendlyError(e)),
                          backgroundColor: AppColors.warn,
                        ));
                      }
                    } catch (e) {
                      if (ctx.mounted) {
                        nav.pop();
                        messenger.showSnackBar(SnackBar(
                          content: Text(friendlyError(e)),
                          backgroundColor: AppColors.danger,
                        ));
                      }
                    }
                  },
                  child: Text(nextLabel),
                )),
              ]),
            ]),
          )),
        ),
      ),
    );
  }

  void _confirmDelete(BuildContext context, OrderModel o) {
    if (!Can.archive) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('${Can.roleName} cannot archive orders.')));
      return;
    }
    showArchiveDialog(context, type: 'order', id: o.id!, noun: 'order',
        label: '${o.displayId} · ${o.customerName} · ₱${o.amount.toStringAsFixed(0)}')
        .then((archived) {
      if (archived && mounted) {
        _history.refresh();
        _refreshTotals();
        _refreshKpis();
      }
    });
  }

  void _confirmCancel(BuildContext context, OrderModel o) async {
    final isPending = o.status == 'Pending';

    // Non-pending statuses require a reason picker first.
    String? reason;
    if (!isPending) {
      reason = await _pickCancelReason(context);
      if (reason == null || !context.mounted) return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        constraints: const BoxConstraints(maxWidth: 420),
        title: Row(children: [
          Icon(Icons.warning_amber, color: AppColors.danger, size: 22),
          const SizedBox(width: 8),
          Text('Cancel Order?',
              style: TextStyle(
                  color: AppColors.text,
                  fontSize: 16,
                  fontWeight: FontWeight.bold)),
        ]),
        content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${o.displayId} — ${o.customerName}',
                  style: TextStyle(
                      color: AppColors.text,
                      fontSize: 13,
                      fontWeight: FontWeight.w600)),
              if (reason != null) ...[
                const SizedBox(height: 6),
                Text('Reason: $reason',
                    style: TextStyle(color: AppColors.muted, fontSize: 12)),
              ],
              const SizedBox(height: 6),
              Text('This cannot be undone.',
                  style: TextStyle(color: AppColors.danger, fontSize: 12)),
            ]),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Back', style: TextStyle(color: AppColors.muted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.danger,
                foregroundColor: Colors.white,
                elevation: 0),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cancel Order'),
          ),
        ],
      ),
    );
    if (confirm != true || !context.mounted) return;

    final uid  = _currentUid      ?? '';
    final role = _currentRole     ?? 'staff';
    final name = _currentUserName ?? 'Staff';
    final gallonIdsToRestore = o.isRefill &&
            (o.status == 'Gallons Collected' ||
             o.status == 'Refilling' ||
             o.status == 'In Transit')
        ? o.gallonIds
        : <String>[];

    try {
      await FirestoreService.cancelOrderAndRestoreInventory(
        o.id!,
        cancelledByUid:    uid,
        cancelledByRole:   role,
        cancelledByName:   name,
        cancelReason:      reason ?? '',
        // Rewards: stamps + stock come back server-side (refundCancelledReward).
        inventoryItemName: o.isRefill || o.isReward
            ? null
            : (o.inventoryItemName ?? '5-Gallon Container'),
        qty:               o.quantity,
        refundDue:         o.paymentStatus == 'Paid' && !o.isReward,
        gallonIdsToRestore: gallonIdsToRestore,
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Cancel failed: ${friendlyError(e)}'),
          backgroundColor: AppColors.danger,
        ));
      }
    }
  }

  void _showOrderDetail(BuildContext context, OrderModel o) {
    NewOrderService.instance.markSeen();
    showDialog(
      context: context,
      builder: (_) => OrderDetailDialog(
        order: o,
        smsEnabled:     _smsEnabled,
        smsConfig:      _smsConfig,
        cancellerUid:   _currentUid      ?? '',
        cancellerRole:  _currentRole     ?? 'staff',
        cancellerName:  _currentUserName ?? 'Staff',
        currentContact: _customerMap[o.customerId]?['contact'] as String?,
      ),
    ).then((_) {
      // The dialog may have changed a finished order (payment, refund…).
      if (mounted) {
        _history.refresh();
        _refreshTotals();
      }
    });
  }

  void _showNewOrderDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => const _NewOrderDialog(),
    );
  }

  void _showQuickSaleDialog(BuildContext context) async {
    final order = await showDialog<OrderModel>(
      context: context,
      barrierDismissible: true,
      builder: (_) => const _QuickSaleDialog(),
    );
    if (order != null && context.mounted) {
      showDialog(
        context: context,
        builder: (_) => ReceiptDialog(order: order),
      );
    }
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Order Detail Dialog
// ═══════════════════════════════════════════════════════════════════════════

class OrderDetailDialog extends StatefulWidget {
  final OrderModel order;
  final bool smsEnabled;
  final Map<String, dynamic> smsConfig;
  final String cancellerUid;
  final String cancellerRole;
  final String cancellerName;
  // Current contact from the live customer doc; overrides the order snapshot when provided.
  final String? currentContact;
  const OrderDetailDialog({
    super.key,
    required this.order,
    this.smsEnabled    = false,
    this.smsConfig     = const {},
    this.cancellerUid  = '',
    this.cancellerRole = 'staff',
    this.cancellerName = 'Staff',
    this.currentContact,
  });
  @override
  State<OrderDetailDialog> createState() => _OrderDetailDialogState();
}

class _OrderDetailDialogState extends State<OrderDetailDialog> {
  bool _updatingStatus  = false;
  bool _updatingPayment = false;
  bool _cancelling      = false;
  bool _notifying       = false;
  bool _printingLabels  = false;
  Stream<QuerySnapshot>? _paymentLogStream;
  Stream<QuerySnapshot>? _smsLogStream;

  OrderModel get o => widget.order;

  @override
  void initState() {
    super.initState();
    if (o.id != null) {
      _paymentLogStream = FirestoreService.streamPaymentLog(o.id!);
      _smsLogStream     = FirestoreService.streamSmsLogByOrder(o.id!);
    }
  }

  List<String> get _statusSteps =>
      OrderFlow.stepsFor(o.type, o.isRefill);

  int get _stepIndex => _statusSteps.indexOf(o.status);

  Future<void> _handleNotify() async {
    final preview = buildSmsPreview(o, widget.smsConfig);
    if (preview == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: AppColors.border),
        ),
        constraints: const BoxConstraints(maxWidth: 420),
        title: Text('Send SMS to ${o.customerName.split(' ').first}?',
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
    if (confirmed != true || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    setState(() => _notifying = true);
    try {
      final result = await FirestoreService.notifyCustomerSms(o.id!);
      if (!mounted) return;
      setState(() => _notifying = false);
      final sent   = result['smsSent'] as bool? ?? false;
      final reason = result['reason']  as String?;
      if (sent) {
        messenger.showSnackBar(
            const SnackBar(content: Text('SMS sent successfully.')));
      } else {
        messenger.showSnackBar(SnackBar(
          content: Text(smsBlockReason(reason)),
          backgroundColor: AppColors.warn,
        ));
      }
    } catch (e) {
      if (mounted) setState(() => _notifying = false);
      messenger.showSnackBar(SnackBar(content: Text('SMS failed: ${friendlyError(e)}')));
    }
  }

  Future<void> _handlePrintLabels() async {
    if (o.gallonIds.isEmpty) return;
    setState(() => _printingLabels = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final snaps = await Future.wait(
        o.gallonIds.map((id) =>
            FirebaseFirestore.instance.collection('gallons').doc(id).get()),
      );
      final gallons = snaps
          .where((s) => s.exists)
          .map((s) => GallonModel.fromMap(s.id, s.data()!))
          .toList();
      if (gallons.isEmpty) {
        messenger.showSnackBar(const SnackBar(
            content: Text('No gallon data found to print.')));
        return;
      }
      await printGallonLabels(gallons);
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(
            content: Text('Print failed: ${friendlyError(e)}'),
            backgroundColor: AppColors.danger));
      }
    } finally {
      if (mounted) setState(() => _printingLabels = false);
    }
  }

  Widget _buildSmsSection(bool isCancelled) {
    final preview  = buildSmsPreview(o, widget.smsConfig);
    final canSend  = preview != null && !isCancelled;

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      // Section label
      Row(children: [
        Icon(Icons.sms_outlined, size: 13, color: AppColors.muted),
        const SizedBox(width: 5),
        Text('SMS', style: AppTextStyles.label.copyWith(color: AppColors.muted)),
      ]),
      const SizedBox(height: 10),

      // SMS history
      if (_smsLogStream != null)
        StreamBuilder<QuerySnapshot>(
          stream: _smsLogStream!,
          builder: (_, snap) {
            final docs = snap.data?.docs ?? [];
            if (docs.isEmpty) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text('No SMS sent for this order.',
                    style: TextStyle(fontSize: 12, color: AppColors.muted)),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: docs.map((doc) {
                final d       = doc.data() as Map<String, dynamic>;
                final success = d['success'] as bool?   ?? false;
                final manual  = d['manual']  as bool?   ?? false;
                final status  = d['status']  as String? ?? '—';
                final sentAt  = (d['sentAt'] as Timestamp?)?.toDate();
                final errMsg  = d['errorMessage'] as String?;
                final timeStr = sentAt != null ? _formatDate(sentAt) : '—';
                final outcome = smsOutcome(success, errMsg);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(children: [
                    Icon(
                      smsOutcomeIcon(outcome),
                      size: 13,
                      color: smsOutcomeColor(outcome),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$status · ${manual ? "Manual" : "Auto"}',
                            style: TextStyle(fontSize: 12, color: AppColors.text2),
                          ),
                          if (outcome != SmsOutcome.sent &&
                              errMsg != null && errMsg.isNotEmpty)
                            Text(
                              smsLogReason(errMsg),
                              style: TextStyle(
                                  fontSize: 11,
                                  color: smsOutcomeColor(outcome)),
                            ),
                        ],
                      ),
                    ),
                    Text(timeStr,
                        style: TextStyle(
                            fontSize: 10,
                            color: AppColors.muted,
                            fontFeatures: const [FontFeature('tnum')])),
                  ]),
                );
              }).toList(),
            );
          },
        ),

      // Send button (only for eligible statuses)
      if (canSend) ...[
        const SizedBox(height: 4),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _notifying ? null : _handleNotify,
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.accent,
              side: BorderSide(color: AppColors.accent.withValues(alpha: 0.5)),
              padding: const EdgeInsets.symmetric(vertical: 11),
            ),
            icon: _notifying
                ? SizedBox(
                    width: 14, height: 14,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: AppColors.accent))
                : const Icon(Icons.sms_outlined, size: 16),
            label: Text(
                _notifying ? 'Sending SMS…' : 'Send Update SMS',
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
        ),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final isPaid      = o.paymentStatus == 'Paid';
    final isCancelled = o.status == 'Cancelled';
    final isDelivered = o.status == 'Delivered' ||
                        o.status == 'Picked Up'  ||
                        o.status == 'Completed';

    final nextStatus = _orderNextStatus(o);
    final nextLabel  = _orderNextLabel(o, nextStatus);
    final nextIcon = switch (nextStatus) {
      'Confirmed'             => Icons.thumb_up_outlined,
      'On the Way to Pick Up' => Icons.directions_outlined,
      'Gallons Collected'     => Icons.inventory_2_outlined,
      'Refilling'             => Icons.water_drop_outlined,
      'In Transit'            => Icons.local_shipping_outlined,
      'Ready for Pickup'      => Icons.store_outlined,
      'Delivered'             => Icons.check_circle_outline,
      'Picked Up'             => Icons.shopping_bag_outlined,
      _                       => Icons.arrow_circle_right_outlined,
    };
    final nextColor      = _orderNextColor(o.status);
    final gallonsToStation = _orderGallonsToStation(o, nextStatus);

    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ── Dialog header ─────────────────────────────────────────
                Row(children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(Icons.receipt_long_outlined,
                        color: AppColors.accent, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(o.displayId, style: TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold,
                        color: AppColors.text, fontFeatures: const [FontFeature('tnum')])),
                    if (o.createdAt != null)
                      Text(_formatDate(o.createdAt!),
                          style: TextStyle(fontSize: 11, color: AppColors.muted)),
                  ])),
                  _statusBadge(o.status),
                  const SizedBox(width: 10),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.close, color: AppColors.muted, size: 18),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ]),
                const SizedBox(height: 20),
                Divider(color: AppColors.border, height: 1),
                const SizedBox(height: 20),

                // ── Info grid ─────────────────────────────────────────────
                _infoGrid(),
                const SizedBox(height: 20),

                // ── Status timeline ───────────────────────────────────────
                if (!isCancelled) ...[
                  _sectionLabel('Order Progress'),
                  const SizedBox(height: 12),
                  _statusTimeline(),
                  const SizedBox(height: 20),
                ],

                // ── Payment section ───────────────────────────────────────
                _sectionLabel('Payment'),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: isPaid
                        ? AppColors.accent2.withValues(alpha: 0.06)
                        : AppColors.danger.withValues(alpha: 0.06),
                    border: Border.all(
                        color: (isPaid ? AppColors.accent2 : AppColors.danger)
                            .withValues(alpha: 0.3)),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(children: [
                    Container(
                      width: 36, height: 36,
                      decoration: BoxDecoration(
                        color: (isPaid ? AppColors.accent2 : AppColors.danger)
                            .withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        isPaid ? Icons.check_circle : Icons.pending_actions,
                        color: isPaid ? AppColors.accent2 : AppColors.danger,
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(o.paymentMethod,
                          style: TextStyle(fontSize: 13, color: AppColors.text,
                              fontWeight: FontWeight.w600)),
                      if (o.gcashRefNumber != null &&
                          o.gcashRefNumber!.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppColors.accent.withValues(alpha: 0.10),
                            border: Border.all(
                                color: AppColors.accent.withValues(
                                    alpha: 0.35)),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.tag, size: 11, color: AppColors.accent),
                            const SizedBox(width: 4),
                            Text('Ref: ${o.gcashRefNumber}',
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.accent,
                                    fontFeatures: const [
                                      FontFeature('tnum')
                                    ])),
                          ]),
                        ),
                      ],
                      Text(isPaid ? 'Payment received' : paymentLabel(o),
                          style: TextStyle(fontSize: 11,
                              color: isPaid ? AppColors.accent2 : AppColors.danger)),
                    ])),
                    Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text(pesoFmt(o.amount),
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold,
                              color: AppColors.text,
                              fontFeatures: const [FontFeature('tnum')])),
                      Text('Paid ${pesoFmt(o.amountPaid)}',
                          style: TextStyle(fontSize: 11, color: AppColors.muted)),
                      Text('Due ${pesoFmt(o.balanceDue)}',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
                              color: isPaid ? AppColors.accent2 : AppColors.danger)),
                    ]),
                  ]),
                ),

                if (canCollectPayment(o, authorized: Can.takePayment)) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: _updatingPayment
                          ? null
                          : () async {
                              final navigator = Navigator.of(context);
                              setState(() => _updatingPayment = true);
                              final collected = await showCollectPaymentDialog(
                                context: context,
                                customerName: o.customerName,
                                orders: [o],
                              );
                              if (!mounted) return;
                              setState(() => _updatingPayment = false);
                              if (collected) navigator.pop(true);
                            },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.accent2,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                      ),
                      icon: _updatingPayment
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.payments_outlined, size: 16),
                      label: const Text('Collect Payment'),
                    ),
                  ),
                ],

                // Mark Paid / Mark Unpaid — visible regardless of delivery status
                if (!isCancelled && Can.takePayment &&
                    (isPaid || !isDebt(o))) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _updatingPayment
                          ? null
                          : () async {
                              final newStatus = isPaid ? 'Unpaid' : 'Paid';
                              final nav = Navigator.of(context);
                              final messenger = ScaffoldMessenger.of(context);
                              Future<void> guarded(Future<void> Function() f) async {
                                try {
                                  await f();
                                } catch (e) {
                                  messenger.showSnackBar(SnackBar(
                                      content: Text(friendlyError(e)),
                                      backgroundColor: AppColors.danger));
                                  if (mounted) setState(() => _updatingPayment = false);
                                  rethrow;
                                }
                              }

                              // GCash → Paid: collect ref number first.
                              if (o.paymentMethod == 'GCash' && newStatus == 'Paid') {
                                final ref = await confirmGcashPayment(context, o);
                                if (ref == null) return;
                                setState(() => _updatingPayment = true);
                                try {
                                  await guarded(() => FirestoreService.updateOrderPayment(
                                      o.id!, newStatus,
                                      byUid: widget.cancellerUid,
                                      byName: widget.cancellerName,
                                      gcashRefNumber: ref,
                                      paymentMethod: 'GCash'));
                                } catch (_) {
                                  return;
                                }
                                if (mounted) {
                                  setState(() => _updatingPayment = false);
                                  nav.pop();
                                }
                                return;
                              }

                              final ok = await confirmPaymentToggle(
                                  context, o, newStatus);
                              if (ok != true) return;
                              setState(() => _updatingPayment = true);
                              try {
                                await guarded(() => FirestoreService.updateOrderPayment(
                                    o.id!, newStatus,
                                    byUid: widget.cancellerUid,
                                    byName: widget.cancellerName));
                              } catch (_) {
                                return;
                              }
                              if (mounted) {
                                setState(() => _updatingPayment = false);
                                nav.pop();
                              }
                            },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: isPaid ? AppColors.muted : AppColors.accent2,
                        side: BorderSide(
                            color: (isPaid ? AppColors.muted : AppColors.accent2)
                                .withValues(alpha: 0.5)),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                      icon: _updatingPayment
                          ? SizedBox(width: 14, height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2,
                                  color: AppColors.accent2))
                          : Icon(isPaid ? Icons.undo : Icons.payments_outlined, size: 16),
                      label: Text(
                          isPaid
                              ? 'Mark as Unpaid'
                              : (o.paymentMethod == 'GCash'
                                  ? 'Verify & Mark as Paid'
                                  : 'Mark as Paid'),
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                    ),
                  ),
                ],

                // ── Payment history log ───────────────────────────────────
                if (_paymentLogStream != null)
                  StreamBuilder<QuerySnapshot>(
                    stream: _paymentLogStream!,
                    builder: (_, logSnap) {
                      if (logSnap.hasError) {
                        return Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text('Payment history could not be loaded.',
                              style: TextStyle(fontSize: 12, color: AppColors.danger)),
                        );
                      }
                      if (logSnap.connectionState == ConnectionState.waiting) {
                        return const Padding(
                          padding: EdgeInsets.only(top: 12),
                          child: LinearProgressIndicator(minHeight: 2),
                        );
                      }
                      final entries = logSnap.data?.docs ?? [];
                      if (entries.isEmpty) return const SizedBox.shrink();
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 14),
                          _sectionLabel('Payment History'),
                          const SizedBox(height: 8),
                          ...entries.map((doc) {
                            final d       = doc.data() as Map<String, dynamic>;
                            final status  = d['status']  as String? ?? '';
                            final rawName = d['byName']  as String?;
                            final byName  = (rawName != null && rawName.isNotEmpty)
                                ? rawName
                                : (d['by'] as String? ?? '—');
                            final at      = (d['at'] as Timestamp?)?.toDate();
                            final method  = d['method'] as String?;
                            final amount  = (d['amount'] as num?)?.toDouble();
                            final remaining = (d['remainingAfter'] as num?)?.toDouble();
                            final reference = d['referenceId'] as String?;
                            final verification = d['verificationState'] as String?;
                            final settlement = d['settlement'] as String? ?? status;
                            final wasPaid = status == 'Paid' || settlement == 'Full';
                            final title = status == 'PendingAcknowledged'
                                ? 'Delivered with payment pending by $byName'
                                : amount != null
                                    ? '$settlement ${method ?? 'payment'} · ${pesoFmt(amount)}'
                                    : 'Marked $status by $byName';
                            return Container(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              decoration: BoxDecoration(
                                border: Border(bottom: BorderSide(
                                    color: AppColors.border, width: 0.5)),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(
                                    wasPaid
                                        ? Icons.check_circle_outline
                                        : status == 'PendingAcknowledged'
                                            ? Icons.pending_outlined
                                            : Icons.undo,
                                    size: 13,
                                    color: wasPaid
                                        ? AppColors.accent2
                                        : AppColors.warn,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                          title,
                                          style: TextStyle(fontSize: 12,
                                              color: AppColors.text2),
                                          overflow: TextOverflow.ellipsis),
                                      if (amount != null)
                                        Text(
                                          [
                                            'Recorded by $byName',
                                            if (remaining != null)
                                              'remaining ${pesoFmt(remaining)}',
                                            if (verification != null && verification.isNotEmpty)
                                              verification,
                                            if (reference != null && reference.isNotEmpty)
                                              'ref $reference',
                                          ].join(' · '),
                                          style: TextStyle(fontSize: 10, color: AppColors.muted),
                                        ),
                                      if (at != null)
                                        Text(_formatDate(at),
                                            style: TextStyle(fontSize: 10,
                                                color: AppColors.muted,
                                                fontFeatures: const [FontFeature('tnum')])),
                                    ],
                                  )),
                                ],
                              ),
                            );
                          }),
                        ],
                      );
                    },
                  ),

                // ── Print labels (refill orders only) ────────────────────
                if (o.isRefill && o.gallonIds.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Divider(color: AppColors.border, height: 1),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _printingLabels ? null : _handlePrintLabels,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.accent,
                        side: BorderSide(
                            color: AppColors.accent.withValues(alpha: 0.5)),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                      icon: _printingLabels
                          ? SizedBox(
                              width: 14, height: 14,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: AppColors.accent))
                          : const Icon(Icons.print_outlined, size: 16),
                      label: Text(
                        'Print Gallon Labels (${o.gallonIds.length})',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ],

                const SizedBox(height: 20),
                Divider(color: AppColors.border, height: 1),
                const SizedBox(height: 16),

                // ── Action footer ─────────────────────────────────────────
                if (!isCancelled && !isDelivered && nextLabel.isNotEmpty) ...[
                  // Payment gate: forced choice when completing an unpaid order
                  if ((nextStatus == 'Delivered' || nextStatus == 'Picked Up') && !isPaid) ...[
                    Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.warn.withValues(alpha: 0.08),
                        border: Border.all(color: AppColors.warn.withValues(alpha: 0.35)),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(children: [
                        Icon(Icons.payments_outlined, size: 14, color: AppColors.warn),
                        const SizedBox(width: 8),
                        Expanded(child: Text(
                          'Payment of ₱${o.amount.toStringAsFixed(0)} unpaid — choose:',
                          style: TextStyle(fontSize: 12, color: AppColors.warn,
                              fontWeight: FontWeight.w500),
                        )),
                      ]),
                    ),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: _updatingStatus ? null : () async {
                          setState(() => _updatingStatus = true);
                          final nav = Navigator.of(context);
                          final messenger = ScaffoldMessenger.of(context);
                          try {
                            await FirestoreService.completeDeliveryAndPay(
                              o.id!, nextStatus,
                              byUid: widget.cancellerUid, byName: widget.cancellerName,
                              expectedStatus: o.status);
                          } on StaleOrderException catch (e) {
                            if (!mounted) return;
                            setState(() => _updatingStatus = false);
                            messenger.showSnackBar(SnackBar(
                              content: Text(friendlyError(e)),
                              backgroundColor: AppColors.warn,
                            ));
                            return;
                          }
                          if (gallonsToStation && o.gallonIds.isNotEmpty) await FirestoreService.updateGallonsAtStation(o.gallonIds);
                          if (nextStatus == 'Delivered' || nextStatus == 'Picked Up') {
                            if (o.isRefill) {
                              await FirestoreService.refillGallons(o.gallonIds);
                            } else {
                              await FirestoreService.autoRegisterGallons(
                                orderId: o.id!, customerId: o.customerId,
                                customerName: o.customerName, quantity: o.quantity,
                              );
                            }
                          }
                          if (mounted) { setState(() => _updatingStatus = false); nav.pop(); }
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.accent2,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        icon: _updatingStatus
                            ? const SizedBox(width: 15, height: 15,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.check_circle_outline, size: 15),
                        label: const Text('Payment Received — Paid + Delivered',
                            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _updatingStatus ? null : () async {
                          setState(() => _updatingStatus = true);
                          final nav = Navigator.of(context);
                          final messenger = ScaffoldMessenger.of(context);
                          try {
                            await FirestoreService.completeDeliveryPaymentPending(
                              o.id!, nextStatus,
                              byUid: widget.cancellerUid, byName: widget.cancellerName,
                              expectedStatus: o.status);
                          } on StaleOrderException catch (e) {
                            if (!mounted) return;
                            setState(() => _updatingStatus = false);
                            messenger.showSnackBar(SnackBar(
                              content: Text(friendlyError(e)),
                              backgroundColor: AppColors.warn,
                            ));
                            return;
                          }
                          if (gallonsToStation && o.gallonIds.isNotEmpty) await FirestoreService.updateGallonsAtStation(o.gallonIds);
                          if (nextStatus == 'Delivered' || nextStatus == 'Picked Up') {
                            if (o.isRefill) {
                              await FirestoreService.refillGallons(o.gallonIds);
                            } else {
                              await FirestoreService.autoRegisterGallons(
                                orderId: o.id!, customerId: o.customerId,
                                customerName: o.customerName, quantity: o.quantity,
                              );
                            }
                          }
                          if (mounted) { setState(() => _updatingStatus = false); nav.pop(); }
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.warn,
                          side: BorderSide(color: AppColors.warn.withValues(alpha: 0.5)),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        icon: _updatingStatus
                            ? SizedBox(width: 15, height: 15,
                                child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.warn))
                            : const Icon(Icons.pending_outlined, size: 15),
                        label: const Text('Deliver — Keep Payment Pending',
                            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                      ),
                    ),
                  ] else ...[
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: _updatingStatus
                            ? null
                            : () async {
                                setState(() => _updatingStatus = true);
                                final nav       = Navigator.of(context);
                                final messenger = ScaffoldMessenger.of(context);
                                try {
                                  await FirestoreService.updateOrderStatusTx(
                                      o.id!, nextStatus,
                                      expectedStatus: o.status,
                                      byUid: widget.cancellerUid,
                                      byName: widget.cancellerName);
                                  if (gallonsToStation && o.gallonIds.isNotEmpty) {
                                    await FirestoreService.updateGallonsAtStation(o.gallonIds);
                                  }
                                  if (nextStatus == 'Delivered' ||
                                      nextStatus == 'Picked Up') {
                                    if (o.isRefill) {
                                      await FirestoreService.refillGallons(
                                          o.gallonIds);
                                    } else {
                                      await FirestoreService.autoRegisterGallons(
                                        orderId:      o.id!,
                                        customerId:   o.customerId,
                                        customerName: o.customerName,
                                        quantity:     o.quantity,
                                      );
                                    }
                                  }
                                  if (mounted) { setState(() => _updatingStatus = false); nav.pop(); }
                                } on StaleOrderException catch (e) {
                                  if (mounted) {
                                    setState(() => _updatingStatus = false);
                                    nav.pop();
                                    messenger.showSnackBar(SnackBar(
                                      content: Text(friendlyError(e)),
                                      backgroundColor: AppColors.warn,
                                    ));
                                  }
                                } catch (e) {
                                  if (mounted) {
                                    setState(() => _updatingStatus = false);
                                    messenger.showSnackBar(SnackBar(
                                      content: Text(friendlyError(e)),
                                      backgroundColor: AppColors.danger,
                                    ));
                                  }
                                }
                              },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: nextColor,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                        ),
                        icon: _updatingStatus
                            ? const SizedBox(
                                width: 16, height: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white))
                            : Icon(nextIcon, size: 16),
                        label: Text(nextLabel,
                            style: const TextStyle(fontWeight: FontWeight.w600)),
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                ],

                // ── SMS section (history + send) ─────────────────────────
                if (widget.smsEnabled) ...[
                  const SizedBox(height: 14),
                  Divider(color: AppColors.border, height: 1),
                  const SizedBox(height: 14),
                  _buildSmsSection(isCancelled),
                ],

                if (!isCancelled && !isDelivered && Can.setStatus('Cancelled'))
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      onPressed: _cancelling ? null : () async {
                        // Capture before any await so context is never used
                        // across an async gap without a fresh mounted guard.
                        final nav       = Navigator.of(context);
                        final messenger = ScaffoldMessenger.of(context);

                        final isPending = o.status == 'Pending';
                        String? reason;
                        if (!isPending) {
                          reason = await _pickCancelReason(context);
                          if (reason == null) return;
                          if (!mounted) return;
                        }

                        if (!context.mounted) return;
                        final confirm =
                            await _confirmCancelInDialog(context, reason);
                        if (confirm != true) return;
                        if (!mounted) return;

                        setState(() => _cancelling = true);
                        try {
                          final gallonIdsToRestore = o.isRefill &&
                                  (o.status == 'Gallons Collected' ||
                                   o.status == 'Refilling' ||
                                   o.status == 'In Transit')
                              ? o.gallonIds
                              : <String>[];

                          await FirestoreService.cancelOrderAndRestoreInventory(
                            o.id!,
                            cancelledByUid:    widget.cancellerUid,
                            cancelledByRole:   widget.cancellerRole,
                            cancelledByName:   widget.cancellerName,
                            cancelReason:      reason ?? '',
                            inventoryItemName: o.isRefill || o.isReward
                                ? null
                                : (o.inventoryItemName ?? '5-Gallon Container'),
                            qty:               o.quantity,
                            refundDue:         o.paymentStatus == 'Paid' && !o.isReward,
                            gallonIdsToRestore: gallonIdsToRestore,
                          );
                          if (mounted) nav.pop();
                        } catch (e) {
                          if (mounted) {
                            setState(() => _cancelling = false);
                            messenger.showSnackBar(SnackBar(
                              content: Text('Cancel failed: ${friendlyError(e)}'),
                              backgroundColor: AppColors.danger,
                            ));
                          }
                        }
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.danger,
                        backgroundColor: AppColors.danger.withValues(alpha: 0.08),
                        side: BorderSide(
                            color: AppColors.danger.withValues(alpha: 0.4)),
                        padding: const EdgeInsets.symmetric(vertical: 11),
                      ),
                      child: _cancelling
                          ? SizedBox(
                              width: 14, height: 14,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: AppColors.danger))
                          : const Text('Cancel Order',
                              style: TextStyle(fontWeight: FontWeight.w600)),
                    ),
                  ),

                if (isCancelled)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.danger.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(children: [
                          Icon(Icons.cancel_outlined,
                              size: 14, color: AppColors.danger),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              o.cancelledByRole == 'customer'
                                  ? 'Cancelled by customer'
                                  : o.cancelledByName != null &&
                                          o.cancelledByName!.isNotEmpty
                                      ? 'Cancelled by ${o.cancelledByName}'
                                      : 'This order has been cancelled',
                              style: TextStyle(
                                  fontSize: 12,
                                  color: AppColors.danger,
                                  fontWeight: FontWeight.w600)),
                          ),
                        ]),
                        if (o.cancelledAt != null) ...[
                          const SizedBox(height: 2),
                          Padding(
                            padding: const EdgeInsets.only(left: 20),
                            child: Text(
                              _formatDate(o.cancelledAt!),
                              style: TextStyle(
                                  fontSize: 11,
                                  color: AppColors.danger
                                      .withValues(alpha: 0.7)),
                            ),
                          ),
                        ],
                        if (o.cancelReason != null &&
                            o.cancelReason!.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Padding(
                            padding: const EdgeInsets.only(left: 20),
                            child: Text(
                              'Reason: ${o.cancelReason}',
                              style: TextStyle(
                                  fontSize: 11, color: AppColors.danger),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),

                if (isDelivered && isPaid) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.accent2.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Icon(Icons.check_circle_outline, size: 14, color: AppColors.accent2),
                      const SizedBox(width: 6),
                      Text(
                        o.status == 'Picked Up'
                            ? 'Order picked up & payment received'
                            : o.status == 'Completed'
                                ? 'Walk-in order completed & payment received'
                                : 'Order delivered & payment received',
                        style: TextStyle(fontSize: 12, color: AppColors.accent2)),
                    ]),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(context);
                        showDialog(
                          context: context,
                          builder: (_) => ReceiptDialog(order: o),
                        );
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.accent2,
                        side: BorderSide(color: AppColors.accent2.withValues(alpha: 0.5)),
                        padding: const EdgeInsets.symmetric(vertical: 11),
                      ),
                      icon: const Icon(Icons.receipt_outlined, size: 16),
                      label: const Text('Print Receipt / Invoice',
                          style: TextStyle(fontWeight: FontWeight.w600)),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── Sub-widgets ──────────────────────────────────────────────────────────

  Widget _infoGrid() => Column(children: [
    Row(children: [
      Expanded(child: _infoTile(
          'Customer',
          '${o.customerName}\n${CustomerModel.subLine(o.customerId, widget.currentContact ?? o.customerContact)}',
          icon: Icons.person_outline)),
      const SizedBox(width: 12),
      Expanded(child: _infoTile('Contact', widget.currentContact ?? o.customerContact,
          icon: Icons.phone_outlined)),
    ]),
    const SizedBox(height: 10),
    Row(children: [
      Expanded(child: _infoTile('Order Type', o.type,
          icon: o.type == 'Delivery'
              ? Icons.delivery_dining : Icons.storefront)),
      const SizedBox(width: 12),
      Expanded(child: _infoTile('Quantity', '${o.quantity} gallon${o.quantity > 1 ? "s" : ""}',
          icon: Icons.water_drop_outlined)),
    ]),
    if (o.gallonCodes.isNotEmpty) ...[
      const SizedBox(height: 10),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.water_drop_outlined, size: 13, color: AppColors.muted),
            const SizedBox(width: 8),
            Text('Gallons (${o.gallonCodes.length})',
                style: TextStyle(fontSize: 9, color: AppColors.muted,
                    letterSpacing: 0.4, fontWeight: FontWeight.w500)),
          ]),
          const SizedBox(height: 6),
          Wrap(spacing: 5, runSpacing: 4, children: [
            for (final c in o.gallonCodes)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.accent2.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: AppColors.accent2.withValues(alpha: 0.3)),
                ),
                child: Text(c,
                    style: TextStyle(fontSize: 10, color: AppColors.accent2,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature('tnum')])),
              ),
          ]),
        ]),
      ),
    ],
    if (o.address.isNotEmpty) ...[
      const SizedBox(height: 10),
      _infoTile('Delivery Address', o.address, icon: Icons.location_on_outlined),
      if (o.landmark.isNotEmpty) ...[
        const SizedBox(height: 8),
        _infoTile('Landmark / Directions', o.landmark,
            icon: Icons.place_outlined),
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
    ],
    if (customerNoteOf(o).isNotEmpty) ...[
      const SizedBox(height: 10),
      _infoTile('Notes', o.notes!, icon: Icons.notes_outlined),
    ],
    if (o.paymentMethod == 'GCash' &&
        o.gcashRefNumber != null &&
        o.gcashRefNumber!.isNotEmpty) ...[
      const SizedBox(height: 10),
      _infoTile('GCash Ref #', o.gcashRefNumber!, icon: Icons.tag),
    ],
    if (hasGcashAdjustment(o)) GcashOrderActions(order: o),
    if (o.paymentStatus == 'Paid' &&
        o.paidByName != null &&
        o.paidByName!.isNotEmpty) ...[
      const SizedBox(height: 10),
      _infoTile(
        'Payment Verified By',
        o.paidAt != null
            ? '${o.paidByName!} · ${_formatDate(o.paidAt!)}'
            : o.paidByName!,
        icon: Icons.verified_outlined,
      ),
    ],
    if (o.customerConfirmedAt != null) ...[
      const SizedBox(height: 10),
      _infoTile(
        'Customer Confirmed Receipt',
        _formatDate(o.customerConfirmedAt!),
        icon: Icons.check_circle_outline_rounded,
      ),
    ],
  ]);

  Widget _infoTile(String label, String value, {required IconData icon}) =>
      Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(children: [
          Icon(icon, size: 13, color: AppColors.muted),
          const SizedBox(width: 8),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(fontSize: 9, color: AppColors.muted,
                letterSpacing: 0.4, fontWeight: FontWeight.w500)),
            const SizedBox(height: 2),
            Text(value, style: TextStyle(fontSize: 12, color: AppColors.text,
                fontWeight: FontWeight.w500),
                overflow: TextOverflow.ellipsis, maxLines: 2),
          ])),
        ]),
      );

  Widget _statusTimeline() {
    return LayoutBuilder(builder: (context, constraints) {
      // Compact fallback: icon row + current step label, no text under each icon.
      // Triggers below 380 px (phone dialogs / narrow panes).
      if (constraints.maxWidth < 380) {
        return _statusTimelineCompact();
      }
      return Row(children: List.generate(_statusSteps.length, (i) {
        final step   = _statusSteps[i];
        final done   = _stepIndex >= i;
        final active = _stepIndex == i;
        final color  = done ? AppColors.accent2 : AppColors.border;

        return Expanded(child: Row(children: [
          Expanded(child: Column(children: [
            Container(
              width: 28, height: 28,
              decoration: BoxDecoration(
                color: done ? color.withValues(alpha: 0.15) : AppColors.surface2,
                shape: BoxShape.circle,
                border: Border.all(color: color, width: active ? 2 : 1),
              ),
              child: Icon(
                done ? Icons.check : _stepIcon(step),
                size: 13,
                color: done ? color : AppColors.muted,
              ),
            ),
            const SizedBox(height: 4),
            SizedBox(
              width: double.infinity,
              height: 28,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  step,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 9,
                      color: active
                          ? AppColors.text
                          : (done ? AppColors.accent2 : AppColors.muted),
                      fontWeight:
                          active ? FontWeight.w600 : FontWeight.normal),
                ),
              ),
            ),
          ])),
          if (i < _statusSteps.length - 1)
            Expanded(child: Container(
              height: 1,
              margin: const EdgeInsets.only(bottom: 18),
              color: _stepIndex > i ? AppColors.accent2 : AppColors.border,
            )),
        ]));
      }));
    });
  }

  Widget _statusTimelineCompact() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: List.generate(_statusSteps.length, (i) {
          final done   = _stepIndex >= i;
          final active = _stepIndex == i;
          final color  = done ? AppColors.accent2 : AppColors.border;
          return Expanded(child: Row(children: [
            Expanded(child: Center(child: Container(
              width: 24, height: 24,
              decoration: BoxDecoration(
                color: done ? color.withValues(alpha: 0.15) : AppColors.surface2,
                shape: BoxShape.circle,
                border: Border.all(color: color, width: active ? 2 : 1),
              ),
              child: Icon(
                done ? Icons.check : _stepIcon(_statusSteps[i]),
                size: 11,
                color: done ? color : AppColors.muted,
              ),
            ))),
            if (i < _statusSteps.length - 1)
              Expanded(child: Container(
                height: 1,
                color: _stepIndex > i ? AppColors.accent2 : AppColors.border,
              )),
          ]));
        })),
        if (_stepIndex >= 0) ...[
          const SizedBox(height: 6),
          Text(
            _statusSteps[_stepIndex],
            style: TextStyle(
                fontSize: 11,
                color: AppColors.text2,
                fontWeight: FontWeight.w500),
          ),
        ],
      ],
    );
  }

  IconData _stepIcon(String step) => switch (step) {
    'Confirmed'        => Icons.thumb_up_outlined,
    'In Transit'       => Icons.local_shipping_outlined,
    'Delivered'        => Icons.check_circle_outline,
    'Ready for Pickup' => Icons.storefront_outlined,
    'Picked Up'        => Icons.check_circle_outline,
    'Completed'        => Icons.check_circle_outline,
    _                  => Icons.circle_outlined,
  };

  Widget _sectionLabel(String text) => Text(text.toUpperCase(),
      style: TextStyle(fontSize: 10, color: AppColors.muted,
          fontWeight: FontWeight.w700, letterSpacing: 0.8));

  Widget _statusBadge(String status) {
    final color = switch (status) {
      'Delivered'  => AppColors.accent2,
      'In Transit' => AppColors.accent,
      'Confirmed'  => AppColors.warn,
      'Cancelled'  => AppColors.danger,
      _            => AppColors.muted,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        border: Border.all(color: color.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(status, style: TextStyle(
          fontSize: 11, color: color, fontWeight: FontWeight.w700)),
    );
  }

  String _formatDate(DateTime dt) {
    const months = ['Jan','Feb','Mar','Apr','May','Jun',
                    'Jul','Aug','Sep','Oct','Nov','Dec'];
    final h = dt.hour > 12 ? dt.hour - 12 : (dt.hour == 0 ? 12 : dt.hour);
    final m = dt.minute.toString().padLeft(2, '0');
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year}  $h:$m $ampm';
  }

  Future<bool?> _confirmCancelInDialog(BuildContext context, String? reason) =>
      showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.surface,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          constraints: const BoxConstraints(maxWidth: 420),
          title: Text('Cancel Order?',
              style: TextStyle(color: AppColors.text, fontSize: 16)),
          content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${o.displayId} — ${o.customerName}',
                    style: TextStyle(
                        color: AppColors.text,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
                if (reason != null && reason.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text('Reason: $reason',
                      style:
                          TextStyle(color: AppColors.muted, fontSize: 12)),
                ],
                const SizedBox(height: 6),
                Text('This cannot be undone.',
                    style: TextStyle(color: AppColors.danger, fontSize: 12)),
              ]),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('Back', style: TextStyle(color: AppColors.muted)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.danger,
                  foregroundColor: Colors.white,
                  elevation: 0),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Cancel Order'),
            ),
          ],
        ),
      );
}

// ═══════════════════════════════════════════════════════════════════════════
// New Order Dialog
// ═══════════════════════════════════════════════════════════════════════════

class _NewOrderDialog extends StatefulWidget {
  const _NewOrderDialog();
  @override
  State<_NewOrderDialog> createState() => _NewOrderDialogState();
}

class _NewOrderDialogState extends State<_NewOrderDialog> {
  List<CustomerModel> _customers = [];
  CustomerModel? _selectedCustomer;
  String _orderCategory = 'New Gallon'; // 'New Gallon' | 'Refill'
  String _type = 'Delivery';
  String _paymentMethod = 'Cash';
  int _quantity = 1;
  bool _loading = false;
  bool _saving = false;
  String? _error;

  // Refill — gallons belonging to the selected customer
  List<Map<String, dynamic>> _customerGallons = [];
  bool _gallonsLoading = false;

  final _addressCtrl = TextEditingController();
  final _notesCtrl   = TextEditingController();

  double get _refillPrice    => FirestoreService.pricingNotifier.value.refillPrice;
  double get _newGallonPrice => FirestoreService.pricingNotifier.value.newGallonPrice;

  @override
  void initState() {
    super.initState();
    FirestoreService.pricingNotifier.addListener(_onPricing);
    _loadCustomers();
  }

  @override
  void dispose() {
    FirestoreService.pricingNotifier.removeListener(_onPricing);
    _addressCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  void _onPricing() => setState(() {});

  Future<void> _loadCustomers() async {
    setState(() => _loading = true);
    final snap = await FirestoreService.customers.get();
    setState(() {
      _customers = snap.docs
          .map((d) => CustomerModel.fromMap(d.id, d.data() as Map<String, dynamic>))
          .toList();
      _loading = false;
    });
  }

  double get _unitPrice =>
      _orderCategory == 'Refill' ? _refillPrice : _newGallonPrice;

  Future<void> _loadCustomerGallons(String customerId) async {
    setState(() => _gallonsLoading = true);
    try {
      final snap = await FirestoreService.gallons
          .where('customerId', isEqualTo: customerId)
          .get();
      setState(() {
        _customerGallons = snap.docs
            .map((d) => {'id': d.id, ...d.data() as Map<String, dynamic>})
            .toList();
        _gallonsLoading = false;
      });
    } catch (_) {
      setState(() => _gallonsLoading = false);
    }
  }

  Future<void> _submit() async {
    if (_selectedCustomer == null) {
      setState(() => _error = 'Please select a customer.');
      return;
    }
    if (_type == 'Delivery' && _addressCtrl.text.trim().isEmpty) {
      setState(() => _error = 'Please enter the delivery address.');
      return;
    }
    setState(() { _saving = true; _error = null; });
    try {
      // Only deduct a container for new gallon orders — refills use the
      // customer's existing gallon.
      if (_orderCategory == 'New Gallon') {
        await FirestoreService.deductInventoryByName('5-Gallon Container', _quantity);
      }
      final addr = _addressCtrl.text.trim();
      await FirestoreService.addOrder(OrderModel(
        customerId:      _selectedCustomer!.id!,
        customerName:    _selectedCustomer!.fullName,
        customerContact: _selectedCustomer!.contact,
        address:         _type == 'Pick-up' && addr.isEmpty ? 'Pick-up — Station' : addr,
        quantity:        _quantity,
        amount:          _quantity * _unitPrice,
        orderCategory:     _orderCategory,
        type:              _type,
        paymentMethod:     _paymentMethod,
        paymentStatus:     'Unpaid',
        status:            'Pending',
        notes:             _notesCtrl.text.trim(),
        inventoryItemName: _orderCategory == 'New Gallon' ? '5-Gallon Container' : null,
        householdId:       _selectedCustomer!.householdId,
      ).toMap());
      if (mounted) Navigator.pop(context);
    } catch (e) {
      setState(() => _error = 'Error: ${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final price = _unitPrice;
    final total = _quantity * price;

    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Text('New Order', style: TextStyle(
                    color: AppColors.text, fontSize: 16,
                    fontWeight: FontWeight.bold)),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(Icons.close, color: AppColors.muted, size: 18),
                  padding: EdgeInsets.zero, constraints: const BoxConstraints(),
                ),
              ]),
              const SizedBox(height: 20),

              // ── Order Category ─────────────────────────────────────────
              _label('Order Category'),
              const SizedBox(height: 4),
              Row(children: ['New Gallon', 'Refill'].map((cat) {
                final active = _orderCategory == cat;
                final isRefill = cat == 'Refill';
                return Expanded(child: GestureDetector(
                  onTap: () {
                    setState(() {
                      _orderCategory = cat;
                      _customerGallons = [];
                    });
                    if (isRefill && _selectedCustomer != null) {
                      _loadCustomerGallons(_selectedCustomer!.id!);
                    }
                  },
                  child: Container(
                    margin: EdgeInsets.only(right: !isRefill ? 8 : 0),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: active
                          ? (isRefill ? AppColors.accent2 : AppColors.accent)
                          : AppColors.surface2,
                      border: Border.all(color: active
                          ? (isRefill ? AppColors.accent2 : AppColors.accent)
                          : AppColors.border),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Icon(isRefill ? Icons.recycling : Icons.add_circle_outline,
                          size: 14,
                          color: active ? Colors.white : AppColors.muted),
                      const SizedBox(width: 6),
                      Text(cat, style: TextStyle(fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: active ? Colors.white : AppColors.muted)),
                    ]),
                  ),
                ));
              }).toList()),
              const SizedBox(height: 8),

              // Refill info banner
              if (_orderCategory == 'Refill')
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: AppColors.accent2.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: AppColors.accent2.withValues(alpha: 0.25)),
                  ),
                  child: Row(children: [
                    Icon(Icons.info_outline, size: 12, color: AppColors.accent2),
                    const SizedBox(width: 6),
                    Expanded(child: Text(
                      'Refill — customer brings their own gallon. '
                      'No container will be deducted from inventory.',
                      style: TextStyle(fontSize: 10, color: AppColors.accent2),
                    )),
                  ]),
                ),
              const SizedBox(height: 12),

              _label('Customer'),
              const SizedBox(height: 4),
              _loading
                  ? Center(child: CircularProgressIndicator(color: AppColors.accent))
                  : DropdownButtonFormField<CustomerModel>(
                      initialValue: _selectedCustomer,
                      dropdownColor: AppColors.surface2,
                      style: TextStyle(color: AppColors.text, fontSize: 13),
                      hint: Text('Select customer',
                          style: TextStyle(color: AppColors.muted, fontSize: 12)),
                      decoration: _inputDeco(),
                      items: _customers.map((c) => DropdownMenuItem(
                        value: c,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(c.fullName,
                                style: TextStyle(
                                    color: AppColors.text, fontSize: 13)),
                            Text(CustomerModel.subLine(c.id, c.contact),
                                style: AppTextStyles.labelMd.copyWith(
                                    color: AppColors.text2)),
                          ],
                        ),
                      )).toList(),
                      onChanged: (c) {
                        setState(() {
                          _selectedCustomer = c;
                          _customerGallons = [];
                          if (c != null && _addressCtrl.text.isEmpty) {
                            _addressCtrl.text = c.address;
                          }
                        });
                        if (c != null && _orderCategory == 'Refill') {
                          _loadCustomerGallons(c.id!);
                        }
                      },
                    ),

              // ── Registered gallons (Refill only) ──────────────────────
              if (_orderCategory == 'Refill' && _selectedCustomer != null) ...[
                const SizedBox(height: 10),
                _label('Customer\'s Registered Gallons'),
                const SizedBox(height: 4),
                if (_gallonsLoading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: LinearProgressIndicator(),
                  )
                else if (_customerGallons.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.warn.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppColors.warn.withValues(alpha: 0.3)),
                    ),
                    child: Row(children: [
                      Icon(Icons.warning_amber, size: 14, color: AppColors.warn),
                      const SizedBox(width: 8),
                      Expanded(child: Text(
                        'No gallons registered for this customer. '
                        'Consider using "New Gallon" instead.',
                        style: TextStyle(fontSize: 11, color: AppColors.warn),
                      )),
                    ]),
                  )
                else
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: _customerGallons.map((g) {
                      final code = g['gallonCode'] as String? ?? g['id'] as String;
                      final status = g['status'] as String? ?? '';
                      return Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: AppColors.accent2.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(
                              color: AppColors.accent2.withValues(alpha: 0.35)),
                        ),
                        child: Text('$code  ·  $status',
                            style: TextStyle(
                                fontSize: 11, color: AppColors.accent2,
                                fontFeatures: const [FontFeature('tnum')])),
                      );
                    }).toList(),
                  ),
              ],
              const SizedBox(height: 12),

              _label('Dispatch Type'),
              const SizedBox(height: 4),
              Row(children: ['Delivery', 'Pick-up'].map((t) {
                final active = _type == t;
                return Expanded(child: GestureDetector(
                  onTap: () => setState(() => _type = t),
                  child: Container(
                    margin: EdgeInsets.only(right: t == 'Delivery' ? 8 : 0),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: active ? AppColors.accent : AppColors.surface2,
                      border: Border.all(
                          color: active ? AppColors.accent : AppColors.border),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Icon(t == 'Delivery' ? Icons.delivery_dining : Icons.shopping_bag_outlined,
                          size: 14,
                          color: active ? Colors.white : AppColors.muted),
                      const SizedBox(width: 6),
                      Text(t, style: TextStyle(fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: active ? Colors.white : AppColors.muted)),
                    ]),
                  ),
                ));
              }).toList()),
              const SizedBox(height: 12),

              _label('Quantity (Gallons)'),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  border: Border.all(color: AppColors.border),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(children: [
                  _qtyBtn(Icons.remove,
                      () { if (_quantity > 1) setState(() => _quantity--); }),
                  const SizedBox(width: 16),
                  Text('$_quantity', style: TextStyle(fontSize: 18,
                      fontWeight: FontWeight.bold, color: AppColors.text)),
                  const SizedBox(width: 16),
                  _qtyBtn(Icons.add, () {
                    if (_quantity < 99) setState(() => _quantity++);
                  }),
                  const Spacer(),
                  Text('₱${price.toStringAsFixed(0)} × $_quantity = ',
                      style: TextStyle(fontSize: 11, color: AppColors.muted)),
                  Text('₱${total.toStringAsFixed(0)}',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold,
                          color: AppColors.accent2)),
                ]),
              ),
              const SizedBox(height: 12),

              _label(_type == 'Delivery' ? 'Delivery Address' : 'Address (optional)'),
              const SizedBox(height: 4),
              TextField(
                controller: _addressCtrl,
                maxLines: 2,
                maxLength: 200,
                style: TextStyle(fontSize: 13, color: AppColors.text),
                decoration: _inputDeco(hint: 'Enter address')
                    .copyWith(counterText: ''),
              ),
              const SizedBox(height: 12),

              _label('Payment Method'),
              const SizedBox(height: 4),
              Row(children: ['Cash', 'GCash'].map((m) {
                final active = _paymentMethod == m;
                return Expanded(child: GestureDetector(
                  onTap: () => setState(() => _paymentMethod = m),
                  child: Container(
                    margin: EdgeInsets.only(right: m != 'GCash' ? 8 : 0),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    decoration: BoxDecoration(
                      color: active ? AppColors.accent2 : AppColors.surface2,
                      border: Border.all(
                          color: active ? AppColors.accent2 : AppColors.border),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(m, textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600,
                            color: active ? Colors.white : AppColors.muted)),
                  ),
                ));
              }).toList()),

              // Payment note
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Row(children: [
                  Icon(Icons.info_outline, size: 12, color: AppColors.muted),
                  const SizedBox(width: 6),
                  Text(
                    _paymentMethod == 'Cash'
                        ? 'Cash orders are marked as Paid immediately.'
                        : 'GCash orders start as Unpaid — verify the reference number before marking paid.',
                    style: TextStyle(fontSize: 10, color: AppColors.muted),
                  ),
                ]),
              ),
              const SizedBox(height: 12),

              _label('Notes (Optional)'),
              const SizedBox(height: 4),
              TextField(
                controller: _notesCtrl,
                maxLength: 200,
                style: TextStyle(fontSize: 13, color: AppColors.text),
                decoration: _inputDeco(hint: 'e.g. Leave at the gate')
                    .copyWith(counterText: ''),
              ),

              if (_error != null) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppColors.danger.withValues(alpha: 0.1),
                    border: Border.all(
                        color: AppColors.danger.withValues(alpha: 0.4)),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(_error!,
                      style: TextStyle(fontSize: 12, color: AppColors.danger)),
                ),
              ],
              const SizedBox(height: 20),

              Row(children: [
                Expanded(child: OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.muted,
                      side: BorderSide(color: AppColors.border)),
                  child: const Text('Cancel'),
                )),
                const SizedBox(width: 12),
                Expanded(child: ElevatedButton(
                  onPressed: _saving ? null : _submit,
                  style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent,
                      foregroundColor: Colors.white),
                  child: _saving
                      ? SizedBox(width: 16, height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : const Text('Create Order'),
                )),
              ]),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _label(String text) => Text(text, style: TextStyle(
      fontSize: 11, color: AppColors.text2, fontWeight: FontWeight.w500));

  Widget _qtyBtn(IconData icon, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    child: Container(
      width: 28, height: 28,
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Icon(icon, size: 14, color: AppColors.text),
    ),
  );

  InputDecoration _inputDeco({String? hint}) => InputDecoration(
    hintText: hint,
    hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
    filled: true, fillColor: AppColors.surface2,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: AppColors.border)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: AppColors.border)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: AppColors.accent)),
  );
}

// ═══════════════════════════════════════════════════════════════════════════
// Quick Sale Dialog  — walk-in POS (no customer account required)
// ═══════════════════════════════════════════════════════════════════════════


class _PosProduct {
  final String   name;
  final String   unit;
  final double   price;
  final IconData icon;
  final bool     isGallon;
  // Exact Firestore inventory `name` field; null = no automatic stock deduction.
  final String?  inventoryName;
  const _PosProduct(this.name, this.unit, this.price, this.icon,
      {this.isGallon = false, this.inventoryName});
}

class _QuickSaleDialog extends StatefulWidget {
  const _QuickSaleDialog();
  @override
  State<_QuickSaleDialog> createState() => _QuickSaleDialogState();
}

class _QuickSaleDialogState extends State<_QuickSaleDialog> {

  // ── Products ────────────────────────────────────────────────────────────
  // Prices read from pricingNotifier so they update when admin changes them.
  // Refill products (customer brings own gallon) → inventoryName: null so no
  // container is deducted.  New Gallon products deduct a container from stock.
  List<_PosProduct> get _products {
    final p = FirestoreService.pricingNotifier.value;
    return [
      _PosProduct('5-Gal Refill',      'refill',     p.refillPrice,      Icons.water,
          isGallon: true, inventoryName: null),
      _PosProduct('Slim Refill',       'refill',     p.halfRefillPrice,  Icons.water_drop,
          isGallon: true, inventoryName: null),
      _PosProduct('5-Gal (New)',       'new gallon', p.newGallonPrice,   Icons.add_circle_outline,
          isGallon: true, inventoryName: '5-Gallon Container'),
      _PosProduct('Small Bottle 500ml','500ml',      p.smallBottlePrice, Icons.local_drink_outlined,
          inventoryName: 'Small Bottle 500ml'),
      _PosProduct('Large Bottle 1L',   '1L',         p.largeBottlePrice, Icons.water_outlined,
          inventoryName: 'Large Bottle 1L'),
    ];
  }

  final Map<int, int> _cart = {};   // product index → quantity
  String  _paymentMethod = 'Cash';
  double  _cashTendered  = 0;
  bool    _saving        = false;
  String? _error;

  final _nameCtrl   = TextEditingController();
  final _contactCtrl = TextEditingController();
  final _tenderCtrl = TextEditingController();
  final _tenderFocus = FocusNode();

  StreamSubscription<QuerySnapshot>? _inventorySub;
  Map<String, int> _stockMap = {};

  @override
  void initState() {
    super.initState();
    FirestoreService.pricingNotifier.addListener(_onPricing);
    _inventorySub = FirestoreService.streamInventory().listen((snap) {
      if (mounted) {
        setState(() {
          _stockMap = {
            for (final d in snap.docs)
              ((d.data() as Map<String, dynamic>)['name'] as String? ?? ''):
              ((d.data() as Map<String, dynamic>)['available'] as int? ?? 0),
          };
        });
      }
    });
    _tenderFocus.addListener(() {
      if (!_tenderFocus.hasFocus) {
        final v = PesoInputFormatter.parse(_tenderCtrl.text);
        if (v > 0) _tenderCtrl.text = PesoInputFormatter.displayText(v);
      } else {
        final v = PesoInputFormatter.parse(_tenderCtrl.text);
        _tenderCtrl.text = PesoInputFormatter.editingText(v);
      }
    });
  }

  @override
  void dispose() {
    FirestoreService.pricingNotifier.removeListener(_onPricing);
    _inventorySub?.cancel();
    _nameCtrl.dispose();
    _contactCtrl.dispose();
    _tenderCtrl.dispose();
    _tenderFocus.dispose();
    super.dispose();
  }

  void _onPricing() => setState(() {});

  List<Widget> _buildTenderChips(double total) {
    final pricing = FirestoreService.pricingNotifier.value;
    final maxTend = pricing.getMaxTender(total);
    final bills = [50.0, 100.0, 500.0, 1000.0]
        .where((b) => b > total && b <= maxTend).toList();
    return [total, ...bills].map((d) {
      final active = _cashTendered == d;
      final lbl = d == total ? 'Exact  ₱${d.toInt()}' : '₱${d.toInt()}';
      return GestureDetector(
        onTap: () {
          _tenderCtrl.text = PesoInputFormatter.editingText(d.toInt());
          setState(() { _cashTendered = d; _error = null; });
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: active ? AppColors.accent2 : AppColors.surface2,
            border: Border.all(
                color: active ? AppColors.accent2 : AppColors.border),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(lbl,
              style: TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w700,
                  color: active ? Colors.white : AppColors.text2,
                  fontFeatures: const [FontFeature('tnum')])),
        ),
      );
    }).toList();
  }

  double get _total   => _cart.entries.fold(0.0, (s, e) => s + _products[e.key].price * e.value);
  double get _change  => (_cashTendered - _total).clamp(0.0, double.infinity);
  bool   get _isEmpty => _cart.isEmpty || _cart.values.every((q) => q == 0);
  int    get _gallons => _cart.entries
      .where((e) => _products[e.key].isGallon)
      .fold(0, (s, e) => s + e.value);

  void _adjust(int idx, int delta) {
    setState(() {
      final next = ((_cart[idx] ?? 0) + delta).clamp(0, 99);
      next == 0 ? _cart.remove(idx) : _cart[idx] = next;
    });
  }

  Future<void> _completeSale(BuildContext context) async {
    if (_isEmpty) { setState(() => _error = 'Add at least one product.'); return; }
    final phoneError = validatePHPhone(_contactCtrl.text);
    if (phoneError != null) {
      setState(() => _error = phoneError);
      return;
    }
    if (_paymentMethod == 'Cash') {
      if (_cashTendered <= 0) {
        setState(() => _error = 'Enter the cash amount tendered by the customer.');
        return;
      }
      // Inline validation prevents reaching this; guard against race conditions.
      final pricing = FirestoreService.pricingNotifier.value;
      if (tenderError(_cashTendered, _total, pricing) != null) return;
    }
    setState(() { _saving = true; _error = null; });
    final nav = Navigator.of(context);
    try {
      // Deduct each product from its specific inventory item.
      for (final entry in _cart.entries) {
        final p = _products[entry.key];
        if (p.inventoryName != null) {
          try {
            await FirestoreService.deductInventoryByName(
                p.inventoryName!, entry.value);
          } catch (_) {
            throw Exception('${p.name} is out of stock');
          }
        }
      }

      final notes = _cart.entries
          .map((e) => '${_products[e.key].name} ×${e.value} ₱${(_products[e.key].price * e.value).toStringAsFixed(0)}')
          .join(' | ');

      // If any product in the cart is a new gallon purchase, mark order as
      // New Gallon; otherwise it's a Refill walk-in.
      final hasNewGallon = _cart.keys.any(
          (i) => _products[i].inventoryName == '5-Gallon Container');
      final orderCategory = hasNewGallon ? 'New Gallon' : 'Refill';

      final name   = _nameCtrl.text.trim();
      final change = _paymentMethod == 'Cash'
          ? (_cashTendered - _total).clamp(0.0, double.infinity)
          : null;
      final data = <String, dynamic>{
        'customerId':      '',
        'customerName':    name.isEmpty ? 'Walk-in Customer' : name,
        'customerContact': normalizePHPhone(_contactCtrl.text),
        'address':         'Walk-in — Counter',
        'type':            'Walk-in',
        'orderCategory':   orderCategory,
        'quantity':        _gallons > 0 ? _gallons : 1,
        'amount':          _total,
        'paymentMethod':   _paymentMethod,
        'paymentStatus':   'Paid',
        'status':          'Completed',
        'notes':           notes,
        if (hasNewGallon) 'inventoryItemName': '5-Gallon Container',
        if (_paymentMethod == 'Cash' && _cashTendered > 0)
          'cashTendered': _cashTendered.toInt(),
        if (change != null && change >= 0)
          'change': change.toInt(),
      };
      final ref = await FirestoreService.addOrder(data);
      if (!mounted) return;
      nav.pop(OrderModel.fromMap(ref.id, {...data, 'createdAt': Timestamp.now()}));
    } catch (e) {
      if (mounted) setState(() { _saving = false; _error = friendlyError(e); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final total    = _total;
    final change   = (_paymentMethod == 'Cash' && _cashTendered > 0) ? _change : null;
    final pricing  = FirestoreService.pricingNotifier.value;
    final tError   = _paymentMethod == 'Cash' && _cashTendered > 0
        ? tenderError(_cashTendered, total, pricing)
        : null;
    final isNarrow = MediaQuery.of(context).size.width < 768;
    final screenH  = MediaQuery.of(context).size.height;

    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth:  720,
          maxHeight: isNarrow ? screenH * 0.92 : 580,
        ),
        child: Column(children: [

          // ── Header ────────────────────────────────────────────────────────
          Container(
            padding: const EdgeInsets.fromLTRB(18, 14, 12, 14),
            decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: AppColors.border))),
            child: Row(children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.accent2.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(Icons.point_of_sale_outlined,
                    color: AppColors.accent2, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Quick Sale', style: TextStyle(
                      color: AppColors.text, fontSize: 15,
                      fontWeight: FontWeight.bold)),
                  Text('Walk-in · no account required',
                      style: TextStyle(color: AppColors.muted, fontSize: 10)),
                ],
              )),
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: Icon(Icons.close, color: AppColors.muted, size: 18),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
              ),
            ]),
          ),

          // ── Body: narrow = scrollable column / wide = two-panel row ───────
          if (isNarrow)
            Expanded(child: _buildNarrowBody(context, total, change, tError))
          else
            // ── Two-panel body (wide — layout unchanged) ───────────────────
            Expanded(child: Row(crossAxisAlignment: CrossAxisAlignment.start,
                children: [

              // LEFT — product grid ──────────────────────────────────────────
              Expanded(
                flex: 55,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Text('SELECT PRODUCTS', style: TextStyle(
                        fontSize: 9, color: AppColors.muted,
                        fontWeight: FontWeight.w700, letterSpacing: 0.8)),
                  ),
                  Expanded(
                    child: GridView.count(
                      crossAxisCount: 2,
                      childAspectRatio: 1.2,
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                      children: List.generate(_products.length,
                          (i) => _buildProductCard(i)),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: Column(children: [
                      TextField(
                        controller: _nameCtrl,
                        maxLength: 50,
                        style: TextStyle(fontSize: 12, color: AppColors.text),
                        decoration: InputDecoration(
                          hintText: 'Customer name (optional)',
                          hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
                          prefixIcon: Icon(Icons.person_outline,
                              size: 15, color: AppColors.muted),
                          filled: true, fillColor: AppColors.surface2, isDense: true,
                          counterText: '',
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 10),
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: AppColors.border)),
                          enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: AppColors.border)),
                          focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: AppColors.accent2)),
                        ),
                      ),
                      const SizedBox(height: 8),
                      PhoneField(controller: _contactCtrl, borderRadius: 8),
                    ]),
                  ),
                ]),
              ),

              VerticalDivider(color: AppColors.border, width: 1),

              // RIGHT — order summary + payment ─────────────────────────────
              Expanded(
                flex: 45,
                child: Column(children: [

                  // Cart list
                  Expanded(
                    child: _isEmpty
                        ? Center(child: Column(
                            mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.add_shopping_cart_outlined,
                                size: 36, color: AppColors.border),
                            const SizedBox(height: 8),
                            Text('Tap + on a product\nto add it here',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 12,
                                    color: AppColors.muted)),
                          ]))
                        : ListView(
                            padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                            children: [
                              Text('ORDER', style: TextStyle(fontSize: 9,
                                  color: AppColors.muted,
                                  fontWeight: FontWeight.w700, letterSpacing: 0.8)),
                              const SizedBox(height: 10),
                              ..._cart.entries.map((e) {
                                final p = _products[e.key];
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: Row(children: [
                                    Expanded(child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(p.name, style: TextStyle(
                                            fontSize: 12, fontWeight: FontWeight.w600,
                                            color: AppColors.text)),
                                        Text('₱${p.price.toStringAsFixed(0)} × ${e.value}',
                                            style: TextStyle(fontSize: 10,
                                                color: AppColors.muted)),
                                      ],
                                    )),
                                    Text('₱${(p.price * e.value).toStringAsFixed(0)}',
                                        style: TextStyle(fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: AppColors.accent2,
                                            fontFeatures: const [FontFeature('tnum')])),
                                  ]),
                                );
                              }),
                            ],
                          ),
                  ),

                  // Total bar
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppColors.surface2,
                      border: Border(top: BorderSide(color: AppColors.border)),
                    ),
                    child: Row(children: [
                      Text('TOTAL', style: TextStyle(fontSize: 11,
                          fontWeight: FontWeight.w700, color: AppColors.muted,
                          letterSpacing: 0.5)),
                      const Spacer(),
                      Text('₱${total.toStringAsFixed(0)}', style: TextStyle(
                          fontSize: 26, fontWeight: FontWeight.w900,
                          color: AppColors.text, fontFeatures: const [FontFeature('tnum')])),
                    ]),
                  ),

                  // Payment method
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                    child: Row(children: ['Cash', 'GCash'].map((m) {
                      final active = _paymentMethod == m;
                      return Expanded(child: GestureDetector(
                        onTap: () => setState(() {
                          _paymentMethod = m;
                          _cashTendered  = 0;
                          _tenderCtrl.clear();
                        }),
                        child: Container(
                          margin: EdgeInsets.only(right: m == 'Cash' ? 6 : 0),
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          decoration: BoxDecoration(
                            color: active ? AppColors.accent2 : AppColors.surface2,
                            border: Border.all(
                                color: active
                                    ? AppColors.accent2
                                    : AppColors.border),
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                m == 'Cash'
                                    ? Icons.payments_outlined
                                    : Icons.phone_android_outlined,
                                size: 14,
                                color: active ? Colors.white : AppColors.muted,
                              ),
                              const SizedBox(width: 5),
                              Text(m, style: TextStyle(fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: active ? Colors.white : AppColors.muted)),
                            ],
                          ),
                        ),
                      ));
                    }).toList()),
                  ),

                  // Amount Tendered (Cash only) — always visible
                  if (_paymentMethod == 'Cash') ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('AMOUNT TENDERED',
                              style: TextStyle(
                                  fontSize: 9,
                                  color: AppColors.muted,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.7)),
                          const SizedBox(height: 6),

                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: _buildTenderChips(total),
                          ),
                          const SizedBox(height: 8),

                          // Manual typed input
                          TextField(
                            controller: _tenderCtrl,
                            focusNode: _tenderFocus,
                            keyboardType: TextInputType.number,
                            inputFormatters: [const TenderInputFormatter()],
                            style: TextStyle(
                                fontSize: 20,
                                color: AppColors.text,
                                fontWeight: FontWeight.bold,
                                fontFeatures: const [FontFeature('tnum')]),
                            decoration: InputDecoration(
                              hintText: '0',
                              hintStyle: TextStyle(
                                  fontSize: 20, color: AppColors.border),
                              helperText: 'Or type custom amount',
                              helperStyle: TextStyle(
                                  fontSize: 10, color: AppColors.muted),
                              filled: true,
                              fillColor: AppColors.surface2,
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 12),
                              border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(6),
                                  borderSide:
                                      BorderSide(color: AppColors.border)),
                              enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(6),
                                  borderSide:
                                      BorderSide(color: AppColors.border)),
                              focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(6),
                                  borderSide:
                                      BorderSide(color: AppColors.accent2)),
                            ),
                            onChanged: (v) {
                              final parsed = PesoInputFormatter.parse(v).toDouble();
                              setState(() {
                                _cashTendered = parsed;
                                _error = null;
                              });
                            },
                          ),

                          if (change != null) ...[
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: AppColors.accent2.withValues(alpha: 0.08),
                                border: Border.all(
                                    color:
                                        AppColors.accent2.withValues(alpha: 0.3)),
                                borderRadius: BorderRadius.circular(7),
                              ),
                              child: Row(children: [
                                Icon(Icons.change_circle_outlined,
                                    size: 14, color: AppColors.accent2),
                                const SizedBox(width: 6),
                                Text('Change',
                                    style: TextStyle(
                                        fontSize: 12, color: AppColors.muted)),
                                const Spacer(),
                                Text(pesoFmt(change),
                                    style: TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.accent2,
                                        fontFeatures: const [FontFeature('tnum')])),
                              ]),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],

                  if (tError != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
                      child: Text(tError,
                          style: TextStyle(
                              fontSize: 11, color: AppColors.danger)),
                    ),

                  // Error
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
                      child: Text(_error!,
                          style: TextStyle(
                              fontSize: 11, color: AppColors.danger)),
                    ),

                  // Complete Sale button
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
                    child: SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: (_saving || _isEmpty || tError != null)
                            ? null
                            : () => _completeSale(context),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.accent2,
                          foregroundColor: Colors.white,
                          disabledBackgroundColor: AppColors.border,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                        ),
                        icon: _saving
                            ? const SizedBox(width: 14, height: 14,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.check_circle_outline, size: 16),
                        label: Text(
                          _saving
                              ? 'Processing...'
                              : _isEmpty
                                  ? 'Add items to continue'
                                  : 'Complete Sale  ₱${total.toStringAsFixed(0)}',
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ),
                ]),
              ),
            ])),
        ]),
      ),
    );
  }

  // ── Narrow (phone) layout: single scrollable column ─────────────────────────
  Widget _buildNarrowBody(BuildContext context, double total, double? change, String? tError) {
    return SingleChildScrollView(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

        // Products section
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Text('SELECT PRODUCTS', style: TextStyle(
              fontSize: 9, color: AppColors.muted,
              fontWeight: FontWeight.w700, letterSpacing: 0.8)),
        ),
        // shrinkWrap+NeverScrollable so the grid sizes to content inside the
        // outer SingleChildScrollView instead of fighting it for height.
        GridView.count(
          crossAxisCount: 2,
          childAspectRatio: 1.05,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          children: List.generate(_products.length, (i) => _buildProductCard(i)),
        ),

        // Customer name field
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(children: [
            TextField(
              controller: _nameCtrl,
              maxLength: 50,
              style: TextStyle(fontSize: 12, color: AppColors.text),
              decoration: InputDecoration(
                hintText: 'Customer name (optional)',
                counterText: '',
                hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
                prefixIcon: Icon(Icons.person_outline,
                    size: 15, color: AppColors.muted),
                filled: true, fillColor: AppColors.surface2, isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10, vertical: 10),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(color: AppColors.border)),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(color: AppColors.border)),
                focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(color: AppColors.accent2)),
              ),
            ),
            const SizedBox(height: 8),
            PhoneField(controller: _contactCtrl, borderRadius: 8),
          ]),
        ),

        Divider(color: AppColors.border, height: 1),

        // Payment section
        // Cart summary (shown only when cart has items)
        if (!_isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                children: [
              Text('ORDER', style: TextStyle(fontSize: 9,
                  color: AppColors.muted,
                  fontWeight: FontWeight.w700, letterSpacing: 0.8)),
              const SizedBox(height: 10),
              ..._cart.entries.map((e) {
                final p = _products[e.key];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(children: [
                    Expanded(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(p.name, style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w600,
                            color: AppColors.text)),
                        Text('₱${p.price.toStringAsFixed(0)} × ${e.value}',
                            style: TextStyle(fontSize: 10,
                                color: AppColors.muted)),
                      ],
                    )),
                    Text('₱${(p.price * e.value).toStringAsFixed(0)}',
                        style: TextStyle(fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppColors.accent2,
                            fontFeatures: const [FontFeature('tnum')])),
                  ]),
                );
              }),
            ]),
          ),

        // Total bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.surface2,
            border: Border(top: BorderSide(color: AppColors.border)),
          ),
          child: Row(children: [
            Text('TOTAL', style: TextStyle(fontSize: 11,
                fontWeight: FontWeight.w700, color: AppColors.muted,
                letterSpacing: 0.5)),
            const Spacer(),
            Text('₱${total.toStringAsFixed(0)}', style: TextStyle(
                fontSize: 26, fontWeight: FontWeight.w900,
                color: AppColors.text, fontFeatures: const [FontFeature('tnum')])),
          ]),
        ),

        // Payment method toggles
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
          child: Row(children: ['Cash', 'GCash'].map((m) {
            final active = _paymentMethod == m;
            return Expanded(child: GestureDetector(
              onTap: () => setState(() {
                _paymentMethod = m;
                _cashTendered  = 0;
                _tenderCtrl.clear();
              }),
              child: Container(
                margin: EdgeInsets.only(right: m == 'Cash' ? 6 : 0),
                padding: const EdgeInsets.symmetric(vertical: 9),
                decoration: BoxDecoration(
                  color: active ? AppColors.accent2 : AppColors.surface2,
                  border: Border.all(
                      color: active ? AppColors.accent2 : AppColors.border),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      m == 'Cash'
                          ? Icons.payments_outlined
                          : Icons.phone_android_outlined,
                      size: 14,
                      color: active ? Colors.white : AppColors.muted,
                    ),
                    const SizedBox(width: 5),
                    Text(m, style: TextStyle(fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: active ? Colors.white : AppColors.muted)),
                  ],
                ),
              ),
            ));
          }).toList()),
        ),

        // Amount Tendered (Cash only)
        if (_paymentMethod == 'Cash') ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                children: [
              Text('AMOUNT TENDERED',
                  style: TextStyle(
                      fontSize: 9, color: AppColors.muted,
                      fontWeight: FontWeight.w700, letterSpacing: 0.7)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _buildTenderChips(total),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _tenderCtrl,
                focusNode: _tenderFocus,
                keyboardType: TextInputType.number,
                inputFormatters: [const TenderInputFormatter()],
                style: TextStyle(
                    fontSize: 20, color: AppColors.text,
                    fontWeight: FontWeight.bold, fontFeatures: const [FontFeature('tnum')]),
                decoration: InputDecoration(
                  hintText: '0',
                  hintStyle: TextStyle(fontSize: 20, color: AppColors.border),
                  helperText: 'Or type custom amount',
                  helperStyle: TextStyle(fontSize: 10, color: AppColors.muted),
                  filled: true, fillColor: AppColors.surface2,
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 12),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: BorderSide(color: AppColors.border)),
                  enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: BorderSide(color: AppColors.border)),
                  focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: BorderSide(color: AppColors.accent2)),
                ),
                onChanged: (v) {
                  final parsed = PesoInputFormatter.parse(v).toDouble();
                  setState(() { _cashTendered = parsed; _error = null; });
                },
              ),
              if (change != null) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppColors.accent2.withValues(alpha: 0.08),
                    border: Border.all(
                        color: AppColors.accent2.withValues(alpha: 0.3)),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Row(children: [
                    Icon(Icons.change_circle_outlined,
                        size: 14, color: AppColors.accent2),
                    const SizedBox(width: 6),
                    Text('Change',
                        style: TextStyle(fontSize: 12, color: AppColors.muted)),
                    const Spacer(),
                    Text(pesoFmt(change),
                        style: TextStyle(
                            fontSize: 20, fontWeight: FontWeight.bold,
                            color: AppColors.accent2,
                            fontFeatures: const [FontFeature('tnum')])),
                  ]),
                ),
              ],
            ]),
          ),
        ],

        if (tError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
            child: Text(tError,
                style: TextStyle(fontSize: 11, color: AppColors.danger)),
          ),

        // Error
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
            child: Text(_error!,
                style: TextStyle(fontSize: 11, color: AppColors.danger)),
          ),

        // CTA — lives at the bottom of the scroll column; always reachable
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
          child: SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: (_saving || _isEmpty || tError != null)
                  ? null
                  : () => _completeSale(context),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.accent2,
                foregroundColor: Colors.white,
                disabledBackgroundColor: AppColors.border,
                padding: const EdgeInsets.symmetric(vertical: 13),
              ),
              icon: _saving
                  ? const SizedBox(width: 14, height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.check_circle_outline, size: 16),
              label: Text(
                _saving
                    ? 'Processing...'
                    : _isEmpty
                        ? 'Add items to continue'
                        : 'Complete Sale  ₱${total.toStringAsFixed(0)}',
                style: const TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  // Product card widget — shared between narrow and wide grid layouts.
  Widget _buildProductCard(int i) {
    final p          = _products[i];
    final qty        = _cart[i] ?? 0;
    final sel        = qty > 0;
    final stockVal   = (p.inventoryName != null && _stockMap.containsKey(p.inventoryName!))
        ? _stockMap[p.inventoryName!]!
        : null;
    final outOfStock = stockVal != null && stockVal <= 0;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 130),
      decoration: BoxDecoration(
        color: outOfStock
            ? AppColors.surface2.withValues(alpha: 0.5)
            : sel
                ? AppColors.accent2.withValues(alpha: 0.08)
                : AppColors.surface2,
        border: Border.all(
          color: outOfStock
              ? AppColors.danger.withValues(alpha: 0.35)
              : sel
                  ? AppColors.accent2.withValues(alpha: 0.5)
                  : AppColors.border,
          width: sel || outOfStock ? 1.5 : 1,
        ),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(p.icon, size: 26,
              color: outOfStock ? AppColors.muted.withValues(alpha: 0.4)
                  : sel ? AppColors.accent2 : AppColors.muted),
          const SizedBox(height: 4),
          Text(p.name, textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: outOfStock ? AppColors.muted
                      : sel ? AppColors.text : AppColors.text2)),
          Text(p.unit,
              style: TextStyle(fontSize: 9, color: AppColors.muted)),
          if (outOfStock)
            Container(
              margin: const EdgeInsets.only(top: 2),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.danger.withValues(alpha: 0.12),
                border: Border.all(color: AppColors.danger.withValues(alpha: 0.4)),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text('Out of stock',
                  style: TextStyle(fontSize: 9, color: AppColors.danger,
                      fontWeight: FontWeight.w600)),
            )
          else
            Text('₱${p.price.toStringAsFixed(0)}',
                style: TextStyle(fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: sel ? AppColors.accent2 : AppColors.muted)),
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            _qBtn(Icons.remove, () => _adjust(i, -1), enabled: qty > 0),
            SizedBox(width: 30,
                child: Text('$qty', textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: sel ? AppColors.accent2 : AppColors.muted))),
            _qBtn(Icons.add, () => _adjust(i, 1), enabled: !outOfStock),
          ]),
        ],
      ),
    );
  }

  Widget _qBtn(IconData icon, VoidCallback onTap, {bool enabled = true}) =>
      GestureDetector(
        onTap: enabled ? onTap : null,
        child: Container(
          width: 26, height: 26,
          decoration: BoxDecoration(
            color: enabled ? AppColors.surface : AppColors.surface2,
            border: Border.all(
                color: enabled ? AppColors.border : AppColors.surface2),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Icon(icon, size: 14,
              color: enabled ? AppColors.text : AppColors.border),
        ),
      );
}
