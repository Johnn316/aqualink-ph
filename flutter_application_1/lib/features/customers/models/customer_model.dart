class CustomerModel {
  final String? id;
  final String fullName;
  final String contact;
  final String address;
  final String type;
  final bool verified;
  final DateTime? createdAt;

  CustomerModel({
    this.id,
    required this.fullName,
    required this.contact,
    required this.address,
    this.type = 'Regular',
    this.verified = false,
    this.createdAt,
  });

  Map<String, dynamic> toMap() => {
    'fullName':  fullName,
    'contact':   contact,
    'address':   address,
    'type':      type,
    'verified':  verified,
  };

  factory CustomerModel.fromMap(String id, Map<String, dynamic> map) => CustomerModel(
    id:       id,
    fullName: map['fullName'] ?? '',
    contact:  map['contact']  ?? '',
    address:  map['address']  ?? '',
    type:     map['type']     ?? 'Regular',
    verified: map['verified'] as bool? ?? false,
  );
}
