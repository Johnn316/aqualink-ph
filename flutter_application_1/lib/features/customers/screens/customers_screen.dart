import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/features/customers/models/customer_model.dart';

class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key});
  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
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
        stream: FirestoreService.streamCustomers(),
        builder: (context, snapshot) {
          if (snapshot.hasError) return _streamError();
          final customers = (snapshot.data?.docs ?? [])
              .map((d) => CustomerModel.fromMap(d.id, d.data() as Map<String, dynamic>))
              .toList();
          final total      = customers.length;
          final regular    = customers.where((c) => c.type == 'Regular').length;
          final subscribed = customers.where((c) => c.type == 'Subscribed').length;
          final verified   = customers.where((c) => c.verified).length;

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
                _kpi('TOTAL',      total.toString(),      AppColors.accent,             Icons.people),
                const SizedBox(width: 12),
                _kpi('REGULAR',    regular.toString(),    AppColors.accent2,            Icons.person),
                const SizedBox(width: 12),
                _kpi('SUBSCRIBED', subscribed.toString(), AppColors.warn,               Icons.star),
                const SizedBox(width: 12),
                _kpi('VERIFIED',   verified.toString(),   AppColors.accent2,      Icons.verified_user),
              ]),
              const SizedBox(height: 24),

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
                    padding: const EdgeInsets.all(16),
                    child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                      Text('Customer List', style: AppTextStyles.cardTitle),
                      Text('$total record${total == 1 ? "" : "s"}',
                          style: TextStyle(fontSize: 11, color: AppColors.muted)),
                    ]),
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
                            rows: customers.map((c) => DataRow(cells: [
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
                                Expanded(child: Text(c.fullName,
                                    style: TextStyle(color: AppColors.text,
                                        fontSize: 13, fontWeight: FontWeight.w500),
                                    overflow: TextOverflow.ellipsis, maxLines: 1)),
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

  Widget _kpi(String label, String value, Color color, IconData icon) =>
      Expanded(child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, color: color, size: 18),
          ),
          const SizedBox(width: 12),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(fontSize: 9, color: AppColors.muted,
                letterSpacing: 1, fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(value, style: TextStyle(fontSize: 22, color: color,
                fontWeight: FontWeight.bold, fontFamily: 'monospace')),
          ]),
        ]),
      ));

  Widget _typeChip(String type) {
    final color = type == 'Subscribed' ? AppColors.warn
        : type == 'Regular' ? AppColors.accent2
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
    final nameCtrl    = TextEditingController();
    final contactCtrl = TextEditingController(text: '+63');
    final addressCtrl = TextEditingController();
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
            _field(nameCtrl, 'Full Name', Icons.person),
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
              items: ['Regular', 'Subscribed', 'New'].map((t) => DropdownMenuItem(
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
                  if (nameCtrl.text.isEmpty) return;
                  await FirestoreService.addCustomer({
                    'fullName': nameCtrl.text.trim(),
                    'contact':  contactCtrl.text.trim(),
                    'address':  addressCtrl.text.trim(),
                    'type':     type,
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
    final nameCtrl    = TextEditingController(text: c.fullName);
    final contactCtrl = TextEditingController(text: c.contact);
    final addressCtrl = TextEditingController(text: c.address);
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
            _field(nameCtrl, 'Full Name', Icons.person),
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
              items: ['Regular', 'Subscribed', 'New'].map((t) => DropdownMenuItem(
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
                  final name    = nameCtrl.text.trim();
                  final contact = contactCtrl.text.trim();
                  final address = addressCtrl.text.trim();
                  // Update customers collection (all customer docs)
                  await FirestoreService.customers.doc(c.id).update({
                    'fullName':  name,
                    'contact':   contact,
                    'address':   address,
                    'type':      type,
                    'updatedAt': FieldValue.serverTimestamp(),
                  });
                  // Mirror name + contact to users collection so the
                  // customer portal home screen stays in sync.
                  try {
                    await FirebaseFirestore.instance
                        .collection('users')
                        .doc(c.id)
                        .update({
                      'name':      name,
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
