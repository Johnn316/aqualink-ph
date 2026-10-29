import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/core/utils/ph_phone.dart';

void main() {
  group('PH phone normalization', () {
    test('normalizes supported mobile formats to E.164', () {
      expect(normalizePHPhone('917 123 4567'), '+639171234567');
      expect(normalizePHPhone('0917-123-4567'), '+639171234567');
      expect(normalizePHPhone('+63 917 123 4567'), '+639171234567');
      expect(normalizePHPhone('639171234567'), '+639171234567');
    });

    test('rejects letters, landlines, short and non-9 prefixes', () {
      expect(normalizePHPhone('917ABC4567'), isEmpty);
      expect(normalizePHPhone('0212345678'), isEmpty);
      expect(normalizePHPhone('917123456'), isEmpty);
      expect(normalizePHPhone('8171234567'), isEmpty);
    });
  });

  group('PH phone validation', () {
    test('accepts valid suffix and full formats', () {
      expect(validatePHPhone('917 123 4567'), isNull);
      expect(validatePHPhone('09171234567'), isNull);
      expect(validatePHPhone('+639171234567'), isNull);
    });

    test('optional input accepts empty and required input does not', () {
      expect(validatePHPhone(''), isNull);
      expect(validatePHPhone('', required: true), 'Mobile number is required.');
    });

    test('returns a clear error for invalid input', () {
      expect(validatePHPhone('letters'),
          'Enter 10 digits after +63, starting with 9.');
      expect(validatePHPhone('8123456789'),
          'Enter 10 digits after +63, starting with 9.');
    });
  });
}
