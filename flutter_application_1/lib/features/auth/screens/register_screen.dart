import 'package:flutter/material.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/legal/legal_text.dart';
import '../../../core/services/auth_service.dart';

/// Private account registration portal — accessible at /register.
/// Requires the team access code before any account can be created.
///
/// Access code: AQUALINK2026
class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  static const _accessCode = 'AQUALINK2026';

  // Step 1 — access code gate
  bool _accessGranted = false;
  final _codeCtrl = TextEditingController();
  String? _codeError;

  // Step 2 — account form
  final _formKey         = GlobalKey<FormState>();
  final _firstNameCtrl   = TextEditingController();
  final _lastNameCtrl    = TextEditingController();
  final _emailCtrl       = TextEditingController();
  final _passwordCtrl    = TextEditingController();
  final _confirmCtrl     = TextEditingController();
  final _contactCtrl     = TextEditingController();
  final _addressCtrl     = TextEditingController();

  String _selectedRole   = 'customer';
  bool _obscurePass      = true;
  bool _obscureConfirm   = true;
  bool _loading          = false;
  bool _termsAccepted    = false;
  String? _successMsg;
  String? _errorMsg;

  // Step 2 — admin re-auth to assign non-customer role
  String? _pendingUid;
  String? _pendingRole;
  final _adminEmailCtrl = TextEditingController();
  final _adminPassCtrl  = TextEditingController();
  bool _loadingStep2    = false;
  bool _obscureAdminPass = true;
  String? _step2Error;

  void _checkCode() {
    if (_codeCtrl.text.trim() == _accessCode) {
      setState(() { _accessGranted = true; _codeError = null; });
    } else {
      setState(() { _codeError = 'Incorrect access code.'; });
    }
  }

  static String _cap(String s) {
    return s.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty)
        .map((w) => w[0].toUpperCase() + w.substring(1)).join(' ');
  }

  Future<void> _register() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedRole == 'customer' && !_termsAccepted) return;
    setState(() { _loading = true; _errorMsg = null; _successMsg = null; });
    try {
      final uid = await AuthService.registerUser(
        firstName:     _cap(_firstNameCtrl.text),
        lastName:      _cap(_lastNameCtrl.text),
        email:         _emailCtrl.text,
        password:      _passwordCtrl.text,
        role:          _selectedRole,
        contact:       _contactCtrl.text,
        address:       _addressCtrl.text,
        termsAccepted: _selectedRole == 'customer' && _termsAccepted,
      );
      _firstNameCtrl.clear();
      _lastNameCtrl.clear();
      _emailCtrl.clear();
      _passwordCtrl.clear();
      _confirmCtrl.clear();
      _contactCtrl.clear();
      _addressCtrl.clear();
      setState(() => _termsAccepted = false);
      if (_selectedRole == 'customer') {
        setState(() {
          _successMsg   = 'Customer account created! They can now log in at the customer portal.';
          _selectedRole = 'customer';
        });
      } else {
        setState(() {
          _pendingUid   = uid;
          _pendingRole  = _selectedRole;
          _selectedRole = 'customer';
        });
      }
    } on Exception catch (e) {
      final msg = e.toString()
          .replaceAll('Exception: ', '')
          .replaceAll('[firebase_auth/email-already-in-use]', '');
      setState(() { _errorMsg = msg.contains('email-already-in-use')
          ? 'That email is already registered.'
          : msg; });
    } finally {
      setState(() { _loading = false; });
    }
  }

  Future<void> _assignRole() async {
    setState(() { _loadingStep2 = true; _step2Error = null; });
    try {
      final signinRole = await AuthService.signIn(
          _adminEmailCtrl.text.trim(), _adminPassCtrl.text);
      if (signinRole != 'admin') {
        await AuthService.signOut();
        throw Exception('Only an admin can assign roles (signed in as $signinRole).');
      }
      await AuthService.setUserRole(_pendingUid!, _pendingRole!);
      await AuthService.signOut();
      final label = _pendingRole![0].toUpperCase() + _pendingRole!.substring(1);
      setState(() {
        _successMsg  = '$label account fully provisioned. They can now log in at the $_pendingRole portal.';
        _pendingUid  = null;
        _pendingRole = null;
        _adminEmailCtrl.clear();
        _adminPassCtrl.clear();
      });
    } on Exception catch (e) {
      await AuthService.signOut().catchError((_) {});
      setState(() {
        _step2Error = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) setState(() { _loadingStep2 = false; });
    }
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    _firstNameCtrl.dispose();
    _lastNameCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _confirmCtrl.dispose();
    _contactCtrl.dispose();
    _addressCtrl.dispose();
    _adminEmailCtrl.dispose();
    _adminPassCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              children: [
                const SizedBox(height: 16),
                Icon(Icons.water_drop_rounded, color: AppColors.accent, size: 48),
                const SizedBox(height: 12),
                Text('AquaLink PH',
                    style: TextStyle(color: AppColors.text,
                        fontSize: 26, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text('Account Registration',
                    style: TextStyle(color: AppColors.text2, fontSize: 14)),
                const SizedBox(height: 32),

                if (!_accessGranted) _buildCodeGate() else _buildForm(context),
                if (_pendingUid != null) ...[
                  const SizedBox(height: 20),
                  _buildStep2Panel(),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showLegalDialog(BuildContext context, String title, String content) {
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
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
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

  Widget _buildStep2Panel() {
    final roleLabel = _pendingRole![0].toUpperCase() + _pendingRole!.substring(1);
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.warn.withValues(alpha: 0.6)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(Icons.admin_panel_settings_outlined, color: AppColors.warn, size: 20),
            const SizedBox(width: 8),
            Text('Step 2 — Assign $roleLabel Role',
                style: TextStyle(color: AppColors.text,
                    fontSize: 16, fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 8),
          Text(
            'The account was created with a temporary Customer role. '
            'Sign in with your admin credentials to assign the $roleLabel role.',
            style: TextStyle(color: AppColors.text2, fontSize: 13),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _adminEmailCtrl,
            keyboardType: TextInputType.emailAddress,
            style: TextStyle(color: AppColors.text),
            decoration: InputDecoration(
              labelText: 'Admin Email',
              labelStyle: TextStyle(color: AppColors.text2, fontSize: 13),
              filled: true,
              fillColor: AppColors.surface2,
              prefixIcon: Icon(Icons.email_outlined, color: AppColors.muted, size: 20),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: AppColors.border)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: AppColors.border)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: AppColors.warn)),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _adminPassCtrl,
            obscureText: _obscureAdminPass,
            style: TextStyle(color: AppColors.text),
            decoration: InputDecoration(
              labelText: 'Admin Password',
              labelStyle: TextStyle(color: AppColors.text2, fontSize: 13),
              filled: true,
              fillColor: AppColors.surface2,
              prefixIcon: Icon(Icons.lock_outline, color: AppColors.muted, size: 20),
              suffixIcon: IconButton(
                icon: Icon(_obscureAdminPass
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                    color: AppColors.muted, size: 20),
                onPressed: () => setState(() => _obscureAdminPass = !_obscureAdminPass),
              ),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: AppColors.border)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: AppColors.border)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: AppColors.warn)),
            ),
          ),
          if (_step2Error != null) ...[
            const SizedBox(height: 12),
            _banner(_step2Error!, AppColors.danger, Icons.error_outline),
          ],
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.warn,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: _loadingStep2 ? null : _assignRole,
              child: _loadingStep2
                  ? const SizedBox(width: 20, height: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : Text('Assign $roleLabel Role',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCodeGate() {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(Icons.lock_outline, color: AppColors.warn, size: 20),
            const SizedBox(width: 8),
            Text('Team Access Required',
                style: TextStyle(color: AppColors.text,
                    fontSize: 16, fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 8),
          Text('This page is restricted to the AquaLink development team. Enter the access code to continue.',
              style: TextStyle(color: AppColors.text2, fontSize: 13)),
          const SizedBox(height: 20),
          TextField(
            controller: _codeCtrl,
            obscureText: true,
            style: TextStyle(color: AppColors.text),
            decoration: InputDecoration(
              labelText: 'Access Code',
              labelStyle: TextStyle(color: AppColors.text2),
              filled: true,
              fillColor: AppColors.surface2,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: AppColors.border)),
              enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: AppColors.border)),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: AppColors.accent)),
              errorText: _codeError,
              prefixIcon: Icon(Icons.vpn_key_outlined, color: AppColors.muted),
            ),
            onSubmitted: (_) => _checkCode(),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.accent,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: _checkCode,
              child: const Text('Enter', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildForm(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 600;
    final isCustomer = _selectedRole == 'customer';
    final canSubmit = !_loading && (!isCustomer || _termsAccepted);
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Role selector
            Text('Role', style: TextStyle(color: AppColors.text2, fontSize: 13)),
            const SizedBox(height: 8),
            Row(children: [
              _roleChip('admin',    Icons.admin_panel_settings_outlined, AppColors.danger),
              const SizedBox(width: 8),
              _roleChip('staff',    Icons.badge_outlined,                AppColors.warn),
              const SizedBox(width: 8),
              _roleChip('customer', Icons.person_outline,                AppColors.accent),
            ]),
            const SizedBox(height: 20),

            // First + Last name — side by side on wide screens, stacked on narrow
            if (wide)
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: _field(_firstNameCtrl, 'First Name', Icons.person_outline,
                    validator: (v) => v!.trim().isEmpty ? 'Required' : null)),
                const SizedBox(width: 12),
                Expanded(child: _field(_lastNameCtrl, 'Last Name', Icons.person_outline,
                    validator: (v) => v!.trim().isEmpty ? 'Required' : null)),
              ])
            else ...[
              _field(_firstNameCtrl, 'First Name', Icons.person_outline,
                  validator: (v) => v!.trim().isEmpty ? 'Required' : null),
              const SizedBox(height: 14),
              _field(_lastNameCtrl, 'Last Name', Icons.person_outline,
                  validator: (v) => v!.trim().isEmpty ? 'Required' : null),
            ],
            const SizedBox(height: 14),

            // Email
            _field(_emailCtrl, 'Email Address', Icons.email_outlined,
                keyboard: TextInputType.emailAddress,
                validator: (v) {
                  if (v!.trim().isEmpty) return 'Required';
                  if (!v.contains('@')) return 'Enter a valid email';
                  return null;
                }),
            const SizedBox(height: 14),

            // Contact
            _field(_contactCtrl, 'Contact Number (optional)', Icons.phone_outlined,
                keyboard: TextInputType.phone),
            const SizedBox(height: 14),

            // Address — only for customer
            if (isCustomer) ...[
              _field(_addressCtrl, 'Default Delivery Address (optional)',
                  Icons.location_on_outlined),
              const SizedBox(height: 14),
            ],

            // Password
            _passwordField(_passwordCtrl, 'Password', _obscurePass,
                () => setState(() => _obscurePass = !_obscurePass),
                validator: (v) {
                  if (v!.isEmpty) return 'Required';
                  if (v.length < 6) return 'Minimum 6 characters';
                  return null;
                }),
            const SizedBox(height: 14),

            // Confirm password
            _passwordField(_confirmCtrl, 'Confirm Password', _obscureConfirm,
                () => setState(() => _obscureConfirm = !_obscureConfirm),
                validator: (v) {
                  if (v != _passwordCtrl.text) return 'Passwords do not match';
                  return null;
                }),
            const SizedBox(height: 20),

            // Terms & Privacy consent — required for customer accounts
            if (isCustomer) ...[
              GestureDetector(
                onTap: () => setState(() => _termsAccepted = !_termsAccepted),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(
                    width: 20, height: 20,
                    child: Checkbox(
                      value: _termsAccepted,
                      onChanged: (v) => setState(() => _termsAccepted = v ?? false),
                      activeColor: AppColors.accent,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: RichText(
                      text: TextSpan(
                        style: TextStyle(color: AppColors.text2, fontSize: 12.5),
                        children: [
                          const TextSpan(text: 'I agree to the '),
                          WidgetSpan(
                            child: GestureDetector(
                              onTap: () => _showLegalDialog(
                                  context, 'Terms and Conditions', LegalText.terms),
                              child: Text('Terms and Conditions',
                                  style: TextStyle(
                                      color: AppColors.accent,
                                      fontSize: 12.5,
                                      decoration: TextDecoration.underline)),
                            ),
                          ),
                          const TextSpan(text: ' and the '),
                          WidgetSpan(
                            child: GestureDetector(
                              onTap: () => _showLegalDialog(
                                  context, 'Privacy Notice', LegalText.privacy),
                              child: Text('Privacy Notice',
                                  style: TextStyle(
                                      color: AppColors.accent,
                                      fontSize: 12.5,
                                      decoration: TextDecoration.underline)),
                            ),
                          ),
                          const TextSpan(text: '.'),
                        ],
                      ),
                    ),
                  ),
                ]),
              ),
              const SizedBox(height: 16),
            ],

            // Feedback
            if (_successMsg != null)
              _banner(_successMsg!, AppColors.accent2, Icons.check_circle_outline),
            if (_errorMsg != null)
              _banner(_errorMsg!, AppColors.danger, Icons.error_outline),
            if (_successMsg != null || _errorMsg != null) const SizedBox(height: 16),

            // Submit
            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: canSubmit ? AppColors.accent : AppColors.surface2,
                  foregroundColor: canSubmit ? Colors.white : AppColors.muted,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: canSubmit ? _register : null,
                child: _loading
                    ? const SizedBox(width: 20, height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : Text('Create ${_selectedRole[0].toUpperCase()}${_selectedRole.substring(1)} Account',
                        style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _roleChip(String role, IconData icon, Color color) {
    final selected = _selectedRole == role;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() { _selectedRole = role; _successMsg = null; _errorMsg = null; }),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: selected ? color.withValues(alpha: 0.15) : AppColors.surface2,
            border: Border.all(color: selected ? color : AppColors.border, width: 1.5),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            children: [
              Icon(icon, color: selected ? color : AppColors.muted, size: 20),
              const SizedBox(height: 4),
              Text(role[0].toUpperCase() + role.substring(1),
                  style: TextStyle(
                      color: selected ? color : AppColors.text2,
                      fontSize: 12,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.normal)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _field(TextEditingController ctrl, String label, IconData icon,
      {TextInputType keyboard = TextInputType.text,
       String? Function(String?)? validator}) {
    return TextFormField(
      controller: ctrl,
      keyboardType: keyboard,
      style: TextStyle(color: AppColors.text),
      validator: validator,
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: AppColors.text2, fontSize: 13),
        filled: true,
        fillColor: AppColors.surface2,
        prefixIcon: Icon(icon, color: AppColors.muted, size: 20),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: AppColors.border)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: AppColors.border)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: AppColors.accent)),
        errorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: AppColors.danger)),
        focusedErrorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: AppColors.danger)),
      ),
    );
  }

  Widget _passwordField(TextEditingController ctrl, String label, bool obscure,
      VoidCallback toggle, {String? Function(String?)? validator}) {
    return TextFormField(
      controller: ctrl,
      obscureText: obscure,
      style: TextStyle(color: AppColors.text),
      validator: validator,
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: AppColors.text2, fontSize: 13),
        filled: true,
        fillColor: AppColors.surface2,
        prefixIcon: Icon(Icons.lock_outline, color: AppColors.muted, size: 20),
        suffixIcon: IconButton(
          icon: Icon(obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
              color: AppColors.muted, size: 20),
          onPressed: toggle,
        ),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: AppColors.border)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: AppColors.border)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: AppColors.accent)),
        errorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: AppColors.danger)),
        focusedErrorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: AppColors.danger)),
      ),
    );
  }

  Widget _banner(String msg, Color color, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        border: Border.all(color: color.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(children: [
        Icon(icon, color: color, size: 18),
        const SizedBox(width: 8),
        Expanded(child: Text(msg, style: TextStyle(color: color, fontSize: 13))),
      ]),
    );
  }
}
