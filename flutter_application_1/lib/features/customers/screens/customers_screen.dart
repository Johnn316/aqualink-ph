import 'dart:async';
import 'package:flutter_application_1/core/widgets/archive_dialog.dart';
import 'package:flutter_application_1/core/paging/paged_query.dart';
import 'package:flutter_application_1/core/services/permissions.dart';
import 'package:flutter_application_1/core/widgets/list_toolbar.dart';
import 'package:flutter_application_1/core/widgets/page_nav.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:web/web.dart' as web;
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/services/new_customer_service.dart';
import 'package:flutter_application_1/core/orders/order_debt.dart';
import 'package:flutter_application_1/core/utils/date_format.dart';
import 'package:flutter_application_1/core/utils/ph_phone.dart';
import 'package:flutter_application_1/core/utils/delivery_address.dart';
import 'package:flutter_application_1/core/utils/money_input.dart';
import 'package:flutter_application_1/core/widgets/collect_payment_dialog.dart';
import 'package:flutter_application_1/core/widgets/kpi_card.dart';
import 'package:flutter_application_1/core/widgets/phone_field.dart';
import 'package:flutter_application_1/core/widgets/admin_reauthentication_dialog.dart';
import 'package:flutter_application_1/features/customers/models/customer_model.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';
import 'package:flutter_application_1/features/qr_tracking/models/gallon_model.dart';
import 'package:flutter_application_1/core/widgets/thermal_label_print.dart';

class CustomersScreen extends StatefulWidget {
  final String role;
  const CustomersScreen({super.key, this.role = 'staff'});
  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  bool _seederRunning = false;

  // ── Sort & NEW badge ──────────────────────────────────────────────────────
  String _sort = 'newest';
  DateTime? _lastSeenAt;
  final Set<String> _openedIds = {};
  Timer? _clearNewTimer;

