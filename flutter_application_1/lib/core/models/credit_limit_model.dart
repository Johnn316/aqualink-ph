import 'package:cloud_firestore/cloud_firestore.dart';

class CreditLimitModel {
  final int    maxUnpaidOrders; // max outstanding orders a customer may have
  final double maxUnpaidAmount; // max outstanding balance (₱)
  final DateTime? updatedAt;
  final String?   updatedBy;
  final String?   updatedByName;

  const CreditLimitModel({
    this.maxUnpaidOrders = 2,
    this.maxUnpaidAmount = 500,
    this.updatedAt,
    this.updatedBy,
    this.updatedByName,
  });

  factory CreditLimitModel.defaults() => const CreditLimitModel();

  factory CreditLimitModel.fromMap(Map<String, dynamic> d) => CreditLimitModel(
    maxUnpaidOrders: (d['maxUnpaidOrders'] as num?)?.toInt()    ?? 2,
    maxUnpaidAmount: (d['maxUnpaidAmount'] as num?)?.toDouble() ?? 500,
    updatedAt:     (d['updatedAt']     as Timestamp?)?.toDate(),
    updatedBy:      d['updatedBy']      as String?,
    updatedByName:  d['updatedByName']  as String?,
  );

  Map<String, dynamic> toMap() => {
    'maxUnpaidOrders': maxUnpaidOrders,
    'maxUnpaidAmount': maxUnpaidAmount,
  };

  /// True if adding one more order would breach the limit.
  bool wouldBreachOrders(int currentCount) => currentCount >= maxUnpaidOrders;

  /// True if adding [amount] would breach the balance limit.
  bool wouldBreachAmount(double currentBalance) => currentBalance >= maxUnpaidAmount;

  /// True if the customer is at or over either limit.
  bool isAtLimit(int unpaidCount, double unpaidBalance) =>
      unpaidCount >= maxUnpaidOrders || unpaidBalance >= maxUnpaidAmount;
}
