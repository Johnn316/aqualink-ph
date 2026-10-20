import 'package:flutter/services.dart';

/// Normalizes any Philippine mobile format to E.164 (+639XXXXXXXXX).
/// Returns '' if empty or unrecognisable.
String normalizePHPhone(String raw) {
  if (raw.isEmpty) return '';
  final digits = raw.replaceAll(RegExp(r'[^\d]'), '');
  if (digits.isEmpty) return '';
  if (digits.length == 11 && digits.startsWith('0')) return '+63${digits.substring(1)}';
  if (digits.length == 12 && digits.startsWith('63'))  return '+$digits';
  if (digits.length == 10 && digits.startsWith('9'))   return '+63$digits';
  return '';
}

/// Extracts the 10-digit subscriber suffix from a stored +639XXXXXXXXX number.
/// Returns '' for empty or unrecognisable input.
String phPhoneSuffix(String stored) {
  final n = normalizePHPhone(stored);
  return n.isNotEmpty ? n.substring(3) : '';
}

/// Formats a stored +639XXXXXXXXX number for display as "0917 123 4567".
/// Returns the raw value unchanged if not in E.164 PH format.
String formatPHPhone(String stored) {
  if (stored.startsWith('+63') && stored.length == 13) {
    final local = '0${stored.substring(3)}';
    return '${local.substring(0, 4)} ${local.substring(4, 7)} ${local.substring(7)}';
  }
  return stored;
}

/// Validates the 10-digit suffix held by a PhoneField controller.
/// Returns null (valid) for empty input — the field is optional.
String? validatePHPhone(String suffix) {
  if (suffix.isEmpty) return null;
  if (suffix.length == 10 && suffix.startsWith('9')) return null;
  return 'Enter a valid PH mobile number (e.g. 917 123 4567)';
}

/// Convenience class for display helpers.
class PhPhone {
  PhPhone._();

  /// Returns '•••• XXXX' (last 4 digits). Returns '' for empty/unrecognisable.
  static String mask(String contact) {
    final digits = contact.replaceAll(RegExp(r'[^\d]'), '');
    if (digits.length < 4) return '';
    return '•••• ${digits.substring(digits.length - 4)}';
  }
}

/// Digits-only formatter for the 10-character suffix field.
/// Normalizes pasted "09…" (11 digits) and "+639…" / "639…" (12 digits) to the
/// 10-digit subscriber suffix automatically.
class PHPhoneSuffixFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var text = newValue.text.replaceAll(RegExp(r'[^\d]'), '');
    if (text.length > 10) {
      if (text.startsWith('0') && text.length == 11) {
        text = text.substring(1);         // 09X… → 9X…
      } else if (text.startsWith('63') && text.length == 12) {
        text = text.substring(2);         // 639X… → 9X…
      } else {
        text = text.substring(0, 10);
      }
    }
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}
