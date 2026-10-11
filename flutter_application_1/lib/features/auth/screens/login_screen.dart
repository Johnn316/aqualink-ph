import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:web/web.dart' as web;
import '../../../core/constants/app_colors.dart';
import '../../../core/legal/legal_text.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/utils/ph_phone.dart';
import '../../../core/widgets/phone_field.dart';

class LoginScreen extends StatefulWidget {
  /// Which portal this login screen belongs to: 'admin', 'staff', or 'customer'.
  final String portal;

  /// Optional error message to show immediately (e.g. after role-mismatch redirect).
  final String? initialError;

  const LoginScreen({
    super.key,
    required this.portal,
    this.initialError,
  });

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  bool _isRegister = false;
  bool _obscure = true;
  bool _obscureConfirm = true;
  bool _loading = false;
  String? _error;
  String? _successMsg;

  final _emailCtrl      = TextEditingController();
  final _passCtrl       = TextEditingController();
  final _confirmCtrl    = TextEditingController();
  final _firstNameCtrl  = TextEditingController();
  final _lastNameCtrl   = TextEditingController();
  final _contactCtrl    = TextEditingController();
  bool _termsAccepted   = false;

  /// The role is locked to the portal — user cannot change it.
  String get _role => widget.portal[0].toUpperCase() + widget.portal.substring(1);

  /// Only the customer portal shows the Register tab.
  bool get _canRegister => widget.portal == 'customer';

  // ── Portal display helpers ────────────────────────────────────────────────
  String get _portalTitle {
    switch (widget.portal) {
      case 'admin':  return 'Admin Portal';
      case 'staff':  return 'Staff Portal';
      default:       return 'Customer Portal';
    }
  }

  String get _portalSubtitle {
    switch (widget.portal) {
      case 'admin':  return 'Business owner access only';
      case 'staff':  return 'Staff & delivery personnel';
      default:       return 'Order water for your home or business';
    }
  }

  Color get _portalAccentColor {
    switch (widget.portal) {
      case 'admin':  return const Color(0xFF8B5CF6); // purple
      case 'staff':  return const Color(0xFF059669);  // green
      default:       return AppColors.accent;          // blue
    }
  }

  IconData get _portalIcon {
    switch (widget.portal) {
      case 'admin':  return Icons.admin_panel_settings_outlined;
      case 'staff':  return Icons.badge_outlined;
      default:       return Icons.water_drop;
    }
  }

  @override
  void initState() {
    super.initState();
    _error = widget.initialError;
    themeNotifier.addListener(_onThemeChange);
  }

  void _onThemeChange() {
    if (themeNotifier.value == ThemeMode.dark) {
      AppColors.setDark();
    } else {
      AppColors.setLight();
    }
    setState(() {});
  }

