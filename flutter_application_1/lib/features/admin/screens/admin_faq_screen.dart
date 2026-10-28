import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/utils/errors.dart';

class AdminFaqScreen extends StatefulWidget {
  const AdminFaqScreen({super.key});

  @override
  State<AdminFaqScreen> createState() => _AdminFaqScreenState();
}

class _AdminFaqScreenState extends State<AdminFaqScreen> {
  StreamSubscription<DocumentSnapshot>? _sub;
  List<Map<String, String>> _items = [];
  bool _loading  = true;
  bool _saving   = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _sub = FirestoreService.streamFaq().listen((snap) {
      if (!mounted) return;
      final data  = snap.data() as Map<String, dynamic>? ?? {};
      final raw   = (data['items'] as List<dynamic>? ?? []);
      final items = raw
          .whereType<Map>()
          .map((m) => {
                'q': (m['q'] as String?) ?? '',
                'a': (m['a'] as String?) ?? '',
              })
          .toList();
      setState(() {
        _items   = items;
        _loading = false;
      });
    }, onError: (_) {
      if (mounted) setState(() => _loading = false);
    });
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    _sub?.cancel();
    super.dispose();
  }

  void _onTheme() => setState(() {});

  void _addItem() {
    setState(() => _items.add({'q': '', 'a': ''}));
  }

  void _removeItem(int i) {
    setState(() => _items.removeAt(i));
  }

  Future<void> _save() async {
    setState(() { _saving = true; _error = null; });
    final messenger = ScaffoldMessenger.of(context);
    try {
      final clean = _items
          .where((m) => m['q']!.trim().isNotEmpty || m['a']!.trim().isNotEmpty)
          .map((m) => {'q': m['q']!.trim(), 'a': m['a']!.trim()})
          .toList();
      await FirestoreService.saveFaq(clean);
      if (mounted) {
        messenger.showSnackBar(
            const SnackBar(content: Text('FAQ saved.')));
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
          Text('FAQ', style: AppTextStyles.heading1),
          const SizedBox(height: 4),
          Text('Displayed to customers on the app home screen.',
              style: AppTextStyles.bodySmall),
          const SizedBox(height: 20),

          if (_loading)
            const Center(child: CircularProgressIndicator())
          else ...[
            for (int i = 0; i < _items.length; i++) _itemCard(i),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _addItem,
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add Question'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.accent,
                side: BorderSide(color: AppColors.accent),
                minimumSize: const Size(0, 44),
              ),
            ),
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
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 14, height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.save_outlined, size: 16),
                label: Text(_saving ? 'Saving…' : 'Save FAQ'),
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

  Widget _itemCard(int i) {
    final item = _items[i];
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('Question ${i + 1}',
              style: AppTextStyles.label.copyWith(color: AppColors.muted))),
          IconButton(
            onPressed: () => _removeItem(i),
            icon: Icon(Icons.delete_outline, size: 18, color: AppColors.danger),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            tooltip: 'Remove',
          ),
        ]),
        const SizedBox(height: 8),
        _field(
          label: 'Question',
          value: item['q']!,
          maxLength: 200,
          onChanged: (v) => setState(() => _items[i] = {...item, 'q': v}),
        ),
        const SizedBox(height: 8),
        _field(
          label: 'Answer',
          value: item['a']!,
          maxLength: 1000,
          maxLines: 4,
          onChanged: (v) => setState(() => _items[i] = {...item, 'a': v}),
        ),
      ]),
    );
  }

  Widget _field({
    required String label,
    required String value,
    required ValueChanged<String> onChanged,
    int maxLength = 500,
    int maxLines  = 1,
  }) {
    return TextFormField(
      initialValue: value,
      maxLength: maxLength,
      maxLines: maxLines,
      onChanged: onChanged,
      style: TextStyle(fontSize: 13, color: AppColors.text),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(fontSize: 12, color: AppColors.muted),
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
        counterStyle: TextStyle(fontSize: 10, color: AppColors.muted),
      ),
    );
  }
}
