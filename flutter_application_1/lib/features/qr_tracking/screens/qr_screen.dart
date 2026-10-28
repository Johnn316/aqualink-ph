import 'dart:async';
import 'package:flutter_application_1/core/widgets/archive_dialog.dart';
import 'package:flutter_application_1/core/paging/paged_query.dart';
import 'package:flutter_application_1/core/services/permissions.dart';
import 'package:flutter_application_1/core/widgets/list_toolbar.dart';
import 'package:flutter_application_1/core/widgets/page_nav.dart';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/features/qr_tracking/models/gallon_model.dart';
import 'package:flutter_application_1/features/customers/models/customer_model.dart';
import 'package:flutter_application_1/core/widgets/thermal_label_print.dart';
import 'package:flutter_application_1/core/utils/money_input.dart';
import 'package:flutter_application_1/core/widgets/collect_payment_dialog.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';
import 'package:flutter_application_1/core/utils/errors.dart';

class QrScreen extends StatefulWidget {
  const QrScreen({super.key});
  @override
  State<QrScreen> createState() => _QrScreenState();
}

class _QrScreenState extends State<QrScreen> {
  GallonModel? _scanned;
  bool _lookingUp = false;
  String? _notFound;
  final _searchCtrl = TextEditingController();
  List<CustomerModel> _customers = [];
  // Registry: filters + server pages of 10 (no full-collection listener).
  String _gSearch = '';
  String _gSort = 'newest';   // newest | oldest | name | fills | filled
  String _gStatus = '';
  String _gHousehold = '';
  DateFilterValue? _gDate;
  bool _groupByCustomer = false;
  final Set<String> _selected = {};
  final Set<String> _collapsedCustomers = {};
  final Map<String, int> _custGallonCounts = {};
  Map<String, String> _households = {};
  late final PagedQuery<GallonModel> _gPager = PagedQuery(
    query: _gQuery(),
    map: (d) => GallonModel.fromMap(d.id, d.data()!),
    pageSize: 10,
  );

  // Extra customer details loaded after a successful scan/lookup
  String _scannedContact       = '';
  String _scannedAddress       = '';
  String _scannedPaymentStatus = '';
  double _scannedUnpaidBalance = 0.0;
  int    _scannedUnpaidCount   = 0;
  String _scannedHouseholdName = '';
  double _scannedHouseholdBalance = 0.0;
  bool   _detailsLoading       = false;
  final Set<String> _busyPrintIds = {};

