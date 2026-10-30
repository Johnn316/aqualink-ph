import 'package:flutter_application_1/core/utils/password_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('new passwords require at least eight characters', () {
    expect(validateNewPassword('123456'), newPasswordLengthError);
    expect(validateNewPassword('1234567'), newPasswordLengthError);
    expect(validateNewPassword('12345678'), isNull);
    expect(validateNewPassword('123456789012'), isNull);
  });
}
