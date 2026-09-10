import 'package:cloud_firestore/cloud_firestore.dart';

class InventoryModel {
  final String? id;
  final String name;
  final String category;   // 'Gallon' | 'Supply' | 'Material'
  final String unit;       // 'pcs' | 'L' | 'rolls'
  final int total;
  final int available;
  final int outInUse;
  final int damaged;
  final int reorderLevel;
  final DateTime? updatedAt;

  const InventoryModel({
    this.id,
    required this.name,
    required this.category,
    required this.unit,
    required this.total,
    required this.available,
    required this.outInUse,
    required this.damaged,
    required this.reorderLevel,
    this.updatedAt,
  });

  String get status {
    if (available <= 0) return 'Out';
    if (available <= reorderLevel) return 'Low';
    return 'OK';
  }

  bool get isLowOrOut => status == 'Low' || status == 'Out';

  factory InventoryModel.fromMap(String id, Map<String, dynamic> d) => InventoryModel(
    id:           id,
    name:         d['name']         as String? ?? '',
    category:     d['category']     as String? ?? 'Material',
    unit:         d['unit']         as String? ?? 'pcs',
    total:        d['total']        as int?    ?? 0,
    available:    d['available']    as int?    ?? 0,
    outInUse:     d['outInUse']     as int?    ?? 0,
    damaged:      d['damaged']      as int?    ?? 0,
    reorderLevel: d['reorderLevel'] as int?    ?? 10,
    updatedAt: (d['updatedAt'] as Timestamp?)?.toDate(),
  );

  Map<String, dynamic> toMap() => {
    'name':         name,
    'category':     category,
    'unit':         unit,
    'total':        total,
    'available':    available,
    'outInUse':     outInUse,
    'damaged':      damaged,
    'reorderLevel': reorderLevel,
  };
}

// Default items to seed if inventory is empty
const kDefaultInventoryItems = [
  {
    'name': '5-Gallon Container', 'category': 'Gallon',   'unit': 'pcs',
    'total': 200, 'available': 110, 'outInUse': 80, 'damaged': 10, 'reorderLevel': 30,
  },
  {
    'name': 'Slim Gallon',        'category': 'Gallon',   'unit': 'pcs',
    'total': 40,  'available': 20, 'outInUse': 18,  'damaged': 2,  'reorderLevel': 10,
  },
  {
    'name': 'Purified Water',     'category': 'Supply',   'unit': 'L',
    'total': 500, 'available': 320,'outInUse': 0,   'damaged': 0,  'reorderLevel': 100,
  },
  {
    'name': 'Bottle Caps',        'category': 'Material', 'unit': 'pcs',
    'total': 1000,'available': 45, 'outInUse': 0,   'damaged': 0,  'reorderLevel': 100,
  },
  {
    'name': 'Shrink Wrap',        'category': 'Material', 'unit': 'rolls',
    'total': 200, 'available': 12, 'outInUse': 0,   'damaged': 0,  'reorderLevel': 50,
  },
  {
    'name': 'Large Bottle 1L',    'category': 'Supply',   'unit': 'pcs',
    'total': 100, 'available': 80, 'outInUse': 0,   'damaged': 0,  'reorderLevel': 20,
  },
  {
    'name': 'Small Bottle 500ml', 'category': 'Supply',   'unit': 'pcs',
    'total': 200, 'available': 150,'outInUse': 0,   'damaged': 0,  'reorderLevel': 30,
  },
];
