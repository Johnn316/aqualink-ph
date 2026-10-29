import 'dart:async';
import 'dart:js_interop';
import 'package:web/web.dart' as web;

typedef GeoResult = ({double lat, double lng, double accuracy});

/// Gets the device's current position once via the browser Geolocation API.
/// Throws a String error message on failure or denial.
Future<GeoResult> getCurrentLocation() {
  if (!web.window.isSecureContext) {
    return Future.error(
      'Location requires a secure connection (HTTPS). Enter your address manually or reopen the secure site.',
    );
  }
  final completer = Completer<GeoResult>();

  void onSuccess(web.GeolocationPosition pos) {
    if (completer.isCompleted) return;
    completer.complete((
      lat: pos.coords.latitude,
      lng: pos.coords.longitude,
      accuracy: pos.coords.accuracy,
    ));
  }

  void onError(web.GeolocationPositionError err) {
    if (completer.isCompleted) return;
    final msg = switch (err.code) {
      1 =>
        'Location access denied. Please allow location in your browser settings.',
      2 => 'Location unavailable. Check your connection and try again.',
      3 => 'Location request timed out. Please try again.',
      _ => 'Could not get your location.',
    };
    completer.completeError(msg);
  }

  web.window.navigator.geolocation.getCurrentPosition(
    onSuccess.toJS,
    onError.toJS,
  );

  return completer.future.timeout(
    const Duration(seconds: 15),
    onTimeout: () =>
        throw 'Location request timed out. Please try again or enter your address manually.',
  );
}
