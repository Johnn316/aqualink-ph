import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/features/inventory/models/inventory_model.dart';

class InventoryScreen extends StatefulWidget {
  final String role;
  final VoidCallback? onEditPrices;
  const InventoryScreen({super.key, this.role = 'staff', this.onEditPrices});
  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  late final Stream<QuerySnapshot> _inventoryStream;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _inventoryStream = FirestoreService.streamInventory();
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
      Text('Could not load inventory.',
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
        stream: _inventoryStream,
        builder: (context, snapshot) {
          if (snapshot.hasError) return _streamError();
          final items = (snapshot.data?.docs ?? [])
              .map((d) => InventoryModel.fromMap(d.id, d.data() as Map<String, dynamic>))
              .toList();

          final totalGallons = items.where((i) => i.category == 'Gallon').fold(0, (s, i) => s + i.total);
          final availGallons = items.where((i) => i.category == 'Gallon').fold(0, (s, i) => s + i.available);
          final totalDamaged = items.fold(0, (s, i) => s + i.damaged);
          final outInUse     = items.where((i) => i.category == 'Gallon').fold(0, (s, i) => s + i.outInUse);
          final lowItems     = items.where((i) => i.isLowOrOut).toList();

          return SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

              // ── Header ───────────────────────────────────────────────────
              Builder(builder: (context) {
                final isPhone = MediaQuery.sizeOf(context).width < 600;
                final actionButtons = Wrap(spacing: 8, runSpacing: 8, children: [
                  if (widget.role == 'admin' && widget.onEditPrices != null)
                    GestureDetector(
                      onTap: widget.onEditPrices,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                        decoration: BoxDecoration(
                            color: AppColors.accent2.withValues(alpha: 0.12),
                            border: Border.all(color: AppColors.accent2.withValues(alpha: 0.4)),
                            borderRadius: BorderRadius.circular(6)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.sell_outlined, size: 13, color: AppColors.accent2),
                          const SizedBox(width: 5),
                          Text('Edit Prices', style: TextStyle(
                              fontSize: 12, color: AppColors.accent2,
                              fontWeight: FontWeight.w600)),
                        ]),
                      ),
                    ),
                  GestureDetector(
                    onTap: () => _seedDefaults(context),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                      decoration: BoxDecoration(
                          color: AppColors.surface2,
                          border: Border.all(color: AppColors.border),
                          borderRadius: BorderRadius.circular(6)),
                      child: Text('Load Defaults',
                          style: TextStyle(fontSize: 12, color: AppColors.text2)),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => _showAddDialog(context),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                      decoration: BoxDecoration(
                          color: AppColors.accent, borderRadius: BorderRadius.circular(6)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.add, size: 14, color: Colors.white),
                        const SizedBox(width: 6),
                        Text('Add Item', style: TextStyle(
                            fontSize: 12, color: Colors.white, fontWeight: FontWeight.w600)),
                      ]),
                    ),
                  ),
                ]);
                if (isPhone) {
                  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Inventory Management', style: AppTextStyles.pageTitle),
                    Text('Monitor gallon stock, supplies, and container status',
                        style: TextStyle(fontSize: 12, color: AppColors.muted)),
                    const SizedBox(height: 10),
                    actionButtons,
                  ]);
                }
                return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Inventory Management', style: AppTextStyles.pageTitle),
                    Text('Monitor gallon stock, supplies, and container status',
                        style: TextStyle(fontSize: 12, color: AppColors.muted)),
                  ])),
                  const SizedBox(width: 8),
                  actionButtons,
                ]);
              }),
              const SizedBox(height: 16),

              // ── Loading ───────────────────────────────────────────────────
              if (snapshot.connectionState == ConnectionState.waiting)
                Center(child: Padding(
                  padding: const EdgeInsets.all(40),
                  child: CircularProgressIndicator(color: AppColors.accent),
                ))
              else
                LayoutBuilder(builder: (_, c) {
                  final isWide = c.maxWidth >= 800;

                  // ── Left panel: KPIs + alerts + summary ─────────────────
                  final leftPanel = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _kpi('Total Gallons', '$totalGallons', AppColors.text,    Icons.water_drop_outlined),
                      const SizedBox(height: 10),
                      _kpi('Available',    '$availGallons', AppColors.accent2,  Icons.check_circle_outline),
                      const SizedBox(height: 10),
                      _kpi('Out / In Use', '$outInUse',     AppColors.accent,   Icons.local_shipping_outlined),
                      const SizedBox(height: 10),
                      _kpi('Damaged',      '$totalDamaged', AppColors.danger,   Icons.warning_amber_outlined),
                      if (lowItems.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.warn.withValues(alpha: 0.08),
                            border: Border.all(color: AppColors.warn.withValues(alpha: 0.4)),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Icon(Icons.warning_amber, color: AppColors.warn, size: 14),
                              const SizedBox(width: 6),
                              Text('Low Stock Alert',
                                  style: TextStyle(fontSize: 11, color: AppColors.warn,
                                      fontWeight: FontWeight.w600)),
                            ]),
                            const SizedBox(height: 6),
                            ...lowItems.map((i) => Padding(
                              padding: const EdgeInsets.only(bottom: 3),
                              child: Row(children: [
                                const SizedBox(width: 20),
                                Container(width: 5, height: 5,
                                    decoration: BoxDecoration(
                                        color: AppColors.warn, shape: BoxShape.circle)),
                                const SizedBox(width: 6),
                                Text('${i.name} (${i.available} left)',
                                    style: TextStyle(fontSize: 11, color: AppColors.warn)),
                              ]),
                            )),
                          ]),
                        ),
                      ],
                      const SizedBox(height: 12),
                      // Category breakdown
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          border: Border.all(color: AppColors.border),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('BY CATEGORY', style: TextStyle(fontSize: 10,
                              color: AppColors.muted, fontWeight: FontWeight.w600,
                              letterSpacing: 0.5)),
                          const SizedBox(height: 8),
                          _catRow('Gallon',   items.where((i) => i.category == 'Gallon').length,   AppColors.accent),
                          _catRow('Supply',   items.where((i) => i.category == 'Supply').length,   AppColors.accent2),
                          _catRow('Material', items.where((i) => i.category == 'Material').length, AppColors.muted),
                        ]),
                      ),
                    ],
                  );

                  // ── Right panel: table ──────────────────────────────────
                  final rightPanel = items.isEmpty
                      ? Container(
                          padding: const EdgeInsets.all(48),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            border: Border.all(color: AppColors.border),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Center(child: Column(children: [
                            Icon(Icons.inventory_2_outlined, size: 48, color: AppColors.muted),
                            const SizedBox(height: 12),
                            Text('No inventory items yet',
                                style: TextStyle(fontSize: 14, color: AppColors.muted)),
                            const SizedBox(height: 4),
                            Text('Click "Add Item" or "Load Defaults" to get started',
                                style: TextStyle(fontSize: 12, color: AppColors.border)),
                          ])),
                        )
                      : Container(
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            border: Border.all(color: AppColors.border),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Padding(
                              padding: const EdgeInsets.all(14),
                              child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                                Text('Inventory List', style: AppTextStyles.cardTitle),
                                Text('${items.length} item${items.length == 1 ? '' : 's'}',
                                    style: TextStyle(fontSize: 11, color: AppColors.muted)),
                              ]),
                            ),
                            Divider(color: AppColors.border, height: 1),
                            LayoutBuilder(builder: (_, c) {
                              if (c.maxWidth < 640) {
                                // Phone: card list
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: items.map((item) => _inventoryPhoneCard(context, item)).toList(),
                                );
                              }
                              return SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: ConstrainedBox(
                                constraints: BoxConstraints(minWidth: c.maxWidth),
                                child: DataTable(
                                headingRowColor: WidgetStateProperty.all(AppColors.surface2),
                                dataRowColor: WidgetStateProperty.all(AppColors.surface),
                                columnSpacing: 24,
                                columns: [
                                  DataColumn(label: Text('Item',        style: _colStyle())),
                                  DataColumn(label: Text('Category',    style: _colStyle())),
                                  DataColumn(label: Text('Available',   style: _colStyle())),
                                  DataColumn(label: Text('Out/In Use',  style: _colStyle())),
                                  DataColumn(label: Text('Damaged',     style: _colStyle())),
                                  DataColumn(label: Text('Total',       style: _colStyle())),
                                  DataColumn(label: Text('Reorder Lvl', style: _colStyle())),
                                  DataColumn(label: Text('Status',      style: _colStyle())),
                                  DataColumn(label: Text('Actions',     style: _colStyle())),
                                ],
                                rows: items.map((item) => DataRow(cells: [
                                  DataCell(Row(children: [
                                    Container(
                                      width: 8, height: 8,
                                      decoration: BoxDecoration(
                                        color: item.status == 'OK' ? AppColors.accent2
                                            : item.status == 'Low' ? AppColors.warn
                                            : AppColors.danger,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(item.name, style: TextStyle(fontSize: 12, color: AppColors.text,
                                        fontWeight: FontWeight.w500)),
                                  ])),
                                  DataCell(_categoryChip(item.category)),
                                  DataCell(Text('${item.available} ${item.unit}',
                                      style: TextStyle(fontSize: 12,
                                          color: item.isLowOrOut ? AppColors.danger : AppColors.accent2,
                                          fontWeight: FontWeight.w600))),
                                  DataCell(Text('${item.outInUse} ${item.unit}',
                                      style: TextStyle(fontSize: 12, color: AppColors.text2))),
                                  DataCell(Text('${item.damaged} ${item.unit}',
                                      style: TextStyle(fontSize: 12,
                                          color: item.damaged > 0 ? AppColors.danger : AppColors.muted))),
                                  DataCell(Text('${item.total} ${item.unit}',
                                      style: TextStyle(fontSize: 12, color: AppColors.text))),
                                  DataCell(Text('${item.reorderLevel} ${item.unit}',
                                      style: TextStyle(fontSize: 12, color: AppColors.muted))),
                                  DataCell(_statusBadge(item.status)),
                                  DataCell(_actionRow(context, item)),
                                ])).toList(),
                                ),
                              ),
                            );}),
                          ]),
                        );

                  if (isWide) {
                    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      SizedBox(width: 220, child: leftPanel),
                      const SizedBox(width: 16),
                      Expanded(child: rightPanel),
                    ]);
                  }

                  // Narrow: stack vertically
                  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: _kpi('Total Gallons', '$totalGallons', AppColors.text, Icons.water_drop_outlined)),
                      const SizedBox(width: 10),
                      Expanded(child: _kpi('Available', '$availGallons', AppColors.accent2, Icons.check_circle_outline)),
                    ]),
                    const SizedBox(height: 10),
                    Row(children: [
                      Expanded(child: _kpi('Out / In Use', '$outInUse', AppColors.accent, Icons.local_shipping_outlined)),
                      const SizedBox(width: 10),
                      Expanded(child: _kpi('Damaged', '$totalDamaged', AppColors.danger, Icons.warning_amber_outlined)),
                    ]),
                    if (lowItems.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.warn.withValues(alpha: 0.08),
                          border: Border.all(color: AppColors.warn.withValues(alpha: 0.4)),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(children: [
                          Icon(Icons.warning_amber, color: AppColors.warn, size: 16),
                          const SizedBox(width: 8),
                          Expanded(child: Text(
                            'Low stock: ${lowItems.map((i) => i.name).join(', ')}',
                            style: TextStyle(fontSize: 12, color: AppColors.warn),
                          )),
                        ]),
                      ),
                    ],
                    const SizedBox(height: 12),
                    rightPanel,
                  ]);
                }),
            ]),
          );
        },
      ),
    );
  }

  // ── Widgets ───────────────────────────────────────────────────────────────

  TextStyle _colStyle() => TextStyle(
      fontSize: 10, color: AppColors.muted, fontWeight: FontWeight.w600, letterSpacing: 0.5);

  Widget _catRow(String label, int count, Color color) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(children: [
      Container(width: 8, height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
      const SizedBox(width: 8),
      Expanded(child: Text(label,
          style: TextStyle(fontSize: 11, color: AppColors.text2))),
      Text('$count', style: TextStyle(fontSize: 11, color: color,
          fontWeight: FontWeight.w600, fontFeatures: const [FontFeature('tnum')])),
    ]),
  );

  Widget _kpi(String label, String value, Color color, IconData icon) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: AppColors.surface,
        border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(10)),
    child: Row(children: [
      Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
        child: Icon(icon, size: 18, color: color),
      ),
      const SizedBox(width: 10),
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label.toUpperCase(),
            style: TextStyle(fontSize: 9, color: AppColors.muted, letterSpacing: 0.5)),
        Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700,
            color: color, fontFeatures: const [FontFeature('tnum')])),
      ]),
    ]),
  );

  Widget _categoryChip(String category) {
    final color = category == 'Gallon' ? AppColors.accent
        : category == 'Supply' ? AppColors.accent2
        : AppColors.muted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(category, style: TextStyle(fontSize: 10, color: color, fontWeight: FontWeight.w600)),
    );
  }

  Widget _statusBadge(String status) {
    final color = status == 'OK' ? AppColors.accent2
        : status == 'Low' ? AppColors.warn
        : AppColors.danger;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        border: Border.all(color: color.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(status, style: TextStyle(fontSize: 10, color: color, fontWeight: FontWeight.w600)),
    );
  }

  Widget _inventoryPhoneCard(BuildContext context, InventoryModel item) {
    final statusColor = item.status == 'OK'
        ? AppColors.accent2
        : item.status == 'Low'
            ? AppColors.warn
            : AppColors.danger;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: statusColor.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 8, height: 8,
            decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(item.name,
              style: TextStyle(fontSize: 13, color: AppColors.text,
                  fontWeight: FontWeight.w600),
              overflow: TextOverflow.ellipsis)),
          const SizedBox(width: 8),
          _categoryChip(item.category),
          const SizedBox(width: 6),
          _statusBadge(item.status),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 16, runSpacing: 4, children: [
          _statPill('Available', '${item.available} ${item.unit}',
              item.isLowOrOut ? AppColors.danger : AppColors.accent2),
          _statPill('Out/In Use', '${item.outInUse} ${item.unit}', AppColors.text2),
          _statPill('Damaged', '${item.damaged} ${item.unit}',
              item.damaged > 0 ? AppColors.danger : AppColors.muted),
          _statPill('Total', '${item.total} ${item.unit}', AppColors.text),
          _statPill('Reorder', '${item.reorderLevel} ${item.unit}', AppColors.muted),
        ]),
        const SizedBox(height: 8),
        _actionRow(context, item),
      ]),
    );
  }

  Widget _statPill(String label, String value, Color valueColor) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label.toUpperCase(),
          style: TextStyle(fontSize: 9, color: AppColors.muted,
              fontWeight: FontWeight.w600, letterSpacing: 0.4)),
      Text(value, style: TextStyle(fontSize: 12, color: valueColor,
          fontWeight: FontWeight.w600)),
    ],
  );

  Widget _actionRow(BuildContext context, InventoryModel item) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _iconAction(Icons.add_box_outlined, AppColors.accent2, 'Restock',
          () => _showRestockDialog(context, item)),
      const SizedBox(width: 4),
      _iconAction(Icons.report_outlined, AppColors.warn, 'Report Damaged',
          () => _showDamagedDialog(context, item)),
      const SizedBox(width: 4),
      _iconAction(Icons.edit_outlined, AppColors.muted, 'Edit',
          () => _showEditDialog(context, item)),
      const SizedBox(width: 4),
      _iconAction(Icons.delete_outline, AppColors.danger, 'Delete',
          () => _confirmDelete(context, item)),
    ],
  );

  Widget _iconAction(IconData icon, Color color, String tooltip, VoidCallback onTap) =>
      Tooltip(
        message: tooltip,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              border: Border.all(color: color.withValues(alpha: 0.3)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Icon(icon, size: 14, color: color),
          ),
        ),
      );

  // ── Actions ───────────────────────────────────────────────────────────────

  Future<void> _seedDefaults(BuildContext context) async {
    final existing = await FirestoreService.inventory.get();
    final existingNames = existing.docs
        .map((d) => (d.data() as Map<String, dynamic>)['name'] as String? ?? '')
        .toSet();
    int added = 0;
    for (final item in kDefaultInventoryItems) {
      if (!existingNames.contains(item['name'] as String)) {
        await FirestoreService.addInventoryItem(Map<String, dynamic>.from(item));
        added++;
      }
    }
    if (context.mounted) {
      final msg = added == 0
          ? 'All defaults already present — nothing added.'
          : '$added item${added == 1 ? '' : 's'} loaded.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(msg),
        backgroundColor: AppColors.accent2,
      ));
    }
  }

  void _showAddDialog(BuildContext context) =>
      showDialog(context: context, builder: (_) => const _ItemDialog());

  void _showEditDialog(BuildContext context, InventoryModel item) =>
      showDialog(context: context, builder: (_) => _ItemDialog(item: item));

  void _showRestockDialog(BuildContext context, InventoryModel item) {
    int amount = 0;
    double unitCost = 0;
    final ctrl = TextEditingController();
    final costCtrl = TextEditingController();
    final isAdmin = widget.role == 'admin';
    showDialog(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.add_box_outlined, color: AppColors.accent2, size: 36),
            const SizedBox(height: 8),
            Text('Restock: ${item.name}', style: TextStyle(color: AppColors.text,
                fontSize: 15, fontWeight: FontWeight.bold), textAlign: TextAlign.center),
            const SizedBox(height: 4),
            Text('Current: ${item.available} ${item.unit} available',
                style: TextStyle(color: AppColors.muted, fontSize: 12)),
            const SizedBox(height: 16),
            _numField(ctrl, 'Add quantity (${item.unit})', (v) => amount = int.tryParse(v) ?? 0),
            if (isAdmin) ...[
              const SizedBox(height: 12),
              _numField(costCtrl, 'Unit cost per ${item.unit} (₱) — optional',
                  (v) => unitCost = double.tryParse(v) ?? 0,
                  decimal: true),
              const SizedBox(height: 4),
              Text('If filled, the total cost is auto-logged as a Supplies expense.',
                  style: TextStyle(fontSize: 10, color: AppColors.muted)),
            ],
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
                    backgroundColor: AppColors.accent2, foregroundColor: Colors.white),
                onPressed: () async {
                  if (amount <= 0 || amount > 500 ||
                      unitCost < 0 || unitCost > 100000) {
                    return;
                  }
                  await FirestoreService.restockItem(item.id!, amount);
                  if (!context.mounted) return;
                  Navigator.pop(context);
                  if (isAdmin && unitCost > 0) {
                    try {
                      await FirestoreService.addExpense({
                        'category':    'Supplies',
                        'description': 'Restock: ${item.name} ×$amount ${item.unit}',
                        'amount':      amount * unitCost,
                        'date':        Timestamp.fromDate(DateTime.now()),
                        'createdBy':   FirebaseAuth.instance.currentUser?.uid ?? '',
                      });
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          content: Text('Added $amount ${item.unit} to ${item.name} · Expense logged'),
                          backgroundColor: AppColors.accent2,
                        ));
                      }
                    } catch (_) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          backgroundColor: AppColors.danger,
                          duration: const Duration(seconds: 10),
                          content: Row(children: [
                            const Icon(Icons.warning_amber_rounded,
                                color: Colors.white, size: 18),
                            const SizedBox(width: 8),
                            const Expanded(child: Text(
                              'Restocked OK, but expense log FAILED — add it manually in Expenses.',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            )),
                          ]),
                          action: SnackBarAction(
                            label: 'Dismiss',
                            textColor: Colors.white,
                            onPressed: () {},
                          ),
                        ));
                      }
                    }
                  } else if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text('Added $amount ${item.unit} to ${item.name}'),
                      backgroundColor: AppColors.accent2,
                    ));
                  }
                },
                child: const Text('Restock'),
              )),
            ]),
          ])),
        ),
      ),
    );
  }

  void _showDamagedDialog(BuildContext context, InventoryModel item) {
    int amount = 0;
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.report_outlined, color: AppColors.warn, size: 36),
            const SizedBox(height: 8),
            Text('Report Damaged: ${item.name}', style: TextStyle(color: AppColors.text,
                fontSize: 15, fontWeight: FontWeight.bold), textAlign: TextAlign.center),
            const SizedBox(height: 4),
            Text('Available: ${item.available} ${item.unit}',
                style: TextStyle(color: AppColors.muted, fontSize: 12)),
            const SizedBox(height: 16),
            _numField(ctrl, 'Damaged quantity (${item.unit})', (v) => amount = int.tryParse(v) ?? 0),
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
                    backgroundColor: AppColors.warn, foregroundColor: Colors.white),
                onPressed: () async {
                  if (amount <= 0 || amount > 500 || amount > item.available) {
                    return;
                  }
                  await FirestoreService.reportDamaged(item.id!, amount);
                  if (context.mounted) {
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text('Reported $amount damaged from ${item.name}'),
                      backgroundColor: AppColors.warn,
                    ));
                  }
                },
                child: const Text('Report'),
              )),
            ]),
          ])),
        ),
      ),
    );
  }

  void _confirmDelete(BuildContext context, InventoryModel item) {
    showDialog(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.warning_amber, color: AppColors.danger, size: 40),
            const SizedBox(height: 12),
            Text('Delete Item?', style: TextStyle(
                color: AppColors.text, fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text('Permanently remove "${item.name}" from inventory.',
                style: TextStyle(color: AppColors.muted, fontSize: 13),
                textAlign: TextAlign.center),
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
                    backgroundColor: AppColors.danger,
                    foregroundColor: Colors.white,
                    elevation: 0),
                onPressed: () async {
                  await FirestoreService.deleteInventoryItem(item.id!);
                  if (context.mounted) Navigator.pop(context);
                },
                child: const Text('Delete'),
              )),
            ]),
          ]),
        )),
      ),
    );
  }

  static Widget _numField(
    TextEditingController ctrl,
    String label,
    Function(String) onChanged, {
    bool decimal = false,
  }) =>
      TextField(
        controller: ctrl,
        keyboardType: TextInputType.numberWithOptions(decimal: decimal),
        inputFormatters: decimal
            ? [FilteringTextInputFormatter.allow(
                RegExp(r'^\d{0,6}(?:\.\d{0,2})?$'))]
            : [FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(3)],
        style: TextStyle(color: AppColors.text, fontSize: 14),
        onChanged: onChanged,
        decoration: InputDecoration(
          labelText: label,
          labelStyle: TextStyle(color: AppColors.muted, fontSize: 12),
          filled: true, fillColor: AppColors.surface2,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6),
              borderSide: BorderSide(color: AppColors.border)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6),
              borderSide: BorderSide(color: AppColors.border)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6),
              borderSide: BorderSide(color: AppColors.accent)),
        ),
      );
}

