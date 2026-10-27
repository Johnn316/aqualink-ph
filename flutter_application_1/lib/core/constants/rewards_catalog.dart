import 'package:flutter_application_1/core/constants/product_catalog.dart';

class RewardItem {
  final String name;
  final double price;

  const RewardItem({
    required this.name,
    required this.price,
  });
}

const kRewardCatalog = [
  RewardItem(name: 'Small Bottle 500ml', price: kPriceSmallBottle),
  RewardItem(name: 'Large Bottle 1L',    price: kPriceLargeBottle),
  RewardItem(name: 'Half Refill',        price: kPriceHalfRefill),
  RewardItem(name: 'Refill',             price: kPriceRefill),
  RewardItem(name: 'New Gallon',         price: kPriceNewGallon),
];
