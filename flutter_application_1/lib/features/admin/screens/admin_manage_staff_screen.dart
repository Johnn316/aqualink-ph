import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';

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
  bool _formExpanded = false;

  final _firstNameCtrl = TextEditingController();
  final _lastNameCtrl  = TextEditingController();
  final _emailCtrl     = TextEditingController();
  final _contactCtrl   = TextEditingController();
  final _passCtrl      = TextEditingController();

  String  _newRole     = 'staff';
  bool    _obscurePass = true;
  bool    _creating    = false;
  String? _createError;
  final Set<String> _busyUids = {};

  late final Stream<QuerySnapshot<Map<String, dynamic>>> _stream;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _stream = FirebaseFirestore.instance
        .collection('users')
        .where('role', whereIn: ['staff', 'admin'])
        .snapshots();
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    _firstNameCtrl.dispose();
    _lastNameCtrl.dispose();
    _emailCtrl.dispose();
    _contactCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  void _onTheme() => setState(() {});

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

    if (firstName.isEmpty || lastName.isEmpty || email.isEmpty || pass.isEmpty) {
      setState(() => _createError =
          'First name, last name, email, and password are required.');
      return;
    }
    if (pass.length < 6) {
      setState(() =>
          _createError = 'Password must be at least 6 characters.');
      return;
    }

    setState(() { _creating = true; _createError = null; });
    try {
      // 1. Create Auth user on secondary app — admin on primary stays signed in.
      final app           = await _getProvisioningApp();
      final secondaryAuth = FirebaseAuth.instanceFor(app: app);
      final cred          = await secondaryAuth.createUserWithEmailAndPassword(
        email: email, password: pass,
      );
      final newUid = cred.user!.uid;
      await secondaryAuth.signOut();

      // 2. Admin (still on primary) writes the users doc via isAdmin() branch.
      await FirebaseFirestore.instance.collection('users').doc(newUid).set({
        'name':      '$firstName $lastName'.trim(),
        'firstName': firstName,
        'lastName':  lastName,
        'email':     email,
        'contact':   _contactCtrl.text.trim(),
        'role':      _newRole,
        'active':    true,
        'createdAt': FieldValue.serverTimestamp(),
        'createdBy': FirebaseAuth.instance.currentUser!.uid,
      });

      _firstNameCtrl.clear();
      _lastNameCtrl.clear();
      _emailCtrl.clear();
      _contactCtrl.clear();
      _passCtrl.clear();
      setState(() { _newRole = 'staff'; _formExpanded = false; });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Account created for $firstName $lastName.'),
          backgroundColor: AppColors.accent2,
        ));
      }
    } on FirebaseAuthException catch (e) {
      setState(() => _createError = switch (e.code) {
        'email-already-in-use' =>
            'That email is already registered to another account.',
        'invalid-email'  => 'Enter a valid email address.',
        'weak-password'  => 'Password is too weak — use at least 6 characters.',
        _                => 'Auth error (${e.code}): ${e.message}',
      });
    } catch (e) {
      setState(() =>
          _createError = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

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
      await FirebaseFirestore.instance
          .collection('users').doc(uid)
          .update({'role': next});
    } catch (e) {
      _snack('Failed to change role: $e', AppColors.danger);
    } finally {
      if (mounted) setState(() => _busyUids.remove(uid));
    }
  }

  Future<void> _setActive(String uid, String name, bool makeActive) async {
    if (!makeActive &&
        uid == FirebaseAuth.instance.currentUser?.uid) {
      _snack('You cannot deactivate your own account.', AppColors.warn);
      return;
    }
    final ok = await _confirm(
      title:  makeActive ? 'Reactivate Account' : 'Deactivate Account',
      body:   makeActive
          ? 'Reactivate $name? They will be able to sign in again.'
          : 'Deactivate $name? They will be blocked from signing in until '
            'reactivated.',
      action: makeActive ? 'Reactivate' : 'Deactivate',
      color:  makeActive ? AppColors.accent2 : AppColors.danger,
    );
    if (!ok) return;
    if (_busyUids.contains(uid)) return;
    setState(() => _busyUids.add(uid));
    try {
      await FirebaseFirestore.instance
          .collection('users').doc(uid)
          .update({'active': makeActive});
    } catch (e) {
      _snack('Failed to update account: $e', AppColors.danger);
    } finally {
      if (mounted) setState(() => _busyUids.remove(uid));
    }
  }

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
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6)),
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

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final adminUid = FirebaseAuth.instance.currentUser?.uid ?? '';
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(Icons.manage_accounts_outlined,
                    color: AppColors.accent, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Manage Staff', style: AppTextStyles.heading2),
                const SizedBox(height: 2),
                Text('Create and manage admin and staff accounts.',
                    style: AppTextStyles.bodySmall
                        .copyWith(color: AppColors.muted)),
              ])),
              const SizedBox(width: 12),
              ElevatedButton.icon(
                onPressed: () =>
                    setState(() => _formExpanded = !_formExpanded),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _formExpanded
                      ? AppColors.surface2 : AppColors.accent,
                  foregroundColor: _formExpanded
                      ? AppColors.text : AppColors.onAccent,
                  side: _formExpanded
                      ? BorderSide(color: AppColors.border) : BorderSide.none,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 10),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                  elevation: 0,
                ),
                icon: Icon(
                    _formExpanded ? Icons.close : Icons.add, size: 15),
                label: Text(
                  _formExpanded ? 'Cancel' : 'Add Account',
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ]),

            if (_formExpanded) ...[
              const SizedBox(height: 20),
              _buildForm(context),
            ],

            const SizedBox(height: 24),
            Text('ACCOUNTS',
                style: AppTextStyles.tableHead
                    .copyWith(letterSpacing: 1.2)),
            const SizedBox(height: 10),

            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _stream,
              builder: (ctx, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return Center(child: Padding(
                    padding:
                        const EdgeInsets.symmetric(vertical: 40),
                    child: CircularProgressIndicator(
                        color: AppColors.accent),
                  ));
                }
                final docs = List.of(snap.data?.docs ?? []);
                // Admins first, then alphabetical within each role.
                docs.sort((a, b) {
                  final ra = a['role'] as String? ?? '';
                  final rb = b['role'] as String? ?? '';
                  if (ra != rb) return ra == 'admin' ? -1 : 1;
                  return ((a['name'] as String? ?? '')
                      .compareTo(b['name'] as String? ?? ''));
                });
                if (docs.isEmpty) return _emptyCard();

                // Count active admins so we can block demoting/deactivating
                // the last one — the portal must always have at least one.
                final activeAdminCount = docs
                    .where((d) =>
                        (d['role'] as String? ?? '') == 'admin' &&
                        (d['active'] as bool? ?? true))
                    .length;

                return _card(Column(children: [
                  for (int i = 0; i < docs.length; i++)
                    _buildRow(docs[i].id, docs[i].data(), adminUid,
                        activeAdminCount: activeAdminCount,
                        isLast: i == docs.length - 1),
                ]));
              },
            ),
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }

  Widget _buildForm(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 700;
    return _card(Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('New Account', style: AppTextStyles.cardTitle),
        const SizedBox(height: 16),

        if (wide)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child:
                _tf(_firstNameCtrl, 'First Name *', Icons.person_outline)),
            const SizedBox(width: 12),
            Expanded(child:
                _tf(_lastNameCtrl, 'Last Name *', Icons.person_outline)),
          ])
        else ...[
          _tf(_firstNameCtrl, 'First Name *', Icons.person_outline),
          const SizedBox(height: 12),
          _tf(_lastNameCtrl, 'Last Name *', Icons.person_outline),
        ],
        const SizedBox(height: 12),

        if (wide)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: _tf(_emailCtrl, 'Email *',
                Icons.email_outlined,
                type: TextInputType.emailAddress)),
            const SizedBox(width: 12),
            Expanded(child: _tf(_contactCtrl, 'Contact (optional)',
                Icons.phone_outlined, type: TextInputType.phone)),
          ])
        else ...[
          _tf(_emailCtrl, 'Email *', Icons.email_outlined,
              type: TextInputType.emailAddress),
          const SizedBox(height: 12),
          _tf(_contactCtrl, 'Contact (optional)', Icons.phone_outlined,
              type: TextInputType.phone),
        ],
        const SizedBox(height: 12),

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

        Text('Role',
            style: TextStyle(fontSize: 12, color: AppColors.text2,
                fontWeight: FontWeight.w500)),
        const SizedBox(height: 8),
        Row(children: [
          _roleChip('staff', Icons.badge_outlined),
          const SizedBox(width: 10),
          _roleChip('admin', Icons.admin_panel_settings_outlined),
        ]),
        const SizedBox(height: 16),

        if (_createError != null) ...[
          _errorBanner(_createError!),
          const SizedBox(height: 12),
        ],

        SizedBox(
          width: double.infinity, height: 44,
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.accent,
              foregroundColor: AppColors.onAccent,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
              elevation: 0,
            ),
            onPressed: _creating ? null : _createAccount,
            child: _creating
                ? SizedBox(
                    width: 18, height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: AppColors.onAccent))
                : Text('Create ${_cap(_newRole)} Account',
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600)),
          ),
        ),
      ],
    ));
  }

  Widget _buildRow(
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

    // Demoting or deactivating the last active admin would lock the portal.
    final isOnlyActiveAdmin =
        role == 'admin' && active && activeAdminCount <= 1;

    final isBusy = _busyUids.contains(uid);
    final canDemote = !isSelf && !isOnlyActiveAdmin && !isBusy;
    // Deactivating: blocked if self or last active admin.
    // Reactivating (active == false): no restrictions.
    final canToggleActive =
        (active ? (!isSelf && !isOnlyActiveAdmin) : true) && !isBusy;

    final demoteTooltip = isSelf
        ? 'You cannot change your own role.'
        : isOnlyActiveAdmin
            ? 'Cannot demote the last active admin.'
            : null;
    final deactivateTooltip = !active
        ? null
        : isSelf
            ? 'You cannot deactivate your own account.'
            : isOnlyActiveAdmin
                ? 'Cannot deactivate the last active admin.'
                : null;

    final initials = name.trim().split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .take(2)
        .map((w) => w[0].toUpperCase())
        .join();
    final avatarColor =
        role == 'admin' ? AppColors.danger : AppColors.accent2;

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: isLast
          ? null
          : BoxDecoration(
              border: Border(
                  bottom: BorderSide(color: AppColors.border, width: 0.5))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Container(
          width: 36, height: 36,
          decoration: BoxDecoration(
            color: avatarColor.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Center(child: Text(initials,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
                  color: avatarColor))),
        ),
        const SizedBox(width: 12),

        Expanded(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Flexible(child: Text(name,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600,
                    color: AppColors.text),
                overflow: TextOverflow.ellipsis)),
            if (isSelf) ...[
              const SizedBox(width: 6),
              _badge('you', AppColors.accent),
            ],
          ]),
          const SizedBox(height: 1),
          Text(email,
              style: TextStyle(fontSize: 11, color: AppColors.muted),
              overflow: TextOverflow.ellipsis),
          if (ts != null) ...[
            const SizedBox(height: 1),
            Text('Added ${_fmtDate(ts)}',
                style: TextStyle(fontSize: 10, color: AppColors.border)),
          ],
        ])),
        const SizedBox(width: 8),

        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            _badge(_cap(role),
                role == 'admin' ? AppColors.danger : AppColors.accent2),
            const SizedBox(width: 6),
            _badge(active ? 'Active' : 'Inactive',
                active ? AppColors.accent2 : AppColors.muted),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 4, children: [
            _actionBtn(
              label: role == 'admin' ? '→ Staff' : '→ Admin',
              color: AppColors.warn,
              enabled: canDemote,
              tooltip: demoteTooltip,
              onTap: () => _changeRole(uid, role),
            ),
            _actionBtn(
              label: active ? 'Deactivate' : 'Reactivate',
              color: active ? AppColors.danger : AppColors.accent2,
              enabled: canToggleActive,
              tooltip: deactivateTooltip,
              onTap: () => _setActive(uid, name, !active),
            ),
          ]),
        ]),
      ]),
    );
  }

  // ── Helpers ────────────────────────────────────────────────────────────────

  Widget _tf(TextEditingController ctrl, String label, IconData icon,
      {TextInputType type = TextInputType.text}) =>
      TextField(
        controller: ctrl,
        keyboardType: type,
        style: TextStyle(fontSize: 13, color: AppColors.text),
        decoration: _dec(label, icon),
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

  Widget _roleChip(String role, IconData icon) {
    final sel   = _newRole == role;
    final color = role == 'admin' ? AppColors.danger : AppColors.accent2;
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
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600,
                    color: sel ? color : AppColors.muted)),
          ]),
        ),
      ),
    );
  }

  Widget _badge(String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      border: Border.all(color: color.withValues(alpha: 0.4)),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(text,
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600,
            color: color)),
  );

  Widget _actionBtn({
    required String label,
    required Color color,
    required VoidCallback onTap,
    bool    enabled = true,
    String? tooltip,
  }) {
    final btn = GestureDetector(
      onTap: enabled ? onTap : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: enabled
              ? color.withValues(alpha: 0.10) : AppColors.surface2,
          border: Border.all(
              color: enabled
                  ? color.withValues(alpha: 0.35) : AppColors.border),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(label,
            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600,
                color: enabled ? color : AppColors.muted)),
      ),
    );
    if (!enabled && tooltip != null) {
      return Tooltip(message: tooltip, child: btn);
    }
    return btn;
  }

  Widget _card(Widget child) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.surface,
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(10),
    ),
    child: child,
  );

  Widget _emptyCard() => _card(Padding(
    padding: const EdgeInsets.symmetric(vertical: 24),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.group_off_outlined, size: 32, color: AppColors.border),
      const SizedBox(height: 12),
      Text(
        'No admin or staff accounts yet.\nTap "Add Account" to create one.',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 13, color: AppColors.muted),
      ),
    ]),
  ));

  Widget _errorBanner(String msg) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: AppColors.danger.withValues(alpha: 0.10),
      border: Border.all(color: AppColors.danger.withValues(alpha: 0.4)),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(children: [
      Icon(Icons.error_outline, color: AppColors.danger, size: 16),
      const SizedBox(width: 8),
      Expanded(child: Text(msg,
          style: TextStyle(color: AppColors.danger, fontSize: 12))),
    ]),
  );
}
