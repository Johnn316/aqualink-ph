import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/utils/ph_phone.dart';
import 'package:flutter_application_1/core/widgets/kpi_card.dart';
import 'package:flutter_application_1/core/widgets/phone_field.dart';
import 'package:flutter_application_1/features/customers/models/customer_model.dart';

class CustomersScreen extends StatefulWidget {
  final String role;
  const CustomersScreen({super.key, this.role = 'staff'});
  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  // ── Search ────────────────────────────────────────────────────────────────
  String _searchQuery = '';
  final _searchCtrl = TextEditingController();
  Timer? _debounce;
  late final Stream<QuerySnapshot> _customersStream;
  bool _seederRunning = false;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _customersStream = FirestoreService.streamCustomers();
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
                if (widget.role == 'admin') ...[
                  OutlinedButton.icon(
                    onPressed: _seederRunning ? null : () => _normalizePhones(context),
                    icon: _seederRunning
                        ? const SizedBox(
                            width: 14, height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.auto_fix_high, size: 16),
                    label: const Text('Migrate Phones'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.muted,
                      side: BorderSide(color: AppColors.border),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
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

              // ── Admin: orphaned-account repair note ──────────────────────
              if (widget.role == 'admin') ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(children: [
                    Icon(Icons.info_outline, size: 13, color: AppColors.muted),
                    const SizedBox(width: 8),
                    Expanded(child: Text(
                      'Orphaned account (email already registered but no record here)? '
                      'Delete from Firebase Console → Authentication, then ask the customer to register again.',
                      style: TextStyle(fontSize: 11, color: AppColors.muted),
                    )),
                  ]),
                ),
                const SizedBox(height: 12),
              ],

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
                              DataCell(SizedBox(width: wContact, child: Text(
                                  formatPHPhone(c.contact),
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
    final contactCtrl   = TextEditingController();
    final addressCtrl   = TextEditingController();
    String type = 'Regular';
    String phoneErr = '';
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
            PhoneField(controller: contactCtrl, borderRadius: 8),
            if (phoneErr.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(phoneErr, style: TextStyle(fontSize: 11, color: AppColors.danger)),
            ],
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
                  final fn     = _capName(firstNameCtrl.text);
                  final ln     = _capName(lastNameCtrl.text);
                  final suffix = contactCtrl.text.trim();
                  if (fn.isEmpty) return;
                  if (suffix.isNotEmpty) {
                    final ve = validatePHPhone(suffix);
                    if (ve != null) { setS(() => phoneErr = ve); return; }
                  }
                  setS(() => phoneErr = '');
                  final contact = normalizePHPhone(suffix);
                  // Phone duplicate check — advisory only, admin can still proceed.
                  final existing = contact.isNotEmpty
                      ? await _findCustomerByPhone(contact)
                      : null;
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
    final contactCtrl   = TextEditingController(text: phPhoneSuffix(c.contact));
    final addressCtrl   = TextEditingController(text: c.address);
    String type = c.type;
    String phoneErr = '';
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
            PhoneField(controller: contactCtrl, borderRadius: 8),
            if (phoneErr.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(phoneErr, style: TextStyle(fontSize: 11, color: AppColors.danger)),
            ],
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
                  final fn     = _capName(firstNameCtrl.text);
                  final ln     = _capName(lastNameCtrl.text);
                  final suffix = contactCtrl.text.trim();
                  final address = addressCtrl.text.trim();
                  final full    = '$fn $ln'.trim();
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

  // ── Phone migration seeder ────────────────────────────────────────────────

  Future<void> _normalizePhones(BuildContext context) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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
      errorMsg = e.toString().replaceFirst('Exception: ', '');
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