  final _scrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    // Sort preference (not per-user — it's a display pref)
    try {
      final s = web.window.localStorage.getItem('aq_cust_sort_v2');
      if (s == 'oldest' || s == 'name') _sort = s!;
    } catch (_) {}
    _pager.setQuery(_query());
    _loadKpis();
    // Load last-seen-at for NEW badge; start auto-clear timer
    final uid = AuthService.currentUser?.uid;
    if (uid != null) {
      try {
        final ts = web.window.localStorage.getItem('aq_cust_seen_$uid');
        _lastSeenAt = ts != null ? DateTime.tryParse(ts) : null;
      } catch (_) {}
      _clearNewTimer = Timer(const Duration(seconds: 4), () {
        if (!mounted) return;
        setState(() => _lastSeenAt = DateTime.now());
        NewCustomerService.instance.markSeen();
      });
    }
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    _clearNewTimer?.cancel();
    _scrollCtrl.dispose();
    _pager.dispose();
    super.dispose();
  }

  void _onTheme() => setState(() {});


  // ── Server-side list: filters + cursor pages of 10 ───────────────────────
  static const _pageSize = 10;
  String _search = '';
  String _type = '';       // Regular | New
  String _verifiedF = '';  // yes | no
  String _flag = '';       // balance | blocked | household
  late final PagedQuery<CustomerModel> _pager = PagedQuery(
    query: _query(),
    map: (d) => CustomerModel.fromMap(d.id, d.data()!),
    pageSize: _pageSize,
  );
  int _kTotal = 0, _kRegular = 0, _kNew = 0, _kVerified = 0;

  CollectionReference<Map<String, dynamic>> get _col =>
      FirebaseFirestore.instance.collection('customers');

  Query<Map<String, dynamic>> _query({bool sorted = true}) {
    Query<Map<String, dynamic>> q = _col;
    if (_type.isNotEmpty) q = q.where('type', isEqualTo: _type);
    if (_verifiedF == 'yes') q = q.where('verified', isEqualTo: true);
    if (_verifiedF == 'no') q = q.where('verified', isEqualTo: false);
    if (_flag == 'blocked') q = q.where('blocked', isEqualTo: true);
    if (_flag == 'household') q = q.where('householdRole', whereIn: ['owner', 'member']);
    final token = _search.toLowerCase().trim().split(RegExp(r'\s+'))
        .firstWhere((w) => w.isNotEmpty, orElse: () => '');
    if (token.isNotEmpty) q = q.where('searchKeys', arrayContains: token);
    if (_flag == 'balance') {
      // A range filter must be the first sort: largest balance first.
      q = q.where('unpaidBalance', isGreaterThan: 0);
      return sorted ? q.orderBy('unpaidBalance', descending: true) : q;
    }
    if (!sorted) return q;
    return switch (_sort) {
      'oldest' => q.orderBy('createdAt'),
      'name'   => q.orderBy('nameLower'),
      _        => q.orderBy('createdAt', descending: true),
    };
  }

  void _reload() {
    _pager.setQuery(_query());
    setState(() {});
  }

  Future<void> _loadKpis() async {
    try {
      final r = await Future.wait([
        _col.count().get(),
        _col.where('type', whereIn: ['Regular', 'Subscribed']).count().get(),
        _col.where('type', isEqualTo: 'New').count().get(),
        _col.where('verified', isEqualTo: true).count().get(),
      ]);
      if (!mounted) return;
      setState(() {
        _kTotal = r[0].count ?? 0;
        _kRegular = r[1].count ?? 0;
        _kNew = r[2].count ?? 0;
        _kVerified = r[3].count ?? 0;
      });
    } catch (_) {}
  }

  Future<Map<String, int>> _optionCounts(String key) async {
    Future<int> c(Query<Map<String, dynamic>> q) async => (await q.count().get()).count ?? 0;
    switch (key) {
      case 'type':
        return {'Regular': await c(_col.where('type', isEqualTo: 'Regular')),
                'New': await c(_col.where('type', isEqualTo: 'New'))};
      case 'verified':
        return {'yes': await c(_col.where('verified', isEqualTo: true)),
                'no': await c(_col.where('verified', isEqualTo: false))};
      default:
        return {'balance': await c(_col.where('unpaidBalance', isGreaterThan: 0)),
                'blocked': await c(_col.where('blocked', isEqualTo: true)),
                'household': await c(_col.where('householdRole', whereIn: ['owner', 'member']))};
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = width < 700;
    final pad = isPhone ? 16.0 : 24.0;
    return Container(
      color: AppColors.bg,
      child: ListView(
        controller: _scrollCtrl,
        padding: EdgeInsets.fromLTRB(pad, pad, pad, 32),
        children: [
          Wrap(
            spacing: 16, runSpacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Customer Management', style: AppTextStyles.pageTitle),
                Text('View and manage registered customer accounts.',
                    style: TextStyle(fontSize: 12, color: AppColors.muted)),
              ]),
              Wrap(spacing: 8, runSpacing: 8, children: [
                SizedBox(height: 44, child: OutlinedButton.icon(
                  onPressed: _pager.loading ? null : () async {
                    await Future.wait([_pager.refresh(), _loadKpis()]);
                  },
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Refresh'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.muted,
                    side: BorderSide(color: AppColors.border),
                  ),
                )),
                if (widget.role == 'admin') ...[
                  SizedBox(height: 44, child: OutlinedButton.icon(
                    onPressed: _seederRunning ? null : () => _normalizePhones(context),
                    icon: _seederRunning
                        ? const SizedBox(width: 14, height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.auto_fix_high, size: 16),
                    label: const Text('Migrate Phones'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.muted,
                      side: BorderSide(color: AppColors.border),
                    ),
                  )),
                  SizedBox(height: 44, child: OutlinedButton.icon(
                    onPressed: () async {
                      final snap = await _col.get();
                      if (!context.mounted) return;
                      _showDuplicatesReport(context, [
                        for (final d in snap.docs) CustomerModel.fromMap(d.id, d.data()),
                      ]);
                    },
                    icon: const Icon(Icons.content_copy, size: 16),
                    label: const Text('Duplicates'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.warn,
                      side: BorderSide(color: AppColors.warn.withValues(alpha: 0.4)),
                    ),
                  )),
                ],
                SizedBox(height: 44, child: ElevatedButton.icon(
                  onPressed: () => _showAddDialog(context),
                  icon: const Icon(Icons.person_add, size: 16),
                  label: const Text('Add Customer'),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent, foregroundColor: AppColors.onAccent),
                )),
              ]),
            ],
          ),
          const SizedBox(height: 16),
          LayoutBuilder(builder: (context, c) {
            final perRow = c.maxWidth < 560 ? 2 : 4;
            const gap = 12.0;
            final w = (c.maxWidth - gap * (perRow - 1)) / perRow;
            final cards = [
              KpiCard(label: 'Total', value: '$_kTotal', accentColor: AppColors.accent, iconData: Icons.people),
              KpiCard(label: 'Regular', value: '$_kRegular', accentColor: AppColors.accent2, iconData: Icons.person),
              KpiCard(label: 'New type', value: '$_kNew', accentColor: AppColors.warn, iconData: Icons.person_add),
              KpiCard(label: 'Verified', value: '$_kVerified', accentColor: AppColors.accent2, iconData: Icons.verified_user),
            ];
            return Wrap(spacing: gap, runSpacing: gap, children: [
              for (final k in cards) SizedBox(width: w, child: k),
            ]);
          }),
          const SizedBox(height: 16),
          ListToolbar(
            searchHint: 'Search name, AQ-…, phone, household',
            search: _search,
            onSearch: (v) { _search = v; _reload(); },
            sortOptions: const [
              ToolbarOption('newest', 'Newest'),
              ToolbarOption('oldest', 'Oldest'),
              ToolbarOption('name', 'Name A–Z'),
            ],
            sort: _sort,
            onSort: (v) {
              _sort = v;
              try { web.window.localStorage.setItem('aq_cust_sort_v2', v); } catch (_) {}
              _reload();
            },
            filters: const [
              ToolbarFilter(key: 'type', label: 'Type', icon: Icons.badge_outlined, options: [
                ToolbarOption('Regular', 'Regular'), ToolbarOption('New', 'New'),
              ]),
              ToolbarFilter(key: 'verified', label: 'Verified', icon: Icons.verified_outlined, options: [
                ToolbarOption('yes', 'Verified'), ToolbarOption('no', 'Unverified'),
              ]),
              ToolbarFilter(key: 'flag', label: 'Account', icon: Icons.flag_outlined, options: [
                ToolbarOption('balance', 'Has balance'),
                ToolbarOption('blocked', 'Blocked'),
                ToolbarOption('household', 'In a household'),
              ]),
            ],
            values: {'type': _type, 'verified': _verifiedF, 'flag': _flag},
            onFilter: (k, v) {
              if (k == 'type') _type = v;
              if (k == 'verified') _verifiedF = v;
              if (k == 'flag') _flag = v;
              _reload();
            },
            counts: _optionCounts,
            onClearAll: () {
              _search = ''; _type = ''; _verifiedF = ''; _flag = '';
              _reload();
            },
          ),
          if (_flag == 'balance') ...[
            const SizedBox(height: 6),
            Text('Sorted by balance, largest first.', style: AppTextStyles.bodySmall),
          ],
          const SizedBox(height: 12),
          ListenableBuilder(listenable: _pager, builder: (context, _) {
            if (_pager.loading && _pager.items.isEmpty) {
              return const PageSkeleton(rows: 5, rowHeight: 72);
            }
            if (_pager.error != null) {
              return _narrowEmptyState(Icons.cloud_off_outlined, 'Could not load customers.',
                  friendlyError(_pager.error!));
            }
            if (_pager.items.isEmpty) {
              return _kTotal == 0 && _search.isEmpty
                  ? _narrowEmptyState(Icons.people_outline, 'No customers yet',
                      'Tap Add Customer to get started')
                  : _narrowEmptyState(Icons.search_off, 'No customers match',
                      'Try a different name, AQ code or the last 4 digits of the phone');
            }
            final nameCounts = <String, int>{};
            for (final c in _pager.items) {
              nameCounts[c.fullName] = (nameCounts[c.fullName] ?? 0) + 1;
            }
            return AnimatedOpacity(
              opacity: _pager.loading ? 0.5 : 1,
              duration: const Duration(milliseconds: 150),
              child: Column(children: [
                for (final c in _pager.items)
                  _customerRow(context, c, (nameCounts[c.fullName] ?? 0) > 1, isPhone),
                PageNav(pager: _pager, label: 'customers'),
              ]),
            );
          }),
        ],
      ),
    );
  }

  /// Two-line row: name, code, verified, balance / phone · address · type ·
  /// household · registered. Actions on the right (wide) or below (narrow).
  Widget _customerRow(BuildContext context, CustomerModel c, bool showCode, bool isPhone) {
    final isNew = _isNew(c);
    final line1 = Row(children: [
      CircleAvatar(
        radius: 18,
        backgroundColor: AppColors.accent.withValues(alpha: 0.15),
        child: Text(c.fullName.isNotEmpty ? c.fullName[0].toUpperCase() : '?',
            style: TextStyle(color: AppColors.accent, fontSize: 14, fontWeight: FontWeight.bold)),
      ),
      const SizedBox(width: 12),
      Expanded(child: Text(c.fullName,
          style: TextStyle(color: AppColors.text, fontSize: 15, fontWeight: FontWeight.w700),
          overflow: TextOverflow.ellipsis)),
      if (isNew) ...[_newPill(), const SizedBox(width: 6)],
      if (c.unpaidBalance > 0) ...[
        Text('Outstanding ${pesoFmt(c.unpaidBalance)}', style: TextStyle(fontSize: 14, color: AppColors.danger,
            fontWeight: FontWeight.w700, fontFeatures: const [FontFeature('tnum')])),
        const SizedBox(width: 8),
      ],
      _verifiedBadge(c.verified),
    ]);
    final line2 = Padding(
      padding: const EdgeInsets.only(left: 48),
      child: Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text(isPhone && !showCode ? PhPhone.mask(c.contact) : CustomerModel.subLine(c.id, c.contact),
            style: AppTextStyles.bodySmall),
        _typeChip(c.type),
        if (isNew && !c.verified) _needsVerifChip(),
        if (c.householdName.isNotEmpty) _householdChip(c.householdName),
        if (c.address.isNotEmpty)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Text(c.address, style: AppTextStyles.bodySmall.copyWith(color: AppColors.muted),
                overflow: TextOverflow.ellipsis),
          ),
        if (c.createdAt != null)
          Text('Registered ${fmtDateTime(c.createdAt)}',
              style: AppTextStyles.bodySmall.copyWith(color: AppColors.muted)),
      ]),
    );
    final actions = Row(mainAxisSize: MainAxisSize.min, children: [
      if (c.unpaidBalance > 0 && Can.takePayment)
        _iconBtn(Icons.payments_outlined, AppColors.danger, 'Collect', () => _showCollect(context, c)),
      _iconBtn(Icons.water_drop_outlined, AppColors.accent, 'Gallons', () => _showGallonsDialog(context, c)),
      _iconBtn(Icons.edit, AppColors.muted, 'Edit', () => _showEditDialog(context, c)),
      if (Can.archive)
        _iconBtn(Icons.archive_outlined, AppColors.danger, 'Archive', () => _confirmDelete(context, c)),
    ]);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: isNew ? AppColors.accent.withValues(alpha: 0.04) : AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: AppColors.border)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            _markOpened(c);
            _showDetailCard(context, c, isPhone);
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
            child: LayoutBuilder(builder: (context, k) {
              final body = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                line1, const SizedBox(height: 6), line2,
              ]);
              if (k.maxWidth >= 860) {
                return Row(children: [Expanded(child: body), const SizedBox(width: 12), actions]);
              }
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                body, const SizedBox(height: 6),
                Align(alignment: Alignment.centerRight, child: actions),
              ]);
            }),
          ),
        ),
      ),
    );
  }

  Widget _narrowEmptyState(IconData icon, String title, String sub) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 48),
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 44, color: AppColors.muted.withValues(alpha: 0.5)),
            const SizedBox(height: 10),
            Text(title, style: TextStyle(fontSize: 14, color: AppColors.muted)),
            const SizedBox(height: 4),
            Text(sub, style: TextStyle(fontSize: 12, color: AppColors.border),
                textAlign: TextAlign.center),
          ]),
        ),
      );


  Widget _verifiedBadge(bool verified) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
    decoration: BoxDecoration(
      color: verified
          ? AppColors.accent2.withValues(alpha: 0.12)
          : AppColors.surface2,
      border: Border.all(
          color: verified
              ? AppColors.accent2.withValues(alpha: 0.4)
              : AppColors.border),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      verified ? 'Verified' : 'Unverified',
      style: TextStyle(
          fontSize: 10,
          color: verified ? AppColors.accent2 : AppColors.muted,
          fontWeight: FontWeight.w600),
    ),
  );

  void _showDetailCard(BuildContext context, CustomerModel c, bool isPhone) {
    if (isPhone) {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (sheetCtx) => DraggableScrollableSheet(
          initialChildSize: 0.72,
          minChildSize: 0.5,
          maxChildSize: 0.95,
          expand: false,
          builder: (_, scrollCtrl) => Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 4),
                child: Container(
                  width: 40, height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Expanded(
                child: _CustomerDetailContent(
                  customer: c,
                  role: widget.role,
                  scrollController: scrollCtrl,
                  onGallons: () => _showGallonsDialog(context, c),
                  onAddGallon: () => _showAddGallonDialog(context, c),
                  onCollect: () => _showCollect(context, c),
                  onEdit: () => _showEditDialog(context, c),
                  onToggleVerify: () => _toggleVerify(context, c),
                  onToggleBlock: () => _toggleBlock(context, c),
                  onDelete: () {
                    Navigator.pop(sheetCtx);
                    _confirmDelete(context, c);
                  },
                  onClose: () => Navigator.pop(sheetCtx),
                ),
              ),
            ]),
          ),
        ),
      );
    } else {
      showDialog(
        context: context,
        builder: (dlgCtx) => Dialog(
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520, maxHeight: 640),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Flexible(
                child: _CustomerDetailContent(
                  customer: c,
                  role: widget.role,
                  onGallons: () => _showGallonsDialog(context, c),
                  onAddGallon: () => _showAddGallonDialog(context, c),
                  onCollect: () => _showCollect(context, c),
                  onEdit: () => _showEditDialog(context, c),
                  onToggleVerify: () => _toggleVerify(context, c),
                  onToggleBlock: () => _toggleBlock(context, c),
                  onDelete: () {
                    Navigator.pop(dlgCtx);
                    _confirmDelete(context, c);
                  },
                  onClose: () => Navigator.pop(dlgCtx),
                ),
              ),
            ]),
          ),
        ),
      );
    }
  }

  void _toggleBlock(BuildContext context, CustomerModel c) {
    final willBlock = !c.blocked;
    showDialog(
      context: context,
      builder: (ctx) {
        var working = false;
        return StatefulBuilder(
          builder: (ctx, setS) => AlertDialog(
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            constraints: const BoxConstraints(maxWidth: 420),
            title: Text(
              willBlock ? 'Block Customer?' : 'Unblock Customer?',
              style: TextStyle(color: AppColors.text, fontSize: 16,
                  fontWeight: FontWeight.bold),
            ),
            content: Text(
              willBlock
                  ? 'Block ${c.fullName} from placing new orders?'
                  : 'Allow ${c.fullName} to place orders again?',
              style: TextStyle(color: AppColors.muted, fontSize: 13),
            ),
            actions: [
              TextButton(
                onPressed: working ? null : () => Navigator.pop(ctx),
                child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
              ),
              ElevatedButton(
                style: willBlock
                    ? ElevatedButton.styleFrom(
                        backgroundColor: AppColors.danger,
                        foregroundColor: Colors.white,
                        elevation: 0,
                      )
                    : ElevatedButton.styleFrom(
                        backgroundColor: AppColors.accent2,
                        foregroundColor: Colors.white,
                      ),
                onPressed: working ? null : () async {
                  setS(() => working = true);
                  try {
                    if (willBlock) {
                      await FirestoreService.blockCustomer(c.id!);
                    } else {
                      await FirestoreService.unblockCustomer(c.id!);
                    }
                  } finally {
                    if (ctx.mounted) Navigator.pop(ctx);
                  }
                },
                child: working
                    ? const SizedBox(width: 16, height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2,
                            color: Colors.white))
                    : Text(willBlock ? 'Block' : 'Unblock'),
              ),
            ],
          ),
        );
      },
    );
  }

  static String _displayType(String type) =>
      type == 'Subscribed' ? 'Regular' : type;

  // ── NEW badge helpers ─────────────────────────────────────────────────────

  bool _isNew(CustomerModel c) {
    if (c.createdAt == null) return false;
    if (_openedIds.contains(c.id ?? '')) return false;
    final now = DateTime.now();
    final threeDaysAgo = now.subtract(const Duration(days: 3));
    final threshold =
        _lastSeenAt != null && _lastSeenAt!.isBefore(threeDaysAgo)
            ? _lastSeenAt!
            : threeDaysAgo;
    return c.createdAt!.isAfter(threshold);
  }

  void _markOpened(CustomerModel c) {
    if (c.id == null) return;
    if (mounted) setState(() => _openedIds.add(c.id!));
  }

  Widget _newPill() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
    decoration: BoxDecoration(
      color: AppColors.accent,
      borderRadius: BorderRadius.circular(3),
    ),
    child: const Text('NEW',
        style: TextStyle(fontSize: 8, color: Colors.white,
            fontWeight: FontWeight.bold, letterSpacing: 0.5)),
  );

  Widget _needsVerifChip() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
    decoration: BoxDecoration(
      color: AppColors.warn.withValues(alpha: 0.12),
      border: Border.all(color: AppColors.warn.withValues(alpha: 0.4)),
      borderRadius: BorderRadius.circular(3),
    ),
    child: Text('Needs verification',
        style: TextStyle(fontSize: 8, color: AppColors.warn,
            fontWeight: FontWeight.w600)),
  );

  Widget _householdChip(String name) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
    decoration: BoxDecoration(
      color: AppColors.accent.withValues(alpha: 0.08),
      border: Border.all(color: AppColors.accent.withValues(alpha: 0.3)),
      borderRadius: BorderRadius.circular(3),
    ),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.people_rounded, size: 8, color: AppColors.accent),
      const SizedBox(width: 2),
      Text(name,
          style: TextStyle(fontSize: 8, color: AppColors.accent,
              fontWeight: FontWeight.w600),
          overflow: TextOverflow.ellipsis),
    ]),
  );


  // ── Widgets ───────────────────────────────────────────────────────────────


  Widget _typeChip(String type) {
    final display = _displayType(type);
    final color = display == 'Regular' ? AppColors.accent2
        : display == 'New' ? AppColors.warn
        : AppColors.muted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        border: Border.all(color: color.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(display, style: TextStyle(fontSize: 11, color: color,
          fontWeight: FontWeight.w500)),
    );
  }

  Widget _iconBtn(IconData icon, Color color, String tooltip, VoidCallback onTap) =>
      Tooltip(
        message: tooltip,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.08),
              border: Border.all(color: color.withValues(alpha: 0.3)),
              borderRadius: BorderRadius.circular(5),
            ),
            child: Icon(icon, size: 14, color: color),
          ),
        ),
      );

  Widget _field(TextEditingController ctrl, String label, IconData icon,
      {int? maxLength}) =>
      TextField(
    controller: ctrl,
    maxLength: maxLength,
    style: TextStyle(color: AppColors.text, fontSize: 13),
    decoration: InputDecoration(
      labelText: label,
      labelStyle: TextStyle(color: AppColors.muted, fontSize: 12),
      prefixIcon: Icon(icon, size: 16, color: AppColors.muted),
      counterText: maxLength != null ? '' : null,
      filled: true, fillColor: AppColors.surface2,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: AppColors.border)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: AppColors.border)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: AppColors.accent)),
    ),
  );

  InputDecoration _dropDeco(String label) => InputDecoration(
    labelText: label,
    labelStyle: TextStyle(color: AppColors.muted, fontSize: 12),
    filled: true, fillColor: AppColors.surface2,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: AppColors.border)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: AppColors.border)),
  );

  // ── Actions ───────────────────────────────────────────────────────────────

  void _toggleVerify(BuildContext context, CustomerModel c) {
    final willVerify = !c.verified;
    showDialog(
      context: context,
      builder: (ctx) {
        var working = false;
        return StatefulBuilder(
          builder: (ctx, setS) => AlertDialog(
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            constraints: const BoxConstraints(maxWidth: 420),
            title: Text(willVerify ? 'Mark as Verified?' : 'Remove Verification?',
                style: TextStyle(color: AppColors.text, fontSize: 16,
                    fontWeight: FontWeight.bold)),
            content: Text(
              willVerify
                  ? 'Mark ${c.fullName} as a verified customer?'
                  : 'Remove verified status from ${c.fullName}?',
              style: TextStyle(color: AppColors.muted, fontSize: 13),
            ),
            actions: [
              TextButton(
                onPressed: working ? null : () => Navigator.pop(ctx),
                child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
              ),
              ElevatedButton(
                style: willVerify
                    ? ElevatedButton.styleFrom(
                        backgroundColor: AppColors.accent2,
                        foregroundColor: Colors.white,
                      )
                    : ElevatedButton.styleFrom(
                        backgroundColor: AppColors.warn,
                        foregroundColor: Colors.white,
                        elevation: 0,
                      ),
                onPressed: working ? null : () async {
                  setS(() => working = true);
                  try {
                    await FirestoreService.verifyCustomer(c.id!, verified: willVerify);
                  } finally {
                    if (ctx.mounted) Navigator.pop(ctx);
                  }
                },
                child: working
                    ? const SizedBox(width: 16, height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2,
                            color: Colors.white))
                    : Text(willVerify ? 'Mark Verified' : 'Remove'),
              ),
            ],
          ),
        );
      },
    );
  }

  void _showAddDialog(BuildContext context) {
    final firstNameCtrl = TextEditingController();
    final lastNameCtrl  = TextEditingController();
    final contactCtrl   = TextEditingController();
    final addressCtrl   = TextEditingController();
    final landmarkCtrl  = TextEditingController();
    String type = 'Regular';
    String phoneErr = '';
    String deliveryErr = '';
    CustomerModel? duplicateCustomer;
    showDialog(context: context, builder: (_) => StatefulBuilder(
      builder: (ctx, setS) => Dialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Add New Customer', style: TextStyle(color: AppColors.text,
                fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 20),
            Row(children: [
              Expanded(child: _field(firstNameCtrl, 'First Name', Icons.person, maxLength: 50)),
              const SizedBox(width: 10),
              Expanded(child: _field(lastNameCtrl, 'Last Name', Icons.person, maxLength: 50)),
            ]),
            const SizedBox(height: 12),
            PhoneField(controller: contactCtrl, borderRadius: 8),
            if (phoneErr.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(phoneErr, style: TextStyle(fontSize: 11, color: AppColors.danger)),
            ],
            if (duplicateCustomer != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.danger.withValues(alpha: 0.06),
                  border: Border.all(color: AppColors.danger.withValues(alpha: 0.3)),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Icon(Icons.block, color: AppColors.danger, size: 13),
                    const SizedBox(width: 6),
                    Expanded(child: Text(
                      'This number is already registered to '
                      '${duplicateCustomer!.fullName} '
                      '(${duplicateCustomer!.customerCode}).',
                      style: TextStyle(fontSize: 11, color: AppColors.danger),
                    )),
                  ]),
                  const SizedBox(height: 4),
                  GestureDetector(
                    onTap: () {
                      Navigator.pop(ctx);
                      _showDetailCard(context, duplicateCustomer!,
                          MediaQuery.sizeOf(context).width < 600);
                    },
                    child: Text('View existing customer →',
                        style: TextStyle(fontSize: 11, color: AppColors.accent,
                            decoration: TextDecoration.underline,
                            decorationColor: AppColors.accent)),
                  ),
                ]),
              ),
            ],
            const SizedBox(height: 12),
            _field(addressCtrl, 'Complete Delivery Address', Icons.location_on,
                maxLength: DeliveryAddress.maxAddressLength),
            const SizedBox(height: 4),
            Text('Enter your house or unit number, street, barangay, and city.',
                style: TextStyle(fontSize: 11, color: AppColors.muted)),
            const SizedBox(height: 12),
            _field(landmarkCtrl, 'Landmark / Directions (optional)',
                Icons.place_outlined,
                maxLength: DeliveryAddress.maxLandmarkLength),
            if (deliveryErr.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(deliveryErr,
                  style: TextStyle(fontSize: 11, color: AppColors.danger)),
            ],
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: type,
              dropdownColor: AppColors.surface2,
              style: TextStyle(color: AppColors.text, fontSize: 13),
              decoration: _dropDeco('Customer Type'),
              items: ['Regular', 'New'].map((t) => DropdownMenuItem(
                  value: t, child: Text(t, style: TextStyle(color: AppColors.text)))).toList(),
              onChanged: (v) => setS(() => type = v!),
            ),
            const SizedBox(height: 20),
            Row(children: [
              Expanded(child: OutlinedButton(
                onPressed: () => Navigator.pop(ctx),
                style: OutlinedButton.styleFrom(foregroundColor: AppColors.muted,
                    side: BorderSide(color: AppColors.border)),
                child: const Text('Cancel'),
              )),
              const SizedBox(width: 12),
              Expanded(child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.accent, foregroundColor: AppColors.onAccent),
                onPressed: () async {
                  final fn     = _capName(firstNameCtrl.text);
                  final ln     = _capName(lastNameCtrl.text);
                  final suffix = contactCtrl.text.trim();
                  if (fn.isEmpty) return;
                  final addressError = DeliveryAddress.validateAddress(addressCtrl.text);
                  final landmarkError = DeliveryAddress.validateLandmark(landmarkCtrl.text);
                  if (addressError != null || landmarkError != null) {
                    setS(() => deliveryErr = addressError ?? landmarkError!);
                    return;
                  }
                  if (suffix.isNotEmpty) {
                    final ve = validatePHPhone(suffix);
                    if (ve != null) { setS(() => phoneErr = ve); return; }
                  }
                  setS(() { phoneErr = ''; duplicateCustomer = null; });
                  final contact = normalizePHPhone(suffix);
                  // Block if phone is already registered — no "proceed anyway".
                  if (contact.isNotEmpty) {
                    final existing = await _findCustomerByPhone(contact);
                    if (existing != null) {
                      if (ctx.mounted) setS(() => duplicateCustomer = existing);
                      return;
                    }
                  }
                  // Add customer + phoneIndex in one batch.
                  final db     = FirebaseFirestore.instance;
                  final batch  = db.batch();
                  final newRef = FirestoreService.customers.doc();
                  batch.set(newRef, {
                    'fullName':  '$fn $ln'.trim(),
                    'firstName': fn,
                    'lastName':  ln,
                    'contact':   contact,
                    'address':   addressCtrl.text.trim(),
                    'landmark':  landmarkCtrl.text.trim(),
                    'type':      type,
                    'createdAt': FieldValue.serverTimestamp(),
                  });
                  if (contact.isNotEmpty) {
                    batch.set(db.collection('phoneIndex').doc(contact), {
                      'uid':       newRef.id,
                      'createdAt': FieldValue.serverTimestamp(),
                    });
                  }
                  await batch.commit();
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: const Text('Add Customer'),
              )),
            ]),
          ])),
        ),
      ),
    ));
  }

  void _showEditDialog(BuildContext context, CustomerModel c) {
    final firstNameCtrl = TextEditingController(text: c.firstName);
    final lastNameCtrl  = TextEditingController(text: c.lastName);
    final contactCtrl   = TextEditingController(text: phPhoneSuffixFormatted(c.contact));
    final addressCtrl   = TextEditingController(text: c.address);
    final landmarkCtrl  = TextEditingController(text: c.landmark);
    String type = c.type;
    String phoneErr = '';
    String deliveryErr = '';
    showDialog(context: context, builder: (_) => StatefulBuilder(
      builder: (ctx, setS) => Dialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Edit Customer', style: TextStyle(color: AppColors.text,
                fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 20),
            Row(children: [
              Expanded(child: _field(firstNameCtrl, 'First Name', Icons.person, maxLength: 50)),
              const SizedBox(width: 10),
              Expanded(child: _field(lastNameCtrl, 'Last Name', Icons.person, maxLength: 50)),
            ]),
            const SizedBox(height: 12),
            PhoneField(controller: contactCtrl, borderRadius: 8),
            if (phoneErr.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(phoneErr, style: TextStyle(fontSize: 11, color: AppColors.danger)),
            ],
            const SizedBox(height: 12),
            _field(addressCtrl, 'Complete Delivery Address', Icons.location_on,
                maxLength: DeliveryAddress.maxAddressLength),
            const SizedBox(height: 12),
            _field(landmarkCtrl, 'Landmark / Directions (optional)',
                Icons.place_outlined,
                maxLength: DeliveryAddress.maxLandmarkLength),
            if (deliveryErr.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(deliveryErr,
                  style: TextStyle(fontSize: 11, color: AppColors.danger)),
            ],
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: type,
              dropdownColor: AppColors.surface2,
              style: TextStyle(color: AppColors.text, fontSize: 13),
              decoration: _dropDeco('Customer Type'),
              items: ['Regular', 'New'].map((t) => DropdownMenuItem(
                  value: t, child: Text(t, style: TextStyle(color: AppColors.text)))).toList(),
              onChanged: (v) => setS(() => type = v!),
            ),
            const SizedBox(height: 20),
            Row(children: [
              Expanded(child: OutlinedButton(
                onPressed: () => Navigator.pop(ctx),
                style: OutlinedButton.styleFrom(foregroundColor: AppColors.muted,
                    side: BorderSide(color: AppColors.border)),
                child: const Text('Cancel'),
              )),
              const SizedBox(width: 12),
              Expanded(child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.accent, foregroundColor: AppColors.onAccent),
                onPressed: () async {
                  final fn     = _capName(firstNameCtrl.text);
                  final ln     = _capName(lastNameCtrl.text);
                  final suffix = contactCtrl.text.trim();
                  final address = addressCtrl.text.trim();
                  final full    = '$fn $ln'.trim();
                  final addressError = DeliveryAddress.validateAddress(address);
                  final landmarkError = DeliveryAddress.validateLandmark(landmarkCtrl.text);
                  if (addressError != null || landmarkError != null) {
                    setS(() => deliveryErr = addressError ?? landmarkError!);
                    return;
                  }
                  if (suffix.isNotEmpty) {
                    final ve = validatePHPhone(suffix);
                    if (ve != null) { setS(() => phoneErr = ve); return; }
                  }
                  setS(() => phoneErr = '');
                  final contact = normalizePHPhone(suffix);
                  await FirestoreService.customers.doc(c.id).update({
                    'fullName':  full,
                    'firstName': fn,
                    'lastName':  ln,
                    'contact':   contact,
                    'address':   address,
                    'landmark':  landmarkCtrl.text.trim(),
                    'type':      type,
                    'updatedAt': FieldValue.serverTimestamp(),
                  });
                  try {
                    await FirebaseFirestore.instance
                        .collection('users')
                        .doc(c.id)
                        .update({
                      'name':      full,
                      'contact':   contact,
                      'updatedAt': FieldValue.serverTimestamp(),
                    });
                  } catch (_) {}
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: const Text('Save Changes'),
              )),
            ]),
          ])),
        ),
      ),
    ));
  }

  static String _capName(String s) {
    return s.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty)
        .map((w) => w[0].toUpperCase() + w.substring(1)).join(' ');
  }

  static Future<CustomerModel?> _findCustomerByPhone(String contact) async {
    if (contact.isEmpty) return null;
    final normalized = normalizePHPhone(contact);
    if (normalized.isEmpty) return null;
    try {
      final phoneDoc = await FirebaseFirestore.instance
          .collection('phoneIndex').doc(normalized).get();
      if (!phoneDoc.exists) return null;
      final uid = phoneDoc.data()?['uid'] as String?;
      if (uid == null || uid.isEmpty) return null;
      final custDoc = await FirestoreService.customers.doc(uid).get();
      if (!custDoc.exists) return null;
      return CustomerModel.fromMap(
          uid, custDoc.data() as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  // ── Duplicate customers report ────────────────────────────────────────────

  Future<void> _showDuplicatesReport(
      BuildContext context, List<CustomerModel> all) async {
    // Group by normalised phone number.
    final phoneGroups = <String, List<CustomerModel>>{};
    for (final c in all) {
      final norm = normalizePHPhone(c.contact);
      if (norm.isEmpty) continue;
      (phoneGroups[norm] ??= []).add(c);
    }
    // Group by full name + address (both trimmed, case-insensitive).
    final nameGroups = <String, List<CustomerModel>>{};
    for (final c in all) {
      final key = '${c.fullName.trim().toLowerCase()}|${c.address.trim().toLowerCase()}';
      if (c.fullName.trim().isEmpty) continue;
      (nameGroups[key] ??= []).add(c);
    }

    final dupePhoneGroups = phoneGroups.values.where((g) => g.length > 1).toList();
    final dupeNameGroups  = nameGroups.values.where((g) => g.length > 1).toList();

    if (dupePhoneGroups.isEmpty && dupeNameGroups.isEmpty) {
      if (!context.mounted) return;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          constraints: const BoxConstraints(maxWidth: 360),
          title: Row(children: [
            Icon(Icons.check_circle_outline, color: AppColors.accent2, size: 18),
            const SizedBox(width: 8),
            Text('No Duplicates Found',
                style: TextStyle(color: AppColors.text, fontSize: 15,
                    fontWeight: FontWeight.bold)),
          ]),
          content: Text(
            'No customers share the same phone number, or the same name and address.',
            style: TextStyle(color: AppColors.text2, fontSize: 13)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('OK', style: TextStyle(color: AppColors.accent)),
            ),
          ],
        ),
      );
      return;
    }

    // Collect duplicate customer IDs and fetch order counts.
    final allDupeIds = <String>{
      for (final g in dupePhoneGroups) for (final c in g) if (c.id != null) c.id!,
      for (final g in dupeNameGroups)  for (final c in g) if (c.id != null) c.id!,
    };
    final orderCounts = <String, int>{};
    for (final id in allDupeIds) {
      try {
        final snap = await FirebaseFirestore.instance
            .collection('orders').where('customerId', isEqualTo: id).get();
        orderCounts[id] = snap.docs.length;
      } catch (_) {
        orderCounts[id] = -1;
      }
    }

    if (!context.mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640, maxHeight: 560),
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 0),
              child: Row(children: [
                Icon(Icons.content_copy, color: AppColors.warn, size: 18),
                const SizedBox(width: 8),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Duplicate Customers Report',
                      style: TextStyle(color: AppColors.text, fontSize: 14,
                          fontWeight: FontWeight.bold)),
                  Text('Read-only — clean up duplicates manually in the list.',
                      style: TextStyle(color: AppColors.muted, fontSize: 11)),
                ])),
                IconButton(
                  icon: Icon(Icons.close, color: AppColors.muted, size: 18),
                  onPressed: () => Navigator.pop(ctx),
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                ),
              ]),
            ),
            const SizedBox(height: 8),
            Divider(color: AppColors.border, height: 1),
            Expanded(child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (dupePhoneGroups.isNotEmpty) ...[
                  Text('SAME PHONE NUMBER',
                      style: TextStyle(color: AppColors.warn, fontSize: 10,
                          fontWeight: FontWeight.w700, letterSpacing: 0.6)),
                  const SizedBox(height: 8),
                  ...dupePhoneGroups.map((g) => _dupeGroup(g, orderCounts)),
                  const SizedBox(height: 16),
                ],
                if (dupeNameGroups.isNotEmpty) ...[
                  Text('SAME NAME + ADDRESS',
                      style: TextStyle(color: AppColors.warn, fontSize: 10,
                          fontWeight: FontWeight.w700, letterSpacing: 0.6)),
                  const SizedBox(height: 8),
                  ...dupeNameGroups.map((g) => _dupeGroup(g, orderCounts)),
                ],
              ],
            )),
          ]),
        ),
      ),
    );
  }

  Widget _dupeGroup(List<CustomerModel> group, Map<String, int> orderCounts) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppColors.warn.withValues(alpha: 0.04),
        border: Border.all(color: AppColors.warn.withValues(alpha: 0.25)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(children: group.map((c) {
        final orders = orderCounts[c.id ?? ''];
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(c.fullName, style: TextStyle(color: AppColors.text,
                  fontSize: 13, fontWeight: FontWeight.w600)),
              Row(children: [
                Text(c.customerCode,
                    style: TextStyle(color: AppColors.muted, fontSize: 11)),
                if (c.contact.isNotEmpty) ...[
                  Text(' · ', style: TextStyle(color: AppColors.muted, fontSize: 11)),
                  Text(formatPHPhone(c.contact),
                      style: TextStyle(color: AppColors.muted, fontSize: 11)),
                ],
              ]),
              if (c.address.trim().isNotEmpty)
                Text(c.address,
                    style: TextStyle(color: AppColors.muted, fontSize: 11),
                    overflow: TextOverflow.ellipsis, maxLines: 1),
            ])),
            const SizedBox(width: 8),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              if (c.createdAt != null)
                Text(fmtDateTime(c.createdAt),
                    style: TextStyle(color: AppColors.text2, fontSize: 10)),
              const SizedBox(height: 2),
              Text(
                orders == null ? '— orders'
                    : orders < 0 ? 'err'
                    : '$orders order${orders == 1 ? '' : 's'}',
                style: TextStyle(
                    color: (orders != null && orders > 0)
                        ? AppColors.accent : AppColors.muted,
                    fontSize: 10, fontWeight: FontWeight.w600)),
            ]),
          ]),
        );
      }).toList()),
    );
  }

  // ── Phone migration seeder ────────────────────────────────────────────────

  Future<void> _normalizePhones(BuildContext context) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        constraints: const BoxConstraints(maxWidth: 420),
        title: Text('Migrate Phone Formats',
            style: TextStyle(color: AppColors.text, fontSize: 15,
                fontWeight: FontWeight.bold)),
        content: Text(
          'Normalizes all customer contact numbers and phoneIndex keys to '
          '+639XXXXXXXXX format. Safe to run multiple times — already-normalized '
          'records are skipped.',
          style: TextStyle(color: AppColors.text2, fontSize: 13)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.accent, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text('Run Migration'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    setState(() => _seederRunning = true);
    int customersFixed = 0;
    int phoneIndexMigrated = 0;
    String? errorMsg;

    try {
      final db = FirebaseFirestore.instance;

      // 1. Normalize customers.contact + users.contact
      final custSnap = await db.collection('customers').get();
      for (final doc in custSnap.docs) {
        final raw = (doc.data()['contact'] as String? ?? '').trim();
        if (raw.isEmpty) continue;
        final normalized = normalizePHPhone(raw);
        if (normalized.isEmpty || normalized == raw) continue;
        await doc.reference.update({'contact': normalized});
        try {
          await db.collection('users').doc(doc.id).update({'contact': normalized});
        } catch (_) {}
        customersFixed++;
      }

      // 2. Normalize phoneIndex keys (requires admin create rule in firestore.rules)
      final piSnap = await db.collection('phoneIndex').get();
      for (final doc in piSnap.docs) {
        final key = doc.id;
        final normalized = normalizePHPhone(key);
        if (normalized.isEmpty || normalized == key) continue;
        try {
          final already = await db.collection('phoneIndex').doc(normalized).get();
          if (!already.exists) {
            await db.collection('phoneIndex').doc(normalized).set(doc.data());
          }
          await doc.reference.delete();
          phoneIndexMigrated++;
        } catch (_) {}
      }
    } catch (e) {
      errorMsg = friendlyError(e);
    } finally {
      if (mounted) setState(() => _seederRunning = false);
    }

    if (!context.mounted) return;
    final done = customersFixed == 0 && phoneIndexMigrated == 0;
    showDialog(
      context: context,
      builder: (dCtx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        constraints: const BoxConstraints(maxWidth: 420),
        title: Row(children: [
          Icon(
            errorMsg != null ? Icons.error_outline : Icons.check_circle_outline,
            color: errorMsg != null ? AppColors.danger : AppColors.accent2,
            size: 18),
          const SizedBox(width: 8),
          Text(errorMsg != null ? 'Migration Error' : 'Migration Complete',
              style: TextStyle(color: AppColors.text, fontSize: 15,
                  fontWeight: FontWeight.bold)),
        ]),
        content: Text(
          errorMsg ??
              (done
                  ? 'All records already in +63 format — nothing to migrate.'
                  : '$customersFixed customer contact'
                    '${customersFixed == 1 ? "" : "s"} normalized.\n'
                    '$phoneIndexMigrated phone index '
                    '${phoneIndexMigrated == 1 ? "entry" : "entries"} migrated.'),
          style: TextStyle(color: AppColors.text2, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx),
            child: Text('OK', style: TextStyle(color: AppColors.accent)),
          ),
        ],
      ),
    );
  }

  // ── Gallon management ─────────────────────────────────────────────────────

  Future<bool> _showCollect(BuildContext context, CustomerModel c) async {
    if (c.id == null || !Can.takePayment) return false;
    List<QueryDocumentSnapshot> docs;
    try {
      docs = await FirestoreService.fetchCustomerDebtOrders(
        c.id!,
        householdId: c.householdId,
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(friendlyError(e)),
          backgroundColor: AppColors.danger,
        ));
      }
      return false;
    }
    if (!context.mounted) return false;
    final orders = eligibleCollectionOrders(
      docs
        .map((d) => OrderModel.fromMap(d.id, d.data() as Map<String, dynamic>))
        .toList(),
      authorized: Can.takePayment,
    );
    if (orders.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('No eligible outstanding orders remain.'),
      ));
      return false;
    }
    final collected = await showCollectPaymentDialog(
      context: context,
      customerName: c.fullName,
      orders: orders,
    );
    if (collected && mounted) {
      await Future.wait([_pager.refresh(), _loadKpis()]);
    }
    return collected;
  }

  void _showGallonsDialog(BuildContext context, CustomerModel c) {
    showDialog(
      context: context,
      builder: (_) => _GallonsDialog(
        customer: c,
        role: widget.role,
        onAddGallon: () => _showAddGallonDialog(context, c),
      ),
    );
  }

  void _showAddGallonDialog(BuildContext context, CustomerModel c) {
    int qty = 1;
    bool working = false;
    showDialog(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setS) => Dialog(
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text('Add Gallon — ${c.fullName}',
                    style: TextStyle(color: AppColors.text, fontSize: 15,
                        fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text(
                  'Registers existing physical gallons and generates QR codes.',
                  style: TextStyle(color: AppColors.muted, fontSize: 12),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  IconButton(
                    onPressed: qty > 1 ? () => setS(() => qty--) : null,
                    icon: Icon(Icons.remove_circle_outline,
                        color: qty > 1 ? AppColors.accent : AppColors.border),
                  ),
                  const SizedBox(width: 8),
                  Text('$qty gallon${qty > 1 ? 's' : ''}',
                      style: TextStyle(color: AppColors.text, fontSize: 16,
                          fontWeight: FontWeight.bold)),
                  const SizedBox(width: 8),
                  IconButton(
                    onPressed: qty < 20 ? () => setS(() => qty++) : null,
                    icon: Icon(Icons.add_circle_outline,
                        color: qty < 20 ? AppColors.accent : AppColors.border),
                  ),
                ]),
                const SizedBox(height: 20),
                Row(children: [
                  Expanded(child: OutlinedButton(
                    onPressed: working ? null : () => Navigator.pop(ctx),
                    style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.muted,
                        side: BorderSide(color: AppColors.border)),
                    child: const Text('Cancel'),
                  )),
                  const SizedBox(width: 12),
                  Expanded(child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.accent,
                        foregroundColor: Colors.white),
                    icon: working
                        ? const SizedBox(width: 16, height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2,
                                color: Colors.white))
                        : const Icon(Icons.qr_code, size: 16),
                    label: const Text('Register'),
                    onPressed: working ? null : () async {
                      setS(() => working = true);
                      try {
                        await FirestoreService.addGallonsForCustomer(
                          customerId: c.id!,
                          customerName: c.fullName,
                          quantity: qty,
                        );
                      } finally {
                        if (ctx.mounted) Navigator.pop(ctx);
                      }
                    },
                  )),
                ]),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  void _confirmDelete(BuildContext context, CustomerModel c) {
    showArchiveDialog(context, type: 'customer', id: c.id!, noun: 'customer',
        label: '${c.fullName} · ${c.contact}');
  }
}

