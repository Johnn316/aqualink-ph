import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/widgets/kpi_card.dart';
import 'package:flutter_application_1/features/customers/models/customer_model.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key});
  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  // ── Search ────────────────────────────────────────────────────────────────
  String _searchQuery = '';
  final _searchCtrl = TextEditingController();
  Timer? _debounce;
  late final Stream<QuerySnapshot> _customersStream;
  late final Stream<QuerySnapshot> _ordersStream;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _customersStream = FirestoreService.streamCustomers();
    _ordersStream    = FirestoreService.streamOrders();
    _searchCtrl.addListener(() {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 250), () {
        if (mounted) setState(() => _searchQuery = _searchCtrl.text);
      });
    });
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onTheme() => setState(() {});

  Widget _streamError() => Container(
    color: AppColors.bg,
    child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.cloud_off_outlined, size: 48,
          color: AppColors.muted.withValues(alpha: 0.5)),
      const SizedBox(height: 12),
      Text('Could not load customers.',
          style: TextStyle(color: AppColors.text, fontWeight: FontWeight.w600)),
      const SizedBox(height: 4),
      Text('Check your connection and try refreshing.',
          style: TextStyle(color: AppColors.muted, fontSize: 12)),
    ])),
  );

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.bg,
      child: StreamBuilder<QuerySnapshot>(
        stream: _customersStream,
        builder: (context, snapshot) {
          if (snapshot.hasError) return _streamError();
          final customers = (snapshot.data?.docs ?? [])
              .map((d) => CustomerModel.fromMap(d.id, d.data() as Map<String, dynamic>))
              .toList();
          final total    = customers.length;
          final regular  = customers.where((c) => c.type == 'Regular').length;
          final newCount = customers.where((c) => c.type == 'New').length;
          final verified = customers.where((c) => c.verified).length;

          final q = _searchQuery.trim().toLowerCase();
          final displayedCustomers = (q.isEmpty
              ? List<CustomerModel>.from(customers)
              : customers.where((c) {
                  final digits = c.contact.replaceAll(RegExp(r'[^\d]'), '');
                  final l4 = digits.length >= 4
                      ? digits.substring(digits.length - 4)
                      : digits;
                  return c.fullName.toLowerCase().contains(q) ||
                      c.contact.toLowerCase().contains(q) ||
                      c.address.toLowerCase().contains(q) ||
                      c.customerCode.toLowerCase().contains(q) ||
                      l4.contains(q);
                }).toList())
            ..sort((a, b) {
              final ln = a.lastName.toLowerCase()
                  .compareTo(b.lastName.toLowerCase());
              if (ln != 0) return ln;
              return a.firstName.toLowerCase()
                  .compareTo(b.firstName.toLowerCase());
            });

          return SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Customer Management', style: AppTextStyles.pageTitle),
                  Text('View and manage registered customer accounts.',
                      style: TextStyle(fontSize: 12, color: AppColors.muted)),
                ])),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  onPressed: () => _showAddDialog(context),
                  icon: const Icon(Icons.person_add, size: 16),
                  label: const Text('Add Customer'),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent, foregroundColor: AppColors.onAccent),
                ),
              ]),
              const SizedBox(height: 16),

              // ── KPI row ─────────────────────────────────────────────────
              Row(children: [
                Expanded(child: KpiCard(label: 'TOTAL',    value: total.toString(),    accentColor: AppColors.accent,  iconData: Icons.people,           horizontal: true)),
                const SizedBox(width: 12),
                Expanded(child: KpiCard(label: 'REGULAR',  value: regular.toString(),  accentColor: AppColors.accent2, iconData: Icons.person,           horizontal: true)),
                const SizedBox(width: 12),
                Expanded(child: KpiCard(label: 'NEW',      value: newCount.toString(), accentColor: AppColors.warn,    iconData: Icons.person_add,       horizontal: true)),
                const SizedBox(width: 12),
                Expanded(child: KpiCard(label: 'VERIFIED', value: verified.toString(), accentColor: AppColors.accent2, iconData: Icons.verified_user,    horizontal: true)),
              ]),
              const SizedBox(height: 16),

              // ── Top Customers by Revenue ─────────────────────────────────
              StreamBuilder<QuerySnapshot>(
                stream: _ordersStream,
                builder: (context, ordSnap) {
                  final custById = {
                    for (final c in customers) c.id ?? '': c,
                  };

                  final orders = (ordSnap.data?.docs ?? [])
                      .map((d) => OrderModel.fromMap(
                          d.id, d.data() as Map<String, dynamic>))
                      .where((o) =>
                          o.paymentStatus == 'Paid' &&
                          o.status != 'Cancelled' &&
                          o.customerId.isNotEmpty)
                      .toList();

                  final Map<String, double>    totals      = {};
                  final Map<String, int>       orderCounts = {};
                  final Map<String, DateTime?> lastDates   = {};
                  final Map<String, String>    nameById    = {};
                  for (final o in orders) {
                    final id = o.customerId;
                    totals[id]      = (totals[id] ?? 0) + o.amount;
                    orderCounts[id] = (orderCounts[id] ?? 0) + 1;
                    nameById[id] ??= custById[id]?.fullName ?? o.customerName;
                    if (o.createdAt != null) {
                      final prev = lastDates[id];
                      if (prev == null || o.createdAt!.isAfter(prev)) {
                        lastDates[id] = o.createdAt;
                      }
                    }
                  }

                  if (totals.isEmpty) return const SizedBox.shrink();

                  final grandTotal =
                      totals.values.fold(0.0, (s, v) => s + v);
                  final ranked = totals.entries.toList()
                    ..sort((a, b) => b.value.compareTo(a.value));
                  final top5 = ranked.take(5).toList();

                  const monthAbbr = [
                    'Jan','Feb','Mar','Apr','May','Jun',
                    'Jul','Aug','Sep','Oct','Nov','Dec',
                  ];
                  String fmtDate(DateTime? d) {
                    if (d == null) return '—';
                    return '${monthAbbr[d.month - 1]} ${d.day}, ${d.year}';
                  }
                  String fmtAmt(double v) =>
                      v >= 1000 ? '₱${(v / 1000).toStringAsFixed(1)}k'
                                : '₱${v.toStringAsFixed(0)}';

                  Widget revenueBar(double fraction) => Container(
                    width: 48, height: 6,
                    decoration: BoxDecoration(
                      color: AppColors.border,
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: LayoutBuilder(
                      builder: (_, c) => Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          width: c.maxWidth * fraction.clamp(0.0, 1.0),
                          decoration: BoxDecoration(
                            color: AppColors.accent2,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                    ),
                  );

                  final top1Revenue = top5.isNotEmpty ? top5[0].value : 1.0;

                  return Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      border: Border.all(color: AppColors.border),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                          child: Row(children: [
                            Icon(Icons.emoji_events_outlined,
                                size: 15, color: AppColors.accent2),
                            const SizedBox(width: 6),
                            Text('Top Customers',
                                style: AppTextStyles.cardTitle),
                            const SizedBox(width: 6),
                            Text('· by revenue (all time)',
                                style: TextStyle(
                                    fontSize: 11, color: AppColors.muted)),
                          ]),
                        ),
                        Divider(color: AppColors.border, height: 1),
                        // Column headers
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 7, 16, 5),
                          child: Row(children: [
                            const SizedBox(width: 20),
                            const SizedBox(width: 8),
                            Expanded(child: Text('CUSTOMER',
                                style: AppTextStyles.labelMd)),
                            const SizedBox(width: 8),
                            SizedBox(width: 36,
                                child: Text('ORDERS',
                                    textAlign: TextAlign.right,
                                    style: AppTextStyles.labelMd)),
                            const SizedBox(width: 8),
                            SizedBox(width: 88,
                                child: Text('SHARE',
                                    style: AppTextStyles.labelMd)),
                            const SizedBox(width: 8),
                            SizedBox(width: 62,
                                child: Text('REVENUE',
                                    textAlign: TextAlign.right,
                                    style: AppTextStyles.labelMd)),
                            const SizedBox(width: 8),
                            SizedBox(width: 84,
                                child: Text('LAST ORDER',
                                    textAlign: TextAlign.right,
                                    style: AppTextStyles.labelMd)),
                          ]),
                        ),
                        Divider(
                            color: AppColors.border.withValues(alpha: 0.5),
                            height: 1),
                        ...top5.asMap().entries.map((entry) {
                          final rank        = entry.key + 1;
                          final cid         = entry.value.key;
                          final total       = entry.value.value;
                          final count       = orderCounts[cid] ?? 0;
                          final last        = lastDates[cid];
                          final displayName = nameById[cid] ?? '—';
                          final custContact = custById[cid]?.contact ?? '';
                          final isTop       = rank == 1;
                          final barFraction = top1Revenue > 0 ? total / top1Revenue : 0.0;
                          final sharePct    = grandTotal > 0 ? (total / grandTotal * 100).round() : 0;
                          return Container(
                            color: isTop
                                ? AppColors.accent2.withValues(alpha: 0.05)
                                : null,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 9),
                            child: Row(children: [
                              SizedBox(
                                width: 20,
                                child: Text('$rank',
                                    style: TextStyle(
                                        fontSize: 12,
                                        color: isTop
                                            ? AppColors.accent2
                                            : AppColors.muted,
                                        fontWeight: FontWeight.w700)),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(displayName,
                                        style: TextStyle(
                                            fontSize: 13,
                                            color: AppColors.text,
                                            fontWeight: isTop
                                                ? FontWeight.w600
                                                : FontWeight.normal),
                                        overflow: TextOverflow.ellipsis),
                                    Text(CustomerModel.subLine(cid, custContact),
                                        style: AppTextStyles.labelMd.copyWith(
                                            color: AppColors.text2),
                                        overflow: TextOverflow.ellipsis),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 36,
                                child: Text('$count',
                                    textAlign: TextAlign.right,
                                    style: TextStyle(
                                        fontSize: 12,
                                        color: AppColors.text2,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures()
                                        ])),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 88,
                                child: Row(children: [
                                  revenueBar(barFraction),
                                  const SizedBox(width: 4),
                                  Expanded(
                                    child: Text('$sharePct%',
                                        textAlign: TextAlign.right,
                                        style: TextStyle(
                                            fontSize: 11,
                                            color: AppColors.muted,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures()
                                            ])),
                                  ),
                                ]),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 62,
                                child: Text(fmtAmt(total),
                                    textAlign: TextAlign.right,
                                    style: TextStyle(
                                        fontSize: 13,
                                        color: AppColors.accent2,
                                        fontWeight: FontWeight.w700,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures()
                                        ])),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 84,
                                child: Text(fmtDate(last),
                                    textAlign: TextAlign.right,
                                    style: TextStyle(
                                        fontSize: 10,
                                        color: AppColors.muted)),
                              ),
                            ]),
                          );
                        }),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 16),

              // ── Customer table ───────────────────────────────────────────
              Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  border: Border.all(color: AppColors.border),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('Customer List', style: AppTextStyles.cardTitle),
                            Text(
                              _searchQuery.isNotEmpty
                                  ? '${displayedCustomers.length} of $total'
                                  : '$total record${total == 1 ? "" : "s"}',
                              style: TextStyle(fontSize: 11, color: AppColors.muted)),
                          ],
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          height: 36,
                          child: TextField(
                            controller: _searchCtrl,
                            style: TextStyle(fontSize: 13, color: AppColors.text),
                            decoration: InputDecoration(
                              hintText: 'Search by name, code, phone, or address…',
                              hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
                              prefixIcon: Icon(Icons.search, size: 15, color: AppColors.muted),
                              prefixIconConstraints:
                                  const BoxConstraints(minWidth: 36, minHeight: 36),
                              suffixIcon: _searchQuery.isNotEmpty
                                  ? IconButton(
                                      icon: Icon(Icons.close, size: 15,
                                          color: AppColors.muted),
                                      onPressed: () {
                                        _searchCtrl.clear();
                                        setState(() => _searchQuery = '');
                                      },
                                      style: IconButton.styleFrom(
                                        minimumSize: const Size(28, 28),
                                        fixedSize: const Size(28, 28),
                                        padding: EdgeInsets.zero,
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                    )
                                  : null,
                              filled: true,
                              fillColor: AppColors.surface2,
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 8),
                              border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: BorderSide(color: AppColors.border)),
                              enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: BorderSide(color: AppColors.border)),
                              focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide:
                                      BorderSide(color: AppColors.accent, width: 1.5)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Divider(color: AppColors.border, height: 1),
                  if (customers.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(48),
                      child: Center(child: Column(children: [
                        Icon(Icons.people_outline, size: 48, color: AppColors.muted),
                        const SizedBox(height: 12),
                        Text('No customers yet',
                            style: TextStyle(fontSize: 14, color: AppColors.muted)),
                        Text('Click Add Customer to get started',
                            style: TextStyle(fontSize: 12, color: AppColors.border)),
                      ])),
                    )
                  else if (displayedCustomers.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(48),
                      child: Center(child: Column(children: [
                        Icon(Icons.search_off, size: 48, color: AppColors.muted),
                        const SizedBox(height: 12),
                        Text('No results for "${_searchQuery.trim()}"',
                            style: TextStyle(fontSize: 14, color: AppColors.muted)),
                        const SizedBox(height: 4),
                        Text('Try a different name, phone, or address',
                            style: TextStyle(fontSize: 12, color: AppColors.border)),
                      ])),
                    )
                  else
                    LayoutBuilder(builder: (_, lc) {
                      // Overhead = 2×horizontalMargin + (cols-1)×columnSpacing
                      //          = 2×16 + 5×8 = 72px
                      // Each column label/cell is sized to its share of the remainder
                      // so DataTable fills exactly lc.maxWidth with no dead space.
                      const double hMargin   = 16;
                      const double colGap    = 8;
                      final double colsWidth = lc.maxWidth - (2 * hMargin + 5 * colGap);
                      final double wCustomer = colsWidth * 0.22;
                      final double wContact  = colsWidth * 0.14;
                      final double wAddress  = colsWidth * 0.30;
                      final double wType     = colsWidth * 0.10;
                      final double wVerified = colsWidth * 0.14;
                      final double wActions  = colsWidth * 0.10;

                      return SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(minWidth: lc.maxWidth),
                          child: DataTable(
                            headingRowColor: WidgetStateProperty.all(AppColors.surface2),
                            dataRowColor: WidgetStateProperty.all(AppColors.surface),
                            columnSpacing: colGap,
                            horizontalMargin: hMargin,
                            columns: [
                              DataColumn(label: SizedBox(width: wCustomer, child: Text('Customer', style: _colStyle()))),
                              DataColumn(label: SizedBox(width: wContact,  child: Text('Contact',  style: _colStyle()))),
                              DataColumn(label: SizedBox(width: wAddress,  child: Text('Address',  style: _colStyle()))),
                              DataColumn(label: SizedBox(width: wType,     child: Text('Type',     style: _colStyle()))),
                              DataColumn(label: SizedBox(width: wVerified, child: Text('Verified', style: _colStyle()))),
                              DataColumn(label: SizedBox(width: wActions,  child: Text('Actions',  style: _colStyle()))),
                            ],
                            rows: displayedCustomers.map((c) => DataRow(cells: [
                              // Customer name + avatar — Expanded clips long names gracefully
                              DataCell(SizedBox(width: wCustomer, child: Row(children: [
                                CircleAvatar(
                                  radius: 16,
                                  backgroundColor: AppColors.accent.withValues(alpha: 0.15),
                                  child: Text(
                                    c.fullName.isNotEmpty ? c.fullName[0].toUpperCase() : '?',
                                    style: TextStyle(color: AppColors.accent,
                                        fontSize: 12, fontWeight: FontWeight.bold),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(c.fullName,
                                        style: TextStyle(color: AppColors.text,
                                            fontSize: 13, fontWeight: FontWeight.w500),
                                        overflow: TextOverflow.ellipsis, maxLines: 1),
                                    Text(CustomerModel.subLine(c.id, c.contact),
                                        style: AppTextStyles.labelMd.copyWith(
                                            color: AppColors.text2),
                                        overflow: TextOverflow.ellipsis, maxLines: 1),
                                  ],
                                )),
                              ]))),
                              // Contact
                              DataCell(SizedBox(width: wContact, child: Text(c.contact,
                                  style: TextStyle(color: AppColors.text2, fontSize: 12),
                                  overflow: TextOverflow.ellipsis))),
                              // Address — largest column
                              DataCell(SizedBox(width: wAddress, child: Text(c.address,
                                  style: TextStyle(color: AppColors.text2, fontSize: 12),
                                  overflow: TextOverflow.ellipsis))),
                              // Type chip
                              DataCell(SizedBox(width: wType, child: _typeChip(c.type))),
                              // Verified badge — tap to toggle
                              DataCell(SizedBox(width: wVerified, child: GestureDetector(
                                onTap: () => _toggleVerify(context, c),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: c.verified
                                        ? AppColors.accent2.withValues(alpha: 0.12)
                                        : AppColors.surface2,
                                    border: Border.all(
                                        color: c.verified
                                            ? AppColors.accent2.withValues(alpha: 0.4)
                                            : AppColors.border),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                                    Icon(
                                      c.verified
                                          ? Icons.verified_user
                                          : Icons.radio_button_unchecked,
                                      size: 12,
                                      color: c.verified ? AppColors.accent2 : AppColors.muted,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      c.verified ? 'Verified' : 'Unverified',
                                      style: TextStyle(
                                          fontSize: 10, fontWeight: FontWeight.w600,
                                          color: c.verified ? AppColors.accent2 : AppColors.muted),
                                    ),
                                  ]),
                                ),
                              ))),
                              // Actions — compact, stays right-sized
                              DataCell(SizedBox(width: wActions, child: Row(
                                  mainAxisSize: MainAxisSize.min, children: [
                                _iconBtn(Icons.edit, AppColors.muted, 'Edit',
                                    () => _showEditDialog(context, c)),
                                const SizedBox(width: 4),
                                _iconBtn(Icons.delete, AppColors.danger, 'Delete',
                                    () => _confirmDelete(context, c)),
                              ]))),
                            ])).toList(),
                          ),
                        ),
                      );
                    }),
                ]),
              ),
            ]),
          );
        },
      ),
    );
  }

  // ── Widgets ───────────────────────────────────────────────────────────────

  TextStyle _colStyle() => TextStyle(
      fontSize: 10, color: AppColors.muted,
      fontWeight: FontWeight.w600, letterSpacing: 0.5);

  Widget _typeChip(String type) {
    final color = type == 'Regular' ? AppColors.accent2
        : type == 'New' ? AppColors.warn
        : AppColors.muted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        border: Border.all(color: color.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(type, style: TextStyle(fontSize: 11, color: color,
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

  Widget _field(TextEditingController ctrl, String label, IconData icon) => TextField(
    controller: ctrl,
    style: TextStyle(color: AppColors.text, fontSize: 13),
    decoration: InputDecoration(
      labelText: label,
      labelStyle: TextStyle(color: AppColors.muted, fontSize: 12),
      prefixIcon: Icon(icon, size: 16, color: AppColors.muted),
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
      builder: (_) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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
            onPressed: () => Navigator.pop(context),
            child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: willVerify
                  ? AppColors.accent2
                  : AppColors.warn,
              foregroundColor: willVerify ? AppColors.onAccent2 : AppColors.onWarn,
            ),
            onPressed: () async {
              await FirestoreService.verifyCustomer(c.id!, verified: willVerify);
              if (context.mounted) Navigator.pop(context);
            },
            child: Text(willVerify ? 'Mark Verified' : 'Remove'),
          ),
        ],
      ),
    );
  }

  void _showAddDialog(BuildContext context) {
    final firstNameCtrl = TextEditingController();
    final lastNameCtrl  = TextEditingController();
    final contactCtrl   = TextEditingController(text: '+63');
    final addressCtrl   = TextEditingController();
    String type = 'Regular';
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
              Expanded(child: _field(firstNameCtrl, 'First Name', Icons.person)),
              const SizedBox(width: 10),
              Expanded(child: _field(lastNameCtrl, 'Last Name', Icons.person)),
            ]),
            const SizedBox(height: 12),
            _field(contactCtrl, 'Contact Number', Icons.phone),
            const SizedBox(height: 12),
            _field(addressCtrl, 'Address', Icons.location_on),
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
                  final fn      = _capName(firstNameCtrl.text);
                  final ln      = _capName(lastNameCtrl.text);
                  final contact = contactCtrl.text.trim();
                  if (fn.isEmpty) return;
                  // Phone duplicate check — advisory only, admin can still proceed.
                  final existing = await _findCustomerByPhone(contact);
                  if (existing != null && ctx.mounted) {
                    final proceed = await showDialog<bool>(
                      context: ctx,
                      builder: (wCtx) => AlertDialog(
                        backgroundColor: AppColors.surface,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                        title: Row(children: [
                          Icon(Icons.warning_amber,
                              color: AppColors.warn, size: 18),
                          const SizedBox(width: 8),
                          Text('Phone Already Registered',
                              style: TextStyle(color: AppColors.text,
                                  fontSize: 15, fontWeight: FontWeight.bold)),
                        ]),
                        content: Text(
                          'This number is already linked to:\n'
                          '${existing.fullName}  (${existing.customerCode})\n\n'
                          'You can still add this customer.',
                          style: TextStyle(color: AppColors.muted, fontSize: 13),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(wCtx, false),
                            child: Text('Cancel',
                                style: TextStyle(color: AppColors.muted)),
                          ),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.warn,
                                foregroundColor: Colors.white),
                            onPressed: () => Navigator.pop(wCtx, true),
                            child: const Text('Proceed Anyway'),
                          ),
                        ],
                      ),
                    );
                    if (proceed != true) return;
                  }
                  await FirestoreService.addCustomer({
                    'fullName':  '$fn $ln'.trim(),
                    'firstName': fn,
                    'lastName':  ln,
                    'contact':   contact,
                    'address':   addressCtrl.text.trim(),
                    'type':      type,
                  });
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
    final contactCtrl   = TextEditingController(text: c.contact);
    final addressCtrl   = TextEditingController(text: c.address);
    String type = c.type;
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
              Expanded(child: _field(firstNameCtrl, 'First Name', Icons.person)),
              const SizedBox(width: 10),
              Expanded(child: _field(lastNameCtrl, 'Last Name', Icons.person)),
            ]),
            const SizedBox(height: 12),
            _field(contactCtrl, 'Contact Number', Icons.phone),
            const SizedBox(height: 12),
            _field(addressCtrl, 'Address', Icons.location_on),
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
                  final fn      = _capName(firstNameCtrl.text);
                  final ln      = _capName(lastNameCtrl.text);
                  final contact = contactCtrl.text.trim();
                  final address = addressCtrl.text.trim();
                  final full    = '$fn $ln'.trim();
                  await FirestoreService.customers.doc(c.id).update({
                    'fullName':  full,
                    'firstName': fn,
                    'lastName':  ln,
                    'contact':   contact,
                    'address':   address,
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
    final digits = contact.replaceAll(RegExp(r'[^\d]'), '');
    String normalized = '';
    if (digits.length == 11 && digits.startsWith('0')) {
      normalized = '+63${digits.substring(1)}';
    } else if (digits.length == 12 && digits.startsWith('63')) {
      normalized = '+$digits';
    } else if (digits.length == 10) {
      normalized = '+63$digits';
    } else {
      return null;
    }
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

  void _confirmDelete(BuildContext context, CustomerModel c) {
    showDialog(context: context, builder: (_) => Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.warning_amber, color: AppColors.danger, size: 40),
          const SizedBox(height: 12),
          Text('Delete Customer?', style: TextStyle(color: AppColors.text,
              fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Text('This will permanently delete ${c.fullName}.',
              style: TextStyle(color: AppColors.muted, fontSize: 13),
              textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.warn.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.warn.withValues(alpha: 0.3)),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.info_outline, size: 14, color: AppColors.warn),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Their login account and order history will NOT be deleted automatically. Remove access from Firebase Authentication if needed.',
                  style: TextStyle(fontSize: 11, color: AppColors.warn),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 20),
          Row(children: [
            Expanded(child: OutlinedButton(
              onPressed: () => Navigator.pop(context),
              style: OutlinedButton.styleFrom(foregroundColor: AppColors.muted,
                  side: BorderSide(color: AppColors.border)),
              child: const Text('Cancel'),
            )),
            const SizedBox(width: 12),
            Expanded(child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.danger, foregroundColor: Colors.white),
              onPressed: () async {
                await FirestoreService.customers.doc(c.id).delete();
                if (context.mounted) Navigator.pop(context);
              },
              child: const Text('Delete'),
            )),
          ]),
        ]),
      ),
    ));
  }
}
