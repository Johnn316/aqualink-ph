String staffMessageSenderRole(String portalRole) =>
    portalRole.toLowerCase() == 'admin' ? 'admin' : 'staff';

bool canSubmitStaffMessage(String text, {required bool sending}) =>
    text.trim().isNotEmpty && !sending;

String staffDraftAfterSend({
  required String currentDraft,
  required String sentText,
  required bool succeeded,
}) => succeeded && currentDraft.trim() == sentText ? '' : currentDraft;

String fillStaffQuickReply(String template, String customerName) {
  final trimmed = customerName.trim();
  final firstName = trimmed.isEmpty ? 'Customer' : trimmed.split(' ').first;
  return template.replaceAll('{firstName}', firstName);
}