// ── Gallons dialog ─────────────────────────────────────────────────────────

class _GallonsDialog extends StatefulWidget {
  final CustomerModel customer;
  final String role;
  final VoidCallback onAddGallon;

  const _GallonsDialog({
    required this.customer,
    required this.role,
    required this.onAddGallon,
  });

  @override
  State<_GallonsDialog> createState() => _GallonsDialogState();
}

class _GallonsDialogState extends State<_GallonsDialog> {
  StreamSubscription<QuerySnapshot>? _sub;
  List<GallonModel> _gallons = [];

  @override
  void initState() {
    super.initState();
    _sub = FirestoreService.streamCustomerGallons(widget.customer.id!)
        .listen((snap) {
      if (!mounted) return;
      setState(() {
        _gallons = snap.docs
            .map((d) => GallonModel.fromMap(d.id, d.data() as Map<String, dynamic>))
            .toList();
      });
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _printAll() async {
    if (_gallons.isEmpty) return;
    await showLabelFormatPicker(context, _gallons);
  }

  Future<void> _printUnprinted() async {
    final unprinted = _gallons.where((g) => !g.printed).toList();
    if (unprinted.isEmpty) return;
    await showLabelFormatPicker(context, unprinted);
  }

  @override
  Widget build(BuildContext context) {
    final aqCode = CustomerModel.codeFromId(widget.customer.id!);
    final isAdmin = widget.role == 'admin';
    final unprinted = _gallons.where((g) => !g.printed).toList();

    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 600),
        child: Column(children: [
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 12, 0),
            child: Row(children: [
              Icon(Icons.water_drop, color: AppColors.accent, size: 20),
              const SizedBox(width: 8),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(widget.customer.fullName,
                    style: TextStyle(color: AppColors.text, fontSize: 14,
                        fontWeight: FontWeight.bold)),
                Text(aqCode,
                    style: TextStyle(color: AppColors.muted, fontSize: 11)),
              ])),
              Text('${_gallons.length} gallon${_gallons.length != 1 ? 's' : ''}',
                  style: TextStyle(color: AppColors.muted, fontSize: 12)),
              IconButton(
                icon: Icon(Icons.close, color: AppColors.muted, size: 18),
                onPressed: () => Navigator.pop(context),
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
              ),
            ]),
          ),
          const SizedBox(height: 8),
          Divider(color: AppColors.border, height: 1),

