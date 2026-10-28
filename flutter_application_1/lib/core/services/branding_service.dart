import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

/// Streams config/branding and exposes the station name / tagline.
/// Used throughout the app instead of hardcoded "Edelycalie" strings.
/// Falls back to the default name if Firestore is unavailable.
class BrandingService {
  static const _defaultName    = 'Edelycalie';
  static const _defaultTagline = 'Water Refilling Station';

  static String _name    = _defaultName;
  static String _tagline = _defaultTagline;

  static String get stationName    => _name.isNotEmpty    ? _name    : _defaultName;
  static String get stationTagline => _tagline.isNotEmpty ? _tagline : _defaultTagline;
  static String get fullName       => '$stationName $stationTagline';

  static StreamSubscription<DocumentSnapshot>? _sub;
  static final notifier = ChangeNotifier();

  static void start() {
    _sub ??= FirebaseFirestore.instance
        .doc('config/branding')
        .snapshots()
        .listen((snap) {
      final data   = snap.data() ?? <String, dynamic>{};
      final name   = (data['stationName']    as String? ?? '').trim();
      final tagline = (data['stationTagline'] as String? ?? '').trim();
      if (name != _name || tagline != _tagline) {
        _name    = name;
        _tagline = tagline;
        // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
        notifier.notifyListeners();
      }
    });
  }

  static void stop() {
    _sub?.cancel();
    _sub = null;
  }

  static Future<void> save({
    required String stationName,
    required String stationTagline,
  }) =>
      FirebaseFirestore.instance.doc('config/branding').set({
        'stationName':    stationName.trim(),
        'stationTagline': stationTagline.trim(),
        'updatedAt':      FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
}
