import 'package:cloud_firestore/cloud_firestore.dart';

class CustomerModel {
  final String? id;
  final String fullName;
  final String firstName;
  final String lastName;
  final String contact;
  final String address;
  final String type;
  final bool verified;
  final bool blocked;
  final String email;
  final DateTime? createdAt;
  final DateTime? termsAcceptedAt;
  final int    stamps;
  // Maintained by the recomputeUnpaidBalance Cloud Function — never written by clients.
  final int    unpaidCount;
  final double unpaidBalance;
  // Household membership — set by Cloud Functions only.
  final String householdId;    // '' when not in a household
  final String householdRole;  // 'owner' | 'member' | ''
  final String householdName;  // denormalized for display; '' when not in a household
  // Legacy coordinates remain readable for historical records only.
  final double? lat;
  final double? lng;
  final double? locationAccuracy;  // metres
  final String landmark;           // ≤100 chars, '' when not set

  String get customerCode => codeFromId(id);

  /// FNV-1a 32-bit hash of the full doc ID → 6-char base-36 uppercase.
  /// Different doc IDs always produce different-looking codes regardless of
  /// whether IDs share a prefix (e.g. all starting with "DEMO_C").
  static String codeFromId(String? id) {
    if (id == null || id.isEmpty) return '';
    int h = 2166136261; // FNV-1a 32-bit offset basis
    for (final c in id.runes) {
      h ^= c;
      h = (h * 16777619) & 0xFFFFFFFF; // FNV prime, keep 32-bit
    }
    // Encode as 6 base-36 digits (always exactly 6 chars)
    const alpha = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    final buf   = List<String>.filled(6, '0');
    int n = h % 2176782336; // 36^6
    for (int i = 5; i >= 0; i--) {
      buf[i] = alpha[n % 36];
      n ~/= 36;
    }
    return 'AQ-${buf.join()}';
  }

  static String subLine(String? customerId, String contact) {
    final code   = codeFromId(customerId);
    final digits = contact.replaceAll(RegExp(r'[^\d]'), '');
    final l4     = digits.length >= 4
        ? '•••• ${digits.substring(digits.length - 4)}'
        : '';
    if (code.isEmpty && l4.isEmpty) return '';
    if (l4.isEmpty) return code;
    if (code.isEmpty) return l4;
    return '$code · $l4';
  }

  CustomerModel({
    this.id,
    required this.fullName,
    this.firstName = '',
    this.lastName  = '',
    required this.contact,
    required this.address,
    this.type = 'Regular',
    this.verified = false,
    this.blocked  = false,
    this.email    = '',
    this.createdAt,
    this.termsAcceptedAt,
    this.stamps        = 0,
    this.unpaidCount   = 0,
    this.unpaidBalance = 0,
    this.householdId   = '',
    this.householdRole = '',
    this.householdName = '',
    this.lat,
    this.lng,
    this.locationAccuracy,
    this.landmark = '',
  });

  Map<String, dynamic> toMap() => {
    'fullName':  fullName,
    'firstName': firstName,
    'lastName':  lastName,
    'contact':   contact,
    'address':   address,
    'landmark':  landmark,
    'type':      type,
    'verified':  verified,
    'blocked':   blocked,
    'email':     email,
  };

  factory CustomerModel.fromMap(String id, Map<String, dynamic> map) {
    final full = (map['fullName'] ?? '') as String;
    final fn   = (map['firstName'] ?? '') as String;
    final ln   = (map['lastName']  ?? '') as String;
    final String firstName, lastName;
    if (fn.isNotEmpty || ln.isNotEmpty) {
      firstName = fn;
      lastName  = ln;
    } else {
      final idx = full.lastIndexOf(' ');
      firstName = idx >= 0 ? full.substring(0, idx).trim() : full.trim();
      lastName  = idx >= 0 ? full.substring(idx + 1).trim() : '';
    }
    return CustomerModel(
      id:        id,
      fullName:  full,
      firstName: firstName,
      lastName:  lastName,
      contact:   (map['contact']  ?? '') as String,
      address:   (map['address']  ?? '') as String,
      type:            (map['type']     ?? 'Regular') as String,
      verified:        map['verified']  as bool? ?? false,
      blocked:         map['blocked']   as bool? ?? false,
      email:           (map['email']    ?? '') as String,
      createdAt:       (map['createdAt']       as Timestamp?)?.toDate(),
      termsAcceptedAt: (map['termsAcceptedAt'] as Timestamp?)?.toDate(),
      stamps:          (map['stamps']          as num?)?.toInt()    ?? 0,
      unpaidCount:     (map['unpaidCount']     as num?)?.toInt()    ?? 0,
      unpaidBalance:   (map['unpaidBalance']   as num?)?.toDouble() ?? 0,
      householdId:     (map['householdId']     as String?) ?? '',
      householdRole:   (map['householdRole']   as String?) ?? '',
      householdName:   (map['householdName']   as String?) ?? '',
      lat:             (map['lat']             as num?)?.toDouble(),
      lng:             (map['lng']             as num?)?.toDouble(),
      locationAccuracy:(map['locationAccuracy'] as num?)?.toDouble(),
      landmark:        (map['landmark']        as String?) ?? '',
    );
  }
}
