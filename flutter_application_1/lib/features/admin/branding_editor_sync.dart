import 'package:flutter_application_1/core/services/branding_lifecycle.dart';

const adminBrandingScopeDescription =
    'Station name and tagline appear in supported signed-in headers, '
    'navigation, and receipts.';

/// Protects an unsaved Admin branding draft from realtime replacements.
class BrandingEditorSync {
  bool _dirty = false;

  bool get isDirty => _dirty;

  void markEdited() => _dirty = true;
  void markSaved() => _dirty = false;

  bool shouldApply(BrandingLoadState state) =>
      state == BrandingLoadState.ready && !_dirty;

  bool shouldClear(BrandingLoadState state) =>
      state == BrandingLoadState.fallback && !_dirty;
}