  void _toggleTheme() {
    themeNotifier.value = themeNotifier.value == ThemeMode.dark
        ? ThemeMode.light
        : ThemeMode.dark;
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onThemeChange);
    _emailCtrl.dispose();
    _passCtrl.dispose();
    _confirmCtrl.dispose();
    _firstNameCtrl.dispose();
    _lastNameCtrl.dispose();
    _contactCtrl.dispose();
    super.dispose();
  }

  // ── Sign In ───────────────────────────────────────────────────────────────
  Future<void> _signIn() async {
    final email = _emailCtrl.text.trim();
    final pass  = _passCtrl.text;
    if (email.isEmpty || pass.isEmpty) {
      setState(() => _error = 'Please enter your credentials.');
      return;
    }
    setState(() { _loading = true; _error = null; _successMsg = null; });
    try {
      final role = await AuthService.signIn(email, pass);
      if (!mounted) return;

      // Security: signed-in role must match this portal.
      if (role != widget.portal) {
        await AuthService.signOut();
        setState(() {
          _error = 'Access denied. This account does not have $_role access.';
        });
        return;
      }
      // No navigation needed — _AuthGate's StreamBuilder detects the login
      // and automatically rebuilds to show the correct layout.
    } on FirebaseAuthException catch (e) {
      setState(() => _error = _authError(e.code));
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  // ── Register (customer only) ──────────────────────────────────────────────
  static String _cap(String s) =>
      s.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty)
          .map((w) => w[0].toUpperCase() + w.substring(1)).join(' ');

  Future<void> _register() async {
    final firstName = _firstNameCtrl.text.trim();
    final lastName  = _lastNameCtrl.text.trim();
    final email     = _emailCtrl.text.trim();
    final pass      = _passCtrl.text;
    final conf      = _confirmCtrl.text;

    if (firstName.isEmpty || lastName.isEmpty || email.isEmpty || pass.isEmpty) {
      setState(() => _error = 'Please fill in all required fields.');
      return;
    }
    if (pass != conf) {
      setState(() => _error = 'Passwords do not match.');
      return;
    }
    if (pass.length < 6) {
      setState(() => _error = 'Password must be at least 6 characters.');
      return;
    }
    if (!_termsAccepted) {
      setState(() => _error = 'You must agree to the Terms and Privacy Notice.');
      return;
    }

    if (_contactCtrl.text.isNotEmpty) {
      final phoneErr = validatePHPhone(_contactCtrl.text.trim());
      if (phoneErr != null) {
        setState(() => _error = phoneErr);
        return;
      }
    }
    setState(() { _loading = true; _error = null; _successMsg = null; });
    try {
      await AuthService.registerUser(
        firstName:     _cap(firstName),
        lastName:      _cap(lastName),
        email:         email,
        password:      pass,
        role:          'customer',
        contact:       normalizePHPhone(_contactCtrl.text.trim()),
        termsAccepted: true,
      );
      if (mounted) setState(() => _successMsg = 'Account created — signing you in…');
      await Future.delayed(const Duration(milliseconds: 1200));
      web.window.location.reload();
    } on FirebaseAuthException catch (e) {
      setState(() => _error = _registerError(e.code, e.message));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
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
                    style: TextStyle(color: AppColors.text2,
                        fontSize: 12.5, height: 1.6)),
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

  String _authError(String code) {
    switch (code) {
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
        return 'Incorrect email or password.';
      case 'user-disabled':
        return 'This account has been disabled.';
      case 'too-many-requests':
        return 'Too many attempts. Try again later.';
      default:
        return 'Login failed ($code). Please try again.';
    }
  }

  String _registerError(String code, String? message) {
    switch (code) {
      case 'email-already-in-use':
        return 'This email is already registered.';
      case 'invalid-email':
        return 'Invalid email address.';
      case 'weak-password':
        return 'Password must be at least 6 characters.';
      case 'operation-not-allowed':
        return 'Email/Password sign-in is not enabled.';
      case 'network-request-failed':
        return 'No internet connection. Check your network.';
      default:
        return 'Registration failed ($code): ${message ?? "Unknown error"}';
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = themeNotifier.value == ThemeMode.dark;
    final accent = _portalAccentColor;

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Stack(
        children: [
          // Theme toggle — top right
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
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: Container(
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  border: Border.all(color: AppColors.border),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(mainAxisSize: MainAxisSize.min, children: [

                  // Portal icon / logo
                  Container(
                    width: 52, height: 52,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [accent, accent.withValues(alpha: 0.7)],
                        begin: Alignment.topLeft, end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Center(
                      child: Icon(_portalIcon, color: Colors.white, size: 26),
                    ),
                  ),
                  const SizedBox(height: 12),

                  Text('AquaLink PH',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold,
                          color: AppColors.text, fontFamily: 'monospace')),
                  Text(_portalTitle,
                      style: TextStyle(fontSize: 12, color: accent,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(_portalSubtitle,
                      style: TextStyle(fontSize: 11, color: AppColors.muted),
                      textAlign: TextAlign.center),
                  const SizedBox(height: 4),
                  Text('Edelycalie Water Refilling Station',
                      style: TextStyle(fontSize: 11, color: AppColors.accent2,
                          fontWeight: FontWeight.w500)),
                  const SizedBox(height: 20),

                  // Sign In / Register tabs — customer only
                  if (_canRegister) ...[
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                          color: AppColors.surface2,
                          borderRadius: BorderRadius.circular(8)),
                      child: Row(children: [
                        _modeTab('Sign In',  !_isRegister),
                        _modeTab('Register', _isRegister),
                      ]),
                    ),
                    const SizedBox(height: 16),
                  ] else ...[
                    const SizedBox(height: 4),
                  ],

                  // Name fields (register only) — side-by-side ≥600px, stacked below
                  if (_isRegister) ...[
                    Builder(builder: (ctx) {
                      final wide = MediaQuery.of(ctx).size.width >= 600;
                      return wide
                          ? Row(crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(child: _inputField(
                                  controller: _firstNameCtrl,
                                  label: 'First Name',
                                  hint: 'e.g. Juan',
                                  icon: Icons.person_outline,
                                )),
                                const SizedBox(width: 10),
                                Expanded(child: _inputField(
                                  controller: _lastNameCtrl,
                                  label: 'Last Name',
                                  hint: 'e.g. dela Cruz',
                                  icon: Icons.person_outline,
                                )),
                              ])
                          : Column(children: [
                              _inputField(
                                controller: _firstNameCtrl,
                                label: 'First Name',
                                hint: 'e.g. Juan',
                                icon: Icons.person_outline,
                              ),
                              const SizedBox(height: 10),
                              _inputField(
                                controller: _lastNameCtrl,
                                label: 'Last Name',
                                hint: 'e.g. dela Cruz',
                                icon: Icons.person_outline,
                              ),
                            ]);
                    }),
                    const SizedBox(height: 10),
                    Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Contact Number',
                          style: TextStyle(fontSize: 11, color: AppColors.text2,
                              fontWeight: FontWeight.w500)),
                      const SizedBox(height: 4),
                      PhoneField(controller: _contactCtrl, borderRadius: 6),
                    ]),
                    const SizedBox(height: 10),
                  ],

                  // Email
                  _inputField(
                    controller: _emailCtrl,
                    label: widget.portal == 'customer'
                        ? 'Email Address'
                        : 'Employee Email',
                    hint: 'e.g. user@aqualink.ph',
                    icon: Icons.email_outlined,
                  ),
                  const SizedBox(height: 10),

                  // Password
                  _inputField(
                    controller: _passCtrl,
                    label: 'Password',
                    hint: '••••••••',
                    icon: Icons.lock_outline,
                    obscure: _obscure,
                    suffix: IconButton(
                      icon: Icon(_obscure ? Icons.visibility_off : Icons.visibility,
                          size: 18, color: AppColors.muted),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                    onSubmit: _isRegister ? null : (_) => _signIn(),
                  ),

                  // Confirm password (register only)
                  if (_isRegister) ...[
                    const SizedBox(height: 10),
                    _inputField(
                      controller: _confirmCtrl,
                      label: 'Confirm Password',
                      hint: '••••••••',
                      icon: Icons.lock_outline,
                      obscure: _obscureConfirm,
                      suffix: IconButton(
                        icon: Icon(_obscureConfirm
                            ? Icons.visibility_off : Icons.visibility,
                            size: 18, color: AppColors.muted),
                        onPressed: () =>
                            setState(() => _obscureConfirm = !_obscureConfirm),
                      ),
                      onSubmit: (_) => _register(),
                    ),
                    const SizedBox(height: 12),

                    // Terms & Privacy consent
                    GestureDetector(
                      onTap: () =>
                          setState(() => _termsAccepted = !_termsAccepted),
                      child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        SizedBox(
                          width: 20, height: 20,
                          child: Checkbox(
                            value: _termsAccepted,
                            onChanged: (v) =>
                                setState(() => _termsAccepted = v ?? false),
                            activeColor: AppColors.accent,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: RichText(
                            text: TextSpan(
                              style: TextStyle(
                                  color: AppColors.text2, fontSize: 12.5),
                              children: [
                                const TextSpan(text: 'I agree to the '),
                                WidgetSpan(
                                  child: GestureDetector(
                                    onTap: () => _showLegalDialog(
                                        context,
                                        'Terms and Conditions',
                                        LegalText.terms),
                                    child: Text('Terms and Conditions',
                                        style: TextStyle(
                                            color: AppColors.accent,
                                            fontSize: 12.5,
                                            decoration:
                                                TextDecoration.underline)),
                                  ),
                                ),
                                const TextSpan(text: ' and the '),
                                WidgetSpan(
                                  child: GestureDetector(
                                    onTap: () => _showLegalDialog(
                                        context,
                                        'Privacy Notice',
                                        LegalText.privacy),
                                    child: Text('Privacy Notice',
                                        style: TextStyle(
                                            color: AppColors.accent,
                                            fontSize: 12.5,
                                            decoration:
                                                TextDecoration.underline)),
                                  ),
                                ),
                                const TextSpan(text: '.'),
                              ],
                            ),
                          ),
                        ),
                      ]),
                    ),
                  ],

                  // Error message
                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: AppColors.danger.withValues(alpha: 0.1),
                        border: Border.all(
                            color: AppColors.danger.withValues(alpha: 0.4)),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(_error!,
                          style: TextStyle(fontSize: 12,
                              color: AppColors.danger)),
                    ),
                  ],

                  // Success message
                  if (_successMsg != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF16A34A).withValues(alpha: 0.1),
                        border: Border.all(
                            color: const Color(0xFF16A34A).withValues(alpha: 0.4)),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(_successMsg!,
                          style: const TextStyle(fontSize: 12,
                              color: Color(0xFF16A34A))),
                    ),
                  ],
                  const SizedBox(height: 16),

                  // Submit button
                  GestureDetector(
                    onTap: (_loading || (_isRegister && !_termsAccepted))
                        ? null
                        : (_isRegister ? _register : _signIn),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      decoration: BoxDecoration(
                        gradient: (_loading || (_isRegister && !_termsAccepted))
                            ? null
                            : LinearGradient(colors: [
                                accent,
                                accent.withValues(alpha: 0.8),
                              ]),
                        color: (_loading || (_isRegister && !_termsAccepted))
                            ? AppColors.surface2
                            : null,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: _loading
                          ? Center(
                              child: SizedBox(
                                width: 18, height: 18,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: accent),
                              ),
                            )
                          : Text(
                              _isRegister ? 'Create Account' : 'Sign In',
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white),
                            ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  if (!_isRegister)
                    Text(
                      widget.portal == 'customer'
                          ? 'Forgot password? Contact the water station.'
                          : 'Forgot password? Contact the system admin.',
                      style: TextStyle(fontSize: 11, color: AppColors.muted),
                      textAlign: TextAlign.center,
                    ),
                ]),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _modeTab(String label, bool active) => Expanded(
    child: GestureDetector(
      onTap: () => setState(() {
        _isRegister    = label == 'Register';
        _error         = null;
        _successMsg    = null;
        _termsAccepted = false;
      }),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: active ? AppColors.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(5),
          border: active ? Border.all(color: AppColors.border) : null,
        ),
        child: Text(label, textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600,
                color: active ? AppColors.text : AppColors.muted)),
      ),
    ),
  );

  Widget _inputField({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
    bool obscure = false,
    Widget? suffix,
    void Function(String)? onSubmit,
  }) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: TextStyle(fontSize: 11, color: AppColors.text2,
          fontWeight: FontWeight.w500)),
      const SizedBox(height: 4),
      TextField(
        controller: controller,
        obscureText: obscure,
        style: TextStyle(fontSize: 13, color: AppColors.text),
        onSubmitted: onSubmit,
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
          prefixIcon: Icon(icon, size: 16, color: AppColors.muted),
          suffixIcon: suffix,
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
}