          // Gallon list
          Expanded(child: _gallons.isEmpty
              ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.water_drop_outlined, color: AppColors.border, size: 40),
                  const SizedBox(height: 8),
                  Text('No gallons registered',
                      style: TextStyle(color: AppColors.muted, fontSize: 13)),
                ]))
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: _gallons.length,
                  separatorBuilder: (_, i) => Divider(
                      color: AppColors.border, height: 1, indent: 16, endIndent: 16),
                  itemBuilder: (_, i) {
                    final g = _gallons[i];
                    return ListTile(
                      dense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                      leading: Icon(Icons.qr_code_2, color: AppColors.accent, size: 22),
                      title: Text(g.gallonCode,
                          style: TextStyle(color: AppColors.text, fontSize: 13,
                              fontWeight: FontWeight.w600)),
                      subtitle: Text(g.status,
                          style: TextStyle(color: AppColors.muted, fontSize: 11)),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        if (g.printed)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            margin: const EdgeInsets.only(right: 4),
                            decoration: BoxDecoration(
                              color: AppColors.accent2.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                  color: AppColors.accent2.withValues(alpha: 0.4)),
                            ),
                            child: Text('Printed',
                                style: TextStyle(
                                    color: AppColors.accent2, fontSize: 10,
                                    fontWeight: FontWeight.w600)),
                          ),
                        IconButton(
                          icon: Icon(Icons.print_outlined,
                              color: AppColors.accent, size: 18),
                          tooltip: 'Print Label',
                          padding: EdgeInsets.zero,
                          visualDensity: VisualDensity.compact,
                          onPressed: () => showLabelFormatPicker(context, [g]),
                        ),
                      ]),
                    );
                  },
                )),

          Divider(color: AppColors.border, height: 1),

          // Footer actions
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(
                onPressed: widget.onAddGallon,
                style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.accent,
                    side: BorderSide(color: AppColors.accent)),
                icon: const Icon(Icons.add, size: 15),
                label: const Text('Add Gallon'),
              ),
              if (_gallons.isNotEmpty)
                ElevatedButton.icon(
                  onPressed: _printAll,
                  style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent,
                      foregroundColor: Colors.white),
                  icon: const Icon(Icons.print, size: 15),
                  label: const Text('Print All'),
                ),
              if (isAdmin && unprinted.isNotEmpty)
                ElevatedButton.icon(
                  onPressed: _printUnprinted,
                  style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent2,
                      foregroundColor: AppColors.onAccent2),
                  icon: const Icon(Icons.print_outlined, size: 15),
                  label: Text('Print Unprinted (${unprinted.length})'),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

