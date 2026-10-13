import 'package:cloud_firestore/cloud_firestore.dart';

class GallonModel {
  final String? id;
  final String gallonCode;
  final String qrCode;
  final String customerId;
  final String customerName;
  final String status;
  final int fillCount;
  final String condition;
  final bool printed;
  final DateTime? printedAt;

  GallonModel({
    this.id,
    required this.gallonCode,
    required this.qrCode,
    required this.customerId,
    required this.customerName,
    this.status = 'Available',
    this.fillCount = 0,
    this.condition = 'Good',
    this.printed = false,
    this.printedAt,
  });

  Map<String, dynamic> toMap() => {
    'gallonCode':   gallonCode,
    'qrCode':       qrCode,
    'customerId':   customerId,
    'customerName': customerName,
    'status':       status,
    'fillCount':    fillCount,
    'condition':    condition,
  };

  factory GallonModel.fromMap(String id, Map<String, dynamic> map) => GallonModel(
    id:           id,
    gallonCode:   map['gallonCode']   ?? '',
    qrCode:       map['qrCode']       ?? '',
    customerId:   map['customerId']   ?? '',
    customerName: map['customerName'] ?? '',
    status:       map['status']       ?? 'Available',
    fillCount:    map['fillCount']    ?? 0,
    condition:    map['condition']    ?? 'Good',
    printed:      map['printed']      as bool?     ?? false,
    printedAt:    (map['printedAt']   as Timestamp?)?.toDate(),
  );
}
