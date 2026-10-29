import 'package:flutter/services.dart';

/// Normalizes any Philippine mobile format to E.164 (+639XXXXXXXXX).
/// Returns '' if empty or unrecognisable.
String normalizePHPhone(String raw) {
  raw = raw.trim();
  if (raw.isEmpty) return '';
  if (!RegExp(r'^[+()\-\s\d]+$').hasMatch(raw)) return '';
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

/// Validates the suffix held by a PhoneField controller (may include spaces).
/// Returns null (valid) for empty input — the field is optional.
String? validatePHPhone(String raw, {bool required = false}) {
  final value = raw.trim();
  if (value.isEmpty) {
    return required ? 'Mobile number is required.' : null;
  }
  if (normalizePHPhone(value).isNotEmpty) return null;
  return 'Enter 10 digits after +63, starting with 9.';
}

/// Returns the 10-digit suffix pre-formatted with spaces ("917 123 4567").
/// Use this to initialise a PhoneField controller from a stored E.164 value.
String phPhoneSuffixFormatted(String stored) {
  final s = phPhoneSuffix(stored);
  if (s.length != 10) return s;
  return '${s.substring(0, 3)} ${s.substring(3, 6)} ${s.substring(6)}';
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

/// Digits-only formatter for the subscriber suffix field.
/// Auto-formats as "XXX XXX XXXX" while typing.
/// Normalizes pasted "09…" / "+639…" / "639…" to the 10-digit suffix.
class PHPhoneSuffixFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var digits = newValue.text.replaceAll(RegExp(r'[^\d]'), '');
    if (digits.length > 10) {
      if (digits.startsWith('0') && digits.length == 11) {
        digits = digits.substring(1);
      } else if (digits.startsWith('63') && digits.length == 12) {
        digits = digits.substring(2);
      } else {
        digits = digits.substring(0, 10);
      }
    }
    // Format as "XXX XXX XXXX"
    final buf = StringBuffer();
    for (int i = 0; i < digits.length; i++) {
      if (i == 3 || i == 6) buf.write(' ');
      buf.write(digits[i]);
    }
    final formatted = buf.toString();
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}