// ── Customer detail card content ─────────────────────────────────────────────

class _CustomerDetailContent extends StatefulWidget {
  final CustomerModel customer;
  final String role;
  final ScrollController? scrollController;
  final VoidCallback onGallons;
  final VoidCallback onAddGallon;
  final Future<bool> Function() onCollect;
  final VoidCallback onEdit;
  final VoidCallback onToggleVerify;
  final VoidCallback onToggleBlock;
  final VoidCallback onDelete;
  final VoidCallback onClose;

  const _CustomerDetailContent({
    required this.customer,
    required this.role,
    this.scrollController,
    required this.onGallons,
    required this.onAddGallon,
    required this.onCollect,
    required this.onEdit,
    required this.onToggleVerify,
    required this.onToggleBlock,
    required this.onDelete,
    required this.onClose,
  });

  @override
  State<_CustomerDetailContent> createState() => _CustomerDetailContentState();
}

class _CustomerDetailContentState extends State<_CustomerDetailContent> {
  late Future<List<OrderModel>> _ordersFuture;
  late Future<List<OrderModel>> _debtFuture;
  bool _resettingPassword = false;

  @override
  void initState() {
    super.initState();
    _ordersFuture = _fetchRecentOrders();
    _debtFuture = _fetchDebtOrders();
  }

