import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_application_1/core/services/audit_service.dart';
import 'package:flutter_application_1/core/widgets/archive_dialog.dart';
import 'package:flutter_application_1/core/models/staff_role.dart';
import 'package:flutter_application_1/core/services/session_service.dart';
import 'package:flutter_application_1/core/utils/date_format.dart';
import 'package:flutter_application_1/core/paging/paged_query.dart';
import 'package:flutter_application_1/core/widgets/page_nav.dart';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/widgets/phone_field.dart';
import 'package:flutter_application_1/core/utils/ph_phone.dart';
import 'package:flutter_application_1/core/utils/errors.dart';

// Same project, separate Auth instance — admin stays signed in on primary app
// while we create the new user's Auth account here.
const _kProvisioningOptions = FirebaseOptions(
  apiKey:            'AIzaSyAWp-t0KQsTN8uymRm_iiaADnFuOPuTaI0',
  authDomain:        'aqualink-ph.firebaseapp.com',
  projectId:         'aqualink-ph',
  storageBucket:     'aqualink-ph.firebasestorage.app',
  messagingSenderId: '128246091405',
  appId:             '1:128246091405:web:30ce802a12500c807edcc4',
);

class AdminManageStaffScreen extends StatefulWidget {
  const AdminManageStaffScreen({super.key});
  @override
  State<AdminManageStaffScreen> createState() => _AdminManageStaffScreenState();
}

class _AdminManageStaffScreenState extends State<AdminManageStaffScreen> {
  // 10 accounts per page.
  final _staffPager =
      LocalPager<QueryDocumentSnapshot<Map<String, dynamic>>>(pageSize: 10);
  void _onStaffPage() {
    if (mounted) setState(() {});
  }

