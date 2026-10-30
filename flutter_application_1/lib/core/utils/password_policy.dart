const int minimumNewPasswordLength = 8;

const String newPasswordLengthError =
    'Password must be at least 8 characters.';

/// Validates passwords when the app creates or changes one. Existing-password
/// sign-in remains compatible and is intentionally not length-gated.
String? validateNewPassword(String password) =>
    password.length < minimumNewPasswordLength
        ? newPasswordLengthError
        : null;
