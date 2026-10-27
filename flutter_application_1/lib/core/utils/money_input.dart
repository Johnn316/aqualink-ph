import 'package:flutter/services.dart';
import 'package:flutter_application_1/core/models/pricing_model.dart';

/// Max numeric digits for an amount-tendered field (= ₱999,999).
const int kTenderMaxDigits = 6;

/// TextInputFormatter for cash-tendered fields:
/// strips non-digits, removes leading zeros, caps at [kTenderMaxDigits] digits,
/// inserts thousands commas.
class TenderInputFormatter extends TextInputFormatter {
  const TenderInputFormatter();

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue old, TextEditingValue next) {
    final raw     = next.text.replaceAll(RegExp(r'[^\d]'), '');
    final trimmed = raw.replaceAll(RegExp(r'^0+'), '');
    final capped  = trimmed.length > kTenderMaxDigits
        ? trimmed.substring(0, kTenderMaxDigits)
        : trimmed;
    final out = _thousands(capped);
    return TextEditingValue(
      text:      out,
      selection: TextSelection.collapsed(offset: out.length),
    );
  }
}

/// TextInputFormatter for expense/record amount fields:
/// digits and at most one decimal point, strips leading zeros (preserves "0.xx"),
/// caps integer part at 6 digits.
class ExpenseAmountFormatter extends TextInputFormatter {
  const ExpenseAmountFormatter();

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue old, TextEditingValue next) {
    var text = next.text.replaceAll(RegExp(r'[^\d.]'), '');
    final dotIdx = text.indexOf('.');
    if (dotIdx != -1) {
      final after = text.substring(dotIdx + 1).replaceAll('.', '');
      final frac  = after.length > 2 ? after.substring(0, 2) : after;
      text = '${text.substring(0, dotIdx)}.$frac';
    }
    final dotPos   = text.indexOf('.');
    final intPart  = dotPos == -1 ? text : text.substring(0, dotPos);
    var   intClean = intPart.replaceAll(RegExp(r'^0+'), '');
    if (intClean.isEmpty && intPart.isNotEmpty) intClean = '0';
    final tail = dotPos == -1 ? '' : text.substring(dotPos);
    text = '$intClean$tail';
    return TextEditingValue(
      text:      text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

/// Returns an inline error for a cash-tendered amount, or null if valid.
/// Returns null when [tendered] is 0 (field is empty / unset).
String? tenderError(double tendered, double total, PricingModel pricing) {
  if (tendered <= 0) return null;
  if (tendered < total) return 'Amount is less than the total.';
  if (tendered > pricing.getMaxTender(total)) {
    return 'Max change is ${pesoFmt(pricing.getChangeCap(total))}. '
        'Please enter a smaller amount.';
  }
  return null;
}

/// Formats [v] as ₱1,250.00 (thousands separator + 2 decimal places).
String pesoFmt(double v) {
  final intPart = v.toInt();
  final frac    = ((v - intPart) * 100).round();
  final s       = intPart.toString();
  final buf     = StringBuffer('₱');
  for (int i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  buf.write('.');
  buf.write(frac.toString().padLeft(2, '0'));
  return buf.toString();
}

String _thousands(String d) {
  if (d.isEmpty) return '';
  final buf = StringBuffer();
  for (int i = 0; i < d.length; i++) {
    if (i > 0 && (d.length - i) % 3 == 0) buf.write(',');
    buf.write(d[i]);
  }
  return buf.toString();
}
