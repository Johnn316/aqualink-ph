import 'package:flutter/services.dart';
import 'package:flutter_application_1/core/models/pricing_model.dart';
import 'package:flutter_application_1/core/utils/money_input.dart';
import 'package:flutter_test/flutter_test.dart';

TextEditingValue _type(TextInputFormatter f, String text) =>
    f.formatEditUpdate(TextEditingValue.empty, TextEditingValue(text: text));

void main() {
  group('TenderInputFormatter (cash tendered)', () {
    const f = TenderInputFormatter();
    test('caps at 6 digits (₱999,999)', () {
      expect(_type(f, '123456789').text, '123,456');
    });
    test('strips non-digits and leading zeros, adds commas', () {
      expect(_type(f, '00₱1a5b00').text, '1,500');
    });
  });

  group('tenderError (absurd amounts rejected)', () {
    final pricing = PricingModel.defaults();
    test('empty is fine', () => expect(tenderError(0, 250, pricing), isNull));
    test('less than total', () {
      expect(tenderError(200, 250, pricing), 'Amount is less than the total.');
    });
    test('exact and reasonable change are fine', () {
      expect(tenderError(250, 250, pricing), isNull);
      expect(tenderError(500, 250, pricing), isNull);
    });
    test('absurd tender is rejected', () {
      expect(tenderError(999999, 250, pricing), startsWith('Max change is'));
    });
  });

  group('ExpenseAmountFormatter', () {
    const f = ExpenseAmountFormatter();
    test('two decimals max, one dot', () {
      expect(_type(f, '12.345').text, '12.34');
      expect(_type(f, '1.2.3').text, '1.23');
    });
    test('keeps 0.xx', () => expect(_type(f, '0.50').text, '0.50'));
  });
}
