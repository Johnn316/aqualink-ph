import 'package:flutter/material.dart';
import '../../../core/constants/app_colors.dart';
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
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl    = TextEditingController();
  final _emailCtrl   = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  final _contactCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();

  String _selectedRole = 'customer';
  bool _obscurePass    = true;
  bool _obscureConfirm = true;
  bool _loading        = false;
  String? _successMsg;
  String? _errorMsg;

  void _checkCode() {
    if (_codeCtrl.text.trim() == _accessCode) {
      setState(() { _accessGranted = true; _codeError = null; });
    } else {
      setState(() { _codeError = 'Incorrect access code.'; });
    }
  }

  Future<void> _register() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() { _loading = true; _errorMsg = null; _successMsg = null; });
    try {
      await AuthService.registerUser(
        name:     _nameCtrl.text,
        email:    _emailCtrl.text,
        password: _passwordCtrl.text,
        role:     _selectedRole,
        contact:  _contactCtrl.text,
        address:  _addressCtrl.text,
      );
      final portalLabel = _selectedRole[0].toUpperCase() + _selectedRole.substring(1);
      setState(() {
        _successMsg = 'Account created! $portalLabel can now log in at the $_selectedRole portal.';
        _nameCtrl.clear();
        _emailCtrl.clear();
        _passwordCtrl.clear();
        _confirmCtrl.clear();
        _contactCtrl.clear();
        _addressCtrl.clear();
        _selectedRole = 'customer';
      });
    } on Exception catch (e) {
      final msg = e.toString().replaceAll('Exception: ', '').replaceAll('[firebase_auth/email-already-in-use]', '');
      setState(() { _errorMsg = msg.contains('email-already-in-use')
          ? 'That email is already registered.'
          : msg; });
    } finally {
      setState(() { _loading = false; });
    }
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _confirmCtrl.dispose();
    _contactCtrl.dispose();
    _addressCtrl.dispose();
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
                // Header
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

                if (!_accessGranted) _buildCodeGate() else _buildForm(),
              ],
            ),
          ),
        ),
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

  Widget _buildForm() {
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

            // Name
            _field(_nameCtrl, 'Full Name', Icons.person_outline,
                validator: (v) => v!.trim().isEmpty ? 'Required' : null),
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
            if (_selectedRole == 'customer') ...[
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
            const SizedBox(height: 24),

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
                  backgroundColor: AppColors.accent,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: _loading ? null : _register,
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
