import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/paging/paged_query.dart';
import 'package:flutter_application_1/core/utils/date_format.dart';
import 'package:flutter_application_1/core/widgets/list_toolbar.dart';
import 'package:flutter_application_1/core/widgets/page_nav.dart';

class AuditEntry {
  AuditEntry(this.id, Map<String, dynamic> d)
      : at = (d['at'] as Timestamp?)?.toDate(),
        actorName = d['actorName'] as String? ?? '—',
        actorRole = d['actorRole'] as String? ?? '',
        action = d['action'] as String? ?? '',
        targetType = d['targetType'] as String? ?? '',
        targetLabel = d['targetLabel'] as String? ?? '',
        summary = d['summary'] as String? ?? '',
        before = d['before'] as String? ?? '',
        after = d['after'] as String? ?? '';
  final String id, actorName, actorRole, action, targetType, targetLabel, summary, before, after;
  final DateTime? at;
}

const auditActions = {
  'archive': 'Archived', 'restore': 'Restored', 'delete': 'Deleted permanently',
  'empty_archive': 'Emptied archive', 'purge': 'Auto-purge', 'purge_dry_run': 'Purge dry run',
  'archive_settings': 'Archive settings', 'price_change': 'Price change',
  'settings_change': 'Settings change', 'role_change': 'Role change',
  'staff_status': 'Staff activated/deactivated', 'refund': 'Refund',
  'payment_edit': 'Payment edit', 'overpayment': 'GCash overpayment',
  'recompute_balances': 'Balance recompute', 'sign_out_everywhere': 'Sign out everywhere',
};

/// Admin-only, read-only view of the append-only audit log.
class AuditLogScreen extends StatefulWidget {
  const AuditLogScreen({super.key});
  @override
  State<AuditLogScreen> createState() => _AuditLogScreenState();
}

class _AuditLogScreenState extends State<AuditLogScreen> {
  final _col = FirebaseFirestore.instance.collection('auditLog');
  String _action = '';
  String _target = '';
  late final PagedQuery<AuditEntry> _pager =
      PagedQuery(query: _query(), map: (d) => AuditEntry(d.id, d.data()!));
  final Set<String> _open = {};

  Query<Map<String, dynamic>> _query() {
    Query<Map<String, dynamic>> q = _col;
    if (_action.isNotEmpty) q = q.where('action', isEqualTo: _action);
    if (_target.isNotEmpty) q = q.where('targetType', isEqualTo: _target);
    return q.orderBy('at', descending: true);
  }

  @override
  void initState() {
    super.initState();
    _pager.first();
  }

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  void _reload() {
    _pager.setQuery(_query());
    setState(() {});
  }

  Widget _row(AuditEntry e) {
    final open = _open.contains(e.id);
    final hasDiff = e.before.isNotEmpty || e.after.isNotEmpty;
    return InkWell(
      onTap: hasDiff ? () => setState(() => open ? _open.remove(e.id) : _open.add(e.id)) : null,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(color: AppColors.surface,
            border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(10)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Text(e.summary, style: AppTextStyles.cardTitle)),
            const SizedBox(width: 8),
            Text(fmtDateTime(e.at), style: AppTextStyles.micro),
          ]),
          const SizedBox(height: 4),
          Text('${auditActions[e.action] ?? e.action} · by ${e.actorName}'
              '${e.actorRole.isNotEmpty ? ' (${e.actorRole})' : ''}'
              '${e.targetLabel.isNotEmpty ? ' · ${e.targetLabel}' : ''}'
              '${hasDiff ? (open ? ' · hide details' : ' · show details') : ''}',
              style: AppTextStyles.bodySmall.copyWith(color: AppColors.muted)),
          if (open) ...[
            const SizedBox(height: 8),
            if (e.before.isNotEmpty)
              Text('Before: ${e.before}', style: AppTextStyles.bodySmall),
            if (e.after.isNotEmpty)
              Text('After: ${e.after}', style: AppTextStyles.bodySmall.copyWith(color: AppColors.text)),
          ],
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.bg,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(20, 20, 20, 12), children: [
          Text('Audit log', style: AppTextStyles.pageTitle),
          const SizedBox(height: 2),
          Text('Who changed what and when. Entries cannot be edited or deleted.',
              style: AppTextStyles.pageSub),
          const SizedBox(height: 12),
          ListToolbar(
            filters: [
              ToolbarFilter(key: 'action', label: 'Action', icon: Icons.bolt_outlined,
                  options: [for (final e in auditActions.entries) ToolbarOption(e.key, e.value)]),
              const ToolbarFilter(key: 'target', label: 'Target', icon: Icons.category_outlined,
                  options: [
                    ToolbarOption('order', 'Orders'), ToolbarOption('customer', 'Customers'),
                    ToolbarOption('staff', 'Staff'), ToolbarOption('config', 'Settings & prices'),
                    ToolbarOption('expense', 'Expenses'), ToolbarOption('gallon', 'Gallons'),
                    ToolbarOption('archive', 'Archive'), ToolbarOption('balances', 'Balances'),
                  ]),
            ],
            values: {'action': _action, 'target': _target},
            onFilter: (k, v) {
              if (k == 'action') {
                _action = v;
              } else {
                _target = v;
              }
              _reload();
            },
            onClearAll: () { _action = ''; _target = ''; _reload(); },
          ),
          const SizedBox(height: 12),
          ListenableBuilder(listenable: _pager, builder: (context, _) {
            if (_pager.loading && _pager.items.isEmpty) return const PageSkeleton();
            if (_pager.items.isEmpty) {
              return Padding(padding: const EdgeInsets.all(32),
                  child: Center(child: Text('No entries.', style: AppTextStyles.bodySmall)));
            }
            return AnimatedOpacity(
              opacity: _pager.loading ? 0.5 : 1,
              duration: const Duration(milliseconds: 150),
              child: Column(children: [
                for (final e in _pager.items)
                  Padding(padding: const EdgeInsets.only(bottom: 8), child: _row(e)),
              ]),
            );
          }),
        ])),
        PageNav(pager: _pager, label: 'entries'),
      ]),
    );
  }
}
