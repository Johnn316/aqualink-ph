class CustomerModel {
  final String? id;
  final String fullName;
  final String firstName;
  final String lastName;
  final String contact;
  final String address;
  final String type;
  final bool verified;
  final DateTime? createdAt;

  String get customerCode {
    if (id == null) return '';
    return 'AQ-${(id!.length >= 6 ? id!.substring(0, 6) : id!).toUpperCase()}';
  }

  static String codeFromId(String? id) {
    if (id == null || id.isEmpty) return '';
    return 'AQ-${(id.length >= 6 ? id.substring(0, 6) : id).toUpperCase()}';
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
    this.createdAt,
  });

  Map<String, dynamic> toMap() => {
    'fullName':  fullName,
    'firstName': firstName,
    'lastName':  lastName,
    'contact':   contact,
    'address':   address,
    'type':      type,
    'verified':  verified,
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
      type:      (map['type']     ?? 'Regular') as String,
      verified:  map['verified']  as bool? ?? false,
    );
  }
}