  Future<List<OrderModel>> _fetchDebtOrders() async {
    final customer = widget.customer;
    if (customer.id == null || !Can.takePayment) return [];
    final docs = await FirestoreService.fetchCustomerDebtOrders(
      customer.id!,
      householdId: customer.householdId,
    );
    return eligibleCollectionOrders(
      docs.map((d) =>
          OrderModel.fromMap(d.id, d.data() as Map<String, dynamic>)),
      authorized: Can.takePayment,
    );
  }

  Future<void> _collectPayment() async {
    final collected = await widget.onCollect();
    if (!collected || !mounted) return;
    setState(() {
      _ordersFuture = _fetchRecentOrders();
      _debtFuture = _fetchDebtOrders();
    });
  }

  Future<List<OrderModel>> _fetchRecentOrders() async {
    if (widget.customer.id == null) return [];
    try {
      final snap = await FirestoreService.orders
          .where('customerId', isEqualTo: widget.customer.id)
          .limit(10)
          .get();
      final orders = snap.docs
          .map((d) => OrderModel.fromMap(d.id, d.data() as Map<String, dynamic>))
          .toList();
      orders.sort((a, b) {
        final ta = a.createdAt;
        final tb = b.createdAt;
        if (ta == null && tb == null) return 0;
        if (ta == null) return 1;
        if (tb == null) return -1;
        return tb.compareTo(ta);
      });
      return orders.take(3).toList();
    } catch (_) {
      return [];
    }
  }

  void _launchTel(String contact) {
    if (contact.isEmpty) return;
    final a = web.HTMLAnchorElement();
    a.href = 'tel:$contact';
    a.click();
  }

