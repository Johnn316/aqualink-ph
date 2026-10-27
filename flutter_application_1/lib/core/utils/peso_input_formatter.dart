import 'package:flutter/services.dart';

/// Formats a cash-amount field in real time:
///   - Strips all non-digit characters.
///   - Removes leading zeros.
///   - Inserts thousands commas (e.g. "5000" → "5,000").
///
/// Use [parse] to convert the displayed text back to an integer.
/// Use [editingText]/[displayText] to toggle between focused/blurred layouts.
class PesoInputFormatter extends TextInputFormatter {
  const PesoInputFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final raw      = newValue.text.replaceAll(RegExp(r'[^\d]'), '');
    final stripped = raw.replaceAll(RegExp(r'^0+'), '');
    final formatted = _thousands(stripped);
    return TextEditingValue(
      text:      formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }

  /// Parses any peso-formatted string to int pesos.
  /// Handles "₱5,000.00", "5,000", "5000", or a bare numeric string.
  static int parse(String text) {
    final cleaned = text.replaceAll('₱', '').replaceAll(',', '');
    return (double.tryParse(cleaned) ?? 0.0).toInt();
  }

  /// Returns the text to show while the field is focused: "5,000".
  static String editingText(int pesos) =>
      pesos > 0 ? _thousands(pesos.toString()) : '';

  /// Returns the text to show when the field loses focus: "₱5,000.00".
  static String displayText(int pesos) =>
      pesos > 0 ? '₱${_thousands(pesos.toString())}.00' : '';

  static String _thousands(String digits) {
    if (digits.isEmpty) return '';
    final buf = StringBuffer();
    for (int i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) buf.write(',');
      buf.write(digits[i]);
    }
    return buf.toString();
  }
}
