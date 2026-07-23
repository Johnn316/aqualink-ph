import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/services/auth_service.dart';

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

  final _emailCtrl   = TextEditingController();
  final _passCtrl    = TextEditingController();
  final _confirmCtrl = TextEditingController();
  final _nameCtrl    = TextEditingController();
  final _contactCtrl = TextEditingController();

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
    _nameCtrl.dispose();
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
    setState(() { _loading = true; _error = null; });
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
  Future<void> _register() async {
    final name  = _nameCtrl.text.trim();
    final email = _emailCtrl.text.trim();
    final pass  = _passCtrl.text;
    final conf  = _confirmCtrl.text;

    if (name.isEmpty || email.isEmpty || pass.isEmpty) {
      setState(() => _error = 'Please fill in all fields.');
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

    setState(() { _loading = true; _error = null; });
    try {
      final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: email,
        password: pass,
      );
      final contact = _contactCtrl.text.trim();
      await FirebaseFirestore.instance.collection('users').doc(cred.user!.uid).set({
        'name': name,
        'email': email,
        'role': 'customer',
        'contact': contact,
        'createdAt': FieldValue.serverTimestamp(),
      });
      await FirebaseFirestore.instance.collection('customers').doc(cred.user!.uid).set({
        'fullName': name,
        'contact': contact.isNotEmpty ? contact : email,
        'address': '',
        'type': 'New',
        'uid': cred.user!.uid,
        'createdAt': FieldValue.serverTimestamp(),
      });
      // No navigation needed — _AuthGate's StreamBuilder handles routing.
    } on FirebaseAuthException catch (e) {
      setState(() => _error = _registerError(e.code, e.message));
    } catch (e) {
      setState(() => _error = 'Error: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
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

                  // Name field (register only)
                  if (_isRegister) ...[
                    _inputField(
                      controller: _nameCtrl,
                      label: 'Full Name',
                      hint: 'e.g. Juan dela Cruz',
                      icon: Icons.person_outline,
                    ),
                    const SizedBox(height: 10),
                    _inputField(
                      controller: _contactCtrl,
                      label: 'Contact Number',
                      hint: 'e.g. 09xx-xxx-xxxx',
                      icon: Icons.phone_outlined,
                    ),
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
                  const SizedBox(height: 16),

                  // Submit button
                  GestureDetector(
                    onTap: _loading
                        ? null
                        : (_isRegister ? _register : _signIn),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      decoration: BoxDecoration(
                        gradient: _loading
                            ? null
                            : LinearGradient(colors: [
                                accent,
                                accent.withValues(alpha: 0.8),
                              ]),
                        color: _loading ? AppColors.surface2 : null,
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
        _isRegister = label == 'Register';
        _error = null;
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
