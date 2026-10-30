/// Renewal is allowed only while authentication still identifies the same
/// user and this browser still owns an active one-device session.
bool sessionCanBeRenewed({
  required String expectedUid,
  required String? authenticatedUid,
  required String? activeSessionId,
  required String? serverActiveSessionId,
}) =>
    authenticatedUid == expectedUid &&
    activeSessionId != null &&
    serverActiveSessionId == activeSessionId;