  final Set<String> _busyUids = {};
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _stream;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _staffPager.addListener(_onStaffPage);
    _stream = FirebaseFirestore.instance
        .collection('users')
        .where('role', whereIn: ['staff', 'admin'])
        .snapshots();
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    _staffPager.removeListener(_onStaffPage);
    _staffPager.dispose();
    super.dispose();
  }

  void _onTheme() => setState(() {});

  // ── Role / active toggles ──────────────────────────────────────────────────

  Future<void> _changeRole(String uid, String currentRole) async {
    if (uid == FirebaseAuth.instance.currentUser?.uid) {
      _snack('You cannot change your own role.', AppColors.warn);
      return;
    }
    if (_busyUids.contains(uid)) return;
    final next = currentRole == 'admin' ? 'staff' : 'admin';
    final ok = await _confirm(
      title:  'Change Role',
      body:   'Change this account from ${_cap(currentRole)} to '
              '${_cap(next)}?\nTheir permissions update immediately.',
      action: 'Change to ${_cap(next)}',
      color:  AppColors.warn,
    );
    if (!ok) return;
    setState(() => _busyUids.add(uid));
    try {
      final batch = FirebaseFirestore.instance.batch();
      batch.update(FirebaseFirestore.instance.collection('users').doc(uid), {'role': next});
      AuditService.addTo(batch, AuditService.entry(
          action: 'role_change', targetType: 'staff', targetId: uid,
          summary: 'Changed role from ${_cap(currentRole)} to ${_cap(next)}',
          before: 'role: $currentRole', after: 'role: $next'));
      await batch.commit();
    } catch (e) {
      _snack('Failed to change role: ${friendlyError(e)}', AppColors.danger);
    } finally {
      if (mounted) setState(() => _busyUids.remove(uid));
    }
  }

  /// Staff role (Cashier / Rider / Refiller / Staff (all)): limits screens
  /// and actions; firestore.rules enforces the key boundaries.
  Future<void> _setStaffRole(String uid, String name, String current) async {
    var picked = current;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text('Staff role · $name',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: RadioGroup<String>(
            groupValue: picked,
            onChanged: (v) => setS(() => picked = v!),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final r in StaffRole.values)
                RadioListTile<String>(
                  value: r,
                  title: Text(r, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  subtitle: Text(StaffRole.describe(r), style: const TextStyle(fontSize: 12)),
                ),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      )),
    );
    if (ok != true || picked == current) return;
    setState(() => _busyUids.add(uid));
    try {
      final batch = FirebaseFirestore.instance.batch();
      batch.update(FirebaseFirestore.instance.collection('users').doc(uid), {'staffRole': picked});
      AuditService.addTo(batch, AuditService.entry(
          action: 'role_change', targetType: 'staff', targetId: uid, targetLabel: name,
          summary: 'Changed $name\'s staff role from $current to $picked',
          before: 'staffRole: $current', after: 'staffRole: $picked'));
      await batch.commit();
      _snack('$name is now $picked. They see the change at their next sign-in.', AppColors.accent2);
    } catch (e) {
      _snack('Failed to change staff role: ${friendlyError(e)}', AppColors.danger);
    } finally {
      if (mounted) setState(() => _busyUids.remove(uid));
    }
  }

  /// "Chrome on Windows · Oct 28, 9:41 AM" (newest login wins — one device).
  Widget _lastActive(Map<String, dynamic> d, Timestamp? added) {
    final device = d['sessionDevice'] as String?;
    final at = (d['lastActiveAt'] as Timestamp?)?.toDate();
    final revoked = (d['activeSessionId'] as String? ?? '').startsWith('revoked-');
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(at == null ? 'Never signed in' : fmtDateTime(at),
          style: TextStyle(fontSize: 13, color: AppColors.text2)),
      Text(revoked ? 'Signed out everywhere' : (device ?? (added != null ? 'Added ${_fmtDate(added)}' : '—')),
          style: TextStyle(fontSize: 12, color: AppColors.muted), overflow: TextOverflow.ellipsis),
    ]);
  }

  Future<void> _signOutEverywhere(String uid, String name) async {
    final ok = await _confirm(
      title: 'Sign out everywhere',
      body: 'Sign $name out on every device now? They can sign in again with their password.',
      action: 'Sign out',
      color: AppColors.warn,
    );
    if (!ok) return;
    setState(() => _busyUids.add(uid));
    try {
      final batch = FirebaseFirestore.instance.batch();
      batch.update(FirebaseFirestore.instance.collection('users').doc(uid),
          SessionService.revokeFields());
      AuditService.addTo(batch, AuditService.entry(
          action: 'sign_out_everywhere', targetType: 'staff', targetId: uid, targetLabel: name,
          summary: 'Signed $name out on every device'));
      await batch.commit();
      _snack('$name was signed out everywhere.', AppColors.accent2);
    } catch (e) {
      _snack('Failed: ${friendlyError(e)}', AppColors.danger);
    } finally {
      if (mounted) setState(() => _busyUids.remove(uid));
    }
  }

  Future<void> _setActive(String uid, String name, bool makeActive) async {
    if (!makeActive && uid == FirebaseAuth.instance.currentUser?.uid) {
      _snack('You cannot deactivate your own account.', AppColors.warn);
      return;
    }
    final ok = await _confirm(
      title:  makeActive ? 'Reactivate Account' : 'Deactivate Account',
      body:   makeActive
          ? 'Reactivate $name? They will be able to sign in again.'
          : 'Deactivate $name? They will be blocked from signing in '
            'until reactivated.',
      action: makeActive ? 'Reactivate' : 'Deactivate',
      color:  makeActive ? AppColors.accent2 : AppColors.danger,
    );
    if (!ok) return;
    if (_busyUids.contains(uid)) return;
    setState(() => _busyUids.add(uid));
    try {
      final batch = FirebaseFirestore.instance.batch();
      batch.update(FirebaseFirestore.instance.collection('users').doc(uid), {'active': makeActive});
      AuditService.addTo(batch, AuditService.entry(
          action: 'staff_status', targetType: 'staff', targetId: uid, targetLabel: name,
          summary: '${makeActive ? 'Reactivated' : 'Deactivated'} $name',
          before: 'active: ${!makeActive}', after: 'active: $makeActive'));
      await batch.commit();
    } catch (e) {
      _snack('Failed to update account: ${friendlyError(e)}', AppColors.danger);
    } finally {
      if (mounted) setState(() => _busyUids.remove(uid));
    }
  }

  // ── Helpers ────────────────────────────────────────────────────────────────

  Future<bool> _confirm({
    required String title,
    required String body,
    required String action,
    required Color  color,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: AppColors.border),
        ),
        constraints: const BoxConstraints(maxWidth: 420),
        title: Text(title,
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600,
                color: AppColors.text)),
        content: Text(body,
            style: TextStyle(fontSize: 13, color: AppColors.text2)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel',
                style: TextStyle(color: AppColors.muted, fontSize: 12)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: color,
              foregroundColor: Colors.white,
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              elevation: 0,
              textStyle: const TextStyle(
                  fontSize: 12, fontWeight: FontWeight.w600),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  void _snack(String msg, Color bg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg), backgroundColor: bg));
  }

  static String _cap(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  static String _fmtDate(Timestamp? ts) {
    if (ts == null) return '—';
    final d = ts.toDate();
    const mo = ['Jan','Feb','Mar','Apr','May','Jun',
                 'Jul','Aug','Sep','Oct','Nov','Dec'];
    return '${mo[d.month - 1]} ${d.day}, ${d.year}';
  }

  // ── Add account dialog ─────────────────────────────────────────────────────

  void _showAddDialog() {
    showDialog(
      context: context,
      builder: (ctx) => _AddAccountDialog(
        onCreated: (name) {
          _snack('Account created for $name.', AppColors.accent2);
        },
      ),
    );
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final adminUid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final isPhone  = MediaQuery.sizeOf(context).width < 600;

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Page header ──────────────────────────────────────────────
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
            decoration: BoxDecoration(
              color: AppColors.surface,
              border: Border(
                  bottom: BorderSide(color: AppColors.border, width: 1)),
            ),
            child: isPhone
                // Phone: title full-width, button on row below
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Manage Staff',
                          style: AppTextStyles.pageTitle),
                      const SizedBox(height: 2),
                      Text('Admin and staff accounts',
                          style: AppTextStyles.pageSub),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        height: 44,
                        child: ElevatedButton.icon(
                          onPressed: _showAddDialog,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.accent,
                            foregroundColor: AppColors.onAccent,
                            shape: const StadiumBorder(),
                            elevation: 0,
                          ),
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('Add Account',
                              style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600)),
                        ),
                      ),
                    ],
                  )
                // Desktop/tablet: title + button in same row
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text('Manage Staff',
                            style: AppTextStyles.pageTitle),
                        const SizedBox(height: 2),
                        Text('Create and manage admin and staff accounts.',
                            style: AppTextStyles.pageSub),
                      ])),
                      ElevatedButton.icon(
                        onPressed: _showAddDialog,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.accent,
                          foregroundColor: AppColors.onAccent,
                          shape: const StadiumBorder(),
                          minimumSize: const Size(0, 40),
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16),
                        ),
                        icon: const Icon(Icons.add, size: 15),
                        label: const Text('Add Account',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600)),
                      ),
                    ],
                  ),
          ),

          // ── Account list ─────────────────────────────────────────────
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _stream,
              builder: (ctx, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return Center(
                    child: CircularProgressIndicator(
                        color: AppColors.accent),
                  );
                }
                if (snap.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.error_outline,
                              size: 40, color: AppColors.danger),
                          const SizedBox(height: 12),
                          Text('Could not load accounts',
                              style: AppTextStyles.body
                                  .copyWith(color: AppColors.text)),
                          const SizedBox(height: 4),
                          Text(friendlyError(snap.error!),
                              style: AppTextStyles.micro
                                  .copyWith(color: AppColors.muted),
                              textAlign: TextAlign.center),
                        ],
                      ),
                    ),
                  );
                }

                final docs = List<QueryDocumentSnapshot<Map<String, dynamic>>>
                    .of(snap.data?.docs ?? []);
                docs.sort((a, b) {
                  final ra = a.data()['role'] as String? ?? '';
                  final rb = b.data()['role'] as String? ?? '';
                  if (ra != rb) return ra == 'admin' ? -1 : 1;
                  return (a.data()['name'] as String? ?? '')
                      .compareTo(b.data()['name'] as String? ?? '');
                });

                if (docs.isEmpty) {
                  return Center(
                    child: Column(
                        mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.group_off_outlined,
                          size: 48, color: AppColors.muted),
                      const SizedBox(height: 12),
                      Text(
                        'No accounts yet.\nTap "Add Account" to create one.',
                        textAlign: TextAlign.center,
                        style: AppTextStyles.body
                            .copyWith(color: AppColors.muted),
                      ),
                    ]),
                  );
                }

                final activeAdminCount = docs
                    .where((d) =>
                        (d.data()['role'] as String? ?? '') == 'admin' &&
                        (d.data()['active'] as bool? ?? true))
                    .length;

                _staffPager.setItems(docs);
                final pageDocs = _staffPager.items;
                return Column(children: [
                  Expanded(child: isPhone
                      ? _phoneCards(pageDocs, adminUid, activeAdminCount)
                      : _desktopTable(pageDocs, adminUid, activeAdminCount)),
                  if (_staffPager.pageCount > 1)
                    PageNav(pager: _staffPager, label: 'accounts'),
                ]);
              },
            ),
          ),
        ],
      ),
    );
  }

  // ── Desktop / tablet table ─────────────────────────────────────────────────

  Widget _desktopTable(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
    String adminUid,
    int activeAdminCount,
  ) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Table header row
            Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.surface2,
                borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(10)),
                border: Border(
                    bottom: BorderSide(color: AppColors.border)),
              ),
              child: Row(children: [
                _colHdr('Name', flex: 24),
                _colHdr('Email', flex: 28),
                _colHdr('Role', flex: 12),
                _colHdr('Status', flex: 12),
                _colHdr('Last active', flex: 16),
                Expanded(flex: 8, child: const SizedBox()), // actions column
              ]),
            ),
            // Data rows
            ...docs.asMap().entries.map((entry) {
              final i   = entry.key;
              final doc = entry.value;
              return _desktopRow(
                doc.id, doc.data(), adminUid,
                activeAdminCount: activeAdminCount,
                isLast: i == docs.length - 1,
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _colHdr(String label, {int flex = 1}) => Expanded(
    flex: flex,
    child: Text(
      label.toUpperCase(),
      style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: AppColors.muted,
          letterSpacing: 0.8),
    ),
  );

  Widget _desktopRow(
    String uid,
    Map<String, dynamic> d,
    String adminUid, {
    required int  activeAdminCount,
    required bool isLast,
  }) {
    final name   = d['name']   as String? ?? '—';
    final email  = d['email']  as String? ?? '—';
    final role   = d['role']   as String? ?? 'staff';
    final active = d['active'] as bool?   ?? true;
    final ts     = d['createdAt'] as Timestamp?;
    final isSelf = uid == adminUid;
    final isOnlyActiveAdmin =
        role == 'admin' && active && activeAdminCount <= 1;
    final isBusy = _busyUids.contains(uid);

    final initials = _initials(name);
    final avatarColor =
        role == 'admin' ? AppColors.accent : AppColors.accent2;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: isLast
          ? null
          : BoxDecoration(
              border: Border(
                  bottom: BorderSide(
                      color: AppColors.border.withValues(alpha: 0.5)))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        // Name (24 %)
        Expanded(
          flex: 24,
          child: Row(children: [
            _avatar(initials, avatarColor),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Row(children: [
                  Flexible(
                    child: Text(name,
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: AppColors.text),
                        overflow: TextOverflow.ellipsis),
                  ),
                  if (isSelf) ...[
                    const SizedBox(width: 5),
                    _badge('You', AppColors.accent),
                  ],
                ]),
              ]),
            ),
          ]),
        ),
        // Email (28 %)
        Expanded(
          flex: 28,
          child: Text(email,
              style: TextStyle(fontSize: 14, color: AppColors.text2),
              overflow: TextOverflow.ellipsis),
        ),
        // Role chip (12 %)
        Expanded(
          flex: 12,
          child: _roleBadge(role, d['staffRole'] as String?),
        ),
        // Status chip (12 %)
        Expanded(
          flex: 12,
          child: _statusBadge(active),
        ),
        // Last active device / time (16 %)
        Expanded(
          flex: 16,
          child: _lastActive(d, ts),
        ),
        // Actions ⋮ (8 %)
        Expanded(
          flex: 8,
          child: Center(
            child: isBusy
                ? SizedBox(
                    width: 18, height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: AppColors.accent))
                : _actionsMenu(
                    uid: uid, name: name, role: role,
                    staffRole: d['staffRole'] as String?,
                    active: active, isSelf: isSelf,
                    isOnlyActiveAdmin: isOnlyActiveAdmin),
          ),
        ),
      ]),
    );
  }

  // ── Phone card list ────────────────────────────────────────────────────────

  Widget _phoneCards(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
    String adminUid,
    int activeAdminCount,
  ) {
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: docs.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (ctx, i) {
        final doc = docs[i];
        final d   = doc.data();
        final name   = d['name']   as String? ?? '—';
        final email  = d['email']  as String? ?? '—';
        final role   = d['role']   as String? ?? 'staff';
        final active = d['active'] as bool?   ?? true;
        final ts     = d['createdAt'] as Timestamp?;
        final isSelf = doc.id == adminUid;
        final isOnlyActiveAdmin =
            role == 'admin' && active && activeAdminCount <= 1;
        final isBusy = _busyUids.contains(doc.id);

        final initials    = _initials(name);
        final avatarColor = role == 'admin'
            ? AppColors.accent : AppColors.accent2;

        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _avatar(initials, avatarColor),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Flexible(
                        child: Text(name,
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppColors.text),
                            overflow: TextOverflow.ellipsis),
                      ),
                      if (isSelf) ...[
                        const SizedBox(width: 5),
                        _badge('You', AppColors.accent),
                      ],
                    ]),
                    const SizedBox(height: 2),
                    Text(email,
                        style: TextStyle(
                            fontSize: 11, color: AppColors.muted),
                        overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 4),
                    _lastActive(d, ts),
                    const SizedBox(height: 8),
                    Row(children: [
                      _roleBadge(role, d['staffRole'] as String?),
                      const SizedBox(width: 6),
                      _statusBadge(active),
                    ]),
                  ],
                ),
              ),
              isBusy
                  ? Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: SizedBox(
                        width: 18, height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: AppColors.accent)),
                    )
                  : _actionsMenu(
                      uid: doc.id, name: name, role: role,
                      staffRole: d['staffRole'] as String?,
                      active: active, isSelf: isSelf,
                      isOnlyActiveAdmin: isOnlyActiveAdmin),
            ],
          ),
        );
      },
    );
  }

  // ── Shared ⋮ menu ──────────────────────────────────────────────────────────

  Widget _actionsMenu({
    required String uid,
    required String name,
    required String role,
    String? staffRole,
    required bool   active,
    required bool   isSelf,
    required bool   isOnlyActiveAdmin,
  }) {
    final canChangeRole   = !isSelf && !isOnlyActiveAdmin;
    final canToggleActive =
        active ? (!isSelf && !isOnlyActiveAdmin) : true;

    return PopupMenuButton<String>(
      icon: Icon(Icons.more_vert, size: 18, color: AppColors.muted),
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: AppColors.border),
      ),
      onSelected: (val) {
        if (val == 'role')   _changeRole(uid, role);
        if (val == 'staffRole') _setStaffRole(uid, name, StaffRole.of(staffRole));
        if (val == 'toggle') _setActive(uid, name, !active);
        if (val == 'signout') _signOutEverywhere(uid, name);
        if (val == 'archive') {
          showArchiveDialog(context, type: 'staff', id: uid, noun: 'staff account',
              label: name);
        }
      },
      itemBuilder: (_) => [
        if (role == 'staff')
          PopupMenuItem<String>(
            value: 'staffRole',
            child: Row(children: [
              Icon(Icons.assignment_ind_outlined, size: 14, color: AppColors.accent),
              const SizedBox(width: 8),
              Text('Set staff role', style: TextStyle(fontSize: 12, color: AppColors.accent)),
            ]),
          ),
        PopupMenuItem<String>(
          value: canChangeRole ? 'role' : null,
          enabled: canChangeRole,
          child: Row(children: [
            Icon(Icons.swap_horiz, size: 14,
                color: canChangeRole ? AppColors.warn : AppColors.muted),
            const SizedBox(width: 8),
            Text(
              role == 'admin' ? 'Change to Staff' : 'Change to Admin',
              style: TextStyle(
                  fontSize: 12,
                  color: canChangeRole ? AppColors.warn : AppColors.muted),
            ),
          ]),
        ),
        PopupMenuItem<String>(
          value: canToggleActive ? 'toggle' : null,
          enabled: canToggleActive,
          child: Row(children: [
            Icon(
              active
                  ? Icons.block_outlined
                  : Icons.check_circle_outline,
              size: 14,
              color: canToggleActive
                  ? (active ? AppColors.danger : AppColors.accent2)
                  : AppColors.muted,
            ),
            const SizedBox(width: 8),
            Text(
              active ? 'Deactivate' : 'Reactivate',
              style: TextStyle(
                  fontSize: 12,
                  color: canToggleActive
                      ? (active ? AppColors.danger : AppColors.accent2)
                      : AppColors.muted),
            ),
          ]),
        ),
        PopupMenuItem<String>(
          value: 'signout',
          child: Row(children: [
            Icon(Icons.logout, size: 14, color: AppColors.warn),
            const SizedBox(width: 8),
            Text('Sign out everywhere', style: TextStyle(fontSize: 12, color: AppColors.warn)),
          ]),
        ),
        PopupMenuItem<String>(
          value: canChangeRole ? 'archive' : null,
          enabled: canChangeRole,
          child: Row(children: [
            Icon(Icons.archive_outlined, size: 14,
                color: canChangeRole ? AppColors.danger : AppColors.muted),
            const SizedBox(width: 8),
            Text('Archive account', style: TextStyle(fontSize: 12,
                color: canChangeRole ? AppColors.danger : AppColors.muted)),
          ]),
        ),
      ],
    );
  }

  // ── Chip / badge helpers ───────────────────────────────────────────────────

  Widget _roleBadge(String role, [String? staffRole]) {
    // Admin = accent (blue/teal); Staff = text2 (neutral slate) — distinct from green status chip
    final color = role == 'admin' ? AppColors.accent : AppColors.text2;
    final label = role == 'staff' ? StaffRole.of(staffRole) : _cap(role);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          border: Border.all(color: color.withValues(alpha: 0.4)),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(label,
            style: TextStyle(
                fontSize: 11, fontWeight: FontWeight.w600, color: color)),
      ),
    ]);
  }

  Widget _statusBadge(bool active) {
    final color = active ? AppColors.accent2 : AppColors.muted;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          border: Border.all(color: color.withValues(alpha: 0.4)),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(active ? 'Active' : 'Deactivated',
            style: TextStyle(
                fontSize: 11, fontWeight: FontWeight.w600, color: color)),
      ),
    ]);
  }

  Widget _badge(String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(text,
        style: TextStyle(
            fontSize: 9, fontWeight: FontWeight.w600, color: color)),
  );

  Widget _avatar(String initials, Color color) => Container(
    width: 36, height: 36,
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Center(
      child: Text(initials,
          style: TextStyle(
              fontSize: 12, fontWeight: FontWeight.w700, color: color)),
    ),
  );

  static String _initials(String name) => name
      .trim()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .take(2)
      .map((w) => w[0].toUpperCase())
      .join();
}