  Future<void> _handleSetTempPassword() async {
    if (_resettingPassword) return;
    final c   = widget.customer;
    final uid = c.id;
    if (uid == null) return;

    // Verification dialog — 3 checkboxes must be ticked before Generate is enabled
    bool verifiedPhone   = false;
    bool verifiedAddress = false;
    bool verifiedOrder   = false;

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final allChecked = verifiedPhone && verifiedAddress && verifiedOrder;
          return AlertDialog(
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12)),
            title: Text('Verify Identity',
                style: TextStyle(color: AppColors.text, fontSize: 15,
                    fontWeight: FontWeight.bold)),
            content: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Verbally confirm each item with ${c.fullName} before '
                    'generating a temporary password.',
                    style: TextStyle(fontSize: 12, color: AppColors.text2),
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: verifiedPhone,
                    onChanged: (v) =>
                        setS(() => verifiedPhone = v ?? false),
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(
                      'Confirmed registered mobile number '
                      '(${PhPhone.mask(c.contact)})',
                      style: TextStyle(
                          fontSize: 12, color: AppColors.text),
                    ),
                  ),
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: verifiedAddress,
                    onChanged: (v) =>
                        setS(() => verifiedAddress = v ?? false),
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(
                      'Confirmed delivery address',
                      style: TextStyle(
                          fontSize: 12, color: AppColors.text),
                    ),
                  ),
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: verifiedOrder,
                    onChanged: (v) =>
                        setS(() => verifiedOrder = v ?? false),
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(
                      'Confirmed a recent order reference',
                      style: TextStyle(
                          fontSize: 12, color: AppColors.text),
                    ),
                  ),
                  if (!allChecked) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Check all three boxes to enable Generate.',
                      style: TextStyle(
                          fontSize: 11, color: AppColors.muted),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text('Cancel',
                    style: TextStyle(color: AppColors.muted)),
              ),
              TextButton(
                onPressed: allChecked
                    ? () => Navigator.of(ctx).pop(true)
                    : null,
                child: Text('Generate',
                    style: TextStyle(
                        color: allChecked
                            ? AppColors.accent
                            : AppColors.muted,
                        fontWeight: FontWeight.w600)),
              ),
            ],
          );
        },
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _resettingPassword = true);
    try {
      if (!await confirmAdministratorIdentity(context) || !mounted) return;

    // Call Cloud Function
    String? tempPassword;
    String? errMsg;
    try {
      final result = await FirestoreService.setTemporaryPassword(
        uid,
        verifiedPhone:   verifiedPhone,
        verifiedAddress: verifiedAddress,
        verifiedOrder:   verifiedOrder,
      );
      tempPassword = result['tempPassword'] as String?;
    } catch (e) {
      errMsg = friendlyError(e);
    }

    if (!mounted) return;

    // Show result
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        bool copied = false;
        return StatefulBuilder(
          builder: (ctx, setS) => AlertDialog(
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12)),
            title: Text(
              errMsg != null ? 'Error' : 'Temporary Password',
              style: TextStyle(color: AppColors.text, fontSize: 15,
                  fontWeight: FontWeight.bold),
            ),
            content: SizedBox(
              width: 340,
              child: errMsg != null
                  ? Text(errMsg,
                      style: TextStyle(fontSize: 13, color: AppColors.danger))
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Temporary password for ${c.fullName}:',
                          style: TextStyle(
                              fontSize: 12, color: AppColors.text2),
                        ),
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: AppColors.surface2,
                            border: Border.all(color: AppColors.border),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(children: [
                            Expanded(
                              child: Text(
                                tempPassword ?? '',
                                style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                    color: AppColors.accent,
                                    letterSpacing: 2,
                                    fontFeatures: const [
                                      FontFeature('tnum')
                                    ]),
                              ),
                            ),
                            IconButton(
                              icon: Icon(
                                copied
                                    ? Icons.check_circle_outline
                                    : Icons.copy_outlined,
                                size: 18,
                                color: copied
                                    ? AppColors.accent2
                                    : AppColors.muted,
                              ),
                              onPressed: () {
                                Clipboard.setData(ClipboardData(
                                    text: tempPassword ?? ''));
                                setS(() => copied = true);
                              },
                              tooltip: 'Copy',
                            ),
                          ]),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Share this password securely. It will not be '
                          'shown again.',
                          style: TextStyle(
                              fontSize: 11, color: AppColors.muted),
                        ),
                      ],
                    ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text('Done',
                    style: TextStyle(
                        color: AppColors.accent,
                        fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        );
      },
    );
    } finally {
      if (mounted) setState(() => _resettingPassword = false);
    }
  }

  String _formatDate(DateTime dt) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
                    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
  }

  Color _statusColor(String status) => switch (status) {
    'Pending'               => AppColors.warn,
    'Confirmed'             => AppColors.accent,
    'On the Way to Pick Up' => AppColors.accent,
    'Gallons Collected'     => AppColors.accent,
    'Refilling'             => AppColors.warn,
    'In Transit'            => AppColors.accent,
    'Ready for Pickup'      => AppColors.accent2,
    'Delivered'             => AppColors.accent2,
    'Picked Up'             => AppColors.accent2,
    'Completed'             => AppColors.accent2,
    'Cancelled'             => AppColors.danger,
    _                       => AppColors.muted,
  };

  @override
  Widget build(BuildContext context) {
    final c = widget.customer;
    final aqCode = CustomerModel.codeFromId(c.id);
    final displayType = _CustomersScreenState._displayType(c.type);
    final typeColor = displayType == 'Regular'
        ? AppColors.accent2
        : displayType == 'New'
            ? AppColors.warn
            : AppColors.muted;

    return ListView(
      controller: widget.scrollController,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      shrinkWrap: widget.scrollController == null,
      children: [
        // ── Header ──────────────────────────────────────────────────────
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CircleAvatar(
            radius: 26,
            backgroundColor: AppColors.accent.withValues(alpha: 0.15),
            child: Text(
              c.fullName.isNotEmpty ? c.fullName[0].toUpperCase() : '?',
              style: TextStyle(color: AppColors.accent, fontSize: 20,
                  fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                children: [
              Text(c.fullName,
                  style: TextStyle(color: AppColors.text, fontSize: 16,
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 2),
              Text(aqCode,
                  style: TextStyle(color: AppColors.muted, fontSize: 12)),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 4, children: [
                _badge(
                  label: c.verified ? 'Verified' : 'Unverified',
                  color: c.verified ? AppColors.accent2 : AppColors.muted,
                  icon: c.verified
                      ? Icons.verified_user
                      : Icons.radio_button_unchecked,
                ),
                _badge(label: displayType, color: typeColor),
                if (c.blocked) _badge(label: 'Blocked', color: AppColors.danger),
              ]),
            ]),
          ),
          IconButton(
            icon: Icon(Icons.close, color: AppColors.muted, size: 18),
            onPressed: widget.onClose,
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
          ),
        ]),

        const SizedBox(height: 16),
        Divider(color: AppColors.border, height: 1),
        const SizedBox(height: 14),

        // ── Contact & details ────────────────────────────────────────────
        // Phone — full number (staff need it) + tap-to-call
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.phone_outlined, size: 14, color: AppColors.muted),
          const SizedBox(width: 10),
          SizedBox(width: 52,
            child: Text('Phone',
                style: TextStyle(fontSize: 12, color: AppColors.muted,
                    fontWeight: FontWeight.w500))),
          Expanded(child: Text(
            c.contact.isNotEmpty ? formatPHPhone(c.contact) : '—',
            style: TextStyle(fontSize: 12, color: AppColors.text2),
          )),
          if (c.contact.isNotEmpty) ...[
            const SizedBox(width: 8),
            GestureDetector(
              onTap: () => _launchTel(c.contact),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.1),
                  border: Border.all(
                      color: AppColors.accent.withValues(alpha: 0.3)),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.call, size: 11, color: AppColors.accent),
                  const SizedBox(width: 3),
                  Text('Call',
                      style: TextStyle(fontSize: 10, color: AppColors.accent,
                          fontWeight: FontWeight.w600)),
                ]),
              ),
            ),
          ],
        ]),
        if (c.email.isNotEmpty) ...[
          const SizedBox(height: 8),
          _infoRow(Icons.email_outlined, 'Email', c.email),
        ],
        const SizedBox(height: 8),
        _infoRow(Icons.location_on_outlined, 'Address',
            c.address.isNotEmpty ? c.address : '—'),
        if (c.landmark.isNotEmpty) ...[
          const SizedBox(height: 8),
          _infoRow(Icons.place_outlined, 'Landmark / Directions', c.landmark),
        ],
        if (c.createdAt != null) ...[
          const SizedBox(height: 8),
          _infoRow(Icons.calendar_today_outlined, 'Registered',
              fmtDateTime(c.createdAt!)),
          Padding(
            padding: const EdgeInsets.only(left: 76),
            child: Text(
              c.termsAcceptedAt != null ? 'Self-registered' : 'Added by staff',
              style: TextStyle(fontSize: 10, color: AppColors.muted),
            ),
          ),
        ],

        const SizedBox(height: 16),
        Divider(color: AppColors.border, height: 1),
        const SizedBox(height: 14),

        // ── Account balance ──────────────────────────────────────
        Text('Outstanding Balance',
            style: TextStyle(fontSize: 11, color: AppColors.muted,
                fontWeight: FontWeight.w600, letterSpacing: 0.4)),
        const SizedBox(height: 8),
        FutureBuilder<List<OrderModel>>(
          future: _debtFuture,
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const LinearProgressIndicator(minHeight: 2);
            }
            if (snap.hasError) {
              return Row(children: [
                Expanded(child: Text('Outstanding orders could not be loaded.',
                    style: TextStyle(fontSize: 12, color: AppColors.danger))),
                TextButton(
                  onPressed: () => setState(() {
                    _debtFuture = _fetchDebtOrders();
                  }),
                  child: const Text('Retry'),
                ),
              ]);
            }
            final orders = snap.data ?? const <OrderModel>[];
            final summary = DebtSummary.fromOrders(orders);
            if (orders.isEmpty) {
              return Text('No eligible outstanding orders.',
                  style: TextStyle(fontSize: 12, color: AppColors.muted));
            }
            return Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.danger.withValues(alpha: 0.06),
                border: Border.all(
                    color: AppColors.danger.withValues(alpha: 0.3)),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Expanded(child: Text(
                      '${pesoFmt(summary.remaining)} · ${summary.orderCount} eligible '
                      'order${summary.orderCount == 1 ? '' : 's'}',
                      style: TextStyle(fontSize: 14, color: AppColors.danger,
                          fontWeight: FontWeight.w700),
                    )),
                    TextButton.icon(
                      onPressed: _collectPayment,
                      icon: const Icon(Icons.payments_outlined, size: 15),
                      label: const Text('Collect'),
                    ),
                  ]),
                  for (final order in orders)
                    Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Row(children: [
                        Expanded(child: Text(order.displayId,
                            style: AppTextStyles.bodySmall)),
                        Text(pesoFmt(order.balanceDue),
                            style: TextStyle(fontSize: 12,
                                color: AppColors.text,
                                fontWeight: FontWeight.w600)),
                      ]),
                    ),
                ],
              ),
            );
          },
        ),

        const SizedBox(height: 14),
        Divider(color: AppColors.border, height: 1),
        const SizedBox(height: 14),

        // ── Gallons row ──────────────────────────────────────────────────
        Row(children: [
          Expanded(
            child: InkWell(
              onTap: widget.onGallons,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  Container(
                    width: 32, height: 32,
                    decoration: BoxDecoration(
                      color: AppColors.accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(Icons.water_drop_outlined,
                        color: AppColors.accent, size: 16),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text('Gallons',
                      style: TextStyle(color: AppColors.text, fontSize: 13,
                          fontWeight: FontWeight.w500))),
                  Icon(Icons.chevron_right, color: AppColors.muted, size: 18),
                ]),
              ),
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: widget.onAddGallon,
            child: Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: 0.08),
                border: Border.all(
                    color: AppColors.accent.withValues(alpha: 0.3)),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.add, size: 13, color: AppColors.accent),
                const SizedBox(width: 4),
                Text('Add', style: TextStyle(fontSize: 12,
                    color: AppColors.accent, fontWeight: FontWeight.w500)),
              ]),
            ),
          ),
        ]),

        const SizedBox(height: 14),
        Divider(color: AppColors.border, height: 1),
        const SizedBox(height: 14),

        // ── Stamps ────────────────────────────────────────────────────────
        Row(children: [
          Container(
            width: 32, height: 32,
            decoration: BoxDecoration(
              color: AppColors.warn.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(Icons.star_rounded, color: AppColors.warn, size: 16),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text('${c.stamps} stamp${c.stamps == 1 ? '' : 's'}',
              style: TextStyle(color: AppColors.text, fontSize: 13,
                  fontWeight: FontWeight.w500))),
        ]),

        const SizedBox(height: 14),
        Divider(color: AppColors.border, height: 1),
        const SizedBox(height: 14),

        // ── Recent Orders ────────────────────────────────────────────────
        Text('Recent Orders',
            style: TextStyle(fontSize: 11, color: AppColors.muted,
                fontWeight: FontWeight.w600, letterSpacing: 0.4)),
        const SizedBox(height: 8),
        FutureBuilder<List<OrderModel>>(
          future: _ordersFuture,
          builder: (ctx, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Center(child: SizedBox(
                  width: 18, height: 18,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: AppColors.accent),
                )),
              );
            }
            final orders = snap.data ?? [];
            if (orders.isEmpty) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('No orders yet.',
                    style: TextStyle(fontSize: 12, color: AppColors.muted)),
              );
            }
            return Column(
              children: orders.map((o) => _orderRow(ctx, o)).toList(),
            );
          },
        ),

        const SizedBox(height: 16),
        Divider(color: AppColors.border, height: 1),
        const SizedBox(height: 16),

        // ── Action buttons ───────────────────────────────────────────────
        Row(children: [
          Expanded(child: _actionBtn(
            icon: c.verified ? Icons.radio_button_unchecked : Icons.verified_user,
            label: c.verified ? 'Unverify' : 'Verify',
            color: c.verified ? AppColors.muted : AppColors.accent2,
            onTap: widget.onToggleVerify,
          )),
          const SizedBox(width: 10),
          Expanded(child: _actionBtn(
            icon: c.blocked ? Icons.lock_open_outlined : Icons.block,
            label: c.blocked ? 'Unblock' : 'Block',
            color: c.blocked ? AppColors.accent2 : AppColors.warn,
            onTap: widget.onToggleBlock,
          )),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: _actionBtn(
            icon: Icons.edit_outlined,
            label: 'Edit',
            color: AppColors.muted,
            onTap: widget.onEdit,
          )),
          const SizedBox(width: 10),
          SizedBox(
            height: 44,
            child: PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'delete') widget.onDelete();
                if (v == 'temp_password') _handleSetTempPassword();
              },
              color: AppColors.surface,
              itemBuilder: (_) => [
                if (widget.role == 'admin') ...[
                  PopupMenuItem(
                    value: 'temp_password',
                    child: Row(children: [
                      Icon(Icons.lock_reset_outlined,
                          color: AppColors.accent, size: 16),
                      const SizedBox(width: 8),
                      Text('Set temporary password',
                          style: TextStyle(
                              color: AppColors.text, fontSize: 13)),
                    ]),
                  ),
                  const PopupMenuDivider(),
                ],
                PopupMenuItem(
                  value: 'delete',
                  child: Row(children: [
                    Icon(Icons.archive_outlined,
                        color: AppColors.danger, size: 16),
                    const SizedBox(width: 8),
                    Text('Archive',
                        style: TextStyle(
                            color: AppColors.danger, fontSize: 13)),
                  ]),
                ),
              ],
              child: Container(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  border: Border.all(color: AppColors.border),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Center(
                  child: Icon(Icons.more_vert,
                      size: 18, color: AppColors.muted),
                ),
              ),
            ),
          ),
        ]),
      ],
    );
  }

  Widget _orderRow(BuildContext context, OrderModel o) {
    final sc = _statusColor(o.status);
    return InkWell(
      onTap: () => showDialog(
        context: context,
        builder: (_) => _OrderMiniDialog(order: o),
      ),
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(children: [
          Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(o.displayId,
                style: TextStyle(color: AppColors.text, fontSize: 13,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature('tnum')])),
            Text(o.createdAt != null ? _formatDate(o.createdAt!) : '—',
                style: TextStyle(color: AppColors.muted, fontSize: 11)),
          ])),
          const SizedBox(width: 8),
          Text('₱${o.amount.toStringAsFixed(0)}',
              style: TextStyle(color: AppColors.text2, fontSize: 13,
                  fontWeight: FontWeight.w500,
                  fontFeatures: const [FontFeature('tnum')])),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: sc.withValues(alpha: 0.12),
              border: Border.all(color: sc.withValues(alpha: 0.4)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(o.status,
                style: TextStyle(fontSize: 10, color: sc,
                    fontWeight: FontWeight.w600)),
          ),
        ]),
      ),
    );
  }

  Widget _badge({required String label, required Color color, IconData? icon}) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          border: Border.all(color: color.withValues(alpha: 0.4)),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[
            Icon(icon, size: 10, color: color),
            const SizedBox(width: 3),
          ],
          Text(label,
              style: TextStyle(fontSize: 10, color: color,
                  fontWeight: FontWeight.w600)),
        ]),
      );

  Widget _infoRow(IconData icon, String label, String value) =>
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 14, color: AppColors.muted),
        const SizedBox(width: 10),
        SizedBox(width: 52,
          child: Text(label,
              style: TextStyle(fontSize: 12, color: AppColors.muted,
                  fontWeight: FontWeight.w500))),
        Expanded(child: Text(value,
            style: TextStyle(fontSize: 12, color: AppColors.text2))),
      ]);

  Widget _actionBtn({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          height: 44,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.08),
            border: Border.all(color: color.withValues(alpha: 0.3)),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 6),
            Text(label,
                style: TextStyle(fontSize: 12, color: color,
                    fontWeight: FontWeight.w500)),
          ]),
        ),
      );
}

