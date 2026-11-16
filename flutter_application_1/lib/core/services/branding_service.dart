import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_application_1/core/services/admin_security_service.dart';
import 'package:flutter_application_1/core/services/branding_lifecycle.dart';

export 'branding_lifecycle.dart';

/// Exposes authenticated, shared station branding throughout the app.
class BrandingService {
  static final BrandingLifecycleController _controller =
      BrandingLifecycleController(
        authChanges: FirebaseAuth.instance.authStateChanges().map(
          (user) => user?.uid,
        ),
        brandingSnapshots: () => FirebaseFirestore.instance
            .doc('config/branding')
            .snapshots()
            .map((snapshot) => snapshot.data() ?? <String, dynamic>{}),
        isPermissionDenied: (error) =>
            error is FirebaseException && error.code == 'permission-denied',
      );

  static String get stationName => _controller.stationName;
  static String get stationTagline => _controller.stationTagline;
  static String get fullName => _controller.fullName;
  static BrandingLoadState get loadState => _controller.state;
  static Object? get loadError => _controller.loadError;
  static bool get hasRemoteBranding => _controller.hasRemoteBranding;
  static ChangeNotifier get notifier => _controller;

  static void start() => _controller.start();
  static void retry() => _controller.retry();
  static void stop() => _controller.stop();

  static Future<void> save({
    required String stationName,
    required String stationTagline,
  }) => AdminSecurityService.updateBranding(
    stationName: stationName.trim(),
    stationTagline: stationTagline.trim(),
  );
}
