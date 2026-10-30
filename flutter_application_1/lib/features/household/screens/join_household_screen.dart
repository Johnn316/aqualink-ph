import 'package:flutter_application_1/core/services/session_service.dart';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/core/utils/ph_phone.dart';
import 'package:flutter_application_1/core/utils/password_policy.dart';
import 'package:flutter_application_1/core/utils/delivery_address.dart';
import 'package:flutter_application_1/core/widgets/phone_field.dart';

class JoinHouseholdScreen extends StatefulWidget {
  final String token;
  const JoinHouseholdScreen({super.key, required this.token});
  @override
  State<JoinHouseholdScreen> createState() => _JoinHouseholdScreenState();
}

enum _JoinState { loading, invalid, needsAuth, requesting, waiting, member, error }

class _JoinHouseholdScreenState extends State<JoinHouseholdScreen> {
  _JoinState _state = _JoinState.loading;
  String _householdName = '';
  String _tokenHid      = '';
  String _errorMsg      = '';

  // Auth form
  bool   _isRegister   = true;
  final _nameCtrl      = TextEditingController();
  final _contactCtrl   = TextEditingController();
  final _emailCtrl     = TextEditingController();
  final _passCtrl      = TextEditingController();
  final _addressCtrl   = TextEditingController();
  final _landmarkCtrl  = TextEditingController();
  bool  _authBusy      = false;
  String? _authError;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _init();
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    _nameCtrl.dispose();
    _contactCtrl.dispose();
    _emailCtrl.dispose();
    _passCtrl.dispose();
    _addressCtrl.dispose();
    _landmarkCtrl.dispose();
    super.dispose();
  }

  void _onTheme() => setState(() {});

  Future<void> _init() async {
    if (widget.token.isEmpty) {
      setState(() { _state = _JoinState.invalid; _errorMsg = 'Invalid invite link.'; });
      return;
    }
    try {
      // inviteTokens is publicly readable
      final snap = await FirebaseFirestore.instance
          .collection('inviteTokens')
          .doc(widget.token)
          .get();
      if (!snap.exists) {
        setState(() { _state = _JoinState.invalid; _errorMsg = 'This invite link is invalid.'; });
        return;
      }
      final data    = snap.data()!;
      final revoked = data['revoked'] as bool? ?? false;
      if (revoked) {
        setState(() { _state = _JoinState.invalid; _errorMsg = 'This invite link has been revoked.'; });
        return;
      }
      final expiresAt = (data['expiresAt'] as Timestamp?)?.toDate();
      if (expiresAt != null && expiresAt.isBefore(DateTime.now())) {
        setState(() { _state = _JoinState.invalid; _errorMsg = 'This invite link has expired.'; });
        return;
      }
      _householdName = data['householdName'] as String? ?? 'a household';
      _tokenHid      = data['householdId']   as String? ?? '';

      // If already signed in, go straight to request
      final user = AuthService.currentUser;
      if (user != null) {
        await _sendJoinRequest(user);
      } else {
        setState(() => _state = _JoinState.needsAuth);
      }
    } catch (e) {
      setState(() {
        _state    = _JoinState.error;
        _errorMsg = 'Failed to load invite. Please try again.';
      });
    }
  }

  // Shows "Request Sent!" only after requestJoin succeeded on the server;
  // every failure shows the server's real reason.
  Future<void> _sendJoinRequest(User user, {bool leaveCurrent = false}) async {
    setState(() => _state = _JoinState.requesting);
    try {
      final custSnap = await FirebaseFirestore.instance
          .collection('customers')
          .doc(user.uid)
          .get();
      final name    = custSnap.data()?['fullName']  as String? ?? '';
      final contact = custSnap.data()?['contact']   as String? ?? '';
      // Already in this household (e.g. reopened the link after approval).
      if (_tokenHid.isNotEmpty &&
          custSnap.data()?['householdId'] == _tokenHid) {
        if (mounted) setState(() => _state = _JoinState.member);
        return;
      }

      await FirebaseFunctions.instanceFor(region: 'asia-southeast1')
          .httpsCallable('requestJoin')
          .call(SessionService.stamp({
            'token':   widget.token,
            'name':    name,
            'contact': contact,
            if (leaveCurrent) 'leaveCurrent': true,
          }));

      if (mounted) { setState(() => _state = _JoinState.waiting); }
    } on FirebaseFunctionsException catch (e) {
      // Joiner owns a solo household — confirm leaving it, then retry.
      final details = e.details;
      if (!leaveCurrent &&
          e.code == 'failed-precondition' &&
          details is Map && details['reason'] == 'solo-owner') {
        final current = details['householdName'] as String? ?? '';
        final target  = details['targetName'] as String? ?? _householdName;
        if (!mounted) return;
        final ok = await _confirmLeaveSolo(current, target);
        if (!mounted) return;
        if (ok) {
          await _sendJoinRequest(user, leaveCurrent: true);
        } else {
          setState(() {
            _state    = _JoinState.error;
            _errorMsg = 'Join request cancelled. You are still in "$current".';
          });
        }
        return;
      }
      if (mounted) {
        setState(() {
          _state    = _JoinState.error;
          _errorMsg = friendlyError(e);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _state    = _JoinState.error;
          _errorMsg = friendlyError(e);
        });
      }
    }
  }

  Future<bool> _confirmLeaveSolo(String current, String target) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text('Leave your household?',
            style: TextStyle(color: AppColors.text, fontSize: 15)),
        content: Text(
            "You'll leave your household '$current' to join '$target'. Continue?",
            style: TextStyle(color: AppColors.text2, fontSize: 13)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _submitAuth() async {
    final name    = _nameCtrl.text.trim();
    final rawPhone = _contactCtrl.text.trim();
    final email   = _emailCtrl.text.trim();
    final pass    = _passCtrl.text;
    final address = _addressCtrl.text.trim();
    final landmark = _landmarkCtrl.text.trim();

    if (_isRegister) {
      if (name.isEmpty) { setState(() => _authError = 'Name is required.'); return; }
      final phoneErr = validatePHPhone(rawPhone, required: true);
      if (phoneErr != null) { setState(() => _authError = phoneErr); return; }
      if (email.isEmpty) { setState(() => _authError = 'Email is required.'); return; }
      final passwordError = validateNewPassword(pass);
      if (passwordError != null) { setState(() => _authError = passwordError); return; }
      final addressError = DeliveryAddress.validateAddress(address);
      if (addressError != null) { setState(() => _authError = addressError); return; }
      final landmarkError = DeliveryAddress.validateLandmark(landmark);
      if (landmarkError != null) { setState(() => _authError = landmarkError); return; }
    } else {
      if (email.isEmpty) { setState(() => _authError = 'Email is required.'); return; }
      if (pass.isEmpty)  { setState(() => _authError = 'Password is required.'); return; }
    }

    setState(() { _authBusy = true; _authError = null; });

    try {
      if (_isRegister) {
        final norm      = normalizePHPhone(rawPhone);
        final firstName = name.split(' ').first;
        final lastName  = name.contains(' ')
            ? name.split(' ').skip(1).join(' ')
            : '';
        await AuthService.registerUser(
          firstName:     firstName,
          lastName:      lastName,
          email:         email,
          password:      pass,
          role:          'customer',
          contact:       norm,
          address:       address,
          landmark:      landmark,
          termsAccepted: true,
        );
      } else {
        await AuthService.signIn(email, pass);
      }
      final user = AuthService.currentUser;
      if (user != null && mounted) { await _sendJoinRequest(user); }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        setState(() {
          _authBusy  = false;
          _authError = friendlyError(e);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _authBusy  = false;
          _authError = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: _buildBody(),
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    switch (_state) {
      case _JoinState.loading:
      case _JoinState.requesting:
        return Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 48),
          CircularProgressIndicator(color: AppColors.accent),
          const SizedBox(height: 20),
          Text(_state == _JoinState.loading ? 'Loading invite…' : 'Sending request…',
              style: TextStyle(color: AppColors.text2, fontSize: 14)),
        ]);

      case _JoinState.invalid:
      case _JoinState.error:
        return Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.link_off_rounded, size: 48, color: AppColors.danger),
          const SizedBox(height: 16),
          Text(_errorMsg,
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.text, fontSize: 15,
                  fontWeight: FontWeight.w600)),
          if (_state == _JoinState.invalid) ...[
            const SizedBox(height: 12),
            Text('Contact the household owner for a new invite link.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.muted, fontSize: 13)),
          ],
        ]);

      case _JoinState.waiting:
        return Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 64, height: 64,
            decoration: BoxDecoration(
              color: AppColors.accent.withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.people_rounded, size: 32, color: AppColors.accent),
          ),
          const SizedBox(height: 20),
          Text('Request Sent!',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold,
                  color: AppColors.text)),
          const SizedBox(height: 8),
          Text('Waiting for the owner of "$_householdName" to approve your request.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.text2, fontSize: 14)),
          const SizedBox(height: 24),
          Text('You\'ll see the household on your profile once approved.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.muted, fontSize: 12)),
        ]);

      case _JoinState.member:
        return Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.check_circle_outline, size: 48, color: AppColors.accent2),
          const SizedBox(height: 16),
          Text('You\'re a member of "$_householdName"',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold,
                  color: AppColors.text)),
          const SizedBox(height: 8),
          Text('Open AquaLink to see your household on your profile.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.text2, fontSize: 14)),
        ]);

      case _JoinState.needsAuth:
        return _buildAuthForm();
    }
  }

  Widget _buildAuthForm() {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      // Header
      Row(children: [
        Container(
          width: 44, height: 44,
          decoration: BoxDecoration(
            color: AppColors.accent.withValues(alpha: 0.1),
            shape: BoxShape.circle,
          ),
          child: Icon(Icons.people_rounded, size: 22, color: AppColors.accent),
        ),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Join $_householdName',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold,
                  color: AppColors.text),
              overflow: TextOverflow.ellipsis),
          Text('on AquaLink PH',
              style: TextStyle(fontSize: 12, color: AppColors.muted)),
        ])),
      ]),
      const SizedBox(height: 24),

      // Toggle
      Container(
        decoration: BoxDecoration(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(children: [
          _tab('Create Account', _isRegister, () => setState(() {
            _isRegister = true; _authError = null;
          })),
          _tab('Sign In', !_isRegister, () => setState(() {
            _isRegister = false; _authError = null;
          })),
        ]),
      ),
      const SizedBox(height: 20),

      // Form fields
      if (_isRegister) ...[
        _field(_nameCtrl,    'Full Name',    'e.g. Juan dela Cruz', Icons.person_outline),
        const SizedBox(height: 12),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Contact Number',
              style: AppTextStyles.bodySmall.copyWith(
                  color: AppColors.text2, fontWeight: FontWeight.w500)),
          const SizedBox(height: 4),
          PhoneField(controller: _contactCtrl, borderRadius: 6, required: true),
        ]),
        const SizedBox(height: 12),
        _field(
          _addressCtrl,
          'Complete Delivery Address',
          'House or unit number, street, barangay, and city',
          Icons.home_outlined,
          maxLength: DeliveryAddress.maxAddressLength,
          maxLines: 2,
        ),
        Text(
          'Enter your house or unit number, street, barangay, and city.',
          style: TextStyle(fontSize: 11, color: AppColors.muted),
        ),
        const SizedBox(height: 12),
        _field(
          _landmarkCtrl,
          'Landmark / Directions (optional)',
          'Example: Katabi ng green na gate, tapat ng sari-sari store.',
          Icons.place_outlined,
          maxLength: DeliveryAddress.maxLandmarkLength,
          maxLines: 2,
        ),
        Text(
          'Add a nearby landmark or instructions to help our delivery staff find your house.',
          style: TextStyle(fontSize: 11, color: AppColors.muted),
        ),
        const SizedBox(height: 12),
      ],
      _field(_emailCtrl, 'Email',    'you@example.com', Icons.email_outlined,
          type: TextInputType.emailAddress),
      const SizedBox(height: 12),
      _field(_passCtrl,  'Password', '••••••••',        Icons.lock_outline,
          obscure: true),
      const SizedBox(height: 16),

      if (_authError != null) ...[
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: AppColors.danger.withValues(alpha: 0.08),
            border: Border.all(color: AppColors.danger.withValues(alpha: 0.3)),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(_authError!,
              style: TextStyle(color: AppColors.danger, fontSize: 12)),
        ),
        const SizedBox(height: 12),
      ],

      // Submit
      SizedBox(
        width: double.infinity,
        child: ElevatedButton(
          onPressed: _authBusy ? null : _submitAuth,
          child: _authBusy
              ? SizedBox(width: 18, height: 18,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white))
              : Text(_isRegister ? 'Create Account & Request to Join' : 'Sign In & Request to Join'),
        ),
      ),
    ]);
  }

  Widget _tab(String label, bool active, VoidCallback onTap) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: active ? AppColors.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: active ? Border.all(color: AppColors.border) : null,
          ),
          child: Text(label,
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                  color: active ? AppColors.text : AppColors.muted)),
        ),
      ),
    );
  }

  Widget _field(
    TextEditingController ctrl,
    String label,
    String hint,
    IconData icon, {
    TextInputType type = TextInputType.text,
    bool obscure = false,
    int? maxLength,
    int maxLines = 1,
  }) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: AppTextStyles.bodySmall.copyWith(
          color: AppColors.text2, fontWeight: FontWeight.w500)),
      const SizedBox(height: 4),
      TextField(
        controller:  ctrl,
        keyboardType: type,
        obscureText: obscure,
        maxLength: maxLength,
        maxLines: obscure ? 1 : maxLines,
        style: TextStyle(fontSize: 14, color: AppColors.text),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(color: AppColors.muted, fontSize: 13),
          prefixIcon: Icon(icon, size: 16, color: AppColors.muted),
          counterText: '',
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: BorderSide(color: AppColors.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: BorderSide(color: AppColors.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: BorderSide(color: AppColors.accent, width: 1.5),
          ),
          filled: true,
          fillColor: AppColors.surface,
        ),
      ),
    ]);
  }
}
