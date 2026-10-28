import 'package:flutter_application_1/core/models/staff_role.dart';
import 'package:flutter_application_1/core/services/current_user.dart';

/// What the signed-in admin/staff member may do (staff roles). The same
/// boundaries are enforced in firestore.rules; this only hides controls.
class Can {
  static String get _r => CurrentUser.role;
  static String get _s => CurrentUser.staffRole;
  static bool get sell          => StaffRole.canSell(_r, _s);
  static bool get takePayment   => StaffRole.canTakePayment(_r, _s);
  static bool get archive       => StaffRole.canArchive(_r, _s);
  static bool get editInventory => StaffRole.canEditInventory(_r, _s);
  static bool setStatus(String status) => StaffRole.canSetStatus(_r, _s, status);
  static String get roleName => _r == 'admin' ? 'Admin' : StaffRole.of(_s);
}
