import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/paging/paged_query.dart';
import 'package:flutter_application_1/core/services/archive_service.dart';
import 'package:flutter_application_1/core/services/audit_service.dart';
import 'package:flutter_application_1/core/utils/date_format.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/core/widgets/list_toolbar.dart';
import 'package:flutter_application_1/core/widgets/page_nav.dart';

class ArchivedItem {
  ArchivedItem(this.id, Map<String, dynamic> d)
      : type = d['type'] as String? ?? '',
        label = d['label'] as String? ?? '',
        reason = d['archiveReason'] as String? ?? '',
        byName = d['archivedByName'] as String? ?? '—',
        byRole = d['archivedByRole'] as String? ?? '',
        at = (d['archivedAt'] as Timestamp?)?.toDate(),
        data = (d['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  final String id, type, label, reason, byName, byRole;
  final DateTime? at;
  final Map<String, dynamic> data;
}

const _typeNames = {
  'order': 'Order', 'logbook': 'Logbook record', 'customer': 'Customer',
  'expense': 'Expense', 'gallon': 'Gallon', 'staff': 'Staff account',
};
const _typeIcons = {
  'order': Icons.receipt_long_outlined, 'logbook': Icons.book_outlined,
  'customer': Icons.person_outline, 'expense': Icons.payments_outlined,
  'gallon': Icons.water_drop_outlined, 'staff': Icons.badge_outlined,
};

/// Admin recycle bin: filter by type, search, see who/when/why, Restore,
/// Delete permanently, Empty archive, and the 30-day auto-purge switch.
class ArchiveScreen extends StatefulWidget {
  const ArchiveScreen({super.key});
  @override
  State<ArchiveScreen> createState() => _ArchiveScreenState();
}

class _ArchiveScreenState extends State<ArchiveScreen> {
  final _col = FirebaseFirestore.instance.collection('archive');
  String _type = '';
  String _search = '';
  late final PagedQuery<ArchivedItem> _pager =
      PagedQuery(query: _query(), map: (d) => ArchivedItem(d.id, d.data()!));
  final Set<String> _busy = {};
  // Created once to prevent listener churn when build() reruns.
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _archiveCfgStream;

  Query<Map<String, dynamic>> _query() {
    Query<Map<String, dynamic>> q = _col;
    if (_type.isNotEmpty) q = q.where('type', isEqualTo: _type);
    final word = _search.toLowerCase().split(RegExp(r'\s+')).firstWhere(
        (w) => w.length >= 2, orElse: () => '');
    if (word.isNotEmpty) q = q.where('searchTokens', arrayContains: word);
    return q.orderBy('archivedAt', descending: true);
  }

  @override
  void initState() {
    super.initState();
    _archiveCfgStream = FirebaseFirestore.instance.doc('config/archive').snapshots();
    _pager.first();
  }

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  void _reload() => _pager.setQuery(_query());

  Future<void> _act(String id, Future<void> Function() f, String done) async {
    final msg = ScaffoldMessenger.of(context);
    setState(() => _busy.add(id));
    try {
      await f();
      msg.showSnackBar(SnackBar(content: Text(done), backgroundColor: AppColors.accent2));
      await _pager.refresh();
    } catch (e) {
      msg.showSnackBar(SnackBar(content: Text(friendlyError(e)), backgroundColor: AppColors.danger));
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420),
              child: Text(body, style: TextStyle(fontSize: 13, color: AppColors.text2))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
              onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
          ],
        ),
      ) ?? false;