// ── Add / Edit Item Dialog ────────────────────────────────────────────────────

class _ItemDialog extends StatefulWidget {
  final InventoryModel? item;
  const _ItemDialog({this.item});
  @override
  State<_ItemDialog> createState() => _ItemDialogState();
}

class _ItemDialogState extends State<_ItemDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _totalCtrl;
  late final TextEditingController _availCtrl;
  late final TextEditingController _outCtrl;
  late final TextEditingController _damagedCtrl;
  late final TextEditingController _reorderCtrl;
  late String _category;
  late String _unit;
  bool _saving = false;
  String? _dialogError;

  bool get _isEdit => widget.item != null;

  @override
  void initState() {
    super.initState();
    final i = widget.item;
    _nameCtrl    = TextEditingController(text: i?.name    ?? '');
    _totalCtrl   = TextEditingController(text: i != null ? '${i.total}'        : '');
    _availCtrl   = TextEditingController(text: i != null ? '${i.available}'    : '');
    _outCtrl     = TextEditingController(text: i != null ? '${i.outInUse}'     : '0');
    _damagedCtrl = TextEditingController(text: i != null ? '${i.damaged}'      : '0');
    _reorderCtrl = TextEditingController(text: i != null ? '${i.reorderLevel}' : '');
    _category    = i?.category ?? 'Gallon';
    _unit        = i?.unit     ?? 'pcs';
  }

  @override
  void dispose() {
    _nameCtrl.dispose(); _totalCtrl.dispose(); _availCtrl.dispose();
    _outCtrl.dispose();  _damagedCtrl.dispose(); _reorderCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_nameCtrl.text.trim().isEmpty) {
      setState(() => _dialogError = 'Item name is required.');
      return;
    }
    final total    = int.tryParse(_totalCtrl.text)   ?? 0;
    final avail    = int.tryParse(_availCtrl.text)   ?? 0;
    final outInUse = int.tryParse(_outCtrl.text)     ?? 0;
    final damaged  = int.tryParse(_damagedCtrl.text) ?? 0;
    final reorder  = int.tryParse(_reorderCtrl.text) ?? 0;

    for (final q in [total, avail, outInUse, damaged, reorder]) {
      if (q < 0 || q > 500) {
        setState(() => _dialogError = 'Maximum is 500 pcs.');
        return;
      }
    }
    if (avail + outInUse + damaged > total) {
      setState(() => _dialogError =
          'Available + In Use + Damaged cannot exceed Total ($total pcs).');
      return;
    }

    setState(() { _saving = true; _dialogError = null; });
    final data = {
      'name':         _nameCtrl.text.trim(),
      'category':     _category,
      'unit':         _unit,
      'total':        total,
      'available':    avail,
      'outInUse':     outInUse,
      'damaged':      damaged,
      'reorderLevel': reorder,
    };
    if (_isEdit) {
      await FirestoreService.updateInventoryItem(widget.item!.id!, data);
    } else {
      await FirestoreService.addInventoryItem(data);
    }
    if (mounted) Navigator.pop(context);
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Text(_isEdit ? 'Edit Item' : 'Add Inventory Item',
                    style: TextStyle(color: AppColors.text, fontSize: 16, fontWeight: FontWeight.bold)),
                IconButton(onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.close, color: AppColors.muted, size: 18),
                    padding: EdgeInsets.zero, constraints: const BoxConstraints()),
              ]),
              const SizedBox(height: 16),

              _textField(_nameCtrl, 'Item Name', Icons.inventory_2_outlined),
              const SizedBox(height: 10),

              Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _label('Category'),
                  const SizedBox(height: 4),
                  DropdownButtonFormField<String>(
                    initialValue: _category,
                    dropdownColor: AppColors.surface2,
                    style: TextStyle(color: AppColors.text, fontSize: 13),
                    decoration: _dropDeco(),
                    items: ['Gallon', 'Supply', 'Material'].map((c) => DropdownMenuItem(
                        value: c, child: Text(c, style: TextStyle(color: AppColors.text)))).toList(),
                    onChanged: (v) => setState(() => _category = v!),
                  ),
                ])),
                const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _label('Unit'),
                  const SizedBox(height: 4),
                  DropdownButtonFormField<String>(
                    initialValue: _unit,
                    dropdownColor: AppColors.surface2,
                    style: TextStyle(color: AppColors.text, fontSize: 13),
                    decoration: _dropDeco(),
                    items: ['pcs', 'L', 'rolls', 'kg', 'boxes'].map((u) => DropdownMenuItem(
                        value: u, child: Text(u, style: TextStyle(color: AppColors.text)))).toList(),
                    onChanged: (v) => setState(() => _unit = v!),
                  ),
                ])),
              ]),
              const SizedBox(height: 10),

              Row(children: [
                Expanded(child: _textField(_totalCtrl,   'Total',      Icons.numbers, isNumber: true)),
                const SizedBox(width: 10),
                Expanded(child: _textField(_availCtrl,   'Available',  Icons.check_circle_outline, isNumber: true)),
              ]),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(child: _textField(_outCtrl,     'Out/In Use', Icons.local_shipping_outlined, isNumber: true)),
                const SizedBox(width: 10),
                Expanded(child: _textField(_damagedCtrl, 'Damaged',    Icons.warning_amber_outlined, isNumber: true)),
              ]),
              const SizedBox(height: 10),
              _textField(_reorderCtrl, 'Reorder Level (triggers Low alert)',
                  Icons.notifications_outlined, isNumber: true),
              const SizedBox(height: 12),
              if (_dialogError != null)
                Text(_dialogError!,
                    style: TextStyle(fontSize: 12, color: AppColors.danger)),
              const SizedBox(height: 8),

              Row(children: [
                Expanded(child: OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  style: OutlinedButton.styleFrom(foregroundColor: AppColors.muted,
                      side: BorderSide(color: AppColors.border)),
                  child: const Text('Cancel'),
                )),
                const SizedBox(width: 12),
                Expanded(child: ElevatedButton(
                  onPressed: _saving ? null : _save,
                  style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent, foregroundColor: Colors.white),
                  child: _saving
                      ? SizedBox(width: 16, height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : Text(_isEdit ? 'Save Changes' : 'Add Item'),
                )),
              ]),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _label(String text) => Text(text,
      style: TextStyle(fontSize: 11, color: AppColors.text2, fontWeight: FontWeight.w500));

  Widget _textField(TextEditingController ctrl, String label, IconData icon,
      {bool isNumber = false}) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _label(label),
        const SizedBox(height: 4),
        TextField(
          controller: ctrl,
          keyboardType: isNumber ? TextInputType.number : TextInputType.text,
          inputFormatters: isNumber
              ? [FilteringTextInputFormatter.digitsOnly,
                 LengthLimitingTextInputFormatter(3)]
              : [LengthLimitingTextInputFormatter(50)],
          onChanged: (_) => setState(() => _dialogError = null),
          style: TextStyle(fontSize: 13, color: AppColors.text),
          decoration: InputDecoration(
            prefixIcon: Icon(icon, size: 15, color: AppColors.muted),
            filled: true, fillColor: AppColors.surface2,
            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(6),
                borderSide: BorderSide(color: AppColors.border)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6),
                borderSide: BorderSide(color: AppColors.border)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6),
                borderSide: BorderSide(color: AppColors.accent)),
          ),
        ),
      ]);

  InputDecoration _dropDeco() => InputDecoration(
    filled: true, fillColor: AppColors.surface2,
    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: AppColors.border)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: AppColors.border)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: AppColors.accent)),
  );
}
