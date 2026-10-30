import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/utils/errors.dart';
import '../../../core/utils/password_policy.dart';

class ForcePasswordChangeScreen extends StatefulWidget {
  const ForcePasswordChangeScreen({super.key});

  @override
  State<ForcePasswordChangeScreen> createState() =>
      _ForcePasswordChangeScreenState();
}

class _ForcePasswordChangeScreenState extends State<ForcePasswordChangeScreen> {
  final _newPassCtrl     = TextEditingController();
  final _confirmPassCtrl = TextEditingController();
  bool _obscureNew       = true;
  bool _obscureConfirm   = true;
  bool _loading          = false;
  String? _error;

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

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    _newPassCtrl.dispose();
    _confirmPassCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final newPass  = _newPassCtrl.text;
    final confirm  = _confirmPassCtrl.text;

    if (newPass.isEmpty) {
      setState(() => _error = 'Please enter a new password.');
      return;
    }
    final passwordError = validateNewPassword(newPass);
    if (passwordError != null) {
      setState(() => _error = passwordError);
      return;
    }
    if (newPass != confirm) {
      setState(() => _error = 'Passwords do not match.');
      return;
    }

    setState(() { _loading = true; _error = null; });
    try {
      final user = FirebaseAuth.instance.currentUser!;
      await user.updatePassword(newPass);
      await FirebaseFirestore.instance
          .collection('customers')
          .doc(user.uid)
          .update({'mustChangePassword': false});
      // Auth gate will re-evaluate and show CustomerLayout automatically
      // because the customers stream rebuilds on the flag change.
    } on FirebaseAuthException catch (e) {
      if (e.code == 'requires-recent-login') {
        setState(() {
          _loading = false;
          _error = 'Session expired. Please sign out and sign in again, then '
              'set your new password.';
        });
      } else {
        setState(() { _loading = false; _error = friendlyError(e); });
      }
    } catch (e) {
      setState(() { _loading = false; _error = friendlyError(e); });
    }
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
            constraints: const BoxConstraints(maxWidth: 400),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(Icons.lock_reset_outlined,
                    size: 48, color: AppColors.accent),
                const SizedBox(height: 16),
                Text(
                  'Set a New Password',
                  style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: AppColors.text),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  'A temporary password was set for your account. '
                  'Please choose a new password to continue.',
                  style: TextStyle(fontSize: 13, color: AppColors.text2),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 28),

                _label('New Password'),
                const SizedBox(height: 4),
                _passField(
                  controller: _newPassCtrl,
                  obscure: _obscureNew,
                  onToggle: () => setState(() => _obscureNew = !_obscureNew),
                  hint: 'At least 8 characters',
                ),
                const SizedBox(height: 14),

                _label('Confirm Password'),
                const SizedBox(height: 4),
                _passField(
                  controller: _confirmPassCtrl,
                  obscure: _obscureConfirm,
                  onToggle: () =>
                      setState(() => _obscureConfirm = !_obscureConfirm),
                  hint: 'Re-enter your password',
                  onSubmit: (_) => _submit(),
                ),

                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: AppColors.danger.withValues(alpha: 0.08),
                      border:
                          Border.all(color: AppColors.danger.withValues(alpha: 0.3)),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(_error!,
                        style: TextStyle(fontSize: 12, color: AppColors.danger)),
                  ),
                ],

                const SizedBox(height: 20),
                SizedBox(
                  height: 46,
                  child: ElevatedButton(
                    onPressed: _loading ? null : _submit,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent,
                      elevation: 0,
                    ),
                    child: _loading
                        ? SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                                strokeWidth: 2.5, color: Colors.white),
                          )
                        : const Text(
                            'Set Password',
                            style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: Colors.white),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
        ],
      ),
    );
  }

  Widget _label(String text) => Text(text,
      style: TextStyle(
          fontSize: 11,
          color: AppColors.text2,
          fontWeight: FontWeight.w500));

  Widget _passField({
    required TextEditingController controller,
    required bool obscure,
    required VoidCallback onToggle,
    required String hint,
    void Function(String)? onSubmit,
  }) =>
      TextField(
        controller: controller,
        obscureText: obscure,
        style: TextStyle(fontSize: 13, color: AppColors.text),
        onSubmitted: onSubmit,
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
          filled: true,
          fillColor: AppColors.surface,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: AppColors.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: AppColors.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: AppColors.accent),
          ),
          suffixIcon: IconButton(
            icon: Icon(
                obscure
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                size: 18,
                color: AppColors.muted),
            onPressed: onToggle,
          ),
        ),
      );
}