  Future<void> _emptyArchive() async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Empty archive?', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Every archived item is deleted for good. This cannot be undone.',
                style: TextStyle(fontSize: 13, color: AppColors.text2)),
            const SizedBox(height: 12),
            Text('Type EMPTY ARCHIVE to confirm.', style: AppTextStyles.labelMd),
            const SizedBox(height: 6),
            TextField(controller: ctrl, autofocus: true, onChanged: (_) => setS(() {})),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: ctrl.text.trim() == 'EMPTY ARCHIVE' ? () => Navigator.pop(ctx, true) : null,
            child: const Text('Delete everything'),
          ),
        ],
      )),
    );
    final typed = ctrl.text.trim();
    ctrl.dispose();
    if (ok != true) return;
    await _act('*', () async {
      final n = await ArchiveService.emptyArchive(typed);
      debugPrint('emptyArchive deleted $n');
    }, 'Archive emptied.');
  }

  Future<void> _previewPurge() async {
    final msg = ScaffoldMessenger.of(context);
    try {
      final r = await ArchiveService.purge(dryRun: true);
      if (!mounted) return;
      final items = (r['items'] as List? ?? const []).cast<Map>();
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: Text('Purge preview (dry run): ${r['count']} item(s)',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          content: SizedBox(
            width: 420,
            child: items.isEmpty
                ? Text('Nothing has been archived for more than 30 days.',
                    style: TextStyle(fontSize: 13, color: AppColors.text2))
                : ListView(shrinkWrap: true, children: [
                    for (final i in items)
                      Padding(padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text('• ${i['label']}', style: TextStyle(fontSize: 13, color: AppColors.text))),
                  ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
        ),
      );
    } catch (e) {
      msg.showSnackBar(SnackBar(content: Text(friendlyError(e)), backgroundColor: AppColors.danger));
    }
  }

  Widget _purgeCard() => StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
    stream: _archiveCfgStream,
    builder: (context, snap) {
      final d = snap.data?.data() ?? const {};
      final auto = d['autoPurge'] == true;
      final last = d['lastPurgeRun'] as Map?;
      final lastAt = (last?['at'] as Timestamp?)?.toDate();
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: AppColors.surface,
            border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(10)),
        child: Wrap(spacing: 16, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Auto-purge after 30 days', style: AppTextStyles.cardTitle),
              const SizedBox(height: 2),
              Text(auto
                  ? 'On: a daily job deletes items archived more than 30 days ago.'
                  : 'Off: the daily job only does a dry run and logs what it would delete.',
                  style: AppTextStyles.bodySmall),
              if (lastAt != null)
                Text('Last run ${fmtDateTime(lastAt)} · ${last?['dryRun'] == true ? 'dry run' : 'deleted'} '
                    '${last?['count'] ?? 0} item(s)', style: AppTextStyles.micro),
            ]),
          ),
          // Wraps under the text on narrow screens.
          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Switch(
              value: auto,
              onChanged: (v) async {
                final ref = FirebaseFirestore.instance.doc('config/archive');
                final batch = FirebaseFirestore.instance.batch();
                batch.set(ref, {'autoPurge': v}, SetOptions(merge: true));
                AuditService.addTo(batch, AuditService.entry(
                    action: 'archive_settings', targetType: 'config', targetId: 'archive',
                    summary: 'Turned auto-purge ${v ? 'on' : 'off'}',
                    before: 'autoPurge: ${!v}', after: 'autoPurge: $v'));
                try {
                  await batch.commit();
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: Text(friendlyError(e)), backgroundColor: AppColors.danger));
                  }
                }
              },
            ),
            OutlinedButton.icon(onPressed: _previewPurge,
                icon: const Icon(Icons.visibility_outlined, size: 16), label: const Text('Preview purge')),
            OutlinedButton.icon(
              onPressed: _busy.contains('*') ? null : _emptyArchive,
              style: OutlinedButton.styleFrom(foregroundColor: AppColors.danger,
                  side: BorderSide(color: AppColors.danger.withValues(alpha: 0.5))),
              icon: const Icon(Icons.delete_sweep_outlined, size: 16),
              label: const Text('Empty archive'),
            ),
          ]),
        ]),
      );
    },
  );

  Widget _row(ArchivedItem a) {
    final busy = _busy.contains(a.id);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(color: AppColors.surface,
          border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(10)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 40, height: 40,
          decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(8)),
          child: Icon(_typeIcons[a.type] ?? Icons.archive_outlined, size: 20, color: AppColors.accent),
        ),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(a.label.isEmpty ? a.id : a.label, style: AppTextStyles.cardTitle),
          const SizedBox(height: 4),
          Text('${_typeNames[a.type] ?? a.type} · archived ${fmtDateTime(a.at)} by ${a.byName}'
              '${a.byRole.isNotEmpty ? ' (${a.byRole})' : ''}'
              '${a.reason.isNotEmpty ? ' · "${a.reason}"' : ''}',
              style: AppTextStyles.bodySmall.copyWith(color: AppColors.muted)),
        ])),
        const SizedBox(width: 8),
        Wrap(spacing: 6, runSpacing: 6, children: [
          SizedBox(height: 44, child: OutlinedButton.icon(
            onPressed: busy ? null : () => _act(a.id, () => ArchiveService.restore(a.id), 'Restored.'),
            icon: const Icon(Icons.restore, size: 16), label: const Text('Restore'))),
          SizedBox(height: 44, child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: AppColors.danger,
                side: BorderSide(color: AppColors.danger.withValues(alpha: 0.5))),
            onPressed: busy ? null : () async {
              if (await _confirm('Delete permanently?',
                  '${a.label}\n\nThis cannot be undone.', 'Delete permanently')) {
                await _act(a.id, () => ArchiveService.deletePermanently(a.id), 'Deleted permanently.');
              }
            },
            icon: const Icon(Icons.delete_forever_outlined, size: 16), label: const Text('Delete'))),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.bg,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(20, 20, 20, 12), children: [
          Text('Archive', style: AppTextStyles.pageTitle),
          const SizedBox(height: 2),
          Text('Archived records are hidden from every screen and total. Restore them or delete them for good.',
              style: AppTextStyles.pageSub),
          const SizedBox(height: 12),
          _purgeCard(),
          const SizedBox(height: 12),
          ListToolbar(
            searchHint: 'Search name, order ID, reason…',
            search: _search,
            onSearch: (v) { _search = v; _reload(); setState(() {}); },
            filters: [ToolbarFilter(key: 'type', label: 'Type', icon: Icons.category_outlined,
                options: [for (final e in _typeNames.entries) ToolbarOption(e.key, e.value)])],
            values: {'type': _type},
            onFilter: (k, v) { _type = v; _reload(); setState(() {}); },
            counts: (k) async => {
              for (final t in _typeNames.keys)
                t: (await _col.where('type', isEqualTo: t).count().get()).count ?? 0,
            },
            onClearAll: () { _type = ''; _search = ''; _reload(); setState(() {}); },
          ),
          const SizedBox(height: 12),
          ListenableBuilder(listenable: _pager, builder: (context, _) {
            if (_pager.loading && _pager.items.isEmpty) return const PageSkeleton();
            if (_pager.items.isEmpty) {
              return Padding(padding: const EdgeInsets.all(32),
                  child: Center(child: Text('The archive is empty.', style: AppTextStyles.bodySmall)));
            }
            return AnimatedOpacity(
              opacity: _pager.loading ? 0.5 : 1,
              duration: const Duration(milliseconds: 150),
              child: Column(children: [
                for (final a in _pager.items)
                  Padding(padding: const EdgeInsets.only(bottom: 8), child: _row(a)),
              ]),
            );
          }),
        ])),
        PageNav(pager: _pager, label: 'archived items'),
      ]),
    );
  }
}