  final _gallonsScrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _gPager.first();
    _loadHouseholds();
    _loadCustomers();
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    _gPager.dispose();
    _searchCtrl.dispose();
    _gallonsScrollCtrl.dispose();
    super.dispose();
  }

  void _onTheme() => setState(() {});

  Future<void> _loadCustomers() async {
    final snap = await FirestoreService.customers
        .get(const GetOptions(source: Source.server));
    if (mounted) {
      setState(() {
        _customers = snap.docs
            .map((d) => CustomerModel.fromMap(d.id, d.data() as Map<String, dynamic>))
            .toList();
      });
    }
  }

  // ── Fetch customer contact/address + latest order payment status ──────────
  Future<void> _fetchCustomerDetails(String customerId) async {
    if (customerId.isEmpty) return;
    setState(() => _detailsLoading = true);

    String contact   = '—';
    String address   = '—';
    String payStatus = '—';

    // 1. Customer contact + address (independent — always try)
    try {
      final custDoc = await FirestoreService.customers.doc(customerId).get();
      // Also check users collection as fallback (auth-registered customers)
      Map<String, dynamic> cData =
          custDoc.exists ? custDoc.data() as Map<String, dynamic> : {};
      if (!custDoc.exists || (cData['contact'] == null && cData['address'] == null)) {
        final userDoc = await FirebaseFirestore.instance
            .collection('users')
            .doc(customerId)
            .get();
        if (userDoc.exists) {
          final uData = userDoc.data() as Map<String, dynamic>;
          cData = {...uData, ...cData}; // customers doc takes precedence
        }
      }
      contact = (cData['contact'] as String? ?? '').isNotEmpty
          ? cData['contact'] as String
          : '—';
      address = (cData['address'] as String? ?? '').isNotEmpty
          ? cData['address'] as String
          : '—';
      final ub = (cData['unpaidBalance'] as num?)?.toDouble() ?? 0.0;
      final uc = (cData['unpaidCount']   as num?)?.toInt()    ?? 0;
      final hid = cData['householdId'] as String? ?? '';
      String hName = ''; double hBalance = 0.0;
      if (hid.isNotEmpty) {
        try {
          final hSnap = await FirebaseFirestore.instance
              .collection('households').doc(hid).get();
          hName    = hSnap.data()?['name']          as String? ?? '';
          hBalance = (hSnap.data()?['unpaidBalance'] as num?)?.toDouble() ?? 0.0;
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _scannedUnpaidBalance    = ub;
          _scannedUnpaidCount      = uc;
          _scannedHouseholdName    = hName;
          _scannedHouseholdBalance = hBalance;
        });
      }
    } catch (_) {}

    // 2. Payment status from most recent order (separate — failure doesn't block above)
    try {
      // Avoid composite-index requirement: fetch recent orders client-side sorted
      final ordSnap = await FirestoreService.orders
          .where('customerId', isEqualTo: customerId)
          .limit(10)
          .get();
      if (ordSnap.docs.isNotEmpty) {
        final active = ordSnap.docs
            .map((d) => d.data() as Map<String, dynamic>)
            .where((d) => d['isHistorical'] != true &&
                (d['status'] as String? ?? '') != 'Cancelled')
            .toList();
        if (active.isNotEmpty) {
          // Sort by createdAt descending in Dart (no index needed)
          active.sort((a, b) {
            final ta = (a['createdAt'] as Timestamp?)?.millisecondsSinceEpoch ?? 0;
            final tb = (b['createdAt'] as Timestamp?)?.millisecondsSinceEpoch ?? 0;
            return tb.compareTo(ta);
          });
          payStatus = active.first['paymentStatus'] as String? ?? '—';
        }
      }
    } catch (_) {}

    if (mounted) {
      setState(() {
        _scannedContact       = contact;
        _scannedAddress       = address;
        _scannedPaymentStatus = payStatus;
        _detailsLoading       = false;
      });
    }
  }

  // ── Open camera scanner ───────────────────────────────────────────────────
  void _openScanner() {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (_) => _QrScannerDialog(
        onScanned: (String qrData) {
          Navigator.pop(context);
          _lookupByQr(qrData);
        },
      ),
    );
  }

  // ── Lookup by scanned QR data ─────────────────────────────────────────────
  // QR format stored in Firestore: 'AQUALINK:GAL-001:customerId'
  Future<void> _lookupByQr(String qrData) async {
    setState(() {
      _lookingUp = true; _scanned = null; _notFound = null;
      _scannedContact = ''; _scannedAddress = ''; _scannedPaymentStatus = '';
      _scannedUnpaidBalance = 0.0; _scannedUnpaidCount = 0;
      _scannedHouseholdName = ''; _scannedHouseholdBalance = 0.0;
    });
    try {
      // Extract gallonCode from our format: AQUALINK:GAL-001:uid
      String gallonCode = qrData;
      if (qrData.startsWith('AQUALINK:')) {
        final parts = qrData.split(':');
        if (parts.length >= 2) gallonCode = parts[1];
      }

      // Search by gallonCode first
      var snap = await FirestoreService.gallons
          .where('gallonCode', isEqualTo: gallonCode.toUpperCase())
          .get();

      // Fallback: search by full qrCode field
      if (snap.docs.isEmpty) {
        snap = await FirestoreService.gallons
            .where('qrCode', isEqualTo: qrData)
            .get();
      }

      if (!mounted) return;
      if (snap.docs.isEmpty) {
        setState(() => _notFound = 'Scanned: "$gallonCode"\nNo matching gallon found in registry.');
        return;
      }

      final gallon = GallonModel.fromMap(
          snap.docs.first.id, snap.docs.first.data() as Map<String, dynamic>);
      setState(() => _scanned = gallon);
      _fetchCustomerDetails(gallon.customerId);
    } catch (e) {
      if (mounted) setState(() => _notFound = 'Error reading registry: ${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _lookingUp = false);
    }
  }

  // ── Manual lookup by typed code ───────────────────────────────────────────
  Future<void> _lookupGallon() async {
    final code = _searchCtrl.text.trim().toUpperCase();
    if (code.isEmpty) return;
    setState(() {
      _lookingUp = true; _scanned = null; _notFound = null;
      _scannedContact = ''; _scannedAddress = ''; _scannedPaymentStatus = '';
      _scannedUnpaidBalance = 0.0; _scannedUnpaidCount = 0;
      _scannedHouseholdName = ''; _scannedHouseholdBalance = 0.0;
    });
    try {
      final snap = await FirestoreService.gallons
          .where('gallonCode', isEqualTo: code)
          .get();
      if (!mounted) return;
      if (snap.docs.isEmpty) {
        setState(() => _notFound = 'No gallon found with code "$code".');
        return;
      }
      final gallon = GallonModel.fromMap(
          snap.docs.first.id, snap.docs.first.data() as Map<String, dynamic>);
      setState(() => _scanned = gallon);
      _fetchCustomerDetails(gallon.customerId);
    } catch (e) {
      if (mounted) setState(() => _notFound = 'Error reading registry: ${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _lookingUp = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: CustomScrollView(
        controller: _gallonsScrollCtrl,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.all(20),
            sliver: SliverList(
              delegate: SliverChildListDelegate([

                // ── Header ────────────────────────────────────────────
                Builder(builder: (ctx) {
                  final isPhone = MediaQuery.sizeOf(ctx).width < 600;
                  final buttons = Wrap(spacing: 8, runSpacing: 8, children: [
                    ElevatedButton.icon(
                      onPressed: _openScanner,
                      icon: const Icon(Icons.qr_code_scanner, size: 16),
                      label: const Text('Scan QR'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.accent2,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: () => _showRegisterDialog(context),
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('Register Gallon'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.accent,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                      ),
                    ),
                  ]);
                  if (isPhone) {
                    return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text('QR Gallon Tracking', style: AppTextStyles.pageTitle),
                      Text('Register and track gallon containers',
                          style: TextStyle(fontSize: 12, color: AppColors.muted)),
                      const SizedBox(height: 10),
                      buttons,
                    ]);
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text('QR Gallon Tracking', style: AppTextStyles.pageTitle),
                        Text('Register and track gallon containers',
                            style: TextStyle(fontSize: 12, color: AppColors.muted)),
                      ])),
                      const SizedBox(width: 8),
                      buttons,
                    ],
                  );
                }),
                const SizedBox(height: 20),

                // ── Scan prompt banner ────────────────────────────────
                GestureDetector(
                  onTap: _openScanner,
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppColors.accent2.withValues(alpha: 0.08),
                      border: Border.all(
                          color: AppColors.accent2.withValues(alpha: 0.35)),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(children: [
                      Container(
                        width: 42, height: 42,
                        decoration: BoxDecoration(
                          color: AppColors.accent2.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(Icons.qr_code_scanner,
                            color: AppColors.accent2, size: 22),
                      ),
                      const SizedBox(width: 14),
                      Expanded(child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text('Tap to Scan a Gallon QR Code',
                            style: TextStyle(fontSize: 14,
                                color: AppColors.accent2,
                                fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text('Opens camera — works on phone and tablet',
                            style: TextStyle(fontSize: 11,
                                color: AppColors.muted)),
                      ])),
                      Icon(Icons.chevron_right,
                          color: AppColors.accent2, size: 20),
                    ]),
                  ),
                ),
                const SizedBox(height: 12),

                // ── Manual lookup ─────────────────────────────────────
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text('Lookup by Gallon Code',
                        style: AppTextStyles.cardTitle),
                    const SizedBox(height: 12),
                    Row(children: [
                      Expanded(
                        child: TextField(
                          controller: _searchCtrl,
                          style:
                              TextStyle(color: AppColors.text, fontSize: 13),
                          onSubmitted: (_) => _lookupGallon(),
                          decoration: InputDecoration(
                            hintText: 'Enter code (e.g. GAL-001)',
                            hintStyle: TextStyle(
                                color: AppColors.muted, fontSize: 12),
                            prefixIcon: Icon(Icons.search,
                                size: 16, color: AppColors.muted),
                            filled: true,
                            fillColor: AppColors.surface2,
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide:
                                    BorderSide(color: AppColors.border)),
                            enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide:
                                    BorderSide(color: AppColors.border)),
                            focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide:
                                    BorderSide(color: AppColors.accent)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: _lookingUp ? null : _lookupGallon,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.accent,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 14),
                        ),
                        child: _lookingUp
                            ? SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white))
                            : const Text('Search'),
                      ),
                    ]),
                  ]),
                ),
                const SizedBox(height: 12),

                // ── Lookup result card ────────────────────────────────
                if (_lookingUp)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    child: Center(
                        child: CircularProgressIndicator(
                            color: AppColors.accent)),
                  )
                else if (_scanned != null) ...[
                  _buildGallonCard(_scanned!),
                  const SizedBox(height: 12),
                ] else if (_notFound != null) ...[
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppColors.danger.withValues(alpha: 0.08),
                      border: Border.all(color: AppColors.danger.withValues(alpha: 0.4)),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(children: [
                      Icon(Icons.error_outline, color: AppColors.danger, size: 20),
                      const SizedBox(width: 12),
                      Expanded(child: Text(_notFound!,
                          style: TextStyle(fontSize: 12, color: AppColors.danger))),
                    ]),
                  ),
                  const SizedBox(height: 12),
                ],
              ]),
            ),
          ),

          // ── All gallons registry ───────────────────────────────────
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
            sliver: SliverToBoxAdapter(child: _registry()),
          ),
          const SliverPadding(padding: EdgeInsets.only(bottom: 20)),
        ],
      ),
    );
  }

  // ══ All Gallons Registry: toolbar + server pages of 10 ══════════════════

  Query<Map<String, dynamic>> _gQuery() {
    Query<Map<String, dynamic>> q = FirebaseFirestore.instance.collection('gallons');
    switch (_gStatus) {
      case 'In Use':  q = q.where('status', isEqualTo: 'In Use');
      case 'Damaged': q = q.where('condition', isEqualTo: 'Damaged');
      case '':        break;
      default:        q = q.where('location', isEqualTo: _gStatus);
    }
    if (_gHousehold.isNotEmpty) q = q.where('householdId', isEqualTo: _gHousehold);
    final token = _gSearch.toLowerCase().trim().split(RegExp(r'\s+'))
        .firstWhere((w) => w.isNotEmpty, orElse: () => '');
    if (token.isNotEmpty) q = q.where('searchKeys', arrayContains: token);
    if (_gDate != null) {
      q = q.where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(_gDate!.start))
           .where('createdAt', isLessThan: Timestamp.fromDate(_gDate!.end));
      // A date range must be sorted by date first.
      return _gSort == 'oldest' ? q.orderBy('createdAt') : q.orderBy('createdAt', descending: true);
    }
    if (_groupByCustomer) {
      return q.orderBy('customerName').orderBy('createdAt', descending: true);
    }
    return switch (_gSort) {
      'oldest' => q.orderBy('createdAt'),
      'name'   => q.orderBy('customerName').orderBy('createdAt', descending: true),
      'fills'  => q.orderBy('fillCount', descending: true).orderBy('createdAt', descending: true),
      'filled' => q.orderBy('lastFilledAt', descending: true),
      _        => q.orderBy('createdAt', descending: true),
    };
  }

  void _gReload() {
    _selected.clear();
    _gPager.setQuery(_gQuery());
    setState(() {});
  }

  Future<void> _loadHouseholds() async {
    try {
      final s = await FirebaseFirestore.instance.collection('households').limit(300).get();
      if (!mounted) return;
      setState(() => _households = {
        for (final d in s.docs) d.id: (d.data()['name'] as String?) ?? d.id,
      });
    } catch (_) {}
  }

  /// "Johnz Markzz · 22 gallons" — totals for the customers on this page.
  Future<void> _loadGroupCounts(List<GallonModel> page) async {
    final ids = page.map((g) => g.customerId).where((id) => id.isNotEmpty).toSet()
        .where((id) => !_custGallonCounts.containsKey(id));
    for (final id in ids) {
      try {
        final c = await FirebaseFirestore.instance.collection('gallons')
            .where('customerId', isEqualTo: id).count().get();
        _custGallonCounts[id] = c.count ?? 0;
      } catch (_) {}
    }
    if (mounted) setState(() {});
  }

  Future<void> _printSelected() async {
    final pick = _gPager.items.where((g) => _selected.contains(g.id)).toList();
    if (pick.isEmpty) return;
    await showLabelFormatPicker(context, pick);
    if (mounted) setState(_selected.clear);
  }

  Widget _registry() {
    const statusOpts = [
      ToolbarOption('In Use', 'In use'),
      ToolbarOption('With customer', 'With customer'),
      ToolbarOption('At station · Refilling', 'At station · Refilling'),
      ToolbarOption('Out for delivery', 'Out for delivery'),
      ToolbarOption('Damaged', 'Damaged'),
    ];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: AppColors.surface,
          border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('All Gallons Registry', style: AppTextStyles.cardTitle.copyWith(fontSize: 15)),
        const SizedBox(height: 10),
        ListToolbar(
          searchHint: 'Search gallon code, customer name',
          search: _gSearch,
          onSearch: (v) { _gSearch = v; _gReload(); },
          sortOptions: const [
            ToolbarOption('newest', 'Newest'),
            ToolbarOption('oldest', 'Oldest'),
            ToolbarOption('name', 'Customer A–Z'),
            ToolbarOption('fills', 'Most fills'),
            ToolbarOption('filled', 'Last filled'),
          ],
          sort: _gSort,
          onSort: (v) { _gSort = v; _gReload(); },
          filters: [
            const ToolbarFilter(key: 'status', label: 'Status', icon: Icons.flag_outlined,
                options: statusOpts),
            ToolbarFilter(key: 'household', label: 'Household', icon: Icons.home_outlined,
                options: [for (final e in _households.entries) ToolbarOption(e.key, e.value)]),
          ],
          values: {'status': _gStatus, 'household': _gHousehold},
          onFilter: (k, v) {
            if (k == 'status') {
              _gStatus = v;
            } else {
              _gHousehold = v;
            }
            _gReload();
          },
          counts: (k) async {
            final col = FirebaseFirestore.instance.collection('gallons');
            Future<int> c(Query<Map<String, dynamic>> q) async => (await q.count().get()).count ?? 0;
            if (k == 'status') {
              return {
                'In Use': await c(col.where('status', isEqualTo: 'In Use')),
                'Damaged': await c(col.where('condition', isEqualTo: 'Damaged')),
                for (final l in ['With customer', 'At station · Refilling', 'Out for delivery'])
                  l: await c(col.where('location', isEqualTo: l)),
              };
            }
            return {
              for (final id in _households.keys.take(30))
                id: await c(col.where('householdId', isEqualTo: id)),
            };
          },
          showDate: true,
          dateLabel: 'Registered',
          date: _gDate,
          onDate: (d) { _gDate = d; _gReload(); },
          extra: [
            SizedBox(height: 44, child: FilterChip(
              label: const Text('Group by customer'),
              selected: _groupByCustomer,
              onSelected: (v) { _groupByCustomer = v; _gReload(); },
            )),
          ],
          onClearAll: () {
            _gSearch = ''; _gStatus = ''; _gHousehold = ''; _gDate = null;
            _gReload();
          },
        ),
        const SizedBox(height: 10),
        ListenableBuilder(listenable: _gPager, builder: (context, _) {
          final items = _gPager.items;
          if (_gPager.loading && items.isEmpty) return const PageSkeleton(rows: 5, rowHeight: 64);
          if (_gPager.error != null) {
            return Padding(padding: const EdgeInsets.all(24),
                child: Text(friendlyError(_gPager.error!), style: TextStyle(color: AppColors.danger)));
          }
          if (items.isEmpty) {
            return Padding(
              padding: const EdgeInsets.all(32),
              child: Column(children: [
                Icon(Icons.water_drop_outlined, size: 40, color: AppColors.muted),
                const SizedBox(height: 8),
                Text(_gSearch.isEmpty && _gStatus.isEmpty && _gHousehold.isEmpty && _gDate == null
                        ? 'No gallons registered yet' : 'No gallons match these filters',
                    style: TextStyle(fontSize: 13, color: AppColors.muted)),
              ]),
            );
          }
          if (_groupByCustomer) {
            WidgetsBinding.instance.addPostFrameCallback((_) => _loadGroupCounts(items));
          }
          final allSel = items.every((g) => _selected.contains(g.id));
          final rows = <Widget>[];
          String? lastCust;
          for (final g in items) {
            if (_groupByCustomer && g.customerId != lastCust) {
              lastCust = g.customerId;
              final collapsed = _collapsedCustomers.contains(g.customerId);
              final n = _custGallonCounts[g.customerId];
              rows.add(InkWell(
                onTap: () => setState(() => collapsed
                    ? _collapsedCustomers.remove(g.customerId)
                    : _collapsedCustomers.add(g.customerId)),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  color: AppColors.surface2,
                  child: Row(children: [
                    Icon(collapsed ? Icons.keyboard_arrow_right : Icons.keyboard_arrow_down,
                        size: 18, color: AppColors.text2),
                    const SizedBox(width: 6),
                    Expanded(child: Text(
                        '${g.customerName.isEmpty ? 'No customer' : g.customerName}'
                        '${n != null ? ' · $n gallon${n == 1 ? '' : 's'}' : ''}',
                        style: AppTextStyles.cardTitle)),
                  ]),
                ),
              ));
            }
            if (_groupByCustomer && _collapsedCustomers.contains(g.customerId)) continue;
            rows.add(_registryRow(g));
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              SizedBox(height: 44, child: Row(mainAxisSize: MainAxisSize.min, children: [
                Checkbox(
                  value: allSel,
                  onChanged: (v) => setState(() {
                    for (final g in items) {
                      v == true ? _selected.add(g.id!) : _selected.remove(g.id);
                    }
                  }),
                ),
                Text('Select page', style: AppTextStyles.bodySmall),
              ])),
              if (_selected.isNotEmpty)
                SizedBox(height: 44, child: ElevatedButton.icon(
                  onPressed: _printSelected,
                  icon: const Icon(Icons.print_outlined, size: 16),
                  label: Text('Print labels (${_selected.length})'),
                )),
            ]),
            AnimatedOpacity(
              opacity: _gPager.loading ? 0.5 : 1,
              duration: const Duration(milliseconds: 150),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
            ),
            PageNav(pager: _gPager, label: 'gallons'),
          ]);
        }),
      ]),
    );
  }

  Widget _registryRow(GallonModel g) {
    final locked = g.activeOrderId.isNotEmpty;
    final locColor = g.location == 'Out for delivery' ? AppColors.accent
        : g.location.startsWith('At station') ? AppColors.warn : AppColors.accent2;
    Widget chip(String t, Color c, {IconData? icon}) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.1),
          border: Border.all(color: c.withValues(alpha: 0.35)),
          borderRadius: BorderRadius.circular(5)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 12, color: c), const SizedBox(width: 4)],
        Text(t, style: TextStyle(fontSize: 12, color: c, fontWeight: FontWeight.w600)),
      ]),
    );
    final busy = _busyPrintIds.contains(g.id);
    return Container(
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.border))),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(children: [
        Checkbox(
          value: _selected.contains(g.id),
          onChanged: (v) => setState(() =>
              v == true ? _selected.add(g.id!) : _selected.remove(g.id)),
        ),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text(g.gallonCode, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700,
                color: AppColors.accent, fontFeatures: const [FontFeature('tnum')])),
            const SizedBox(width: 10),
            Expanded(child: Text(g.customerName, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.text))),
            _statusChip(g.status),
          ]),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            chip(g.location, locColor, icon: Icons.place_outlined),
            if (locked) chip('In ORD-${g.activeOrderId.substring(0, 6).toUpperCase()}',
                AppColors.warn, icon: Icons.lock_outline),
            chip('Fills ${g.fillCount}', AppColors.text2),
            if (g.condition != 'Good') chip(g.condition, AppColors.danger),
            if (g.householdId.isNotEmpty)
              chip(_households[g.householdId] ?? 'Household', AppColors.accent, icon: Icons.home_outlined),
            if (g.printed) chip('Printed', AppColors.accent2),
          ]),
        ])),
        IconButton(
          tooltip: 'Print QR label',
          onPressed: busy ? null : () async {
            setState(() => _busyPrintIds.add(g.id!));
            try {
              await showLabelFormatPicker(context, [g]);
            } finally {
              if (mounted) setState(() => _busyPrintIds.remove(g.id!));
            }
          },
          icon: busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : Icon(Icons.print_outlined, size: 20, color: AppColors.accent),
        ),
        IconButton(
          tooltip: 'View QR code',
          onPressed: () => _showQrDialog(context, g),
          icon: Icon(Icons.qr_code, size: 22, color: AppColors.accent),
        ),
        if (Can.archive)
          IconButton(
            tooltip: 'Archive gallon',
            onPressed: () => _confirmDeleteGallon(context, g),
            icon: Icon(Icons.archive_outlined, size: 20, color: AppColors.danger),
          ),
      ]),
    );
  }

  void _confirmDeleteGallon(BuildContext context, GallonModel g) {
    showArchiveDialog(context, type: 'gallon', id: g.id!, noun: 'gallon',
        label: '${g.gallonCode} · ${g.customerName}');
  }

  // ── Phone gallon card (replaces ListTile on <600px to avoid trailing overflow) ─


  // ── Gallon detail card (shown after scan/lookup) ──────────────────────────
  Widget _buildGallonCard(GallonModel g) {
    final payColor = _scannedPaymentStatus == 'Paid'
        ? AppColors.accent2
        : _scannedPaymentStatus == 'Unpaid'
            ? AppColors.danger
            : AppColors.muted;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.accent2.withValues(alpha: 0.6)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

        // ── Header — owner name is the primary identity ───────────────────
        Row(crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.check_circle, size: 14, color: AppColors.accent2),
              const SizedBox(width: 5),
              Text('Gallon Found',
                  style: TextStyle(fontSize: 11, color: AppColors.accent2,
                      fontWeight: FontWeight.w600)),
            ]),
            const SizedBox(height: 4),
            Text(g.customerName,
                style: TextStyle(fontSize: 20, color: AppColors.text,
                    fontWeight: FontWeight.bold)),
            Text(CustomerModel.subLine(
                    g.customerId,
                    _scannedContact.isNotEmpty ? _scannedContact : ''),
                style: AppTextStyles.labelMd.copyWith(
                    color: AppColors.text2)),
            const SizedBox(height: 2),
            Text(g.gallonCode,
                style: TextStyle(fontSize: 12, color: AppColors.muted,
                    fontFeatures: const [FontFeature('tnum')])),
            if (_scannedHouseholdName.isNotEmpty) ...[
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.08),
                  border: Border.all(color: AppColors.accent.withValues(alpha: 0.3)),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.people_rounded, size: 10, color: AppColors.accent),
                  const SizedBox(width: 3),
                  Text(_scannedHouseholdName,
                      style: TextStyle(fontSize: 10, color: AppColors.accent,
                          fontWeight: FontWeight.w600)),
                ]),
              ),
            ],
          ]),
          _statusChip(g.status),
        ]),
        const SizedBox(height: 14),

        // ── QR + Contact/address info ────────────────────────────────────
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.all(8),
            child: QrImageView(data: g.qrCode, version: QrVersions.auto, size: 90),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: _detailsLoading
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    child: Center(child: SizedBox(width: 18, height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: AppColors.accent2))))
                : Column(children: [
                    _infoRow('Contact Number',
                        _scannedContact.isNotEmpty ? _scannedContact : '—',
                        icon: Icons.phone_outlined),
                    _infoRow('Delivery Address',
                        _scannedAddress.isNotEmpty ? _scannedAddress : '—',
                        icon: Icons.location_on_outlined),
                    _infoRow('Payment Status',
                        _scannedPaymentStatus.isNotEmpty
                            ? _scannedPaymentStatus
                            : '—',
                        icon: Icons.payments_outlined,
                        valueColor: _scannedPaymentStatus.isNotEmpty
                            ? payColor
                            : AppColors.muted),
                    _infoRow('Fill Count',
                        '${g.fillCount}×',
                        icon: Icons.refresh_outlined),
                  ]),
          ),
        ]),
        const SizedBox(height: 14),

        // ── Unpaid balance banner (staff view) ───────────────────────────
        if (_scannedUnpaidBalance > 0) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.warn.withValues(alpha: 0.08),
              border: Border.all(color: AppColors.warn.withValues(alpha: 0.3)),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(children: [
              Icon(Icons.account_balance_wallet_outlined,
                  size: 14, color: AppColors.warn),
              const SizedBox(width: 8),
              Expanded(child: Text(
                'Unpaid: $_scannedUnpaidCount '
                'order${_scannedUnpaidCount == 1 ? '' : 's'} · '
                '${pesoFmt(_scannedUnpaidBalance)}',
                style: TextStyle(
                    fontSize: 12, color: AppColors.warn,
                    fontWeight: FontWeight.w600),
              )),
              const SizedBox(width: 6),
              TextButton(
                onPressed: () =>
                    _collectForScanned(g.customerId, g.customerName),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.warn,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 6),
                  minimumSize: const Size(60, 36),
                ),
                child: const Text('Collect',
                    style: TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            ]),
          ),
          const SizedBox(height: 10),
        ],

        // ── Household unpaid balance banner ──────────────────────────────
        if (_scannedHouseholdBalance > 0 && _scannedHouseholdName.isNotEmpty) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.accent.withValues(alpha: 0.06),
              border: Border.all(color: AppColors.accent.withValues(alpha: 0.3)),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(children: [
              Icon(Icons.people_rounded, size: 14, color: AppColors.accent),
              const SizedBox(width: 8),
              Expanded(child: Text(
                '$_scannedHouseholdName — Household Balance: ${pesoFmt(_scannedHouseholdBalance)}',
                style: TextStyle(
                    fontSize: 12, color: AppColors.accent,
                    fontWeight: FontWeight.w600),
              )),
            ]),
          ),
          const SizedBox(height: 10),
        ],

        // ── Gallon location (set by syncGallonLocations CF) ─────────────
        if (g.activeOrderId.isNotEmpty) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.warn.withValues(alpha: 0.06),
              border: Border.all(color: AppColors.warn.withValues(alpha: 0.3)),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(children: [
              Icon(Icons.location_on_outlined, size: 14, color: AppColors.warn),
              const SizedBox(width: 8),
              Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(g.location.isNotEmpty ? g.location : 'In active order',
                      style: TextStyle(
                          fontSize: 12, color: AppColors.warn,
                          fontWeight: FontWeight.w600)),
                  Text('Order: ${g.activeOrderId}',
                      style: TextStyle(fontSize: 11, color: AppColors.muted),
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              )),
            ]),
          ),
          const SizedBox(height: 10),
        ],

        // ── Status actions ───────────────────────────────────────────────
        Wrap(spacing: 8, runSpacing: 8, children: [
          _actionBtn('Mark Available',
              AppColors.accent2, () => _updateStatus(g.id!, 'Available')),
          _actionBtn('Mark In Use',
              AppColors.warn, () => _updateStatus(g.id!, 'In Use')),
          _actionBtn('Mark In Transit',
              AppColors.accent, () => _updateStatus(g.id!, 'In Transit')),
          if (g.condition == 'Damaged') ...[
            _actionBtn('Mark Good', AppColors.accent2, () async {
              try {
                await FirestoreService.gallons.doc(g.id).update(
                    {'condition': 'Good', 'lastUpdated': FieldValue.serverTimestamp()});
                if (mounted) {
                  setState(() => _scanned = GallonModel.fromMap(g.id!, {
                    ...g.toMap(), 'condition': 'Good', 'location': g.location,
                    'activeOrderId': g.activeOrderId,
                  }));
                  _gPager.refresh();
                }
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(friendlyError(e)), backgroundColor: AppColors.danger));
                }
              }
            }),
            _actionBtn('Replace Gallon', AppColors.accent, () => _showReplaceDialog(g)),
          ] else
            _actionBtn('Mark Damaged', AppColors.danger, () => _showMarkDamagedDialog(g)),
          _actionBtn('Print Label', AppColors.accent, () async {
            if (_busyPrintIds.contains(g.id)) return;
            setState(() => _busyPrintIds.add(g.id!));
            try {
              final messenger = ScaffoldMessenger.of(context);
              await showLabelFormatPicker(context, [g]);
              if (mounted) {
                messenger.showSnackBar(SnackBar(
                    content: const Text('Label sent to printer'),
                    backgroundColor: AppColors.accent2));
              }
            } finally {
              if (mounted) setState(() => _busyPrintIds.remove(g.id!));
            }
          }),
        ]),
      ]),
    );
  }

  Future<void> _collectForScanned(
      String customerId, String customerName) async {
    final snap =
        await FirestoreService.streamUnpaidOrders(customerId).first;
    if (!mounted) return;
    final orders = snap.docs
        .map((d) =>
            OrderModel.fromMap(d.id, d.data() as Map<String, dynamic>))
        .toList();
    if (orders.isEmpty) return;
    await showCollectPaymentDialog(
        context: context,
        customerName: customerName,
        orders: orders);
  }

  void _showMarkDamagedDialog(GallonModel g) {
    final reasonCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (dlgCtx, setS) {
          final canSave = reasonCtrl.text.trim().isNotEmpty;
          return Dialog(
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: Column(mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Mark Damaged', style: AppTextStyles.heading2),
                  const SizedBox(height: 4),
                  Text(g.gallonCode,
                      style: AppTextStyles.bodySmall.copyWith(color: AppColors.muted)),
                  const SizedBox(height: 16),
                  TextField(
                    controller: reasonCtrl,
                    maxLength: 200,
                    maxLines: 3,
                    onChanged: (_) => setS(() {}),
                    style: TextStyle(fontSize: 13, color: AppColors.text),
                    decoration: InputDecoration(
                      labelText: 'Reason for damage',
                      labelStyle: TextStyle(fontSize: 12, color: AppColors.muted),
                      hintText: 'e.g. cracked, broken handle…',
                      hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
                      isDense: true,
                      counterStyle: TextStyle(fontSize: 10, color: AppColors.muted),
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: AppColors.border)),
                      enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: AppColors.border)),
                      focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: AppColors.danger)),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(children: [
                    Expanded(child: OutlinedButton(
                      onPressed: () => Navigator.pop(dlgCtx),
                      style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.muted,
                          side: BorderSide(color: AppColors.border),
                          minimumSize: const Size(0, 44)),
                      child: const Text('Cancel'),
                    )),
                    const SizedBox(width: 12),
                    Expanded(child: ElevatedButton(
                      onPressed: canSave ? () async {
                        final reason = reasonCtrl.text.trim();
                        Navigator.pop(dlgCtx);
                        try {
                          await FirestoreService.markGallonDamaged(
                            gallonId: g.id!,
                            gallonCode: g.gallonCode,
                            reason: reason,
                          );
                          if (mounted) {
                            setState(() => _scanned = GallonModel.fromMap(g.id!, {
                              ...g.toMap(), 'condition': 'Damaged',
                              'location': g.location,
                              'activeOrderId': g.activeOrderId,
                            }));
                            _gPager.refresh();
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                content: Text('${g.gallonCode} marked damaged.'),
                                backgroundColor: AppColors.danger));
                          }
                        } catch (e) {
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                content: Text(friendlyError(e)),
                                backgroundColor: AppColors.danger));
                          }
                        }
                      } : null,
                      style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.danger,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 44)),
                      child: const Text('Mark Damaged'),
                    )),
                  ]),
                ]),
              ),
            ),
          );
        },
      ),
    );
  }

  void _showReplaceDialog(GallonModel g) {
    showDialog(
      context: context,
      builder: (dlgCtx) => Dialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Column(mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Replace Gallon', style: AppTextStyles.heading2),
              const SizedBox(height: 8),
              Text('A new gallon will be issued to ${g.customerName} '
                  'with a new code. The damaged gallon ${g.gallonCode} '
                  'will be marked Replaced.',
                  style: AppTextStyles.bodySmall.copyWith(height: 1.5)),
              const SizedBox(height: 20),
              Row(children: [
                Expanded(child: OutlinedButton(
                  onPressed: () => Navigator.pop(dlgCtx),
                  style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.muted,
                      side: BorderSide(color: AppColors.border),
                      minimumSize: const Size(0, 44)),
                  child: const Text('Cancel'),
                )),
                const SizedBox(width: 12),
                Expanded(child: ElevatedButton(
                  onPressed: () async {
                    Navigator.pop(dlgCtx);
                    try {
                      final newId = await FirestoreService.replaceGallon(
                        originalGallonId: g.id!,
                        originalGallonCode: g.gallonCode,
                        customerId: g.customerId,
                        customerName: g.customerName,
                        householdId: g.householdId,
                      );
                      if (mounted) {
                        setState(() => _scanned = GallonModel.fromMap(g.id!, {
                          ...g.toMap(), 'condition': 'Replaced',
                          'location': g.location,
                          'activeOrderId': g.activeOrderId,
                        }));
                        _gPager.refresh();
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content: Text(
                                '${g.gallonCode} replaced. New gallon ID: $newId'),
                            backgroundColor: AppColors.accent2));
                      }
                    } catch (e) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content: Text(friendlyError(e)),
                            backgroundColor: AppColors.danger));
                      }
                    }
                  },
                  style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 44)),
                  child: const Text('Issue Replacement'),
                )),
              ]),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _infoRow(String label, String value,
      {IconData? icon, Color? valueColor}) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: AppColors.muted),
            const SizedBox(width: 5),
          ],
          SizedBox(
            width: 110,
            child: Text(label,
                style: TextStyle(fontSize: 11, color: AppColors.muted)),
          ),
          Expanded(
            child: Text(value,
                style: TextStyle(
                    fontSize: 11,
                    color: valueColor ?? AppColors.text,
                    fontWeight: FontWeight.w600)),
          ),
        ]),
      );

  Widget _actionBtn(String label, Color color, Function() onTap) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.15),
            border: Border.all(color: color.withValues(alpha: 0.4)),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(label,
              style: TextStyle(fontSize: 12, color: color,
                  fontWeight: FontWeight.w600)),
        ),
      );

  Widget _statusChip(String status) {
    final color = status == 'Available'
        ? AppColors.accent2
        : status == 'In Use'
            ? AppColors.accent
            : status == 'In Transit'
                ? AppColors.warn
                : AppColors.danger;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        border: Border.all(color: color.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(status,
          style: TextStyle(fontSize: 11, color: color,
              fontWeight: FontWeight.w500)),
    );
  }

  Future<void> _updateStatus(String id, String status) async {
    await FirestoreService.updateGallonStatus(id, status);
    if (_scanned?.id == id) {
      setState(() => _scanned = GallonModel(
        id: _scanned!.id,
        gallonCode: _scanned!.gallonCode,
        qrCode: _scanned!.qrCode,
        customerId: _scanned!.customerId,
        customerName: _scanned!.customerName,
        status: status,
        fillCount: _scanned!.fillCount,
        condition: _scanned!.condition,
      ));
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Status updated to $status'),
          backgroundColor: AppColors.accent2));
    }
  }

  void _showQrDialog(BuildContext context, GallonModel g) {
    showDialog(
      context: context,
      builder: (ctx) {
        var printing = false;
        return StatefulBuilder(
          builder: (ctx, setS) => Dialog(
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(g.gallonCode,
                    style: TextStyle(color: AppColors.text,
                        fontWeight: FontWeight.bold, fontSize: 18)),
                const SizedBox(height: 4),
                Text(g.customerName,
                    style: TextStyle(fontSize: 13, color: AppColors.muted)),
                const SizedBox(height: 16),
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(12),
                  child: QrImageView(
                      data: g.qrCode, version: QrVersions.auto, size: 200),
                ),
                const SizedBox(height: 12),
                _statusChip(g.status),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: printing ? null : () => Navigator.pop(ctx),
                      child: const Text('Close'),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      onPressed: printing ? null : () async {
                        setS(() => printing = true);
                        final messenger = ScaffoldMessenger.of(context);
                        try {
                          await showLabelFormatPicker(context, [g]);
                          if (ctx.mounted) {
                            Navigator.pop(ctx);
                            messenger.showSnackBar(SnackBar(
                                content: const Text('Label sent to printer'),
                                backgroundColor: AppColors.accent2));
                          }
                        } catch (_) {
                          if (ctx.mounted) setS(() => printing = false);
                        }
                      },
                      style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.accent2,
                          foregroundColor: Colors.white),
                      icon: printing
                          ? const SizedBox(width: 16, height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2,
                                  color: Colors.white))
                          : const Icon(Icons.print_outlined, size: 16),
                      label: const Text('Print QR Label'),
                    ),
                  ],
                ),
              ]),
              )),
          ),
        );
      },
    );
  }

  void _showRegisterDialog(BuildContext context) {
    final codeCtrl = TextEditingController();
    String? selId, selName;
    bool working = false;
    showDialog(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setS) => Dialog(
          backgroundColor: AppColors.surface,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text('Register New Gallon',
                    style: TextStyle(color: AppColors.text,
                        fontSize: 16, fontWeight: FontWeight.bold)),
                const SizedBox(height: 20),
                TextField(
                  controller: codeCtrl,
                  style: TextStyle(color: AppColors.text, fontSize: 13),
                  textCapitalization: TextCapitalization.characters,
                  decoration: InputDecoration(
                    labelText: 'Gallon Code (e.g. GAL-001)',
                    labelStyle:
                        TextStyle(color: AppColors.muted, fontSize: 12),
                    filled: true,
                    fillColor: AppColors.surface2,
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
                const SizedBox(height: 12),
                if (_customers.isEmpty)
                  Text('No customers yet. Add a customer first.',
                      style:
                          TextStyle(color: AppColors.warn, fontSize: 12))
                else
                  DropdownButtonFormField<String>(
                    initialValue: selId,
                    dropdownColor: AppColors.surface2,
                    style: TextStyle(color: AppColors.text, fontSize: 13),
                    decoration: InputDecoration(
                      labelText: 'Assign to Customer',
                      labelStyle:
                          TextStyle(color: AppColors.muted, fontSize: 12),
                      filled: true,
                      fillColor: AppColors.surface2,
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: AppColors.border)),
                      enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: AppColors.border)),
                    ),
                    items: _customers
                        .map((c) => DropdownMenuItem(
                              value: c.id,
                              child: Text(c.fullName,
                                  style:
                                      TextStyle(color: AppColors.text)),
                            ))
                        .toList(),
                    onChanged: (val) => setS(() {
                      selId = val;
                      selName = _customers
                          .firstWhere((c) => c.id == val)
                          .fullName;
                    }),
                  ),
                const SizedBox(height: 20),
                Row(children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: working ? null : () => Navigator.pop(ctx),
                      style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.muted,
                          side: BorderSide(color: AppColors.border)),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.accent,
                          foregroundColor: Colors.white),
                      onPressed: working ? null : () async {
                        if (codeCtrl.text.isEmpty || selId == null) {
                          ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
                              content:
                                  const Text('Please fill all fields'),
                              backgroundColor: AppColors.danger));
                          return;
                        }
                        setS(() => working = true);
                        try {
                          final code =
                              codeCtrl.text.trim().toUpperCase();
                          await FirestoreService.addGallon(GallonModel(
                            gallonCode: code,
                            qrCode: 'AQUALINK:$code:$selId',
                            customerId: selId!,
                            customerName: selName!,
                          ).toMap());
                          if (ctx.mounted) {
                            Navigator.pop(ctx);
                            ScaffoldMessenger.of(context)
                                .showSnackBar(SnackBar(
                                    content:
                                        const Text('Gallon registered!'),
                                    backgroundColor:
                                        AppColors.accent2));
                            await _loadCustomers();
                          }
                        } catch (_) {
                          if (ctx.mounted) setS(() => working = false);
                        }
                      },
                      child: working
                          ? const SizedBox(width: 16, height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2,
                                  color: Colors.white))
                          : const Text('Register'),
                    ),
                  ),
                ]),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Camera Scanner Dialog ─────────────────────────────────────────────────────
