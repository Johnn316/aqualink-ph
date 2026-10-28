import 'package:web/web.dart' as web;

/// Google Maps search URL for a delivery address (no API key needed).
String googleMapsUrl(String address) =>
    'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(address.trim())}';

/// Opens the address in Google Maps in a new tab (staff riders).
void openInGoogleMaps(String address) {
  if (address.trim().isEmpty) return;
  web.window.open(googleMapsUrl(address), '_blank', 'noopener');
}

/// Pick-up / walk-in placeholders have no street address to map.
bool hasMappableAddress(String type, String address) =>
    type == 'Delivery' &&
    address.trim().isNotEmpty &&
    !address.startsWith('Pick-up') &&
    !address.startsWith('Walk-in');
