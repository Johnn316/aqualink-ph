import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_application_1/core/utils/errors.dart';

String adminReauthenticationError(Object error) {
  if (error is FirebaseAuthException) {
    if (error.code == 'wrong-password' || error.code == 'invalid-credential') {
      return 'Incorrect administrator password.';
    }
    if (error.code == 'too-many-requests') {
      return 'Too many attempts. Wait a moment and try again.';
    }
    if (error.code == 'network-request-failed') {
      return 'Could not verify your password. Check your connection and try again.';
    }
  }
  return friendlyError(error);
}