class _QrScannerDialog extends StatefulWidget {
  final ValueChanged<String> onScanned;
  const _QrScannerDialog({required this.onScanned});

  @override
  State<_QrScannerDialog> createState() => _QrScannerDialogState();
}

class _QrScannerDialogState extends State<_QrScannerDialog> {
  final MobileScannerController _ctrl = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    facing: CameraFacing.back,
  );
  bool _detected = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_detected) return;
    final barcode = capture.barcodes.firstOrNull;
    final raw = barcode?.rawValue;
    if (raw != null && raw.isNotEmpty) {
      _detected = true;
      widget.onScanned(raw);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: EdgeInsets.zero,
      backgroundColor: Colors.black,
      shape: const RoundedRectangleBorder(),
      child: SizedBox.expand(
        child: Stack(children: [

          // ── Camera feed ─────────────────────────────────────────────
          MobileScanner(
            controller: _ctrl,
            onDetect: _onDetect,
          ),

          // ── Dark overlay with transparent scan window ────────────────
          CustomPaint(
            size: Size.infinite,
            painter: _ScanOverlayPainter(),
          ),

          // ── Scan frame ───────────────────────────────────────────────
          Center(
            child: Container(
              width: 240, height: 240,
              decoration: BoxDecoration(
                border: Border.all(color: const Color(0xFF0EF0A0), width: 2.5),
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),

          // ── Corner markers ────────────────────────────────────────────
          Center(child: SizedBox(
            width: 240, height: 240,
            child: Stack(children: [
              _corner(0, 0, true, true),
              _corner(1, 0, false, true),
              _corner(0, 1, true, false),
              _corner(1, 1, false, false),
            ]),
          )),

          // ── Instructions ─────────────────────────────────────────────
          Positioned(
            top: 70, left: 0, right: 0,
            child: Column(children: [
              const Text('Scan Gallon QR Code',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white, fontSize: 18,
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              Text('Point the camera at the QR code on the gallon',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.7),
                      fontSize: 13)),
            ]),
          ),

          // ── Cancel button ─────────────────────────────────────────────
          Positioned(
            bottom: 50, left: 0, right: 0,
            child: Center(
              child: GestureDetector(
                onTap: () => Navigator.pop(context),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 32, vertical: 14),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(30),
                    border: Border.all(
                        color: Colors.white.withValues(alpha: 0.4)),
                  ),
                  child: const Text('Cancel',
                      style: TextStyle(color: Colors.white,
                          fontSize: 15, fontWeight: FontWeight.w600)),
                ),
              ),
            ),
          ),

          // ── Torch toggle ──────────────────────────────────────────────
          Positioned(
            top: 20, right: 20,
            child: IconButton(
              onPressed: () => _ctrl.toggleTorch(),
              icon: const Icon(Icons.flashlight_on_outlined,
                  color: Colors.white, size: 26),
              tooltip: 'Toggle Flash',
            ),
          ),
        ]),
      ),
    );
  }

  Widget _corner(int x, int y, bool left, bool top) => Positioned(
    left: left ? 0 : null,
    right: left ? null : 0,
    top: top ? 0 : null,
    bottom: top ? null : 0,
    child: Container(
      width: 22, height: 22,
      decoration: BoxDecoration(
        border: Border(
          left:   left ? const BorderSide(color: Color(0xFF0EF0A0), width: 3) : BorderSide.none,
          right:  left ? BorderSide.none : const BorderSide(color: Color(0xFF0EF0A0), width: 3),
          top:    top  ? const BorderSide(color: Color(0xFF0EF0A0), width: 3) : BorderSide.none,
          bottom: top  ? BorderSide.none : const BorderSide(color: Color(0xFF0EF0A0), width: 3),
        ),
      ),
    ),
  );
}

// ── Dark overlay painter (dims area outside scan box) ─────────────────────────
class _ScanOverlayPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.black.withValues(alpha: 0.55);
    final cx = size.width / 2;
    final cy = size.height / 2;
    const hw = 120.0; // half-width of scan box
    const hh = 120.0;

    // Draw 4 dark rectangles around the transparent center
    canvas.drawRect(Rect.fromLTRB(0, 0, size.width, cy - hh), paint);
    canvas.drawRect(Rect.fromLTRB(0, cy + hh, size.width, size.height), paint);
    canvas.drawRect(Rect.fromLTRB(0, cy - hh, cx - hw, cy + hh), paint);
    canvas.drawRect(Rect.fromLTRB(cx + hw, cy - hh, size.width, cy + hh), paint);
  }

  @override
  bool shouldRepaint(_) => false;
}
