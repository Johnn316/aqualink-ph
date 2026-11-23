import 'package:flutter/foundation.dart';

String buildStaffBrowserTitle({
  required String stationName,
  required int notificationCount,
}) {
  final baseTitle = '$stationName · AquaLink PH';
  return notificationCount > 0 ? '($notificationCount) $baseTitle' : baseTitle;
}

/// Keeps the Staff/Admin browser title aligned with shared branding and
/// notification counts without owning another branding data subscription.
class StaffBrowserTitleSync {
  StaffBrowserTitleSync({
    required Listenable brandingNotifier,
    required String Function() stationName,
    required int Function() notificationCount,
    required void Function(String title) setTitle,
  }) : _brandingNotifier = brandingNotifier,
       _stationName = stationName,
       _notificationCount = notificationCount,
       _setTitle = setTitle;

  final Listenable _brandingNotifier;
  final String Function() _stationName;
  final int Function() _notificationCount;
  final void Function(String title) _setTitle;

  bool _started = false;
  String? _lastTitle;

  void start() {
    if (_started) return;
    _started = true;
    _brandingNotifier.addListener(_onBrandingChanged);
    update();
  }

  void update() {
    if (!_started) return;
    final title = buildStaffBrowserTitle(
      stationName: _stationName(),
      notificationCount: _notificationCount(),
    );
    if (title == _lastTitle) return;
    _lastTitle = title;
    _setTitle(title);
  }

  void _onBrandingChanged() => update();

  void dispose() {
    if (!_started) return;
    _started = false;
    _brandingNotifier.removeListener(_onBrandingChanged);
    _lastTitle = null;
  }
}
