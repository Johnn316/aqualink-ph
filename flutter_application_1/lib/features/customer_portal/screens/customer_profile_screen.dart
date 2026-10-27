import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/legal/legal_text.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/core/utils/ph_phone.dart';
import 'package:flutter_application_1/core/widgets/phone_field.dart';

class CustomerProfileScreen extends StatefulWidget {
  const CustomerProfileScreen({super.key});

  static bool _pendingFocusAddress = false;
  static void requestAddressFocus() => _pendingFocusAddress = true;

  @override
  State<CustomerProfileScreen> createState() => _CustomerProfileScreenState();
}

class _CustomerProfileScreenState extends State<CustomerProfileScreen> {
  final _firstNameCtrl = TextEditingController();
  final _lastNameCtrl  = TextEditingController();
  final _contactCtrl   = TextEditingController();
  final _addressCtrl   = TextEditingController();
  final _addressFocus  = FocusNode();

  bool    _loading        = true;
  bool    _saving         = false;
  bool    _verified       = false;
  bool    _emailVerified  = false;
  double  _unpaidBalance  = 0.0;
  int     _unpaidCount    = 0;
  bool    _resending     = false;
  String? _error;
  String? _success;
  String? _resendMsg;
  String  _email         = '';

  DateTime? _lastResendAt;
  Timer?    _resendTimer;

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
      final v  = (data['verified']       as bool?)   ?? false;
      final ub = (data['unpaidBalance']  as num?)?.toDouble() ?? 0.0;
      final uc = (data['unpaidCount']    as num?)?.toInt()    ?? 0;
      if (v != _verified || ub != _unpaidBalance || uc != _unpaidCount) {
        setState(() { _verified = v; _unpaidBalance = ub; _unpaidCount = uc; });
      }
      // Sync name from firstName/lastName if available, else fullName.
      final fn = (data['firstName'] ?? '') as String;
      final ln = (data['lastName']  ?? '') as String;
      final full = (data['fullName'] ?? data['name'] ?? '') as String;
      final incomingFirst = fn.isNotEmpty ? fn : _splitFirst(full);
      final incomingLast  = ln.isNotEmpty ? ln : _splitLast(full);
      final raw             = (data['contact'] ?? '') as String;
      final incomingContact = phPhoneSuffixFormatted(raw);
      final incomingAddress = (data['address'] ?? '') as String;
      if (_firstNameCtrl.text != incomingFirst) _firstNameCtrl.text = incomingFirst;
      if (_lastNameCtrl.text  != incomingLast)  _lastNameCtrl.text  = incomingLast;
      if (_contactCtrl.text   != incomingContact) _contactCtrl.text = incomingContact;
      if (_addressCtrl.text   != incomingAddress) _addressCtrl.text = incomingAddress;
    });
  }

  static String _splitFirst(String full) {
    final idx = full.lastIndexOf(' ');
    return idx >= 0 ? full.substring(0, idx).trim() : full.trim();
  }

  static String _splitLast(String full) {
    final idx = full.lastIndexOf(' ');
    return idx >= 0 ? full.substring(idx + 1).trim() : '';
  }

  static String _cap(String s) {
    return s.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty)
        .map((w) => w[0].toUpperCase() + w.substring(1)).join(' ');
  }

  @override
  void dispose() {
    _sub?.cancel();
    _resendTimer?.cancel();
    themeNotifier.removeListener(_onTheme);
    _firstNameCtrl.dispose();
    _lastNameCtrl.dispose();
    _contactCtrl.dispose();
    _addressCtrl.dispose();
    _addressFocus.dispose();
    super.dispose();
  }

  void _onTheme() => setState(() {});

  Future<void> _loadProfile() async {
    setState(() => _loading = true);
    try {
      final user = AuthService.currentUser;
      if (user == null) return;
      // Refresh so emailVerified reflects any recent click of the link.
      try { await user.reload(); } catch (_) {}
      _email         = AuthService.currentUser?.email ?? user.email ?? '';
      _emailVerified = AuthService.currentUser?.emailVerified ?? user.emailVerified;
      final doc = await FirebaseFirestore.instance
          .collection('customers')
          .doc(user.uid)
          .get();
      if (mounted) {
        final data = doc.exists ? doc.data()! : <String, dynamic>{};
        final fn   = (data['firstName'] ?? '') as String;
        final ln   = (data['lastName']  ?? '') as String;
        final full = (data['fullName'] ?? data['name'] ?? '') as String;
        _firstNameCtrl.text = fn.isNotEmpty ? fn : _splitFirst(full);
        _lastNameCtrl.text  = ln.isNotEmpty ? ln : _splitLast(full);
        final savedContact  = (data['contact'] ?? '') as String;
        _contactCtrl.text   = phPhoneSuffixFormatted(savedContact);
        _addressCtrl.text   = (data['address'] ?? '') as String;
        _verified           = data['verified'] as bool? ?? false;
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    final firstName = _cap(_firstNameCtrl.text);
    final lastName  = _cap(_lastNameCtrl.text);
    final address   = _addressCtrl.text.trim();
    final fullName  = '$firstName $lastName'.trim();

    if (firstName.isEmpty) {
      setState(() => _error = 'First name cannot be empty.');
      return;
    }

    // PhoneField shows "XXX XXX XXXX" (with spaces) — normalize before save.
    final rawContact = _contactCtrl.text.trim();
    if (rawContact.isNotEmpty) {
      final phoneErr = validatePHPhone(rawContact);
      if (phoneErr != null) {
        setState(() => _error = phoneErr);
        return;
      }
    }
    final newNorm = normalizePHPhone(rawContact);

    setState(() { _saving = true; _error = null; _success = null; });

    final db   = FirebaseFirestore.instance;
    final user = AuthService.currentUser;
    if (user == null) {
      setState(() { _saving = false; _error = 'Not logged in.'; });
      return;
    }

    bool contactChanged = false;

    try {
      await db.runTransaction((tx) async {
        // ── Read current state ──────────────────────────────────────────────
        final customerSnap = await tx.get(
            db.collection('customers').doc(user.uid));
        final oldData    = customerSnap.data() ?? {};
        final oldContact = (oldData['contact'] as String?) ?? '';
        final oldNorm    = normalizePHPhone(oldContact);
        // Only mark changed if user actually entered a new number (non-empty).
        contactChanged   = newNorm.isNotEmpty && newNorm != oldNorm;

        debugPrint('[_save] rawContact="$rawContact" len=${rawContact.length} '
                   'newNorm="$newNorm" oldContact="$oldContact" '
                   'len=${oldContact.length} oldNorm="$oldNorm" '
                   'contactChanged=$contactChanged');

        // ── Phone index swap (only when number actually changed) ────────────
        if (contactChanged) {
          // Check the new number isn't already owned by another account.
          final newIndexSnap = await tx.get(
              db.collection('phoneIndex').doc(newNorm));
          final newIndexUid = newIndexSnap.data()?['uid'] as String?;
          debugPrint('[_save:phoneIndex:new] exists=${newIndexSnap.exists} '
                     'uid=$newIndexUid');
          if (newIndexSnap.exists && newIndexUid != user.uid) {
            throw Exception('__phone_taken__');
          }

          // Delete old entry ONLY if it exists AND belongs to this user.
          // For legacy accounts the index may be missing or use a different key
          // format — skip silently rather than blocking the number change.
          if (oldNorm.isNotEmpty) {
            final oldIndexSnap = await tx.get(
                db.collection('phoneIndex').doc(oldNorm));
            final oldIndexUid = oldIndexSnap.data()?['uid'] as String?;
            debugPrint('[_save:phoneIndex:old] key="$oldNorm" '
                       'exists=${oldIndexSnap.exists} uid=$oldIndexUid');
            if (oldIndexSnap.exists && oldIndexUid == user.uid) {
              tx.delete(db.collection('phoneIndex').doc(oldNorm));
            } else {
              debugPrint('[_save:phoneIndex:old] skipped (missing or '
                         'different uid) — legacy account');
            }
          }

          // Write the new phoneIndex entry.
          debugPrint('[_save:phoneIndex:create] key="$newNorm"');
          tx.set(db.collection('phoneIndex').doc(newNorm), {
            'uid':       user.uid,
            'createdAt': FieldValue.serverTimestamp(),
          });
        }

        // ── Customers update — ONLY the fields that are actually changing ───
        // Do NOT send contact when unchanged: avoids triggering the contact-size
        // rule against any legacy format stored in the doc.
        // Do NOT send email: adding it to the diff triggers email-format check.
        final customerFields = <String, dynamic>{
          'fullName':  fullName,
          'firstName': firstName,
          'lastName':  lastName,
          'address':   address,
          'updatedAt': FieldValue.serverTimestamp(),
        };
        if (contactChanged) customerFields['contact'] = newNorm;
        debugPrint('[_save:customers] fields=${customerFields.keys.toList()} '
                   'contact=${customerFields['contact']}');
        tx.update(db.collection('customers').doc(user.uid), customerFields);

        // ── Users update — name always; contact only when it changed ─────────
        final usersFields = <String, dynamic>{
          'name':      fullName,
          'updatedAt': FieldValue.serverTimestamp(),
        };
        if (contactChanged) usersFields['contact'] = newNorm;
        debugPrint('[_save:users] fields=${usersFields.keys.toList()} '
                   'contact=${usersFields['contact']}');
        tx.update(db.collection('users').doc(user.uid), usersFields);
      });

      // ── Propagate new contact to active orders — NON-BLOCKING ─────────────
      // Runs after the profile save so a profile failure doesn't leave orders
      // with a stale number. SMS already reads from the customer doc anyway,
      // so failure here is non-critical and is only logged.
      if (contactChanged) {
        try {
          const notActive = {'Delivered', 'Picked Up', 'Completed', 'Cancelled'};
          final activeSnap = await db
              .collection('orders')
              .where('customerId', isEqualTo: user.uid)
              .where('isHistorical', isEqualTo: false)
              .get();
          if (activeSnap.docs.isNotEmpty) {
            final batch = db.batch();
            for (final doc in activeSnap.docs) {
              final status = (doc.data()['status'] as String?) ?? '';
              if (!notActive.contains(status)) {
                batch.update(doc.reference, {
                  'customerContact': newNorm,
                  'updatedAt':       FieldValue.serverTimestamp(),
                });
              }
            }
            await batch.commit();
          }
        } catch (e) {
          debugPrint('[_save:orders] contact propagation failed (ignored): $e');
        }
      }

      if (mounted) {
        final msg = contactChanged
            ? 'Number updated. SMS updates will go to +63 ${PhPhone.mask(newNorm)}.'
            : 'Profile updated successfully!';
        setState(() => _success = msg);
      }
    } catch (e) {
      if (mounted) {
        if (e.toString().contains('__phone_taken__')) {
          setState(() => _error =
              'This number is already registered to another account.');
        } else {
          setState(() => _error = friendlyError(e));
        }
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _resendVerificationEmail() async {
    final user = AuthService.currentUser;
    if (user == null) return;
    setState(() { _resending = true; _resendMsg = null; });
    try {
      await user.sendEmailVerification();
      _lastResendAt = DateTime.now();
      _resendTimer?.cancel();
      _resendTimer = Timer(const Duration(seconds: 60), () {
        if (mounted) setState(() {});
      });
      if (mounted) {
        setState(() {
          _resending = false;
          _resendMsg = 'Verification email sent! Check your inbox and spam folder.';
        });
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        setState(() {
          _resending = false;
          _resendMsg = e.message ?? 'Failed to send — try again later.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _resending = false;
          _resendMsg = friendlyError(e);
        });
      }
    }
  }

  Widget _emailVerifiedRow() {
    if (_emailVerified) {
      return Row(children: [
        const Icon(Icons.verified_outlined, size: 14, color: Color(0xFF10B981)),
        const SizedBox(width: 6),
        Text('Email verified',
            style: AppTextStyles.bodySmall.copyWith(
                color: const Color(0xFF10B981), fontWeight: FontWeight.w600)),
      ]);
    }

    final canResend = _lastResendAt == null ||
        DateTime.now().difference(_lastResendAt!) >= const Duration(seconds: 60);

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(Icons.warning_amber_outlined, size: 14, color: AppColors.warn),
        const SizedBox(width: 6),
        Text('Email not verified',
            style: AppTextStyles.bodySmall.copyWith(
                color: AppColors.warn, fontWeight: FontWeight.w600)),
      ]),
      const SizedBox(height: 6),
      GestureDetector(
        onTap: (canResend && !_resending) ? _resendVerificationEmail : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: AppColors.warn.withValues(alpha: 0.08),
            border: Border.all(color: AppColors.warn.withValues(alpha: 0.3)),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (_resending)
              SizedBox(width: 12, height: 12,
                  child: CircularProgressIndicator(
                      strokeWidth: 1.5, color: AppColors.warn))
            else
              Icon(Icons.send_outlined, size: 12, color: AppColors.warn),
            const SizedBox(width: 5),
            Text(
              canResend
                  ? 'Resend verification email'
                  : 'Sent — wait 60 s to resend',
              style: AppTextStyles.labelMd.copyWith(
                  color: AppColors.warn,
                  fontWeight: canResend ? FontWeight.w600 : FontWeight.w400),
            ),
          ]),
        ),
      ),
      if (_resendMsg != null) ...[
        const SizedBox(height: 6),
        Text(_resendMsg!,
            style: AppTextStyles.labelMd.copyWith(
                color: _resendMsg!.toLowerCase().contains('sent')
                    ? AppColors.accent2
                    : AppColors.danger)),
      ],
    ]);
  }

  String get _initials {
    final fn = _firstNameCtrl.text.trim();
    final ln = _lastNameCtrl.text.trim();
    if (fn.isEmpty && ln.isEmpty) return 'C';
    if (ln.isNotEmpty) return '${fn.isNotEmpty ? fn[0] : ''}${ln[0]}'.toUpperCase();
    return fn[0].toUpperCase();
  }

  void _showLegalDialog(String title, String content) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 500,
            maxHeight: MediaQuery.of(ctx).size.height * 0.8,
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 16, 0),
              child: Row(children: [
                Expanded(child: Text(title,
                    style: TextStyle(color: AppColors.text,
                        fontSize: 15, fontWeight: FontWeight.bold))),
                IconButton(
                  icon: Icon(Icons.close, color: AppColors.muted, size: 20),
                  onPressed: () => Navigator.pop(ctx),
                ),
              ]),
            ),
            const Divider(height: 16),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: Text(content,
                    style: TextStyle(color: AppColors.text2, fontSize: 12.5,
                        height: 1.6)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.accent,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Close'),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (CustomerProfileScreen._pendingFocusAddress) {
      CustomerProfileScreen._pendingFocusAddress = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _addressFocus.requestFocus();
      });
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

            Text('My Profile', style: AppTextStyles.heading1),
            const SizedBox(height: 4),
            Text('Update your name, contact number, and delivery address.',
                style: AppTextStyles.bodySmall),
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
                  Text(_email, style: AppTextStyles.bodySmall),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppColors.accent.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: AppColors.accent.withValues(alpha: 0.3)),
                    ),
                    child: Text('Customer',
                        style: AppTextStyles.labelMd.copyWith(color: AppColors.accent)),
                  ),
                  if (_verified) ...[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                            color: const Color(0xFF10B981).withValues(alpha: 0.35)),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.verified_user, size: 12, color: Color(0xFF10B981)),
                        const SizedBox(width: 5),
                        const Text('Verified customer',
                            style: TextStyle(fontSize: 12,
                                color: Color(0xFF10B981),
                                fontWeight: FontWeight.w700)),
                      ]),
                    ),
                  ],
                ]),
              ),
              const SizedBox(height: 16),

            // ── Unpaid balance banner ──────────────────────────────────
            if (_unpaidBalance > 0) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                    horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: AppColors.danger.withValues(alpha: 0.08),
                  border: Border.all(
                      color: AppColors.danger.withValues(alpha: 0.3)),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(children: [
                  Icon(Icons.account_balance_wallet_outlined,
                      size: 16, color: AppColors.danger),
                  const SizedBox(width: 10),
                  Expanded(child: Text(
                    'Unpaid balance: ₱${_unpaidBalance.toStringAsFixed(0)} '
                    '($_unpaidCount order${_unpaidCount == 1 ? '' : 's'}). '
                    'Please visit the station to settle.',
                    style: AppTextStyles.bodySmall
                        .copyWith(color: AppColors.danger),
                  )),
                ]),
              ),
              const SizedBox(height: 12),
            ],

              // ── Form card ──────────────────────────────────────────────
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  border: Border.all(color: AppColors.border),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Personal Information',
                      style: AppTextStyles.heading2.copyWith(color: AppColors.text2)),
                  const SizedBox(height: 16),

                  // First + Last name side by side
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: _field(
                      controller: _firstNameCtrl,
                      label: 'First Name',
                      hint: 'e.g. Juan',
                      icon: Icons.person_outline,
                      maxLength: 50,
                      onChanged: (_) => setState(() {}),
                    )),
                    const SizedBox(width: 10),
                    Expanded(child: _field(
                      controller: _lastNameCtrl,
                      label: 'Last Name',
                      hint: 'e.g. dela Cruz',
                      icon: Icons.person_outline,
                      maxLength: 50,
                      onChanged: (_) => setState(() {}),
                    )),
                  ]),
                  const SizedBox(height: 14),
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Contact Number',
                        style: AppTextStyles.bodySmall.copyWith(
                            color: AppColors.text2, fontWeight: FontWeight.w500)),
                    const SizedBox(height: 4),
                    PhoneField(controller: _contactCtrl, borderRadius: 6),
                  ]),
                  const SizedBox(height: 14),
                  _field(
                    controller: _addressCtrl,
                    focusNode: _addressFocus,
                    label: 'Default Delivery Address',
                    hint: 'House No., Street, Barangay, City',
                    icon: Icons.location_on_outlined,
                    maxLines: 2,
                    maxLength: 200,
                  ),
                ]),
              ),
              const SizedBox(height: 12),

              // ── Info note ─────────────────────────────────────────────
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
              if (_error != null || _success != null) const SizedBox(height: 12),

              // ── Save button ───────────────────────────────────────────
              GestureDetector(
                onTap: _saving ? null : _save,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  decoration: BoxDecoration(
                    gradient: _saving ? null : LinearGradient(colors: [
                      AppColors.accent, const Color(0xFF0B8CE0),
                    ]),
                    color: _saving ? AppColors.surface2 : null,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: _saving
                      ? Center(child: SizedBox(width: 18, height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: AppColors.accent)))
                      : Text('Save Changes',
                          textAlign: TextAlign.center,
                          style: AppTextStyles.bodyCustomer.copyWith(
                              fontWeight: FontWeight.bold,
                              color: Colors.white)),
                ),
              ),
              const SizedBox(height: 16),

              // ── Terms & Privacy ───────────────────────────────────────
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  border: Border.all(color: AppColors.border),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Legal',
                      style: AppTextStyles.labelMd.copyWith(color: AppColors.text2)),
                  const SizedBox(height: 10),
                  _legalRow(
                    icon: Icons.description_outlined,
                    label: 'Terms and Conditions',
                    onTap: () => _showLegalDialog('Terms and Conditions', LegalText.terms),
                  ),
                  const SizedBox(height: 8),
                  _legalRow(
                    icon: Icons.privacy_tip_outlined,
                    label: 'Privacy Notice (RA 10173)',
                    onTap: () => _showLegalDialog('Privacy Notice', LegalText.privacy),
                  ),
                ]),
              ),
              const SizedBox(height: 12),

              // ── Danger zone ───────────────────────────────────────────
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  border: Border.all(color: AppColors.danger.withValues(alpha: 0.3)),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Account',
                      style: AppTextStyles.labelMd.copyWith(color: AppColors.text2)),
                  const SizedBox(height: 10),
                  Row(children: [
                    Icon(Icons.email_outlined, size: 14, color: AppColors.muted),
                    const SizedBox(width: 8),
                    Expanded(child: Text(_email,
                        style: AppTextStyles.bodySmall.copyWith(color: AppColors.text))),
                    Text('Email (cannot change)', style: AppTextStyles.labelMd),
                  ]),
                  const SizedBox(height: 8),
                  _emailVerifiedRow(),
                  const SizedBox(height: 10),
                  GestureDetector(
                    onTap: () => _confirmLogout(context),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: AppColors.danger.withValues(alpha: 0.06),
                        border: Border.all(color: AppColors.danger.withValues(alpha: 0.3)),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Icon(Icons.logout, size: 14, color: AppColors.danger),
                        const SizedBox(width: 6),
                        Text('Sign Out',
                            style: AppTextStyles.bodySmall.copyWith(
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

  Widget _legalRow({required IconData icon, required String label, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Row(children: [
        Icon(icon, size: 14, color: AppColors.muted),
        const SizedBox(width: 8),
        Expanded(child: Text(label,
            style: AppTextStyles.bodySmall.copyWith(
                color: AppColors.accent,
                decoration: TextDecoration.underline))),
        Icon(Icons.chevron_right, size: 16, color: AppColors.muted),
      ]),
    );
  }

  void _confirmLogout(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        constraints: const BoxConstraints(maxWidth: 420),
        title: Text('Sign Out?',
            style: TextStyle(color: AppColors.text, fontSize: 16,
                fontWeight: FontWeight.bold)),
        content: Text('You will be returned to the login screen.',
            style: TextStyle(color: AppColors.muted, fontSize: 13)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.danger,
                foregroundColor: Colors.white,
                elevation: 0),
            onPressed: () {
              Navigator.pop(ctx);
              AuthService.signOut();
            },
            child: const Text('Sign Out'),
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
    FocusNode? focusNode,
    TextInputType inputType = TextInputType.text,
    int maxLines = 1,
    int? maxLength,
    ValueChanged<String>? onChanged,
  }) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: AppTextStyles.bodySmall.copyWith(
          color: AppColors.text2, fontWeight: FontWeight.w500)),
      const SizedBox(height: 4),
      TextField(
        controller: controller,
        focusNode: focusNode,
        keyboardType: inputType,
        maxLines: maxLines,
        maxLength: maxLength,
        style: AppTextStyles.bodyCustomer.copyWith(color: AppColors.text),
        onChanged: onChanged,
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
          prefixIcon: Icon(icon, size: 16, color: AppColors.muted),
          counterText: maxLength != null ? '' : null,
          filled: true,
          fillColor: AppColors.surface2,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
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
    child: Text(msg, style: AppTextStyles.bodySmall.copyWith(color: color)),
  );
}
