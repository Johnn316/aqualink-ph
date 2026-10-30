import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_application_1/core/services/session_service.dart';

class AdminSecurityService {
  static HttpsCallable get _manageStaff => FirebaseFunctions.instanceFor(
    region: 'asia-southeast1',
  ).httpsCallable('manageStaffAccount');

  static Future<void> manageStaffAccount({
    required String uid,
    required String action,
    Object? value,
  }) async {
    await _manageStaff.call(
      SessionService.stamp({
        'uid': uid,
        'action': action,
      'value': ?value,
      }),
    );
  }

  static Future<void> updateBranding({
    required String stationName,
    required String stationTagline,
  }) async {
    final callable = FirebaseFunctions.instanceFor(
      region: 'asia-southeast1',
    ).httpsCallable('updateBranding');
    await callable.call(
      SessionService.stamp({
        'stationName': stationName,
        'stationTagline': stationTagline,
      }),
    );
  }
}
