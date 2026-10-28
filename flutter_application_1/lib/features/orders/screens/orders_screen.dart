import 'dart:async';
import 'dart:js_interop';
import 'package:web/web.dart' as web;
import 'package:flutter/material.dart';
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
import 'package:flutter_application_1/core/widgets/pagination_bar.dart';
import 'package:flutter_application_1/core/services/new_order_service.dart';
import 'package:flutter_application_1/core/utils/peso_input_formatter.dart';
import 'package:flutter_application_1/core/utils/money_input.dart';
import 'package:flutter_application_1/core/orders/order_flow.dart';
import 'package:flutter_application_1/core/services/ledger_calc.dart';
import 'package:flutter_application_1/core/utils/csv.dart';
import 'package:flutter_application_1/core/utils/maps_link.dart';
import 'package:flutter_application_1/core/widgets/gcash_adjustments.dart';
import 'package:flutter_application_1/core/widgets/order_note.dart';
// ── Order flow helpers (shared by list cards + detail dialog) ─────────────────

String _orderNextStatus(OrderModel o) =>
    OrderFlow.nextStatus(o) ?? '';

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

String _orderNextLabelShort(OrderModel o, String nextStatus) => switch (nextStatus) {
  'Confirmed'             => 'Confirm',
  'On the Way to Pick Up' => 'Head Out',
  'Gallons Collected'     => 'Collected',
  'Refilling'             => o.isRefill ? 'Refilling' : 'Preparing',
  'In Transit'            => 'Out for Delivery',
  'Ready for Pickup'      => 'Ready',
  'Delivered'             => 'Deliver',
  'Picked Up'             => 'Picked Up',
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
  String _tab = 'Active';
  final _tabs = ['All', 'Active', 'Pending', 'Confirmed', 'On the Way to Pick Up', 'Gallons Collected', 'Refilling', 'In Transit', 'Ready for Pickup', 'Delivered', 'Picked Up', 'Completed', 'Cancelled'];

  static const _finishedStatuses = {'Delivered', 'Picked Up', 'Completed', 'Cancelled'};

  // ── Sort order ────────────────────────────────────────────────────────────
  bool _sortNewest = true;

  // ── Payment filter ────────────────────────────────────────────────────────
  bool _showUnpaidOnly = false;

  // ── Search ────────────────────────────────────────────────────────────────
  String _searchQuery = '';
  final _searchCtrl = TextEditingController();
  Timer? _debounce;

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

  // ── Split orders streams ───────────────────────────────────────────────────
  StreamSubscription<QuerySnapshot>? _activeSub;
  StreamSubscription<QuerySnapshot>? _finishedSub;
  StreamSubscription<QuerySnapshot>? _debtSub;
  List<OrderModel> _activeOrders  = [];
  List<OrderModel> _finishedOrders = [];
  // All-time debt orders (Unpaid + handed over) — the Unpaid filter's source,
  // so its rows match the Unpaid stat card and customer balances.
  List<OrderModel> _debtOrders = [];
  // Ids of in-progress Refill orders sharing a gallon with another one
  // (duplicates from before server-side placement, or staff-created).
  Set<String> _dupGallonOrderIds = {};

  /// Finished orders are listed for this many days; older ones load on demand
  /// ("Load older"). Active orders and the Unpaid filter are never windowed.
  static const _kWindowDays = 30;
  bool _loading = true;
  bool _hasError = false;

  // Older finished orders cursor-paging
  DocumentSnapshot? _lastOlderDoc;
  bool _noMoreOlder = false;
  bool _olderLoading = false;

  // ── Memoized KPIs + filtered list ─────────────────────────────────────────
  String? _cacheKey;
  List<OrderModel> _filteredCache = [];
  int _trueTotal = 0, _truePending = 0, _trueTransit = 0, _trueDelivered = 0, _trueUnpaid = 0;
  bool _hasMoreOlderFinished = false;

  // ── Optimistic save indicator ─────────────────────────────────────────────
  final Set<String> _savingPaymentIds = {};

  // ── KPI debounce ──────────────────────────────────────────────────────────
  Timer? _kpiDebounce;

  // ── Pagination ───────────────────────────────────────────────────────────────
  int _currentPage = 1;
  int _pageSize    = 25;
  final _ordersScrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    try {
      final s = web.window.localStorage.getItem('aq_ord_sort_v2');
      if (s == 'oldest') _sortNewest = false;
    } catch (_) {}
    _searchCtrl.addListener(() {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 250), () {
        if (mounted) setState(() { _searchQuery = _searchCtrl.text; _currentPage = 1; });
      });
    });
    _listenSmsConfig();
    _listenCustomers();
    _listenOrders();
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

  // Debounced KPI refresh — max once every 3 s across both active + finished streams.
  void _scheduleKpiRefresh() {
    _kpiDebounce?.cancel();
    _kpiDebounce = Timer(const Duration(seconds: 3), _refreshKpis);
  }

  void _listenOrders() {
    final since = DateTime.now().subtract(const Duration(days: _kWindowDays));
    _debtSub = FirestoreService.streamDebtOrders().listen((snap) {
      if (!mounted) return;
      setState(() {
        _debtOrders = snap.docs
            .map((d) => OrderModel.fromMap(d.id, d.data() as Map<String, dynamic>))
            .where(isDebt)
            .toList();
        _cacheKey = null;
      });
    });
    _activeSub = FirestoreService.streamActiveOrders().listen(
      (snap) {
        if (!mounted) return;
        setState(() {
          _activeOrders = snap.docs
              .map((d) => OrderModel.fromMap(
                  d.id, d.data() as Map<String, dynamic>))
              .where((o) => !o.isHistorical)
              .toList();
          _loading = false;
          _cacheKey = null;
        });
        _scheduleKpiRefresh();
      },
      onError: (_) {
        if (mounted) setState(() { _loading = false; _hasError = true; });
      },
    );
    _finishedSub = FirestoreService.streamRecentFinishedOrders(since: since).listen(
      (snap) {
        if (!mounted) return;
        setState(() {
          _finishedOrders = snap.docs
              .map((d) => OrderModel.fromMap(
                  d.id, d.data() as Map<String, dynamic>))
              .where((o) => !o.isHistorical)
              .toList();
          _cacheKey = null;
        });
        _scheduleKpiRefresh();
      },
    );
  }

  Future<void> _loadOlderFinished() async {
    if (_olderLoading || _noMoreOlder) return;
    setState(() => _olderLoading = true);
    const limit = 25;
    final before = DateTime.now().subtract(const Duration(days: _kWindowDays));
    try {
      final snap = await FirestoreService.fetchOlderFinishedOrders(
        before: before,
        startAfter: _lastOlderDoc,
        limit: limit,
      );
      if (!mounted) return;
      final newOrders = snap.docs
          .map((d) => OrderModel.fromMap(
              d.id, d.data() as Map<String, dynamic>))
          .toList();
      setState(() {
        if (newOrders.isNotEmpty) {
          _lastOlderDoc = snap.docs.last;
          _finishedOrders = [..._finishedOrders, ...newOrders];
        }
        _noMoreOlder = newOrders.length < limit;
        _hasMoreOlderFinished = !_noMoreOlder;
        _olderLoading = false;
        _cacheKey = null;
      });
    } catch (_) {
      if (mounted) setState(() => _olderLoading = false);
    }
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    _debounce?.cancel();
    _kpiDebounce?.cancel();
    _searchCtrl.dispose();
    _smsConfigSub?.cancel();
    _customerSub?.cancel();
    _activeSub?.cancel();
    _finishedSub?.cancel();
    _debtSub?.cancel();
    _ordersScrollCtrl.dispose();
    super.dispose();
  }

  void _onTheme() => setState(() {});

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

  Widget _sortToggleBtn() => GestureDetector(
    onTap: () {
      setState(() {
        _sortNewest = !_sortNewest;
        _cacheKey = null;
      });
      try {
        web.window.localStorage.setItem(
            'aq_ord_sort_v2', _sortNewest ? 'newest' : 'oldest');
      } catch (_) {}
    },
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(_sortNewest ? Icons.arrow_downward : Icons.arrow_upward,
            size: 12, color: AppColors.muted),
        const SizedBox(width: 4),
        Text(_sortNewest ? 'Newest' : 'Oldest',
            style: TextStyle(fontSize: 12, color: AppColors.muted)),
      ]),
    ),
  );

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

  /// Rows a chip shows: tab → Unpaid (debt) → search. Chip counts call this
  /// with their own [tab] so every count equals the rows that chip lists.
  List<OrderModel> _filter(List<OrderModel> orders, {String? tab, bool? unpaid}) {
    final t = tab ?? _tab;
    // Step 1: tab filter
    List<OrderModel> tabFiltered;
    if (t == 'All') {
      tabFiltered = List.of(orders);
    } else if (t == 'Active') {
      tabFiltered = orders.where((o) => !_finishedStatuses.contains(o.status)).toList();
    } else {
      tabFiltered = orders.where((o) => o.status == t).toList();
    }

    // Step 2: unpaid filter — debt only (Pending..In Transit = pay on delivery).
    if (unpaid ?? _showUnpaidOnly) {
      tabFiltered = tabFiltered.where(isDebt).toList();
    }

    // Step 3: search filter
    final q = _searchQuery.trim().toLowerCase();
    if (q.isNotEmpty) {
      tabFiltered = tabFiltered.where((o) {
        final contact = (_customerMap[o.customerId]?['contact'] as String?)
            ?? o.customerContact;
        final digits = contact.replaceAll(RegExp(r'[^\d]'), '');
        final l4 = digits.length >= 4
            ? digits.substring(digits.length - 4)
            : digits;
        return o.customerName.toLowerCase().contains(q) ||
               (o.id ?? '').toLowerCase().contains(q) ||
               contact.toLowerCase().contains(q) ||
               CustomerModel.codeFromId(o.customerId).toLowerCase().contains(q) ||
               l4.contains(q);
      }).toList();
    }
    return tabFiltered;
  }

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

  /// "GAL-ABC123-01, GAL-ABC123-02" (codes stored by placeRefillOrder).
  Widget _gallonCodesLine(OrderModel o) => o.gallonCodes.isEmpty
      ? const SizedBox.shrink()
      : Text(o.gallonCodes.join(', '),
          style: TextStyle(fontSize: 12, color: AppColors.text2,
              fontFeatures: const [FontFeature('tnum')]));

  /// The loaded orders the current view draws from: all-time debt orders when
  /// the Unpaid filter is on, otherwise active + windowed finished orders.
  List<OrderModel> _sourceOrders() {
    final byId = <String, OrderModel>{};
    final src = _showUnpaidOnly
        ? _debtOrders
        : [..._activeOrders, ..._finishedOrders];
    for (final o in src) {
      byId[o.id ?? ''] = o;
    }
    return byId.values.toList()
      ..sort((a, b) {
        final ta = a.createdAt?.millisecondsSinceEpoch ?? 0;
        final tb = b.createdAt?.millisecondsSinceEpoch ?? 0;
        return _sortNewest ? tb.compareTo(ta) : ta.compareTo(tb);
      });
  }

  @override
  Widget build(BuildContext context) {
    if (_hasError) return _streamError();
    final orders = _sourceOrders();
    _dupGallonOrderIds = _findDuplicateGallonOrders();
    final cacheKey = '${_activeOrders.hashCode}|${_finishedOrders.hashCode}|${_debtOrders.hashCode}|$_tab|$_searchQuery|$_sortNewest|$_showUnpaidOnly';
    if (cacheKey != _cacheKey) {
      _cacheKey = cacheKey;
      _filteredCache = _filter(orders);
    }
    // Older finished orders can still be paged in for windowed views.
    _hasMoreOlderFinished = _isWindowedView && !_noMoreOlder;
    final isPhone = MediaQuery.sizeOf(context).width < 600;
    if (isPhone) return _buildPhonePage(context, orders);
    final isTabletCompact = MediaQuery.sizeOf(context).width < 768;
    if (isTabletCompact) return _buildTabletPage(context, orders);
    return _buildDesktopPage(context, orders);
  }

  // ── Pagination helper ─────────────────────────────────────────────────────

  void _onOrdersPageChanged(int p) {
    setState(() => _currentPage = p);
    final totalPg = (_filteredCache.length / _pageSize).ceil().clamp(1, 999999);
    if (p >= totalPg && _hasMoreOlderFinished && !_olderLoading) {
      _loadOlderFinished();
    }
    if (_ordersScrollCtrl.hasClients) {
      _ordersScrollCtrl.animateTo(0,
          duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
    }
  }

  // ── CSV export ────────────────────────────────────────────────────────────

  bool _exportLoading = false;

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

  Future<void> _exportOrdersCsv() async {
    if (_exportLoading) return;
    setState(() => _exportLoading = true);
    try {
      final now = DateTime.now();
      final from = DateTime(now.year, now.month);
      final to   = DateTime(now.year, now.month + 1);
      final snap = await FirestoreService.fetchOrdersInDateRange(
        from: from, to: to,
      );
      final allOrders = snap.docs
          .map((d) => OrderModel.fromMap(d.id, d.data() as Map<String, dynamic>))
          .toList();
      final filtered = _filter(allOrders);
      final buf = StringBuffer();
      buf.writeln('Date,Order ID,Customer,Type,Category,Qty,Amount (PHP),'
          'Payment Method,Payment Status,Status');
      for (final o in filtered) {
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
        ].join(','));
      }
      final csv = '\u{FEFF}${buf.toString()}';
      final blob = web.Blob(
        [csv.toJS].toJS,
        web.BlobPropertyBag(type: 'text/csv;charset=utf-8'),
      );
      final url      = web.URL.createObjectURL(blob);
      final filename = 'aqualink-orders-${now.year}-'
          '${now.month.toString().padLeft(2, '0')}.csv';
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


  // ── Tablet card layout (600–768px): lazy CustomScrollView ────────────────

  Widget _buildTabletPage(BuildContext context, List<OrderModel> orders) {
    final totalPg     = (_filteredCache.length / _pageSize).ceil().clamp(1, 999999);
    final pg          = _currentPage.clamp(1, totalPg);
    final pagedOrders = _filteredCache
        .skip((pg - 1) * _pageSize)
        .take(_pageSize)
        .toList();
    return Container(
      color: AppColors.bg,
      child: CustomScrollView(
        controller: _ordersScrollCtrl,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
            sliver: SliverToBoxAdapter(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Order Management', style: AppTextStyles.pageTitle),
                    Text('Create, track, and manage customer orders',
                        style: TextStyle(fontSize: 12, color: AppColors.muted)),
                  ])),
                  const SizedBox(width: 8),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    _sortToggleBtn(),
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: () => _showQuickSaleDialog(context),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                            color: AppColors.accent2, borderRadius: BorderRadius.circular(6)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          const Icon(Icons.point_of_sale_outlined, size: 16, color: Colors.white),
                          const SizedBox(width: 6),
                          const Text('Quick Sale', style: TextStyle(
                              fontSize: 12, color: Colors.white, fontWeight: FontWeight.w600)),
                        ]),
                      ),
                    ),
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: () => _showNewOrderDialog(context),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                            color: AppColors.accent, borderRadius: BorderRadius.circular(6)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          const Icon(Icons.add, size: 16, color: Colors.white),
                          const SizedBox(width: 6),
                          const Text('New Order', style: TextStyle(
                              fontSize: 12, color: Colors.white, fontWeight: FontWeight.w600)),
                        ]),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _exportCsvButton(),
                    const SizedBox(width: 8),
                    _gcashAdjButton(compact: true),
                  ]),
                ]),
                const SizedBox(height: 16),
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _kpiCaption(),
                  const SizedBox(height: 6),
                  Row(children: [
                  Expanded(child: _kpi('Total', '$_trueTotal', AppColors.text, Icons.receipt_long_outlined)),
                  const SizedBox(width: 10),
                  Expanded(child: _kpi('Pending', '$_truePending', AppColors.warn, Icons.hourglass_empty_rounded)),
                  const SizedBox(width: 10),
                  Expanded(child: _kpi('Out for Delivery', '$_trueTransit', AppColors.accent, Icons.local_shipping_outlined)),
                  const SizedBox(width: 10),
                  Expanded(child: _kpi('Fulfilled', '$_trueDelivered', AppColors.accent2, Icons.check_circle_outline)),
                  const SizedBox(width: 10),
                  Expanded(child: _kpi('Unpaid', '$_trueUnpaid', AppColors.danger, Icons.payments_outlined)),
                ]),
                  const SizedBox(height: 10),
                  _windowNote(),
                ]),
                const SizedBox(height: 16),
                Container(
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border.all(color: AppColors.border),
                    borderRadius: _filteredCache.isEmpty
                        ? BorderRadius.circular(10)
                        : const BorderRadius.only(
                            topLeft: Radius.circular(10),
                            topRight: Radius.circular(10),
                          ),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                      child: SizedBox(
                        height: 36,
                        child: TextField(
                          controller: _searchCtrl,
                          style: TextStyle(fontSize: 13, color: AppColors.text),
                          decoration: InputDecoration(
                            hintText: 'Search by name, phone, or order ID…',
                            hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
                            prefixIcon: Icon(Icons.search, size: 15, color: AppColors.muted),
                            prefixIconConstraints:
                                const BoxConstraints(minWidth: 36, minHeight: 36),
                            suffixIcon: _searchQuery.isNotEmpty
                                ? IconButton(
                                    icon: Icon(Icons.close, size: 15, color: AppColors.muted),
                                    onPressed: () {
                                      _searchCtrl.clear();
                                      setState(() => _searchQuery = '');
                                    },
                                    style: IconButton.styleFrom(
                                      minimumSize: const Size(28, 28),
                                      fixedSize: const Size(28, 28),
                                      padding: EdgeInsets.zero,
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    ),
                                  )
                                : null,
                            filled: true,
                            fillColor: AppColors.surface2,
                            isDense: true,
                            contentPadding:
                                const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: BorderSide(color: AppColors.border)),
                            enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: BorderSide(color: AppColors.border)),
                            focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: BorderSide(color: AppColors.accent, width: 1.5)),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(children: _filterChips(orders)),
                      ),
                    ),
                    Divider(color: AppColors.border, height: 1),
                    if (_loading)
                      Padding(
                        padding: const EdgeInsets.all(40),
                        child: Center(child: CircularProgressIndicator(color: AppColors.accent)),
                      )
                    else if (_filteredCache.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(48),
                        child: Center(child: Column(children: [
                          Icon(Icons.receipt_long_outlined, size: 48, color: AppColors.muted),
                          const SizedBox(height: 12),
                          Text(
                            _searchQuery.isNotEmpty
                                ? 'No results for "${_searchQuery.trim()}"'
                                : _tab == 'Active' ? 'No active orders' : 'No orders',
                            style: TextStyle(fontSize: 14, color: AppColors.muted),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _searchQuery.isNotEmpty
                                ? 'Try a different name, phone, or order ID'
                                : 'Tap "New Order" to get started',
                            style: TextStyle(fontSize: 12, color: AppColors.border),
                          ),
                        ])),
                      ),
                  ]),
                ),
              ]),
            ),
          ),
          if (!_loading && _filteredCache.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (_, i) {
                    final isLast = i == pagedOrders.length - 1;
                    return Container(
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        border: Border(
                          left: BorderSide(color: AppColors.border),
                          right: BorderSide(color: AppColors.border),
                          bottom: BorderSide(color: AppColors.border),
                        ),
                        borderRadius: isLast
                            ? const BorderRadius.only(
                                bottomLeft: Radius.circular(10),
                                bottomRight: Radius.circular(10),
                              )
                            : null,
                      ),
                      child: _mobileOrderCard(context, pagedOrders[i]),
                    );
                  },
                  childCount: pagedOrders.length,
                ),
              ),
            ),
          if (!_loading && _filteredCache.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              sliver: SliverToBoxAdapter(
                child: PaginationBar(
                  currentPage:       pg,
                  totalItems:        _filteredCache.length,
                  pageSize:          _pageSize,
                  onPageChanged:     _onOrdersPageChanged,
                  onPageSizeChanged: (s) => setState(() { _pageSize = s; _currentPage = 1; }),
                  label: 'orders',
                ),
              ),
            ),
          const SliverPadding(padding: EdgeInsets.only(bottom: 20)),
        ],
      ),
    );
  }

  // ── Desktop table layout (>768px) ─────────────────────────────────────────

  Widget _buildDesktopPage(BuildContext context, List<OrderModel> orders) {
    final totalPg      = (_filteredCache.length / _pageSize).ceil().clamp(1, 999999);
    final pg           = _currentPage.clamp(1, totalPg);
    final pagedOrders  = _filteredCache
        .skip((pg - 1) * _pageSize)
        .take(_pageSize)
        .toList();
    return Container(
      color: AppColors.bg,
      child: SingleChildScrollView(
        controller: _ordersScrollCtrl,
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // ── Header ───────────────────────────────────────────────────
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Order Management', style: AppTextStyles.pageTitle),
              Text('Create, track, and manage customer orders',
                  style: TextStyle(fontSize: 12, color: AppColors.muted)),
            ])),
            const SizedBox(width: 8),
            Row(mainAxisSize: MainAxisSize.min, children: [
              _sortToggleBtn(),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: () => _showQuickSaleDialog(context),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                      color: AppColors.accent2, borderRadius: BorderRadius.circular(6)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.point_of_sale_outlined, size: 16, color: Colors.white),
                    const SizedBox(width: 6),
                    const Text('Quick Sale', style: TextStyle(
                        fontSize: 12, color: Colors.white, fontWeight: FontWeight.w600)),
                  ]),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: () => _showNewOrderDialog(context),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                      color: AppColors.accent, borderRadius: BorderRadius.circular(6)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.add, size: 16, color: Colors.white),
                    const SizedBox(width: 6),
                    const Text('New Order', style: TextStyle(
                        fontSize: 12, color: Colors.white, fontWeight: FontWeight.w600)),
                  ]),
                ),
              ),
              const SizedBox(width: 8),
              _exportCsvButton(),
              const SizedBox(width: 8),
              _gcashAdjButton(compact: true),
            ]),
          ]),
          const SizedBox(height: 16),

          // ── KPI Row ──────────────────────────────────────────────────
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _kpiCaption(),
            const SizedBox(height: 6),
            Row(children: [
            Expanded(child: _kpi('Total', '$_trueTotal', AppColors.text, Icons.receipt_long_outlined)),
            const SizedBox(width: 10),
            Expanded(child: _kpi('Pending', '$_truePending', AppColors.warn, Icons.hourglass_empty_rounded)),
            const SizedBox(width: 10),
            Expanded(child: _kpi('Out for Delivery', '$_trueTransit', AppColors.accent, Icons.local_shipping_outlined)),
            const SizedBox(width: 10),
            Expanded(child: _kpi('Fulfilled', '$_trueDelivered', AppColors.accent2, Icons.check_circle_outline)),
            const SizedBox(width: 10),
            Expanded(child: _kpi('Unpaid', '$_trueUnpaid', AppColors.danger, Icons.payments_outlined)),
          ]),
            const SizedBox(height: 10),
            _windowNote(),
          ]),
          const SizedBox(height: 16),

          // ── Table card ───────────────────────────────────────────────
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              border: Border.all(color: AppColors.border),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // Search bar
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                child: SizedBox(
                  height: 36,
                  child: TextField(
                    controller: _searchCtrl,
                    style: TextStyle(fontSize: 13, color: AppColors.text),
                    decoration: InputDecoration(
                      hintText: 'Search by name, phone, or order ID…',
                      hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
                      prefixIcon: Icon(Icons.search, size: 15, color: AppColors.muted),
                      prefixIconConstraints:
                          const BoxConstraints(minWidth: 36, minHeight: 36),
                      suffixIcon: _searchQuery.isNotEmpty
                          ? IconButton(
                              icon: Icon(Icons.close, size: 15, color: AppColors.muted),
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() => _searchQuery = '');
                              },
                              style: IconButton.styleFrom(
                                minimumSize: const Size(28, 28),
                                fixedSize: const Size(28, 28),
                                padding: EdgeInsets.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                            )
                          : null,
                      filled: true,
                      fillColor: AppColors.surface2,
                      isDense: true,
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: AppColors.border)),
                      enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: AppColors.border)),
                      focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: AppColors.accent, width: 1.5)),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              // Tabs
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: _filterChips(orders)),
                ),
              ),
              Divider(color: AppColors.border, height: 1),

              if (_loading)
                Padding(
                  padding: const EdgeInsets.all(40),
                  child: Center(child: CircularProgressIndicator(color: AppColors.accent)),
                )
              else if (_filteredCache.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(48),
                  child: Center(child: Column(children: [
                    Icon(Icons.receipt_long_outlined, size: 48, color: AppColors.muted),
                    const SizedBox(height: 12),
                    Text(
                      _searchQuery.isNotEmpty
                          ? 'No results for "${_searchQuery.trim()}"'
                          : _tab == 'Active' ? 'No active orders' : 'No orders',
                      style: TextStyle(fontSize: 14, color: AppColors.muted),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _searchQuery.isNotEmpty
                          ? 'Try a different name, phone, or order ID'
                          : 'Tap "New Order" to get started',
                      style: TextStyle(fontSize: 12, color: AppColors.border),
                    ),
                  ])),
                )
              else
                LayoutBuilder(builder: (_, c) => SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: c.maxWidth),
                    child: DataTable(
                    headingRowColor: WidgetStateProperty.all(AppColors.surface2),
                    dataRowColor: WidgetStateProperty.all(AppColors.surface),
                    columnSpacing: 20,
                    dataRowMinHeight: 52,
                    dataRowMaxHeight: 84, // room for the gallon-conflict chip
                    columns: [
                      DataColumn(label: Text('Order ID',  style: _colStyle())),
                      DataColumn(label: Text('Customer',  style: _colStyle())),
                      DataColumn(label: Text('Type',      style: _colStyle())),
                      DataColumn(label: Text('Qty',       style: _colStyle())),
                      DataColumn(label: Text('Amount',    style: _colStyle())),
                      DataColumn(label: Text('Payment',   style: _colStyle())),
                      DataColumn(label: Text('Status',    style: _colStyle())),
                      DataColumn(label: Text('Time',      style: _colStyle())),
                      DataColumn(label: Text('Actions',   style: _colStyle())),
                    ],
                    rows: pagedOrders.map((o) {
                      final hasUnpaidWarning = isDebt(o);
                      final isNew = NewOrderService.instance.isNew(o);
                      return DataRow(
                        color: isNew
                            ? WidgetStateProperty.all(
                                AppColors.accent.withValues(alpha: 0.05))
                            : hasUnpaidWarning
                                ? WidgetStateProperty.all(
                                    AppColors.danger.withValues(alpha: 0.04))
                                : null,
                        cells: [
                          // Order ID
                          DataCell(GestureDetector(
                            onTap: () => _showOrderDetail(context, o),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(o.displayId, style: TextStyle(
                                    fontSize: 12, color: AppColors.accent,
                                    fontFeatures: const [FontFeature('tnum')], fontWeight: FontWeight.w600)),
                                OrderNoteIcon(order: o),
                                if (isNew) ...[
                                  const SizedBox(height: 2),
                                  _newPill(),
                                ],
                              ],
                            ),
                          )),
                          // Customer
                          DataCell(GestureDetector(
                            onTap: () => _showOrderDetail(context, o),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(o.customerName, style: TextStyle(
                                    fontSize: 12, color: AppColors.text,
                                    fontWeight: FontWeight.w500)),
                                Text(CustomerModel.subLine(
                                        o.customerId,
                                        (_customerMap[o.customerId]?['contact'] as String?) ?? o.customerContact),
                                    style: TextStyle(
                                        fontSize: 10, color: AppColors.text2)),
                                _customerStatusChip(o.customerId),
                                _balanceChip(o.customerId),
                                if (_hasGallonConflict(o)) _gallonConflictChip(),
                              ],
                            ),
                          )),
                          // Type
                          DataCell(_typeBadge(o)),
                          // Qty
                          DataCell(Text('${o.quantity}×',
                              style: TextStyle(fontSize: 12, color: AppColors.text))),
                          // Amount
                          DataCell(Text('₱${o.amount.toStringAsFixed(0)}',
                              style: TextStyle(fontSize: 12, color: AppColors.accent2,
                                  fontWeight: FontWeight.w600))),
                          // Payment — always visible including for delivered
                          DataCell(_paymentCell(o)),
                          // Status
                          DataCell(Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _statusBadge(o.status),
                              if (_isWaiting(o)) ...[
                                const SizedBox(height: 2),
                                _waitingTag(),
                              ],
                            ],
                          )),
                          // Time placed
                          DataCell(Text(
                            _relTime(o.createdAt),
                            style: TextStyle(
                                fontSize: 11,
                                color: AppColors.muted,
                                fontFeatures: const [FontFeature('tnum')]),
                          )),
                          // Actions
                          DataCell(_actionButtons(context, o)),
                        ],
                      );
                    }).toList(),
                    ),
                  ),
                )),
            ]),
          ),
          PaginationBar(
            currentPage:       pg,
            totalItems:        _filteredCache.length,
            pageSize:          _pageSize,
            onPageChanged:     _onOrdersPageChanged,
            onPageSizeChanged: (s) => setState(() { _pageSize = s; _currentPage = 1; }),
            label: 'orders',
          ),

        ]),
      ),
    );
  }

  // ── Phone page: CustomScrollView with lazy SliverList ──────────────────

  Widget _buildPhonePage(BuildContext context, List<OrderModel> orders) {
    final loading     = _loading;
    final totalPg     = (_filteredCache.length / _pageSize).ceil().clamp(1, 999999);
    final pg          = _currentPage.clamp(1, totalPg);
    final pagedOrders = _filteredCache
        .skip((pg - 1) * _pageSize)
        .take(_pageSize)
        .toList();
    return CustomScrollView(
      controller: _ordersScrollCtrl,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          sliver: SliverToBoxAdapter(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Order Management', style: AppTextStyles.pageTitle),
              Text('Create, track, and manage customer orders',
                  style: TextStyle(fontSize: 12, color: AppColors.muted)),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: [
                _sortToggleBtn(),
                GestureDetector(
                  onTap: () => _showQuickSaleDialog(context),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                        color: AppColors.accent2, borderRadius: BorderRadius.circular(6)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.point_of_sale_outlined, size: 16, color: Colors.white),
                      const SizedBox(width: 6),
                      const Text('Quick Sale', style: TextStyle(
                          fontSize: 12, color: Colors.white, fontWeight: FontWeight.w600)),
                    ]),
                  ),
                ),
                GestureDetector(
                  onTap: () => _showNewOrderDialog(context),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                        color: AppColors.accent, borderRadius: BorderRadius.circular(6)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.add, size: 16, color: Colors.white),
                      const SizedBox(width: 6),
                      const Text('New Order', style: TextStyle(
                          fontSize: 12, color: Colors.white, fontWeight: FontWeight.w600)),
                    ]),
                  ),
                ),
                _exportCsvButton(),
                _gcashAdjButton(),
              ]),
              const SizedBox(height: 16),
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _kpiCaption(),
                const SizedBox(height: 6),
                GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 3.0,
                children: [
                  _kpi('Total', '$_trueTotal', AppColors.text, Icons.receipt_long_outlined),
                  _kpi('Pending', '$_truePending', AppColors.warn, Icons.hourglass_empty_rounded),
                  _kpi('Out for Delivery', '$_trueTransit', AppColors.accent, Icons.local_shipping_outlined),
                  _kpi('Fulfilled', '$_trueDelivered', AppColors.accent2, Icons.check_circle_outline),
                  _kpi('Unpaid', '$_trueUnpaid', AppColors.danger, Icons.payments_outlined),
                ],
              ),
                const SizedBox(height: 10),
                _windowNote(),
              ]),
              const SizedBox(height: 16),
              // Search + tabs card (top portion — rounded-top, flat-bottom when list follows)
              Container(
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  border: Border.all(color: AppColors.border),
                  borderRadius: loading || _filteredCache.isEmpty
                      ? BorderRadius.circular(10)
                      : const BorderRadius.vertical(top: Radius.circular(10)),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                    child: SizedBox(
                      height: 36,
                      child: TextField(
                        controller: _searchCtrl,
                        style: TextStyle(fontSize: 13, color: AppColors.text),
                        decoration: InputDecoration(
                          hintText: 'Search by name, phone, or order ID…',
                          hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
                          prefixIcon: Icon(Icons.search, size: 15, color: AppColors.muted),
                          prefixIconConstraints:
                              const BoxConstraints(minWidth: 36, minHeight: 36),
                          suffixIcon: _searchQuery.isNotEmpty
                              ? IconButton(
                                  icon: Icon(Icons.close, size: 15, color: AppColors.muted),
                                  onPressed: () {
                                    _searchCtrl.clear();
                                    setState(() => _searchQuery = '');
                                  },
                                  style: IconButton.styleFrom(
                                    minimumSize: const Size(28, 28),
                                    fixedSize: const Size(28, 28),
                                    padding: EdgeInsets.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                )
                              : null,
                          filled: true,
                          fillColor: AppColors.surface2,
                          isDense: true,
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: AppColors.border)),
                          enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: AppColors.border)),
                          focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: AppColors.accent, width: 1.5)),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: Stack(children: [
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(children: _filterChips(orders)),
                      ),
                      Positioned(
                        right: 0, top: 0, bottom: 0,
                        child: IgnorePointer(
                          child: SizedBox(
                            width: 32,
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.centerLeft,
                                  end: Alignment.centerRight,
                                  colors: [
                                    AppColors.surface.withValues(alpha: 0),
                                    AppColors.surface,
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ]),
                  ),
                  if (loading || _filteredCache.isEmpty)
                    Divider(color: AppColors.border, height: 1),
                  if (loading)
                    Padding(
                      padding: const EdgeInsets.all(40),
                      child: Center(child: CircularProgressIndicator(color: AppColors.accent)),
                    )
                  else if (_filteredCache.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(48),
                      child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.receipt_long_outlined, size: 48, color: AppColors.muted),
                        const SizedBox(height: 12),
                        Text(
                          _searchQuery.isNotEmpty
                              ? 'No results for "${_searchQuery.trim()}"'
                              : _tab == 'Active' ? 'No active orders' : 'No orders',
                          style: TextStyle(fontSize: 14, color: AppColors.muted),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _searchQuery.isNotEmpty
                              ? 'Try a different name, phone, or order ID'
                              : 'Tap "New Order" to get started',
                          style: TextStyle(fontSize: 12, color: AppColors.border),
                        ),
                      ])),
                    ),
                ]),
              ),
            ]),
          ),
        ),

        // ── Lazy card list ────────────────────────────────────────────────
        if (!loading && _filteredCache.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (_, i) => Padding(
                  padding: EdgeInsets.only(bottom: 10, top: i == 0 ? 8 : 0),
                  child: _mobileOrderCard(context, pagedOrders[i]),
                ),
                childCount: pagedOrders.length,
              ),
            ),
          ),

        if (!loading && _filteredCache.isNotEmpty)
          SliverToBoxAdapter(
            child: PaginationBar(
              currentPage:       pg,
              totalItems:        _filteredCache.length,
              pageSize:          _pageSize,
              onPageChanged:     _onOrdersPageChanged,
              onPageSizeChanged: (s) => setState(() { _pageSize = s; _currentPage = 1; }),
              label: 'orders',
            ),
          ),

        const SliverPadding(padding: EdgeInsets.only(bottom: 24)),
      ],
    );
  }

  Widget _mobileOrderCard(BuildContext context, OrderModel o) {
    final isPhone    = MediaQuery.sizeOf(context).width < 600;
    final nextStatus = _orderNextStatus(o);
    final nextLabel  = _orderNextLabel(o, nextStatus);
    final nextColor  = _orderNextColor(o.status);

    final isComplete  = o.status == 'Delivered' || o.status == 'Picked Up' ||
                        o.status == 'Cancelled' || o.status == 'Completed';
    final canAdvance  = nextStatus.isNotEmpty && !isComplete;
    final canMarkPaid = o.paymentStatus == 'Unpaid' && o.status != 'Cancelled';
    final canCancel   = !isComplete;
    final isPaid      = o.paymentStatus == 'Paid';
    final isDelivery  = o.type == 'Delivery';

    // Status colour
    final statusColor = switch (o.status) {
      'Pending'               => AppColors.warn,
      'Confirmed'             => AppColors.accent,
      'On the Way to Pick Up' => AppColors.accent,
      'Gallons Collected'     => AppColors.accent,
      'Refilling'             => AppColors.accent,
      'In Transit'            => AppColors.accent,
      'Ready for Pickup'      => AppColors.accent2,
      'Delivered'             => AppColors.accent2,
      'Picked Up'             => AppColors.accent2,
      'Completed'             => AppColors.accent2,
      'Cancelled'             => AppColors.danger,
      _                       => AppColors.muted,
    };

    final isNew = NewOrderService.instance.isNew(o);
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

        // ── Card header ───────────────────────────────────────────
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: statusColor.withValues(alpha: 0.06),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(11)),
          ),
          child: Row(children: [
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(o.customerName,
                    style: TextStyle(
                        fontSize: 15,
                        color: AppColors.text,
                        fontWeight: FontWeight.bold)),
                if (!isPhone)
                  Text(CustomerModel.subLine(
                          o.customerId,
                          (_customerMap[o.customerId]?['contact'] as String?) ?? o.customerContact),
                      style: AppTextStyles.labelMd.copyWith(
                          color: AppColors.text2)),
                _customerStatusChip(o.customerId),
                _balanceChip(o.customerId),
                if (o.householdId.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  _householdChip(),
                ],
                if (_hasGallonConflict(o)) ...[
                  const SizedBox(height: 2),
                  _gallonConflictChip(),
                ],
                _gallonCodesLine(o),
                const SizedBox(height: 2),
                Text(o.displayId,
                    style: TextStyle(
                        fontSize: 11,
                        color: AppColors.muted,
                        fontFeatures: const [FontFeature('tnum')])),
                Text(_relTime(o.createdAt),
                    style: TextStyle(fontSize: 10, color: AppColors.muted)),
              ]),
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (isNew) ...[
                  _newPill(),
                  const SizedBox(height: 3),
                ],
                _statusBadge(o.status),
                if (_isWaiting(o)) ...[
                  const SizedBox(height: 3),
                  _waitingTag(),
                ],
                if (o.status == 'Cancelled' &&
                    o.cancelledByRole == 'customer') ...[
                  const SizedBox(height: 3),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.danger.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                          color: AppColors.danger.withValues(alpha: 0.25)),
                    ),
                    child: Text('by customer',
                        style: TextStyle(
                            fontSize: 9,
                            color: AppColors.danger,
                            fontWeight: FontWeight.w600)),
                  ),
                ],
              ],
            ),
          ]),
        ),

        // ── Order details ──────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            // Type + qty + amount row
            Wrap(spacing: 8, runSpacing: 6, children: [
              _typeBadge(o),
              _infoPill(Icons.water_drop_outlined,
                  '${o.quantity} Gallon${o.quantity > 1 ? "s" : ""}',
                  AppColors.accent),
              _infoPill(Icons.payments_outlined,
                  '₱${o.amount.toStringAsFixed(0)}',
                  AppColors.accent2),
              _infoPill(
                  isPaid
                      ? Icons.check_circle_outline
                      : Icons.pending_outlined,
                  isPaid ? 'Paid' : '${paymentLabel(o)} (${o.paymentMethod})',
                  isPaid ? AppColors.accent2 : AppColors.warn),
              if (o.isRewardRedemption)
                _infoPill(Icons.card_giftcard_rounded,
                    '${o.categoryLabel} · ${o.stampCost ?? 0} stamps',
                    AppColors.warn),
            ]),
            OrderNoteLine(order: o),
            GcashOrderActions(key: ValueKey('gcash-${o.id}'), order: o),
            // Address — delivery orders only
            if (isDelivery && o.address.isNotEmpty) ...[
              const SizedBox(height: 8),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.location_on_outlined,
                    size: 14, color: AppColors.muted),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(o.address,
                      style: TextStyle(
                          fontSize: 12, color: AppColors.text2),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                ),
              ]),
            ],
          ]),
        ),

        // ── Action buttons ─────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(children: [

            // Primary advance button
            if (canAdvance) ...[
              _mobileBigBtn(
                label: nextLabel,
                color: nextColor,
                onTap: () => _advanceWithScanCheck(
                    context, o, nextStatus, nextLabel),
              ),
              const SizedBox(height: 8),
            ],

            // Secondary row: Mark Paid + View Details + Notify (SMS gated)
            Row(children: [
              if (canMarkPaid && o.paymentMethod != 'GCash') ...[
                Expanded(
                  child: _mobileSecBtn(
                    label: 'Mark Paid',
                    icon: Icons.payments_outlined,
                    color: AppColors.accent2,
                    onTap: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      final ok =
                          await confirmPaymentToggle(context, o, 'Paid');
                      if (ok == true) {
                        if (mounted) setState(() => _savingPaymentIds.add(o.id!));
                        try {
                          await FirestoreService.updateOrderPayment(o.id!, 'Paid',
                              byUid: _currentUid ?? '', byName: _currentUserName ?? '');
                        } catch (e) {
                          if (mounted) setState(() => _savingPaymentIds.remove(o.id!));
                          messenger.showSnackBar(SnackBar(
                            content: Text(friendlyError(e)),
                            backgroundColor: AppColors.danger,
                          ));
                          return;
                        }
                        if (mounted) setState(() => _savingPaymentIds.remove(o.id!));
                      }
                    },
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: _mobileSecBtn(
                  label: 'Details',
                  icon: Icons.open_in_new,
                  color: AppColors.muted,
                  onTap: () => _showOrderDetail(context, o),
                ),
              ),
              if (_smsEnabled && _hasNotifyableStatus(o)) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: _mobileSecBtn(
                    label: 'Notify',
                    icon: Icons.sms_outlined,
                    color: AppColors.accent,
                    onTap: () => _notifyCustomer(context, o),
                  ),
                ),
              ],
            ]),

            // Tertiary row: Cancel + Delete + Receipt (dangerous/utility)
            if (canCancel ||
                o.status == 'Delivered' ||
                o.status == 'Picked Up' ||
                o.status == 'Completed' ||
                isPaid) ...[
              const SizedBox(height: 8),
              Row(children: [
                if (canCancel) ...[
                  Expanded(
                    child: _mobileDangerBtn(
                      label: 'Cancel',
                      icon: Icons.close,
                      color: AppColors.danger,
                      onTap: () => _confirmCancel(context, o),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                if (o.status == 'Delivered' ||
                    o.status == 'Picked Up' ||
                    o.status == 'Completed' ||
                    isPaid) ...[
                  Expanded(
                    child: _mobileDangerBtn(
                      label: 'Receipt',
                      icon: Icons.receipt_outlined,
                      color: AppColors.accent2,
                      onTap: () => showDialog(
                          context: context,
                          builder: (_) => ReceiptDialog(order: o)),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: _mobileDangerBtn(
                    label: 'Delete',
                    icon: Icons.delete_outline,
                    color: AppColors.danger,
                    onTap: () => _confirmDelete(context, o),
                  ),
                ),
              ]),
            ],
          ]),
        ),
      ]),
    );
  }

  void _advanceWithScanCheck(BuildContext context, OrderModel o,
      String nextStatus, String nextLabel) {
    _confirmAdvance(context, o, nextStatus, nextLabel,
        gallonsToAtStation: _orderGallonsToStation(o, nextStatus));
  }

  Widget _mobileBigBtn({
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(8),
            boxShadow: [
              BoxShadow(
                  color: color.withValues(alpha: 0.3),
                  blurRadius: 6,
                  offset: const Offset(0, 2)),
            ],
          ),
          child: Text(label,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 14,
                  color: Colors.white,
                  fontWeight: FontWeight.bold)),
        ),
      );

  Widget _mobileSecBtn({
    required String label,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.08),
            border: Border.all(color: color.withValues(alpha: 0.4)),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 6),
            Text(label,
                style: TextStyle(
                    fontSize: 13,
                    color: color,
                    fontWeight: FontWeight.w600)),
          ]),
        ),
      );

  Widget _mobileDangerBtn({
    required String label,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.07),
            border: Border.all(color: color.withValues(alpha: 0.3)),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 5),
            Text(label,
                style: TextStyle(
                    fontSize: 12,
                    color: color,
                    fontWeight: FontWeight.w500)),
          ]),
        ),
      );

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
          Text(label,
              style: TextStyle(
                  fontSize: 11,
                  color: color,
                  fontWeight: FontWeight.w600)),
        ]),
      );

  // ── Helpers ──────────────────────────────────────────────────────────────

  TextStyle _colStyle() => TextStyle(
      fontSize: 10, color: AppColors.muted,
      fontWeight: FontWeight.w600, letterSpacing: 0.5);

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

  Widget _typeBadge(OrderModel o) {
    final type       = o.type;
    final isDelivery = type == 'Delivery';
    final isPickup   = type == 'Pick-up';
    final dispatchColor = isDelivery ? AppColors.accent : isPickup ? AppColors.accent2 : AppColors.muted;
    final dispatchIcon  = isDelivery ? Icons.delivery_dining
        : isPickup ? Icons.shopping_bag_outlined : Icons.storefront_outlined;
    final isRefill   = o.isRefill;
    final catColor   = isRefill ? AppColors.accent2 : AppColors.accent;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: dispatchColor.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: dispatchColor.withValues(alpha: 0.4)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(dispatchIcon, size: 10, color: dispatchColor),
            const SizedBox(width: 4),
            Text(type, style: TextStyle(fontSize: 10,
                fontWeight: FontWeight.w600, color: dispatchColor)),
          ]),
        ),
        const SizedBox(height: 3),
        if (o.isReward)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: AppColors.warn.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: AppColors.warn.withValues(alpha: 0.4)),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.card_giftcard_rounded, size: 9, color: AppColors.warn),
              const SizedBox(width: 3),
              Text(o.categoryLabel, style: TextStyle(fontSize: 9, color: AppColors.warn,
                  fontWeight: FontWeight.w700)),
            ]),
          )
        else
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: catColor.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: catColor.withValues(alpha: 0.3)),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(isRefill ? Icons.recycling : Icons.add_circle_outline,
                  size: 9, color: catColor),
              const SizedBox(width: 3),
              Text(isRefill ? 'Refill' : 'New Gallon',
                  style: TextStyle(fontSize: 9, color: catColor,
                      fontWeight: FontWeight.w600)),
            ]),
          ),
      ],
    );
  }

  /// Status tabs + the Unpaid toggle. Each count is the number of rows that
  /// chip would list right now (same source, Unpaid toggle and search).
  List<Widget> _filterChips(List<OrderModel> orders) => [
    ..._tabs.map((t) {
      final count = _filter(orders, tab: t).length;
      final sel   = _tab == t;
      return GestureDetector(
        onTap: () => setState(() {
          _tab = t;
          _cacheKey = null;
          _currentPage = 1;
        }),
        child: Container(
          margin: const EdgeInsets.only(right: 6),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: sel ? AppColors.accent : AppColors.surface2,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: sel ? AppColors.accent : AppColors.border),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(t, style: TextStyle(fontSize: 12,
                color: sel ? Colors.white : AppColors.text2,
                fontWeight: sel ? FontWeight.w600 : FontWeight.normal)),
            if (count > 0) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: sel ? Colors.white.withValues(alpha: 0.25) : AppColors.border,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text('$count', style: TextStyle(
                    fontSize: 10,
                    color: sel ? Colors.white : AppColors.muted,
                    fontWeight: FontWeight.w600)),
              ),
            ],
          ]),
        ),
      );
    }),
    _unpaidFilterChip(),
  ];

  /// Selected = filled red; unselected = red outline (never looks "on").
  Widget _unpaidFilterChip() {
    final sel = _showUnpaidOnly;
    // Rows the Unpaid filter shows (or would show once tapped, which jumps
    // non-debt tabs to All) for the current search.
    final count = _filter(_debtOrders,
        tab: sel || kDebtStatuses.contains(_tab) ? _tab : 'All',
        unpaid: true).length;
    return GestureDetector(
      onTap: () => setState(() {
        _showUnpaidOnly = !_showUnpaidOnly;
        // Debt is never an active status — jump to All so rows are visible.
        if (_showUnpaidOnly && !kDebtStatuses.contains(_tab)) _tab = 'All';
        _cacheKey = null;
        _currentPage = 1;
      }),
      child: Container(
        margin: const EdgeInsets.only(left: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: sel ? AppColors.danger : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: AppColors.danger, width: sel ? 1 : 1.5),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(sel ? Icons.check_rounded : Icons.payments_outlined, size: 12,
              color: sel ? Colors.white : AppColors.danger),
          const SizedBox(width: 5),
          Text('Unpaid', style: TextStyle(
              fontSize: 12,
              color: sel ? Colors.white : AppColors.danger,
              fontWeight: FontWeight.w600)),
          if (count > 0) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: sel
                    ? Colors.white.withValues(alpha: 0.25)
                    : AppColors.danger.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text('$count', style: TextStyle(
                  fontSize: 10,
                  color: sel ? Colors.white : AppColors.danger,
                  fontWeight: FontWeight.w600)),
            ),
          ],
        ]),
      ),
    );
  }

  /// Finished-order tabs (and All) are windowed unless Unpaid is on.
  bool get _isWindowedView =>
      !_showUnpaidOnly && (_tab == 'All' || _finishedStatuses.contains(_tab));

  Widget _kpiCaption() => Text('ALL TIME · ${LedgerCalc.liveOnlyLabel.toUpperCase()}',
      style: TextStyle(fontSize: 11, color: AppColors.muted,
          fontWeight: FontWeight.w600, letterSpacing: 0.6));

  /// States exactly what the list below covers — no silent window.
  Widget _windowNote() {
    final String text;
    if (_showUnpaidOnly) {
      text = 'Showing all unpaid orders (all time) · delivered, picked up or '
          'completed and not yet paid';
    } else if (_isWindowedView) {
      text = _noMoreOlder
          ? 'Showing all finished orders (older ones loaded)'
          : _lastOlderDoc == null
              ? 'Showing active orders + finished orders from the last '
                '$_kWindowDays days'
              : 'Showing active orders + finished orders from the last '
                '$_kWindowDays days and older pages loaded';
    } else {
      text = 'Showing all active orders';
    }
    return Row(children: [
      Icon(Icons.filter_list_rounded, size: 14, color: AppColors.muted),
      const SizedBox(width: 6),
      Expanded(child: Text(text,
          style: TextStyle(fontSize: 12, color: AppColors.muted))),
      if (_isWindowedView && !_noMoreOlder)
        TextButton(
          onPressed: _olderLoading ? null : _loadOlderFinished,
          style: TextButton.styleFrom(
              minimumSize: const Size(0, 44),
              foregroundColor: AppColors.accent),
          child: Text(_olderLoading ? 'Loading…' : 'Load older',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
        ),
    ]);
  }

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
      final snap = await FirestoreService.streamUnpaidOrders(customerId).first;
      debt = snap.docs
          .map((d) => OrderModel.fromMap(d.id, d.data() as Map<String, dynamic>))
          .where(isDebt)
          .toList();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(friendlyError(e)), backgroundColor: AppColors.danger));
      }
      return;
    }
    if (!mounted) return;
    final total = debt.fold<double>(0, (s, o) => s + o.amount);
    final outOfDate = (total - stored).abs() >= 0.005;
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
                Text('₱${o.amount.toStringAsFixed(0)}',
                    style: TextStyle(fontSize: 12, color: AppColors.text,
                        fontWeight: FontWeight.w600)),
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
        ],
      ),
    );
  }

  Widget _paymentCell(OrderModel o) {
    final isPaid = o.paymentStatus == 'Paid';
    final color = isPaid
        ? AppColors.accent2
        : o.status == 'Cancelled'
            ? AppColors.muted
            : isPayOnDelivery(o)
                ? AppColors.warn
                : AppColors.danger;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(o.paymentMethod, style: TextStyle(fontSize: 11, color: AppColors.text2)),
        const SizedBox(height: 2),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(3),
              border: Border.all(color: color.withValues(alpha: 0.3))),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(isPaid ? Icons.check_circle : Icons.radio_button_unchecked,
                size: 8, color: color),
            const SizedBox(width: 3),
            Text(paymentLabel(o),
                style: TextStyle(fontSize: 9, color: color,
                    fontWeight: FontWeight.w600)),
          ]),
        ),
        if (o.paymentMethod == 'GCash' &&
            o.gcashRefNumber != null &&
            o.gcashRefNumber!.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            'Ref: ${o.gcashRefNumber}',
            style: TextStyle(
                fontSize: 9, color: AppColors.muted, fontFeatures: const [FontFeature('tnum')]),
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ],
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

  Widget _actionButtons(BuildContext context, OrderModel o) {
    final nextStatus = _orderNextStatus(o);
    final nextLabel  = _orderNextLabelShort(o, nextStatus);
    final nextColor  = _orderNextColor(o.status);

    final isComplete  = o.status == 'Delivered' || o.status == 'Picked Up' || o.status == 'Cancelled' || o.status == 'Completed';
    final canAdvance  = nextStatus.isNotEmpty && !isComplete;
    final canMarkPaid = o.paymentStatus == 'Unpaid' && o.status != 'Cancelled';
    final canCancel   = !isComplete;

    return Row(mainAxisSize: MainAxisSize.min, children: [
      // Advance status
      if (canAdvance)
        _actionChip(nextLabel, nextColor,
            () => _advanceWithScanCheck(context, o, nextStatus,
                _orderNextLabel(o, nextStatus))),
      if (canAdvance && canMarkPaid) const SizedBox(width: 5),

      // Mark Paid — hidden for GCash so staff must open the detail dialog
      // (where the ref number is shown) before confirming payment.
      if (canMarkPaid && o.paymentMethod != 'GCash')
        _actionChip('Mark Paid', AppColors.accent2, () async {
          final ok = await confirmPaymentToggle(context, o, 'Paid');
          if (ok == true) {
            await FirestoreService.updateOrderPayment(o.id!, 'Paid',
                byUid: _currentUid ?? '', byName: _currentUserName ?? '');
          }
        }),
      if (canMarkPaid && canCancel) const SizedBox(width: 5),

      // Cancel
      if (canCancel)
        Tooltip(
          message: 'Cancel order',
          child: GestureDetector(
            onTap: () => _confirmCancel(context, o),
            child: Container(
              width: 36, height: 36,
              decoration: BoxDecoration(
                color: AppColors.danger.withValues(alpha: 0.08),
                border: Border.all(color: AppColors.danger.withValues(alpha: 0.35)),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Icon(Icons.close, size: 16, color: AppColors.danger),
            ),
          ),
        ),

      // View detail button always visible
      const SizedBox(width: 5),
      Tooltip(
        message: 'View details',
        child: GestureDetector(
          onTap: () => _showOrderDetail(context, o),
          child: Container(
            width: 36, height: 36,
            decoration: BoxDecoration(
              color: AppColors.surface2,
              border: Border.all(color: AppColors.border),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Icon(Icons.open_in_new, size: 16, color: AppColors.muted),
          ),
        ),
      ),

      // Notify button — visible when SMS is enabled and order has a template status
      if (_smsEnabled && _hasNotifyableStatus(o)) ...[
        const SizedBox(width: 5),
        Tooltip(
          message: 'Send SMS notification to customer',
          child: GestureDetector(
            onTap: () => _notifyCustomer(context, o),
            child: Container(
              width: 36, height: 36,
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: 0.08),
                border: Border.all(color: AppColors.accent.withValues(alpha: 0.35)),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Icon(Icons.sms_outlined, size: 16, color: AppColors.accent),
            ),
          ),
        ),
      ],

      // Receipt button — visible for completed or paid orders
      if (o.status == 'Delivered' || o.status == 'Picked Up' || o.status == 'Completed' || o.paymentStatus == 'Paid') ...[
        const SizedBox(width: 5),
        Tooltip(
          message: 'Print Receipt',
          child: GestureDetector(
            onTap: () => showDialog(
              context: context,
              builder: (_) => ReceiptDialog(order: o),
            ),
            child: Container(
              width: 36, height: 36,
              decoration: BoxDecoration(
                color: AppColors.accent2.withValues(alpha: 0.08),
                border: Border.all(color: AppColors.accent2.withValues(alpha: 0.35)),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Icon(Icons.receipt_outlined, size: 16, color: AppColors.accent2),
            ),
          ),
        ),
      ],

      // Delete — permanently removes the record from Firestore
      const SizedBox(width: 5),
      Tooltip(
        message: 'Delete order permanently',
        child: GestureDetector(
          onTap: () => _confirmDelete(context, o),
          child: Container(
            width: 36, height: 36,
            decoration: BoxDecoration(
              color: AppColors.danger.withValues(alpha: 0.08),
              border: Border.all(color: AppColors.danger.withValues(alpha: 0.35)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Icon(Icons.delete_outline, size: 16, color: AppColors.danger),
          ),
        ),
      ),
    ]);
  }

  Widget _actionChip(String label, Color color, VoidCallback onTap) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            border: Border.all(color: color.withValues(alpha: 0.4)),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(label, style: TextStyle(
              fontSize: 11, color: color, fontWeight: FontWeight.w600)),
        ),
      );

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
    showDialog(
      context: context,
      builder: (ctx) {
        var working = false;
        return StatefulBuilder(
          builder: (ctx, setS) => Dialog(
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.delete_forever, color: AppColors.danger, size: 40),
                const SizedBox(height: 12),
                Text('Delete Order?', style: TextStyle(
                    color: AppColors.text, fontSize: 16, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Text(
                  'Permanently delete ${o.displayId}?\n'
                  'This removes it from all records and cannot be undone.',
                  style: TextStyle(color: AppColors.muted, fontSize: 13),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                Row(children: [
                  Expanded(child: OutlinedButton(
                    onPressed: working ? null : () => Navigator.pop(ctx),
                    style: OutlinedButton.styleFrom(foregroundColor: AppColors.muted,
                        side: BorderSide(color: AppColors.border)),
                    child: const Text('Back'),
                  )),
                  const SizedBox(width: 12),
                  Expanded(child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.danger,
                        foregroundColor: Colors.white,
                        elevation: 0),
                    onPressed: working ? null : () async {
                      setS(() => working = true);
                      try {
                        await FirestoreService.orders.doc(o.id!).delete();
                        if (ctx.mounted) Navigator.pop(ctx);
                      } catch (e) {
                        if (ctx.mounted) {
                          Navigator.pop(ctx);
                          ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
                            content: Text('Delete failed: ${friendlyError(e)}'),
                            backgroundColor: AppColors.danger,
                          ));
                        }
                      }
                    },
                    child: working
                        ? const SizedBox(width: 18, height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2,
                                color: Colors.white))
                        : const Text('Delete'),
                  )),
                ]),
              ]),
            )),
          ),
        );
      },
    );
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
    );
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
                      Text(isPaid ? 'Payment received' : 'Payment pending',
                          style: TextStyle(fontSize: 11,
                              color: isPaid ? AppColors.accent2 : AppColors.danger)),
                    ])),
                    Text('₱${o.amount.toStringAsFixed(0)}',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold,
                            color: AppColors.text, fontFeatures: const [FontFeature('tnum')])),
                  ]),
                ),

                // Mark Paid / Mark Unpaid — visible regardless of delivery status
                if (!isCancelled) ...[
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
                            final wasPaid = status == 'Paid';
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
                                          status == 'PendingAcknowledged'
                                              ? 'Delivered with payment pending by $byName'
                                              : 'Marked $status by $byName',
                                          style: TextStyle(fontSize: 12,
                                              color: AppColors.text2),
                                          overflow: TextOverflow.ellipsis),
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

                if (!isCancelled && !isDelivered)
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
    if (o.address.isNotEmpty) ...[
      const SizedBox(height: 10),
      _infoTile('Delivery Address', o.address, icon: Icons.location_on_outlined),
      if (hasMappableAddress(o.type, o.address))
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => openInGoogleMaps(o.address),
            icon: const Icon(Icons.map_outlined, size: 16),
            label: const Text('Open in Google Maps',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.accent,
              minimumSize: const Size(0, 44),
            ),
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
                  _qtyBtn(Icons.add, () => setState(() => _quantity++)),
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
        'customerContact': '',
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
                    child: TextField(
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
          child: TextField(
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
