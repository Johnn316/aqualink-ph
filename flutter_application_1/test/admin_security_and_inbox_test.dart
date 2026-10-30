import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/core/utils/admin_reauthentication.dart';
import 'package:flutter_application_1/core/utils/staff_message.dart';

void main() {
  group('administrator reauthentication errors', () {
    test('wrong password and invalid credentials are explicit', () {
      expect(
        adminReauthenticationError(FirebaseAuthException(code: 'wrong-password')),
        'Incorrect administrator password.',
      );
      expect(
        adminReauthenticationError(FirebaseAuthException(code: 'invalid-credential')),
        'Incorrect administrator password.',
      );
    });

    test('network and throttling failures remain actionable', () {
      expect(
        adminReauthenticationError(FirebaseAuthException(code: 'network-request-failed')),
        contains('Check your connection'),
      );
      expect(
        adminReauthenticationError(FirebaseAuthException(code: 'too-many-requests')),
        contains('Wait a moment'),
      );
    });
  });

  group('staff inbox send behavior', () {
    test('uses the authorized portal role', () {
      expect(staffMessageSenderRole('admin'), 'admin');
      expect(staffMessageSenderRole('ADMIN'), 'admin');
      expect(staffMessageSenderRole('staff'), 'staff');
      expect(staffMessageSenderRole('Cashier'), 'staff');
    });

    test('blocks empty and duplicate submissions', () {
      expect(canSubmitStaffMessage('  ', sending: false), isFalse);
      expect(canSubmitStaffMessage('Reply', sending: true), isFalse);
      expect(canSubmitStaffMessage('Reply', sending: false), isTrue);
    });

    test('clears only the successfully committed draft', () {
      expect(
        staffDraftAfterSend(currentDraft: 'Reply', sentText: 'Reply', succeeded: true),
        isEmpty,
      );
      expect(
        staffDraftAfterSend(currentDraft: 'Reply', sentText: 'Reply', succeeded: false),
        'Reply',
      );
      expect(
        staffDraftAfterSend(currentDraft: 'Edited', sentText: 'Reply', succeeded: true),
        'Edited',
      );
    });

    test('quick replies insert editable personalized text', () {
      expect(
        fillStaffQuickReply('Hi {firstName}, your order is ready.', 'Ana Santos'),
        'Hi Ana, your order is ready.',
      );
      expect(
        fillStaffQuickReply('Hi {firstName}.', '  '),
        'Hi Customer.',
      );
    });
  });
}
