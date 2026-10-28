import 'package:web/web.dart' as web;

/// Google Maps search URL for a delivery address (no API key needed).
String googleMapsUrl(String address) =>
    'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(address.trim())}';

/// Google Maps URL for exact coordinates.
String googleMapsCoordUrl(double lat, double lng) =>
    'https://www.google.com/maps?q=$lat,$lng';

/// Opens the address in Google Maps in a new tab (staff riders).
void openInGoogleMaps(String address) {
  if (address.trim().isEmpty) return;
  web.window.open(googleMapsUrl(address), '_blank', 'noopener');
}

/// Opens lat/lng coordinates in Google Maps in a new tab (when available).
void openInGoogleMapsCoords(double lat, double lng) {
  web.window.open(googleMapsCoordUrl(lat, lng), '_blank', 'noopener');
}

/// Opens coordinates when present, otherwise falls back to address search.
void openBestMapsLink({
  required String address,
  double? lat,
  double? lng,
}) {
  if (lat != null && lng != null) {
    openInGoogleMapsCoords(lat, lng);
  } else if (address.trim().isNotEmpty) {
    openInGoogleMaps(address);
  }
}

/// Pick-up / walk-in placeholders have no street address to map.
bool hasMappableAddress(String type, String address) =>
    type == 'Delivery' &&
    address.trim().isNotEmpty &&
    !address.startsWith('Pick-up') &&
    !address.startsWith('Walk-in');
