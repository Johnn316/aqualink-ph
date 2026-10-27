import 'package:flutter_application_1/features/orders/models/order_model.dart';

int sortOrdersNewestFirst(OrderModel a, OrderModel b) {
  final ca = a.createdAt;
  final cb = b.createdAt;
  if (ca == null && cb == null) return 0;
  if (ca == null) return 1;
  if (cb == null) return -1;
  return cb.compareTo(ca);
}

// Generic in-place sort — missing dates sort last.
void sortNewestFirst<T>(List<T> list, DateTime? Function(T) getDate) {
  list.sort((a, b) {
    final da = getDate(a);
    final db = getDate(b);
    if (da == null && db == null) return 0;
    if (da == null) return 1;
    if (db == null) return -1;
    return db.compareTo(da);
  });
}
