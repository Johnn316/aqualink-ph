import 'dart:async';
import 'dart:js_interop';
import 'package:web/web.dart' as web;

typedef GeoResult = ({double lat, double lng, double accuracy});

/// Gets the device's current position once via the browser Geolocation API.
/// Throws a String error message on failure or denial.
Future<GeoResult> getCurrentLocation() {
  final completer = Completer<GeoResult>();

  void onSuccess(web.GeolocationPosition pos) {
    completer.complete((
      lat:      pos.coords.latitude,
      lng:      pos.coords.longitude,
      accuracy: pos.coords.accuracy,
    ));
  }

  void onError(web.GeolocationPositionError err) {
    final msg = switch (err.code) {
      1 => 'Location access denied. Please allow location in your browser settings.',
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

  return completer.future;
}
