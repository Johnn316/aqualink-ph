import 'package:flutter_application_1/features/orders/models/order_model.dart';

int sortOrdersNewestFirst(OrderModel a, OrderModel b) {
  final ca = a.createdAt;
  final cb = b.createdAt;
  if (ca == null && cb == null) return 0;
  if (ca == null) return 1;
  if (cb == null) return -1;
  return cb.compareTo(ca);
}