// ── Order mini-dialog ─────────────────────────────────────────────────────────

class _OrderMiniDialog extends StatelessWidget {
  final OrderModel order;
  const _OrderMiniDialog({required this.order});

  String _fmt(DateTime dt) => fmtDateTime(dt);

  Color _statusColor(String s) => switch (s) {
    'Pending'   => AppColors.warn,
    'Cancelled' => AppColors.danger,
    'Delivered' => AppColors.accent2,
    'Picked Up' => AppColors.accent2,
    'Completed' => AppColors.accent2,
    _           => AppColors.accent,
  };

  @override
  Widget build(BuildContext context) {
    final o = order;
    final sc = _statusColor(o.status);
    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Expanded(child: Text(o.displayId,
                  style: TextStyle(color: AppColors.text, fontSize: 15,
                      fontWeight: FontWeight.bold))),
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: sc.withValues(alpha: 0.12),
                  border: Border.all(color: sc.withValues(alpha: 0.4)),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(o.status,
                    style: TextStyle(fontSize: 11, color: sc,
                        fontWeight: FontWeight.w600)),
              ),
              const SizedBox(width: 4),
              IconButton(
                icon: Icon(Icons.close, color: AppColors.muted, size: 18),
                onPressed: () => Navigator.pop(context),
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
              ),
            ]),
            const SizedBox(height: 12),
            Divider(color: AppColors.border, height: 1),
            const SizedBox(height: 10),
            _row('Date',    o.createdAt != null ? _fmt(o.createdAt!) : '—'),
            _row('Type',    o.type),
            _row('Category', o.categoryLabel),
            _row('Qty',     '${o.quantity}'),
            _row('Original amount', pesoFmt(o.amount)),
            _row('Confirmed payments', pesoFmt(o.amountPaid)),
            _row('Remaining balance', pesoFmt(o.balanceDue)),
            _row('Payment', '${o.paymentMethod} · ${paymentLabel(o)}'),
            if (o.payments.any((payment) => payment.kind == 'payment')) ...[
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: Text('Confirmed payment history',
                    style: TextStyle(fontSize: 11, color: AppColors.muted,
                        fontWeight: FontWeight.w600)),
              ),
              const SizedBox(height: 5),
              for (final payment in o.payments.where(
                  (entry) => entry.kind == 'payment'))
                _row(
                  payment.at == null ? 'Payment' : fmtDateTime(payment.at!),
                  '${pesoFmt(payment.amount)} · ${payment.method}'
                  '${payment.byName.isEmpty ? '' : ' · ${payment.byName}'}',
                ),
            ],
            if (o.notes != null && o.notes!.isNotEmpty)
              _row('Notes', o.notes!),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text('Close',
                    style: TextStyle(color: AppColors.accent)),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _row(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(children: [
      SizedBox(width: 68,
          child: Text(label,
              style: TextStyle(fontSize: 12, color: AppColors.muted,
                  fontWeight: FontWeight.w500))),
      Expanded(child: Text(value,
          style: TextStyle(fontSize: 12, color: AppColors.text2))),
    ]),
  );
}
