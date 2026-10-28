/// The signed-in user's profile, cached by [AuthService.getRole] so screens
/// can check the role / staff role without another read.
class CurrentUser {
  static String uid = '';
  static String role = '';        // 'admin' | 'staff' | 'customer'
  static String staffRole = '';   // see StaffRole
  static String name = '';
  static bool isSuperAdmin = false;

  static bool get isAdmin => role == 'admin';

  static void clear() {
    uid = ''; role = ''; staffRole = ''; name = ''; isSuperAdmin = false;
  }
}