// ============================================================================
// Add Account dialog — self-contained StatefulWidget
// ============================================================================

class _AddAccountDialog extends StatefulWidget {
  final void Function(String name) onCreated;
  const _AddAccountDialog({required this.onCreated});
  @override
  State<_AddAccountDialog> createState() => _AddAccountDialogState();
}

class _AddAccountDialogState extends State<_AddAccountDialog> {
  final _firstNameCtrl = TextEditingController();
  final _lastNameCtrl  = TextEditingController();
  final _emailCtrl     = TextEditingController();
  final _contactCtrl   = TextEditingController();
  final _passCtrl      = TextEditingController();

  String  _newRole     = 'staff';
  bool    _obscurePass = true;
  bool    _creating    = false;
  String? _createError;

  @override
  void dispose() {
    _firstNameCtrl.dispose();
    _lastNameCtrl.dispose();
    _emailCtrl.dispose();
    _contactCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  static String _cap(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  Future<FirebaseApp> _getProvisioningApp() async {
    try {
      return Firebase.app('provisioning');
    } catch (_) {
      return Firebase.initializeApp(
          name: 'provisioning', options: _kProvisioningOptions);
    }
  }

  Future<void> _createAccount() async {
    final firstName = _firstNameCtrl.text.trim();
    final lastName  = _lastNameCtrl.text.trim();
    final email     = _emailCtrl.text.trim();
    final pass      = _passCtrl.text;
    final rawContact = _contactCtrl.text.trim();

    if (firstName.isEmpty || lastName.isEmpty ||
        email.isEmpty || pass.isEmpty) {
      setState(() => _createError =
          'First name, last name, email, and password are required.');
      return;
    }
    if (pass.length < 8) {
      setState(() =>
          _createError = 'Password must be at least 8 characters.');
      return;
    }
    final phoneError = validatePHPhone(rawContact);
    if (phoneError != null) {
      setState(() => _createError = phoneError);
      return;
    }

    setState(() { _creating = true; _createError = null; });
    try {
      final app           = await _getProvisioningApp();
      final secondaryAuth = FirebaseAuth.instanceFor(app: app);
      final cred          = await secondaryAuth.createUserWithEmailAndPassword(
          email: email, password: pass);
      final newUid = cred.user!.uid;
      await secondaryAuth.signOut();

      await FirebaseFirestore.instance.collection('users').doc(newUid).set({
        'name':      '$firstName $lastName'.trim(),
        'firstName': firstName,
        'lastName':  lastName,
        'email':     email,
        'contact':   normalizePHPhone(rawContact),
        'role':      _newRole,
        'active':    true,
        'createdAt': FieldValue.serverTimestamp(),
        'createdBy': FirebaseAuth.instance.currentUser!.uid,
      });

      if (mounted) {
        Navigator.pop(context);
        widget.onCreated('$firstName $lastName'.trim());
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        setState(() {
          _creating    = false;
          _createError = switch (e.code) {
            'email-already-in-use' =>
                'That email is already registered to another account.',
            'invalid-email'  => 'Enter a valid email address.',
            'weak-password'  =>
                'Password is too weak — use at least 8 characters.',
            _                => friendlyError(e),
          };
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _creating    = false;
          _createError = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 700;

    return AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: AppColors.border),
      ),
      constraints: const BoxConstraints(maxWidth: 520),
      titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
      contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      actionsPadding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
      title: Row(children: [
        Icon(Icons.person_add_outlined,
            size: 18, color: AppColors.accent),
        const SizedBox(width: 10),
        Text('New Account',
            style: TextStyle(
                fontSize: 15, fontWeight: FontWeight.w700,
                color: AppColors.text)),
      ]),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Name row
            wide
                ? Row(children: [
                    Expanded(child: _tf(_firstNameCtrl,
                        'First Name *', Icons.person_outline, maxLength: 50)),
                    const SizedBox(width: 12),
                    Expanded(child: _tf(_lastNameCtrl,
                        'Last Name *', Icons.person_outline, maxLength: 50)),
                  ])
                : Column(children: [
                    _tf(_firstNameCtrl, 'First Name *', Icons.person_outline, maxLength: 50),
                    const SizedBox(height: 12),
                    _tf(_lastNameCtrl, 'Last Name *', Icons.person_outline, maxLength: 50),
                  ]),
            const SizedBox(height: 12),

            // Email / Contact row
            wide
                ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: _tf(_emailCtrl,
                        'Email *', Icons.email_outlined,
                        type: TextInputType.emailAddress)),
                    const SizedBox(width: 12),
                    Expanded(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Contact (optional)',
                            style: TextStyle(color: AppColors.text2, fontSize: 12)),
                        const SizedBox(height: 6),
                        PhoneField(controller: _contactCtrl, borderRadius: 8),
                      ],
                    )),
                  ])
                : Column(children: [
                    _tf(_emailCtrl, 'Email *', Icons.email_outlined,
                        type: TextInputType.emailAddress),
                    const SizedBox(height: 12),
                    Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Contact (optional)',
                          style: TextStyle(color: AppColors.text2, fontSize: 12)),
                      const SizedBox(height: 6),
                      PhoneField(controller: _contactCtrl, borderRadius: 8),
                    ]),
                  ]),
            const SizedBox(height: 12),

            // Password
            TextField(
              controller: _passCtrl,
              obscureText: _obscurePass,
              style: TextStyle(fontSize: 13, color: AppColors.text),
              decoration: _dec('Temporary Password *', Icons.lock_outline)
                  .copyWith(
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscurePass
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    color: AppColors.muted, size: 18),
                  onPressed: () =>
                      setState(() => _obscurePass = !_obscurePass),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Role selector
            Text('Role',
                style: TextStyle(
                    fontSize: 12, color: AppColors.text2,
                    fontWeight: FontWeight.w500)),
            const SizedBox(height: 8),
            Row(children: [
              _roleChip('staff', Icons.badge_outlined),
              const SizedBox(width: 10),
              _roleChip('admin', Icons.admin_panel_settings_outlined),
            ]),

            // Error banner
            if (_createError != null) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: AppColors.danger.withValues(alpha: 0.10),
                  border: Border.all(
                      color: AppColors.danger.withValues(alpha: 0.4)),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(children: [
                  Icon(Icons.error_outline,
                      color: AppColors.danger, size: 16),
                  const SizedBox(width: 8),
                  Expanded(child: Text(_createError!,
                      style: TextStyle(
                          color: AppColors.danger, fontSize: 12))),
                ]),
              ),
            ],

            const SizedBox(height: 4),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _creating ? null : () => Navigator.pop(context),
          style: TextButton.styleFrom(shape: const StadiumBorder()),
          child: Text('Cancel',
              style: TextStyle(color: AppColors.muted, fontSize: 12)),
        ),
        ElevatedButton(
          onPressed: _creating ? null : _createAccount,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.accent,
            foregroundColor: AppColors.onAccent,
            shape: const StadiumBorder(),
            minimumSize: const Size(0, 40),
            elevation: 0,
          ),
          child: _creating
              ? SizedBox(
                  width: 16, height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: AppColors.onAccent))
              : Text('Create ${_cap(_newRole)} Account',
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w600)),
        ),
      ],
    );
  }

  Widget _roleChip(String role, IconData icon) {
    final sel   = _newRole == role;
    final color = role == 'admin' ? AppColors.accent : AppColors.accent2;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _newRole = role),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: sel
                ? color.withValues(alpha: 0.14) : AppColors.surface2,
            border: Border.all(
                color: sel ? color : AppColors.border, width: 1.5),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 18, color: sel ? color : AppColors.muted),
            const SizedBox(height: 4),
            Text(_cap(role),
                style: TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600,
                    color: sel ? color : AppColors.muted)),
          ]),
        ),
      ),
    );
  }

  Widget _tf(TextEditingController ctrl, String label, IconData icon,
      {TextInputType type = TextInputType.text, int? maxLength}) =>
      TextField(
        controller: ctrl,
        keyboardType: type,
        maxLength: maxLength,
        style: TextStyle(fontSize: 13, color: AppColors.text),
        decoration: _dec(label, icon)
            .copyWith(counterText: maxLength != null ? '' : null),
      );

  InputDecoration _dec(String label, IconData icon) => InputDecoration(
    labelText: label,
    labelStyle: TextStyle(color: AppColors.text2, fontSize: 12),
    filled: true,
    fillColor: AppColors.surface2,
    isDense: true,
    contentPadding:
        const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    prefixIcon: Icon(icon, color: AppColors.muted, size: 18),
    border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: AppColors.border)),
    enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: AppColors.border)),
    focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: AppColors.accent, width: 1.5)),
  );
}
