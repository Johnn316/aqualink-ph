import 'package:flutter/material.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/legal/legal_text.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/utils/ph_phone.dart';
import '../../../core/utils/password_policy.dart';
import '../../../core/utils/delivery_address.dart';
import '../../../core/widgets/app_logo.dart';
import '../../../core/widgets/edelycalie_wordmark.dart';
import '../../../core/widgets/phone_field.dart';
import 'package:flutter_application_1/core/utils/errors.dart';

/// In-store customer registration — accessible at /register.
/// Requires the team access code before any account can be created.
///
/// This page creates CUSTOMER accounts only. Admin / staff accounts are
/// provisioned directly via the Firebase Console or a future admin-portal
/// "Manage Staff" feature — never via a public-facing form.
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

  // Step 2 — customer account form
  final _formKey       = GlobalKey<FormState>();
  final _firstNameCtrl = TextEditingController();
  final _lastNameCtrl  = TextEditingController();
  final _emailCtrl     = TextEditingController();
  final _passwordCtrl  = TextEditingController();
  final _confirmCtrl   = TextEditingController();
  final _contactCtrl   = TextEditingController();
  final _addressCtrl   = TextEditingController();
  final _landmarkCtrl  = TextEditingController();

  bool _obscurePass    = true;
  bool _obscureConfirm = true;
  bool _loading        = false;
  bool _termsAccepted  = false;
  String? _successMsg;
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
  }

  void _onTheme() => setState(() {});

  void _toggleTheme() {
    themeNotifier.value =
        themeNotifier.value == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
  }

  void _checkCode() {
    if (_codeCtrl.text.trim() == _accessCode) {
      setState(() { _accessGranted = true; _codeError = null; });
    } else {
      setState(() { _codeError = 'Incorrect access code.'; });
    }
  }

  static String _cap(String s) =>
      s.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty)
          .map((w) => w[0].toUpperCase() + w.substring(1)).join(' ');

  Future<void> _register() async {
    if (!_formKey.currentState!.validate()) return;
    if (!_termsAccepted) return;
    if (_contactCtrl.text.isNotEmpty) {
      final phoneErr = validatePHPhone(_contactCtrl.text.trim());
      if (phoneErr != null) {
        setState(() => _errorMsg = phoneErr);
        return;
      }
    }
    setState(() { _loading = true; _errorMsg = null; _successMsg = null; });
    try {
      await AuthService.registerUser(
        firstName:     _cap(_firstNameCtrl.text),
        lastName:      _cap(_lastNameCtrl.text),
        email:         _emailCtrl.text,
        password:      _passwordCtrl.text,
        role:          'customer',
        contact:       normalizePHPhone(_contactCtrl.text.trim()),
        address:       _addressCtrl.text,
        landmark:      _landmarkCtrl.text,
        termsAccepted: true,
      );
      _firstNameCtrl.clear();
      _lastNameCtrl.clear();
      _emailCtrl.clear();
      _passwordCtrl.clear();
      _confirmCtrl.clear();
      _contactCtrl.clear();
      _addressCtrl.clear();
      _landmarkCtrl.clear();
      setState(() {
        _termsAccepted = false;
        _successMsg    = 'Customer account created! They can now log in at the customer portal.';
      });
    } on Exception catch (e) {
      final msg = friendlyError(e);
      setState(() { _errorMsg = msg.contains('email-already-in-use')
          ? 'That email is already registered.'
          : msg; });
    } finally {
      setState(() { _loading = false; });
    }
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    _codeCtrl.dispose();
    _firstNameCtrl.dispose();
    _lastNameCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _confirmCtrl.dispose();
    _contactCtrl.dispose();
    _addressCtrl.dispose();
    _landmarkCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = themeNotifier.value == ThemeMode.dark;
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Stack(
        children: [
          Positioned(
            top: 16, right: 16,
            child: Tooltip(
              message: isDark ? 'Switch to Light Mode' : 'Switch to Dark Mode',
              child: IconButton(
                onPressed: _toggleTheme,
                icon: Icon(
                  isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                  color: AppColors.muted, size: 22,
                ),
              ),
            ),
          ),
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Column(
                  children: [
                    const SizedBox(height: 16),
                    const AppLogo(size: 56, iconSize: 28),
                    const SizedBox(height: 12),
                    const EdelycalieWordmark(titleSize: 22),
                    const SizedBox(height: 4),
                    Text('Customer Registration',
                        style: TextStyle(color: AppColors.text2, fontSize: 14)),
                    const SizedBox(height: 32),

                    if (!_accessGranted) _buildCodeGate() else _buildForm(context),
                  ],
                ),
              ),
            ),
          ),
        ],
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
          Text('This page is restricted to the AquaLink team. '
               'Enter the access code to continue.',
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
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: AppColors.border)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: AppColors.border)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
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
              ),
              onPressed: _checkCode,
              child: const Text('Enter',
                  style: TextStyle(fontWeight: FontWeight.w600)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildForm(BuildContext context) {
    final wide      = MediaQuery.of(context).size.width >= 600;
    final canSubmit = !_loading && _termsAccepted;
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

            // First + Last name — side by side on wide screens, stacked on narrow
            if (wide)
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: _field(_firstNameCtrl, 'First Name',
                    Icons.person_outline,
                    validator: (v) => v!.trim().isEmpty ? 'Required' : null)),
                const SizedBox(width: 12),
                Expanded(child: _field(_lastNameCtrl, 'Last Name',
                    Icons.person_outline,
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

            _field(_emailCtrl, 'Email Address', Icons.email_outlined,
                keyboard: TextInputType.emailAddress,
                validator: (v) {
                  if (v!.trim().isEmpty) return 'Required';
                  if (!v.contains('@')) return 'Enter a valid email';
                  return null;
                }),
            const SizedBox(height: 14),

            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Contact Number (optional)',
                  style: TextStyle(color: AppColors.text2, fontSize: 13)),
              const SizedBox(height: 6),
              PhoneField(controller: _contactCtrl, borderRadius: 8),
            ]),
            const SizedBox(height: 14),

            _field(
              _addressCtrl,
              'Complete Delivery Address',
              Icons.location_on_outlined,
              maxLength: DeliveryAddress.maxAddressLength,
              maxLines: 2,
              helperText:
                  'Enter your house or unit number, street, barangay, and city.',
              validator: DeliveryAddress.validateAddress,
            ),
            const SizedBox(height: 14),
            _field(
              _landmarkCtrl,
              'Landmark / Directions (optional)',
              Icons.place_outlined,
              hintText:
                  'Example: Katabi ng green na gate, tapat ng sari-sari store.',
              helperText:
                  'Add a nearby landmark or instructions to help our delivery staff find your house.',
              maxLength: DeliveryAddress.maxLandmarkLength,
              maxLines: 2,
              validator: DeliveryAddress.validateLandmark,
            ),
            const SizedBox(height: 14),

            _passwordField(_passwordCtrl, 'Password', _obscurePass,
                () => setState(() => _obscurePass = !_obscurePass),
                validator: (v) {
                  if (v!.isEmpty) return 'Required';
                  return validateNewPassword(v);
                }),
            const SizedBox(height: 14),

            _passwordField(_confirmCtrl, 'Confirm Password', _obscureConfirm,
                () => setState(() => _obscureConfirm = !_obscureConfirm),
                validator: (v) {
                  if (v != _passwordCtrl.text) return 'Passwords do not match';
                  return null;
                }),
            const SizedBox(height: 20),

            // Terms & Privacy consent — required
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
                                    color: AppColors.accent, fontSize: 12.5,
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
                                    color: AppColors.accent, fontSize: 12.5,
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

            if (_successMsg != null)
              _banner(_successMsg!, AppColors.accent2, Icons.check_circle_outline),
            if (_errorMsg != null)
              _banner(_errorMsg!, AppColors.danger, Icons.error_outline),
            if (_successMsg != null || _errorMsg != null) const SizedBox(height: 16),

            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: canSubmit ? AppColors.accent : AppColors.surface2,
                  foregroundColor: canSubmit ? Colors.white : AppColors.muted,
                ),
                onPressed: canSubmit ? _register : null,
                child: _loading
                    ? const SizedBox(width: 20, height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Text('Create Customer Account',
                        style: TextStyle(fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(TextEditingController ctrl, String label, IconData icon,
      {TextInputType keyboard = TextInputType.text,
       String? Function(String?)? validator,
       int? maxLength,
       int maxLines = 1,
       String? hintText,
       String? helperText}) {
    return TextFormField(
      controller: ctrl,
      keyboardType: keyboard,
      style: TextStyle(color: AppColors.text),
      validator: validator,
      maxLength: maxLength,
      maxLines: maxLines,
      decoration: InputDecoration(
        labelText: label,
        hintText: hintText,
        helperText: helperText,
        helperMaxLines: 2,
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
          icon: Icon(obscure
              ? Icons.visibility_outlined : Icons.visibility_off_outlined,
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
