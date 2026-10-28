import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/utils/errors.dart';

// Fields shown to customers. Labels are shown as-is on the customer home screen.
const _kTrustFields = [
  ('tdsLevel',        'TDS Level',                 'e.g. 30–50 ppm'),
  ('phLevel',         'pH Level',                  'e.g. 6.5–7.5'),
  ('turbidity',       'Turbidity',                 'e.g. < 1 NTU'),
  ('permitNo',        'Sanitary Permit No.',        'e.g. SP-2024-0001'),
  ('permitExpiry',    'Permit Expiry',             'e.g. December 31, 2025'),
  ('lastInspection',  'Last DOH Inspection',       'e.g. March 2025'),
  ('certNotes',       'Certification Notes',       'Any additional notes'),
];

class AdminTrustScreen extends StatefulWidget {
  const AdminTrustScreen({super.key});

  @override
  State<AdminTrustScreen> createState() => _AdminTrustScreenState();
}

class _AdminTrustScreenState extends State<AdminTrustScreen> {
  StreamSubscription<DocumentSnapshot>? _sub;
  final Map<String, TextEditingController> _ctrls = {
    for (final f in _kTrustFields) f.$1: TextEditingController(),
  };
  bool _loading = true;
  bool _saving  = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _sub = FirestoreService.streamTrust().listen((snap) {
      if (!mounted) return;
      final data = snap.data() as Map<String, dynamic>? ?? {};
      for (final f in _kTrustFields) {
        final v = (data[f.$1] as String?) ?? '';
        final ctrl = _ctrls[f.$1]!;
        if (ctrl.text != v) { ctrl.text = v; }

      }
      if (mounted) setState(() => _loading = false);
    }, onError: (_) {
      if (mounted) setState(() => _loading = false);
    });
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    _sub?.cancel();
    for (final c in _ctrls.values) { c.dispose(); }
    super.dispose();
  }

  void _onTheme() => setState(() {});

  Future<void> _save() async {
    setState(() { _saving = true; _error = null; });
    final messenger = ScaffoldMessenger.of(context);
    try {
      final fields = <String, String>{
        for (final f in _kTrustFields) f.$1: _ctrls[f.$1]!.text.trim(),
      };
      await FirestoreService.saveTrust(fields);
      if (mounted) {
        messenger.showSnackBar(
            const SnackBar(content: Text('Water quality & permits saved.')));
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
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Water Quality & Permits', style: AppTextStyles.heading1),
          const SizedBox(height: 4),
          Text(
            'Fields shown to customers on the home screen. '
            'Leave blank to hide a field.',
            style: AppTextStyles.bodySmall,
          ),
          const SizedBox(height: 20),

          if (_loading)
            const Center(child: CircularProgressIndicator())
          else ...[
            for (final f in _kTrustFields) ...[
              _field(key: f.$1, label: f.$2, hint: f.$3),
              const SizedBox(height: 12),
            ],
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
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 14, height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.save_outlined, size: 16),
                label: Text(_saving ? 'Saving…' : 'Save'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.accent,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 44),
                ),
              ),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _field({
    required String key,
    required String label,
    required String hint,
  }) {
    return TextFormField(
      controller: _ctrls[key],
      style: TextStyle(fontSize: 13, color: AppColors.text),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: TextStyle(fontSize: 12, color: AppColors.muted),
        hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
        isDense: true,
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
}
