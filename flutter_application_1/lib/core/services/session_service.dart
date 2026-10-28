/// Placeholder until the session feature lands (see below).
class SessionService {
  static String? currentId;
  static Map<String, dynamic> stamp(Map<String, dynamic> data) =>
      currentId == null ? data : {...data, 'sessionId': currentId};
}
