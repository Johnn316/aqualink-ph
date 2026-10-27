import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/core/utils/peso_input_formatter.dart';

// Helper: run the formatter on a raw string as if the user just typed it.
TextEditingValue _fmt(String text) {
  const f = PesoInputFormatter();
  return f.formatEditUpdate(
    const TextEditingValue(text: ''),
    TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    ),
  );
}

void main() {
  group('PesoInputFormatter.formatEditUpdate', () {
    test('empty input stays empty', () {
      expect(_fmt('').text, '');
    });

    test('digits only — no separator below 1000', () {
      expect(_fmt('500').text, '500');
    });

    test('adds comma at thousands boundary', () {
      expect(_fmt('1000').text, '1,000');
      expect(_fmt('5000').text, '5,000');
    });

    test('adds commas for millions', () {
      expect(_fmt('1000000').text, '1,000,000');
    });

    test('strips leading zeros', () {
      expect(_fmt('0050').text, '50');
      expect(_fmt('00').text, '');
    });

    test('strips non-digit characters', () {
      expect(_fmt('abc').text, '');
      expect(_fmt('5,0,0,0').text, '5,000'); // commas treated as non-digits
      expect(_fmt('₱1000').text, '1,000');
    });

    test('cursor is placed at end', () {
      final result = _fmt('1000');
      expect(result.selection.baseOffset, result.text.length);
    });
  });

  group('PesoInputFormatter.parse', () {
    test('parses bare digits', () {
      expect(PesoInputFormatter.parse('5000'), 5000);
    });

    test('parses comma-formatted editing text', () {
      expect(PesoInputFormatter.parse('5,000'), 5000);
      expect(PesoInputFormatter.parse('1,000,000'), 1000000);
    });

    test('parses blurred display text with peso sign and decimals', () {
      expect(PesoInputFormatter.parse('₱5,000.00'), 5000);
      expect(PesoInputFormatter.parse('₱99,999.00'), 99999);
    });

    test('returns 0 for empty / non-numeric', () {
      expect(PesoInputFormatter.parse(''), 0);
      expect(PesoInputFormatter.parse('abc'), 0);
    });

    test('truncates fractional part', () {
      expect(PesoInputFormatter.parse('100.75'), 100);
    });
  });

  group('PesoInputFormatter.editingText', () {
    test('returns empty for zero', () {
      expect(PesoInputFormatter.editingText(0), '');
    });

    test('formats with thousands separator', () {
      expect(PesoInputFormatter.editingText(5000), '5,000');
      expect(PesoInputFormatter.editingText(100), '100');
      expect(PesoInputFormatter.editingText(1000000), '1,000,000');
    });
  });

  group('PesoInputFormatter.displayText', () {
    test('returns empty for zero', () {
      expect(PesoInputFormatter.displayText(0), '');
    });

    test('formats with peso sign and .00 suffix', () {
      expect(PesoInputFormatter.displayText(5000), '₱5,000.00');
      expect(PesoInputFormatter.displayText(500), '₱500.00');
    });
  });

  group('round-trip: type → parse → display', () {
    test('5000 typed → formatted → parsed → displayed', () {
      final typed = _fmt('5000').text;           // '5,000'
      final parsed = PesoInputFormatter.parse(typed); // 5000
      final display = PesoInputFormatter.displayText(parsed); // '₱5,000.00'
      expect(display, '₱5,000.00');
    });

    test('blurred display → parse → editing text round-trip', () {
      final display = PesoInputFormatter.displayText(99999);
      final parsed  = PesoInputFormatter.parse(display);
      final editing = PesoInputFormatter.editingText(parsed);
      expect(editing, '99,999');
    });
  });
}
