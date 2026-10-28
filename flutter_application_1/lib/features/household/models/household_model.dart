import 'package:cloud_firestore/cloud_firestore.dart';

class HouseholdModel {
  final String id;
  final String name;
  final String ownerUid;
  final List<String> memberUids;
  final String address;
  final DateTime? createdAt;
  final int    unpaidCount;
  final double unpaidBalance;

  const HouseholdModel({
    required this.id,
    required this.name,
    required this.ownerUid,
    required this.memberUids,
    required this.address,
    this.createdAt,
    this.unpaidCount   = 0,
    this.unpaidBalance = 0,
  });

  factory HouseholdModel.fromMap(String id, Map<String, dynamic> d) =>
      HouseholdModel(
        id:            id,
        name:          d['name']     as String? ?? '',
        ownerUid:      d['ownerUid'] as String? ?? '',
        memberUids:    (d['memberUids'] as List<dynamic>? ?? []).cast<String>(),
        address:       d['address']  as String? ?? '',
        createdAt:     (d['createdAt'] as Timestamp?)?.toDate(),
        unpaidCount:   (d['unpaidCount']   as num?)?.toInt()    ?? 0,
        unpaidBalance: (d['unpaidBalance'] as num?)?.toDouble() ?? 0,
      );
}

class HouseholdRequestModel {
  final String uid;
  final String name;
  final String contact;
  final String status; // 'pending' | 'approved' | 'declined'
  final DateTime? createdAt;
  /// Requester's own solo household, dissolved on approval ('' if none).
  final String leavingHouseholdId;

  const HouseholdRequestModel({
    required this.uid,
    required this.name,
    required this.contact,
    required this.status,
    this.createdAt,
    this.leavingHouseholdId = '',
  });

  factory HouseholdRequestModel.fromMap(String uid, Map<String, dynamic> d) =>
      HouseholdRequestModel(
        uid:       uid,
        name:      d['name']    as String? ?? '',
        contact:   d['contact'] as String? ?? '',
        status:    d['status']  as String? ?? 'pending',
        createdAt: (d['createdAt'] as Timestamp?)?.toDate(),
        leavingHouseholdId: d['leavingHouseholdId'] as String? ?? '',
      );
}
