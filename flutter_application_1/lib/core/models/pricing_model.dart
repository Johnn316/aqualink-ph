import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/product_catalog.dart';

class PricingModel {
  final double refillPrice;
  final double halfRefillPrice;
  final double newGallonPrice;
  final double largeBottlePrice;
  final double smallBottlePrice;
  final DateTime? updatedAt;
  final String? updatedBy;
  final String? updatedByName;

  const PricingModel({
    required this.refillPrice,
    required this.halfRefillPrice,
    required this.newGallonPrice,
    required this.largeBottlePrice,
    required this.smallBottlePrice,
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
    updatedAt:     (d['updatedAt']     as Timestamp?)?.toDate(),
    updatedBy:      d['updatedBy']      as String?,
    updatedByName:  d['updatedByName']  as String?,
  );

  double priceForReward(String name) => switch (name) {
    'Small Bottle 500ml' => smallBottlePrice,
    'Large Bottle 1L'    => largeBottlePrice,
    'Half Refill'        => halfRefillPrice,
    'Refill'             => refillPrice,
    'New Gallon'         => newGallonPrice,
    _                    => 0,
  };
}
