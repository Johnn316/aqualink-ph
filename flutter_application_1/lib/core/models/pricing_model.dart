import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/product_catalog.dart';

class PricingModel {
  final double refillPrice;
  final double halfRefillPrice;
  final double newGallonPrice;
  final double largeBottlePrice;
  final double smallBottlePrice;
  // Max change rider carries per order-total tier (admin-configurable).
  // Tier thresholds are fixed: <₱100, ₱100–₱999, ₱1,000+.
  final double changeCap1; // max change for orders < ₱100
  final double changeCap2; // max change for orders ₱100–₱999
  final double changeCap3; // max change for orders ₱1,000+
  final DateTime? updatedAt;
  final String? updatedBy;
  final String? updatedByName;

  const PricingModel({
    required this.refillPrice,
    required this.halfRefillPrice,
    required this.newGallonPrice,
    required this.largeBottlePrice,
    required this.smallBottlePrice,
    this.changeCap1 = 100,
    this.changeCap2 = 500,
    this.changeCap3 = 1000,
    this.updatedAt,
    this.updatedBy,
    this.updatedByName,
  });

  factory PricingModel.defaults() => const PricingModel(
    refillPrice:      kPriceRefill,
    halfRefillPrice:  kPriceHalfRefill,
    newGallonPrice:   kPriceNewGallon,
    largeBottlePrice: kPriceLargeBottle,
    smallBottlePrice: kPriceSmallBottle,
  );

  factory PricingModel.fromMap(Map<String, dynamic> d) => PricingModel(
    refillPrice:      (d['refillPrice']      as num?)?.toDouble() ?? kPriceRefill,
    halfRefillPrice:  (d['halfRefillPrice']  as num?)?.toDouble() ?? kPriceHalfRefill,
    newGallonPrice:   (d['newGallonPrice']   as num?)?.toDouble() ?? kPriceNewGallon,
    largeBottlePrice: (d['largeBottlePrice'] as num?)?.toDouble() ?? kPriceLargeBottle,
    smallBottlePrice: (d['smallBottlePrice'] as num?)?.toDouble() ?? kPriceSmallBottle,
    changeCap1:       (d['changeCap1']       as num?)?.toDouble() ?? 100,
    changeCap2:       (d['changeCap2']       as num?)?.toDouble() ?? 500,
    changeCap3:       (d['changeCap3']       as num?)?.toDouble() ?? 1000,
    updatedAt:     (d['updatedAt']     as Timestamp?)?.toDate(),
    updatedBy:      d['updatedBy']      as String?,
    updatedByName:  d['updatedByName']  as String?,
  );

  /// Returns the maximum change the rider should carry for [orderTotal].
  double getChangeCap(double orderTotal) {
    if (orderTotal < 100) return changeCap1;
    if (orderTotal < 1000) return changeCap2;
    return changeCap3;
  }

  /// Maximum cash the customer may tender: total + allowed change.
  double getMaxTender(double orderTotal) => orderTotal + getChangeCap(orderTotal);

  double priceForReward(String name) => switch (name) {
    'Small Bottle 500ml' => smallBottlePrice,
    'Large Bottle 1L'    => largeBottlePrice,
    'Half Refill'        => halfRefillPrice,
    'Refill'             => refillPrice,
    'New Gallon'         => newGallonPrice,
    _                    => 0,
  };
}
