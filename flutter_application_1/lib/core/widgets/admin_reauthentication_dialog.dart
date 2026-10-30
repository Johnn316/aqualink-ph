import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/utils/admin_reauthentication.dart';

/// Reauthenticates the current email/password administrator and force-refreshes
/// the ID token. The trusted callable still enforces role, session and auth_time.
Future<bool> confirmAdministratorIdentity(BuildContext context) async {
  final user = FirebaseAuth.instance.currentUser;
  final email = user?.email;
  final supportsPassword =
      user?.providerData.any((provider) => provider.providerId == 'password') ==
      true;
  if (user == null || email == null || !supportsPassword) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
            'This action requires an administrator account signed in with email and password.',
          ),
          backgroundColor: AppColors.danger,
        ),
      );
    }
    return false;
  }

  final passwordController = TextEditingController();
  final confirmed = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) {
      var working = false;
      var obscure = true;
      String? error;
      return StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          title: Text(
            'Confirm Administrator Identity',
            style: TextStyle(
              color: AppColors.text,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Enter your current administrator password to continue.',
                  style: TextStyle(color: AppColors.text2, fontSize: 13),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: passwordController,
                  autofocus: true,
                  obscureText: obscure,
                  enabled: !working,
                  textInputAction: TextInputAction.done,
                  autofillHints: const [AutofillHints.password],
                  onSubmitted: working
                      ? null
                      : (_) => _submitAdminPassword(
                          dialogContext,
                          setDialogState,
                          user,
                          email,
                          passwordController,
                          (value) => error = value,
                          (value) => working = value,
                        ),
                  decoration: InputDecoration(
                    labelText: 'Administrator password',
                    errorText: error,
                    suffixIcon: IconButton(
                      tooltip: obscure ? 'Show password' : 'Hide password',
                      onPressed: working
                          ? null
                          : () => setDialogState(() => obscure = !obscure),
                      icon: Icon(
                        obscure
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: working
                  ? null
                  : () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: working
                  ? null
                  : () => _submitAdminPassword(
                      dialogContext,
                      setDialogState,
                      user,
                      email,
                      passwordController,
                      (value) => error = value,
                      (value) => working = value,
                    ),
              child: working
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text('Confirm'),
            ),
          ],
        ),
      );
    },
  );
  passwordController.dispose();
  return confirmed == true;
}

Future<void> _submitAdminPassword(
  BuildContext context,
  StateSetter setState,
  User user,
  String email,
  TextEditingController controller,
  void Function(String?) setError,
  void Function(bool) setWorking,
) async {
  if (controller.text.isEmpty) {
    setState(() => setError('Enter your current password.'));
    return;
  }
  setState(() {
    setWorking(true);
    setError(null);
  });
  try {
    await user.reauthenticateWithCredential(
      EmailAuthProvider.credential(email: email, password: controller.text),
    );
    await user.getIdToken(true);
    if (context.mounted) Navigator.pop(context, true);
  } catch (error) {
    if (context.mounted) {
      setState(() {
        setWorking(false);
        setError(adminReauthenticationError(error));
      });
    }
  }
}
