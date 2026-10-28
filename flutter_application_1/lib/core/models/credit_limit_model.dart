import 'package:cloud_firestore/cloud_firestore.dart';

/// config/credit. The limit is OFF unless `enabled == true`; a missing doc,
/// `enabled: false` or a missing limit field means "no limit" — mirrors
/// isBelowCreditLimit() in firestore.rules.
class CreditLimitModel {
  final bool    enabled;
  final int?    maxUnpaidOrders; // null = no limit on order count
  final double? maxUnpaidAmount; // null = no limit on balance (₱)
  final DateTime? updatedAt;
  final String?   updatedBy;
  final String?   updatedByName;

  /// Form defaults shown when an admin first turns the limit on.
  static const int    defaultMaxOrders = 2;
  static const double defaultMaxAmount = 500;

  const CreditLimitModel({
    this.enabled = false,
    this.maxUnpaidOrders,
    this.maxUnpaidAmount,
    this.updatedAt,
    this.updatedBy,
    this.updatedByName,
  });

  factory CreditLimitModel.defaults() => const CreditLimitModel();

  factory CreditLimitModel.fromMap(Map<String, dynamic> d) => CreditLimitModel(
    enabled:         d['enabled'] == true,
    maxUnpaidOrders: (d['maxUnpaidOrders'] as num?)?.toInt(),
    maxUnpaidAmount: (d['maxUnpaidAmount'] as num?)?.toDouble(),
    updatedAt:     (d['updatedAt']     as Timestamp?)?.toDate(),
    updatedBy:      d['updatedBy']      as String?,
    updatedByName:  d['updatedByName']  as String?,
  );

  Map<String, dynamic> toMap() => {
    'enabled': enabled,
    if (maxUnpaidOrders != null) 'maxUnpaidOrders': maxUnpaidOrders,
    if (maxUnpaidAmount != null) 'maxUnpaidAmount': maxUnpaidAmount,
  };

  /// True only when the limit is enabled and the customer is at or over
  /// either configured limit.
  bool isAtLimit(int unpaidCount, double unpaidBalance) {
    if (!enabled) return false;
    final orders = maxUnpaidOrders;
    final amount = maxUnpaidAmount;
    return (orders != null && unpaidCount >= orders) ||
           (amount != null && unpaidBalance >= amount);
  }
}
