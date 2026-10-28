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
  /// Display info per member uid (server-maintained; may be missing for
  /// households created before it existed — see refreshHouseholdMembers).
  final Map<String, HouseholdMember> members;

  const HouseholdModel({
    required this.id,
    required this.name,
    required this.ownerUid,
    required this.memberUids,
    required this.address,
    this.createdAt,
    this.unpaidCount   = 0,
    this.unpaidBalance = 0,
    this.members       = const {},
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
        members: {
          for (final e in (d['members'] as Map<String, dynamic>? ?? {}).entries)
            if (e.value is Map)
              e.key: HouseholdMember.fromMap(
                  Map<String, dynamic>.from(e.value as Map)),
        },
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

class HouseholdMember {
  final String name;
  final String role; // 'owner' | 'member'
  final DateTime? joinedAt;

  const HouseholdMember({required this.name, required this.role, this.joinedAt});

  factory HouseholdMember.fromMap(Map<String, dynamic> d) => HouseholdMember(
        name:     d['name'] as String? ?? '',
        role:     d['role'] as String? ?? 'member',
        joinedAt: (d['joinedAt'] as Timestamp?)?.toDate(),
      );
}

/// customers/{uid}.joinRequest — the requester's view of their latest request.
class JoinRequestState {
  final String householdId;
  final String householdName;
  final String status; // 'pending' | 'approved' | 'declined'
  final DateTime? updatedAt;

  const JoinRequestState({
    required this.householdId,
    required this.householdName,
    required this.status,
    this.updatedAt,
  });

  static JoinRequestState? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final d = Map<String, dynamic>.from(raw);
    final hid = d['householdId'] as String? ?? '';
    if (hid.isEmpty) return null;
    return JoinRequestState(
      householdId:   hid,
      householdName: d['householdName'] as String? ?? '',
      status:        d['status'] as String? ?? 'pending',
      updatedAt:     (d['updatedAt'] as Timestamp?)?.toDate(),
    );
  }
}
