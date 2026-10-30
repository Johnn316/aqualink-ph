class DeliveryAddress {
  const DeliveryAddress._();

  static const int maxAddressLength = 200;
  static const int maxLandmarkLength = 100;

  static String? validateAddress(String? value) {
    final address = value?.trim() ?? '';
    if (address.isEmpty) return 'Complete delivery address is required.';
    if (address.length > maxAddressLength) {
      return 'Delivery address must be $maxAddressLength characters or fewer.';
    }
    return null;
  }

  static String? validateLandmark(String? value) {
    final landmark = value?.trim() ?? '';
    if (landmark.length > maxLandmarkLength) {
      return 'Landmark or directions must be $maxLandmarkLength characters or fewer.';
    }
    return null;
  }

  /// Creates the values copied to an order. The returned map is independent
  /// from later profile edits, so historical orders retain their delivery
  /// instructions exactly as submitted.
  static Map<String, String> orderSnapshot({
    required String address,
    required String landmark,
  }) => Map<String, String>.unmodifiable({
    'address': address.trim(),
    if (landmark.trim().isNotEmpty) 'landmark': landmark.trim(),
  });
}
