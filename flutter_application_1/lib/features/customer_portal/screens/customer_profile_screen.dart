import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';

class CustomerProfileScreen extends StatefulWidget {
  const CustomerProfileScreen({super.key});
  @override
  State<CustomerProfileScreen> createState() => _CustomerProfileScreenState();
}

class _CustomerProfileScreenState extends State<CustomerProfileScreen> {
  final _nameCtrl    = TextEditingController();
  final _contactCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();

  bool    _loading  = true;
  bool    _saving   = false;
  bool    _verified = false;
  String? _error;
  String? _success;
  String  _email    = '';

  StreamSubscription<DocumentSnapshot>? _sub;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _loadProfile();
    _listenVerified();
  }

  void _listenVerified() {
    final user = AuthService.currentUser;
    if (user == null) return;
    _sub = FirebaseFirestore.instance
        .collection('customers')
        .doc(user.uid)
        .snapshots()
        .listen((snap) {
      if (!mounted) return;
      final data = snap.data() ?? {};
      final v = (data['verified'] as bool?) ?? false;
      if (v != _verified) setState(() => _verified = v);
      // Sync profile fields from any external edit (e.g. staff portal).
      // Skip if the controller is actively focused to avoid overwriting typed text.
      final incomingName    = (data['fullName'] ?? data['name'] ?? '') as String;
      final raw             = (data['contact'] ?? '') as String;
      final incomingContact = raw.isEmpty ? '+63' : raw;
      final incomingAddress = (data['address'] ?? '') as String;
      if (_nameCtrl.text    != incomingName)    _nameCtrl.text    = incomingName;
      if (_contactCtrl.text != incomingContact) _contactCtrl.text = incomingContact;
      if (_addressCtrl.text != incomingAddress) _addressCtrl.text = incomingAddress;
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    themeNotifier.removeListener(_onTheme);
    _nameCtrl.dispose();
    _contactCtrl.dispose();
    _addressCtrl.dispose();
    super.dispose();
  }

  void _onTheme() => setState(() {});

  Future<void> _loadProfile() async {
    setState(() => _loading = true);
    try {
      final user = AuthService.currentUser;
      if (user == null) return;
      _email = user.email ?? '';
      final doc = await FirebaseFirestore.instance
          .collection('customers')
          .doc(user.uid)
          .get();
      if (mounted) {
        final data = doc.exists ? doc.data()! : <String, dynamic>{};
        // customers doc uses 'fullName'; fall back to 'name' from users doc
        _nameCtrl.text    = (data['fullName'] ?? data['name'] ?? '') as String;
        final savedContact = (data['contact'] ?? '') as String;
        _contactCtrl.text = savedContact.isEmpty ? '+63' : savedContact;
        _addressCtrl.text = (data['address']  ?? '') as String;
        _verified         = data['verified']  as bool? ?? false;
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    final name    = _nameCtrl.text.trim();
    final contact = _contactCtrl.text.trim();
    final address = _addressCtrl.text.trim();

    if (name.isEmpty) {
      setState(() => _error = 'Name cannot be empty.');
      return;
    }
    setState(() { _saving = true; _error = null; _success = null; });
    try {
      final user = AuthService.currentUser;
      if (user == null) throw Exception('Not logged in.');

      await FirebaseFirestore.instance
          .collection('customers')
          .doc(user.uid)
          .set({
            'fullName':  name,
            'contact':   contact,
            'address':   address,
            'email':     user.email ?? '',
            'updatedAt': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));

      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .set({
            'name':      name,
            'contact':   contact,
            'updatedAt': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));

      if (mounted) setState(() => _success = 'Profile updated successfully!');
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String get _initials {
    final n = _nameCtrl.text.trim();
    if (n.isEmpty) return 'C';
    final parts = n.split(' ').where((p) => p.isNotEmpty).toList();
    if (parts.length >= 2) {
      return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
    }
    return parts.first[0].toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

            // ── Header ──────────────────────────────────────────────────
            Text('My Profile',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold,
                    color: AppColors.text)),
            const SizedBox(height: 4),
            Text('Update your name, contact number, and delivery address.',
                style: TextStyle(fontSize: 13, color: AppColors.muted)),
            const SizedBox(height: 28),

            if (_loading)
              const Center(child: CircularProgressIndicator())
            else ...[

              // ── Avatar + email ─────────────────────────────────────────
              Center(
                child: Column(children: [
                  Container(
                    width: 76, height: 76,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [AppColors.accent, const Color(0xFF0B8CE0)],
                        begin: Alignment.topLeft, end: Alignment.bottomRight,
                      ),
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: Text(_initials,
                          style: const TextStyle(fontSize: 28,
                              fontWeight: FontWeight.bold,
                              color: Colors.white)),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(_email,
                      style: TextStyle(fontSize: 12, color: AppColors.muted)),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppColors.accent.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                          color: AppColors.accent.withValues(alpha: 0.3)),
                    ),
                    child: Text('Customer',
                        style: TextStyle(fontSize: 11, color: AppColors.accent,
                            fontWeight: FontWeight.w600)),
                  ),
                  if (_verified) ...[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                            color: const Color(0xFF10B981).withValues(alpha: 0.35)),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.verified_user,
                            size: 12, color: Color(0xFF10B981)),
                        const SizedBox(width: 5),
                        const Text('Verified',
                            style: TextStyle(fontSize: 11,
                                color: Color(0xFF10B981),
                                fontWeight: FontWeight.w700)),
                      ]),
                    ),
                  ],
                ]),
              ),
              const SizedBox(height: 16),

              // ── Form card ──────────────────────────────────────────────
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  border: Border.all(color: AppColors.border),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Personal Information',
                      style: TextStyle(fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.text2)),
                  const SizedBox(height: 16),

                  _field(
                    controller: _nameCtrl,
                    label: 'Full Name',
                    hint: 'e.g. Juan dela Cruz',
                    icon: Icons.person_outline,
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 14),
                  _field(
                    controller: _contactCtrl,
                    label: 'Contact Number',
                    hint: 'e.g. 09xx-xxx-xxxx',
                    icon: Icons.phone_outlined,
                    inputType: TextInputType.phone,
                  ),
                  const SizedBox(height: 14),
                  _field(
                    controller: _addressCtrl,
                    label: 'Default Delivery Address',
                    hint: 'House No., Street, Barangay, City',
                    icon: Icons.location_on_outlined,
                    maxLines: 2,
                  ),
                ]),
              ),
              const SizedBox(height: 12),

              // ── Info note ─────────────────────────────────────────────
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(children: [
                  Icon(Icons.info_outline, size: 13, color: AppColors.muted),
                  const SizedBox(width: 8),
                  Expanded(child: Text(
                    'Your delivery address is pre-filled when you place a new order.',
                    style: TextStyle(fontSize: 11, color: AppColors.muted),
                  )),
                ]),
              ),
              const SizedBox(height: 16),

              // ── Messages ──────────────────────────────────────────────
              if (_error   != null) _msgBox(_error!,   AppColors.danger),
              if (_success != null) _msgBox(_success!, AppColors.accent2),
              if (_error != null || _success != null)
                const SizedBox(height: 12),

              // ── Save button ───────────────────────────────────────────
              GestureDetector(
                onTap: _saving ? null : _save,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  decoration: BoxDecoration(
                    gradient: _saving
                        ? null
                        : LinearGradient(colors: [
                            AppColors.accent,
                            const Color(0xFF0B8CE0),
                          ]),
                    color: _saving ? AppColors.surface2 : null,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: _saving
                      ? Center(child: SizedBox(width: 18, height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: AppColors.accent)))
                      : const Text('Save Changes',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: Colors.white)),
                ),
              ),
              const SizedBox(height: 20),

              // ── Danger zone ───────────────────────────────────────────
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  border: Border.all(
                      color: AppColors.danger.withValues(alpha: 0.3)),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Account',
                      style: TextStyle(fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.text2)),
                  const SizedBox(height: 10),
                  Row(children: [
                    Icon(Icons.email_outlined,
                        size: 14, color: AppColors.muted),
                    const SizedBox(width: 8),
                    Expanded(child: Text(_email,
                        style: TextStyle(fontSize: 13,
                            color: AppColors.text))),
                    Text('Email (cannot change)',
                        style: TextStyle(fontSize: 10,
                            color: AppColors.muted)),
                  ]),
                  const SizedBox(height: 10),
                  GestureDetector(
                    onTap: () => _confirmLogout(context),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: AppColors.danger.withValues(alpha: 0.06),
                        border: Border.all(
                            color: AppColors.danger.withValues(alpha: 0.3)),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.logout, size: 14,
                                color: AppColors.danger),
                            const SizedBox(width: 6),
                            Text('Sign Out',
                                style: TextStyle(fontSize: 13,
                                    color: AppColors.danger,
                                    fontWeight: FontWeight.w600)),
                          ]),
                    ),
                  ),
                ]),
              ),
            ],
          ]),
        ),
      ),
    );
  }

  void _confirmLogout(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12)),
        title: Text('Sign Out?',
            style: TextStyle(color: AppColors.text, fontSize: 16,
                fontWeight: FontWeight.bold)),
        content: Text('You will be returned to the login screen.',
            style: TextStyle(color: AppColors.muted, fontSize: 13)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Cancel',
                style: TextStyle(color: AppColors.muted)),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              AuthService.signOut();
            },
            child: Text('Sign Out',
                style: TextStyle(color: AppColors.danger,
                    fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
    TextInputType inputType = TextInputType.text,
    int maxLines = 1,
    ValueChanged<String>? onChanged,
  }) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: TextStyle(fontSize: 11, color: AppColors.text2,
          fontWeight: FontWeight.w500)),
      const SizedBox(height: 4),
      TextField(
        controller: controller,
        keyboardType: inputType,
        maxLines: maxLines,
        style: TextStyle(fontSize: 13, color: AppColors.text),
        onChanged: onChanged,
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
          prefixIcon: Icon(icon, size: 16, color: AppColors.muted),
          filled: true,
          fillColor: AppColors.surface2,
          contentPadding: const EdgeInsets.symmetric(
              horizontal: 12, vertical: 12),
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: BorderSide(color: AppColors.border)),
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: BorderSide(color: AppColors.border)),
          focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: BorderSide(color: AppColors.accent)),
        ),
      ),
    ]);
  }

  Widget _msgBox(String msg, Color color) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.1),
      border: Border.all(color: color.withValues(alpha: 0.4)),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(msg, style: TextStyle(fontSize: 12, color: color)),
  );
}
