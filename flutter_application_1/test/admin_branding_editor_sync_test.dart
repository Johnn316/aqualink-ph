import 'package:flutter_application_1/core/services/branding_lifecycle.dart';
import 'package:flutter_application_1/features/admin/branding_editor_sync.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BrandingEditorSync', () {
    test('accepts the first confirmed remote branding values', () {
      final sync = BrandingEditorSync();

      expect(sync.shouldApply(BrandingLoadState.loading), isFalse);
      expect(sync.shouldApply(BrandingLoadState.fallback), isFalse);
      expect(sync.shouldClear(BrandingLoadState.fallback), isTrue);
      expect(sync.shouldApply(BrandingLoadState.error), isFalse);
      expect(sync.shouldApply(BrandingLoadState.ready), isTrue);
    });

    test('does not overwrite an unsaved draft', () {
      final sync = BrandingEditorSync()..markEdited();

      expect(sync.isDirty, isTrue);
      expect(sync.shouldApply(BrandingLoadState.ready), isFalse);
      expect(sync.shouldClear(BrandingLoadState.fallback), isFalse);
    });

    test('can synchronize again after a successful save', () {
      final sync = BrandingEditorSync()
        ..markEdited()
        ..markSaved();

      expect(sync.isDirty, isFalse);
      expect(sync.shouldApply(BrandingLoadState.ready), isTrue);
    });
  });
}
