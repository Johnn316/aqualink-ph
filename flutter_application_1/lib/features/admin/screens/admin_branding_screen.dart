import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/branding_service.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/core/widgets/admin_reauthentication_dialog.dart';
import 'package:flutter_application_1/features/admin/branding_editor_sync.dart';

class AdminBrandingScreen extends StatefulWidget {
  const AdminBrandingScreen({super.key});

  @override
  State<AdminBrandingScreen> createState() => _AdminBrandingScreenState();
}

class _AdminBrandingScreenState extends State<AdminBrandingScreen> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _taglineCtrl;
  final BrandingEditorSync _editorSync = BrandingEditorSync();
  bool _saving  = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _nameCtrl = TextEditingController(
        text: BrandingService.hasRemoteBranding
            ? BrandingService.stationName : '');
    _taglineCtrl = TextEditingController(
        text: BrandingService.hasRemoteBranding
            ? BrandingService.stationTagline : '');
    BrandingService.notifier.addListener(_syncFromService);
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    BrandingService.notifier.removeListener(_syncFromService);
    _nameCtrl.dispose();
    _taglineCtrl.dispose();
    super.dispose();
  }

  void _onTheme() => setState(() {});

  void _syncFromService() {
    if (!mounted) return;
    if (_editorSync.shouldApply(BrandingService.loadState)) {
      _nameCtrl.text = BrandingService.stationName;
      _taglineCtrl.text = BrandingService.stationTagline;
    } else if (_editorSync.shouldClear(BrandingService.loadState)) {
      _nameCtrl.clear();
      _taglineCtrl.clear();
    }
    setState(() {});
  }

  void _markEdited(String _) {
    if (!_editorSync.isDirty) setState(_editorSync.markEdited);
  }

  bool get _canSave {
    final state = BrandingService.loadState;
    return !_saving && _nameCtrl.text.trim().isNotEmpty &&
        (state == BrandingLoadState.ready ||
         state == BrandingLoadState.fallback);
  }

  Future<void> _save() async {
    final name    = _nameCtrl.text.trim();
    final tagline = _taglineCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Station name cannot be empty.');
      return;
    }
    if (!await confirmAdministratorIdentity(context) || !mounted) return;
    setState(() { _saving = true; _error = null; });
    final messenger = ScaffoldMessenger.of(context);
    try {
      await BrandingService.save(stationName: name, stationTagline: tagline);
      if (mounted) {
        _editorSync.markSaved();
        messenger.showSnackBar(const SnackBar(content: Text('Branding saved.')));
      }
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Branding', style: AppTextStyles.heading1),
          const SizedBox(height: 4),
          Text('Replaces "Edelycalie" throughout the app.',
              style: AppTextStyles.bodySmall),
          const SizedBox(height: 16),
          _loadStatus(),
          const SizedBox(height: 16),

          _field(_nameCtrl,    'Station Name',    'e.g. Edelycalie'),
          const SizedBox(height: 12),
          _field(_taglineCtrl, 'Tagline / Type',  'e.g. Water Refilling Station'),
          const SizedBox(height: 20),

          if (_error != null) ...[
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.danger.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(_error!,
                  style: TextStyle(fontSize: 13, color: AppColors.danger)),
            ),
            const SizedBox(height: 12),
          ],
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _canSave ? _save : null,
              icon: _saving
                  ? const SizedBox(
                      width: 14, height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.save_outlined, size: 16),
              label: Text(_saving ? 'Saving…' : 'Save Branding'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.accent,
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 44),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _loadStatus() {
    final state = BrandingService.loadState;
    final (icon, message, color) = switch (state) {
      BrandingLoadState.loading =>
        (Icons.sync, 'Loading saved branding…', AppColors.accent),
      BrandingLoadState.ready when _editorSync.isDirty =>
        (Icons.edit_outlined,
         'Unsaved changes. New server values will not replace this draft.',
         AppColors.warn),
      BrandingLoadState.ready =>
        (Icons.cloud_done_outlined, 'Saved branding loaded.', AppColors.accent2),
      BrandingLoadState.fallback =>
        (Icons.info_outline,
         'No saved station name was found. App defaults remain active until you save.',
         AppColors.warn),
      BrandingLoadState.error =>
        (Icons.cloud_off_outlined,
         'Could not load saved branding. Your current draft was not changed.',
         AppColors.danger),
      BrandingLoadState.signedOut =>
        (Icons.lock_outline, 'Sign in again to load branding settings.', AppColors.warn),
    };
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        border: Border.all(color: color.withValues(alpha: 0.28)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 8),
        Expanded(child: Text(message,
            style: TextStyle(fontSize: 12, color: color))),
        if (state == BrandingLoadState.error)
          TextButton(onPressed: BrandingService.retry,
              child: const Text('Retry')),
      ]),
    );
  }

  Widget _field(TextEditingController ctrl, String label, String hint) =>
      TextFormField(
        controller: ctrl,
        maxLength: 80,
        onChanged: _markEdited,
        style: TextStyle(fontSize: 13, color: AppColors.text),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          labelStyle: TextStyle(fontSize: 12, color: AppColors.muted),
          hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
          isDense: true,
          counterStyle: TextStyle(fontSize: 10, color: AppColors.muted),
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.border)),
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.border)),
          focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.accent)),
        ),
      );
}
