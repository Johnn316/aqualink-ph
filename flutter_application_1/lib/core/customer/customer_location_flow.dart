typedef CustomerLocation = ({double lat, double lng, double accuracy});

class CustomerLocationFlow {
  const CustomerLocationFlow._();

  /// Field-limited profile patch; callers may add only metadata such as
  /// `updatedAt`. It intentionally cannot replace address or identity fields.
  static Map<String, double> profileFields(CustomerLocation location) => {
    'lat': location.lat,
    'lng': location.lng,
    'locationAccuracy': location.accuracy,
  };

  /// Gets one location, persists it, then reads it back. Success is returned
  /// only after the persisted coordinates match the captured coordinates.
  static Future<CustomerLocation> capturePersistAndVerify({
    required Future<CustomerLocation> Function() locate,
    required Future<void> Function(CustomerLocation location) persist,
    required Future<CustomerLocation?> Function() readBack,
  }) async {
    final location = await locate();
    await persist(location);
    final saved = await readBack();
    if (saved == null ||
        saved.lat != location.lat ||
        saved.lng != location.lng ||
        saved.accuracy != location.accuracy) {
      throw StateError('Location could not be verified after saving.');
    }
    return saved;
  }
}
