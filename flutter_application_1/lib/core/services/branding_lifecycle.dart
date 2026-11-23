import 'dart:async';

import 'package:flutter/foundation.dart';

enum BrandingLoadState { signedOut, loading, ready, fallback, error }

typedef BrandingStreamFactory = Stream<Map<String, dynamic>> Function();
typedef BrandingPermissionErrorTest = bool Function(Object error);

/// Authentication-aware state machine for the shared station branding.
///
/// Firebase-specific adapters live in [BrandingService], which keeps this
/// lifecycle deterministic and testable without a web or Firebase runtime.
class BrandingLifecycleController extends ChangeNotifier {
  BrandingLifecycleController({
    required Stream<String?> authChanges,
    required BrandingStreamFactory brandingSnapshots,
    BrandingPermissionErrorTest? isPermissionDenied,
    this.retryDelay = const Duration(seconds: 2),
  }) : _authChanges = authChanges,
       _brandingSnapshots = brandingSnapshots,
       _isPermissionDenied = isPermissionDenied ?? ((_) => false);

  static const defaultName = 'Edelycalie';
  static const defaultTagline = 'Water Refilling Station';
  static const _maxAutomaticRetries = 3;

  final Stream<String?> _authChanges;
  final BrandingStreamFactory _brandingSnapshots;
  final BrandingPermissionErrorTest _isPermissionDenied;
  final Duration retryDelay;

  StreamSubscription<String?>? _authSubscription;
  StreamSubscription<Map<String, dynamic>>? _brandingSubscription;
  Timer? _retryTimer;
  String? _activeUid;
  int _generation = 0;
  int _retryAttempt = 0;
  bool _started = false;
  bool _hasConfirmedBranding = false;

  String _stationName = defaultName;
  String _stationTagline = defaultTagline;
  BrandingLoadState _state = BrandingLoadState.signedOut;
  Object? _loadError;

  String get stationName => _stationName;
  String get stationTagline => _stationTagline;
  String get fullName => '$stationName $stationTagline';
  BrandingLoadState get state => _state;
  Object? get loadError => _loadError;
  bool get hasRemoteBranding => _hasConfirmedBranding;

  void start() {
    if (_started) return;
    _started = true;
    _authSubscription = _authChanges.listen(
      _onAuthChanged,
      onError: (Object error) {
        if (!_started) return;
        _cancelBranding();
        _activeUid = null;
        _setFallback(BrandingLoadState.error, error: error);
      },
    );
  }

  void _onAuthChanged(String? uid) {
    if (!_started) return;
    if (uid == null || uid.isEmpty) {
      _activeUid = null;
      _cancelBranding();
      _retryAttempt = 0;
      _setFallback(BrandingLoadState.signedOut);
      return;
    }

    if (_activeUid == uid && _brandingSubscription != null) return;
    final accountChanged = _activeUid != uid;
    _activeUid = uid;
    _cancelBranding();
    _retryAttempt = 0;
    if (accountChanged) _clearIdentity();
    _listenToBranding();
  }

  void _listenToBranding() {
    if (_activeUid == null || !_started || _brandingSubscription != null) {
      return;
    }
    _retryTimer?.cancel();
    _retryTimer = null;
    final generation = ++_generation;
    _setState(BrandingLoadState.loading);
    _brandingSubscription = _brandingSnapshots().listen(
      (data) {
        if (generation != _generation || _activeUid == null) return;
        final name = (data['stationName'] as String? ?? '').trim();
        final tagline = (data['stationTagline'] as String? ?? '').trim();
        _retryAttempt = 0;
        if (name.isEmpty) {
          _setFallback(BrandingLoadState.fallback);
          return;
        }
        _stationName = name;
        _stationTagline = tagline.isEmpty ? defaultTagline : tagline;
        _hasConfirmedBranding = true;
        _loadError = null;
        _setState(BrandingLoadState.ready);
      },
      onError: (Object error) {
        if (generation != _generation) return;
        _brandingSubscription = null;
        final permissionDenied = _isPermissionDenied(error);
        if (permissionDenied || !_hasConfirmedBranding) {
          _setFallback(BrandingLoadState.error, error: error);
        } else {
          _loadError = error;
          _setState(BrandingLoadState.error);
        }
        if (!permissionDenied && _retryAttempt < _maxAutomaticRetries) {
          final delay = retryDelay * (1 << _retryAttempt);
          _retryAttempt++;
          _retryTimer?.cancel();
          _retryTimer = Timer(delay, _listenToBranding);
        }
      },
      cancelOnError: true,
    );
  }

  void retry() {
    if (_activeUid == null || !_started) return;
    _cancelBranding();
    _retryAttempt = 0;
    _listenToBranding();
  }

  void _setFallback(BrandingLoadState state, {Object? error}) {
    _clearIdentity();
    _loadError = error;
    _setState(state);
  }

  void _clearIdentity() {
    _stationName = defaultName;
    _stationTagline = defaultTagline;
    _hasConfirmedBranding = false;
    _loadError = null;
  }

  void _setState(BrandingLoadState value) {
    _state = value;
    notifyListeners();
  }

  void _cancelBranding() {
    _generation++;
    _retryTimer?.cancel();
    _retryTimer = null;
    final subscription = _brandingSubscription;
    _brandingSubscription = null;
    unawaited(subscription?.cancel());
  }

  void stop() {
    if (!_started) return;
    _started = false;
    final authSubscription = _authSubscription;
    _authSubscription = null;
    unawaited(authSubscription?.cancel());
    _cancelBranding();
    _activeUid = null;
    _retryAttempt = 0;
    _setFallback(BrandingLoadState.signedOut);
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
