class StampCosts {
  final int smallBottle500ml;
  final int largeBottle1L;
  final int halfRefill;
  final int refill;
  final int newGallon;

  const StampCosts({
    required this.smallBottle500ml,
    required this.largeBottle1L,
    required this.halfRefill,
    required this.refill,
    required this.newGallon,
  });

  static StampCosts defaults() => const StampCosts(
    smallBottle500ml: 15,
    largeBottle1L:    25,
    halfRefill:       30,
    refill:           50,
    newGallon:        350,
  );

  factory StampCosts.fromMap(Map<String, dynamic> map) => StampCosts(
    smallBottle500ml: (map['smallBottle500ml'] as num?)?.toInt() ?? 15,
    largeBottle1L:    (map['largeBottle1L']    as num?)?.toInt() ?? 25,
    halfRefill:       (map['halfRefill']       as num?)?.toInt() ?? 30,
    refill:           (map['refill']           as num?)?.toInt() ?? 50,
    newGallon:        (map['newGallon']        as num?)?.toInt() ?? 350,
  );

  Map<String, dynamic> toMap() => {
    'smallBottle500ml': smallBottle500ml,
    'largeBottle1L':    largeBottle1L,
    'halfRefill':       halfRefill,
    'refill':           refill,
    'newGallon':        newGallon,
  };

  int costFor(String rewardName) => switch (rewardName) {
    'Small Bottle 500ml' => smallBottle500ml,
    'Large Bottle 1L'    => largeBottle1L,
    'Half Refill'        => halfRefill,
    'Refill'             => refill,
    'New Gallon'         => newGallon,
    _                    => 0,
  };
}
