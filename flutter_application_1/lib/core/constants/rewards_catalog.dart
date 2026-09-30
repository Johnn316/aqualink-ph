import 'package:flutter_application_1/core/constants/product_catalog.dart';

class RewardItem {
  final String name;
  final int pointsCost;
  final double price;

  const RewardItem({
    required this.name,
    required this.pointsCost,
    required this.price,
  });
}

// Points cost = price × 10. Return rate: ₱1 = 1 pt earned; 10 pts = ₱1 value (~10% back).
const kRewardCatalog = [
  RewardItem(name: 'Small Bottle 500ml', pointsCost: 120,  price: kPriceSmallBottle),
  RewardItem(name: 'Large Bottle 1L',    pointsCost: 170,  price: kPriceLargeBottle),
  RewardItem(name: 'Half Refill',        pointsCost: 200,  price: kPriceHalfRefill),
  RewardItem(name: 'Refill',             pointsCost: 350,  price: kPriceRefill),
  RewardItem(name: 'New Gallon',         pointsCost: 2500, price: kPriceNewGallon),
];
