import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';

class AdminSmsSettingsScreen extends StatefulWidget {
  const AdminSmsSettingsScreen({super.key});
  @override
  State<AdminSmsSettingsScreen> createState() => _AdminSmsSettingsScreenState();
}


class _AdminSmsSettingsScreenState extends State<AdminSmsSettingsScreen> {
  // Config stream
  StreamSubscription<DocumentSnapshot>? _configSub;

  // Form state (mirrored from Firestore, editable locally)
  bool   _enabled      = false;
  String _senderId     = 'system';
  bool   _linksEnabled = false;
  final  _siteUrlCtrl  = TextEditingController(text: 'aqualink-ph.com');
  // Order matches delivery flows: Refill (2 keys) → New Gallon (2 keys) → Walk-in (1 key).
  final Map<String, TextEditingController> _tplCtrl = {
    'onTheWayToPickUp': TextEditingController(),
    'inTransitRefill':  TextEditingController(),
    'inTransit':        TextEditingController(),
    'readyForPickup':   TextEditingController(),
    'delivered':        TextEditingController(),
  };

  bool _saving  = false;
  bool _dirty   = false;
  bool _loaded  = false;
  late final Stream<QuerySnapshot> _smsLogStream;

  static const _tplLabels = {
    'onTheWayToPickUp': 'On the Way to Pick Up  (Refill #1)',
    'inTransitRefill':  'In Transit — Refill     (Refill #2)',
    'inTransit':        'In Transit — New Gallon (Delivery #2)',
    'readyForPickup':   'Ready for Pickup        (Walk-in #1)',
    'delivered':        'Delivered               (Delivery #2)',
  };

  static const _defaultTemplates = {
    'onTheWayToPickUp':
        'Hi {{firstName}}, your AquaLink driver is on the way to pick up '
        'your gallon for {{orderId}}.',
    'inTransitRefill':
        'Hi {{firstName}}, your refilled AquaLink gallon {{orderId}} is on '
        "its way back. We'll be there shortly.",
    'inTransit':
        'Hi {{firstName}}, your AquaLink order {{orderId}} is on its way. '
        'Driver is heading to your location.',
    'readyForPickup':
        'Hi {{firstName}}, your AquaLink order {{orderId}} is ready for pickup '
        'at the station. See you soon!',
    'delivered':
        'Hi {{firstName}}, your AquaLink order {{orderId}} has been delivered. '
        'Thank you for choosing AquaLink.',
  };

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _smsLogStream = FirebaseFirestore.instance
        .collection('smsLog')
        .orderBy('sentAt', descending: true)
        .limit(30)
        .snapshots();
    _configSub = FirestoreService.streamSmsConfig().listen((snap) {
      if (!mounted) return;
      final data = snap.data() as Map<String, dynamic>? ?? {};
      final templates = (data['templates'] as Map<String, dynamic>?) ?? {};
      setState(() {
        _enabled      = data['enabled']      as bool?   ?? false;
        _senderId     = data['senderId']     as String? ?? 'system';
        _linksEnabled = data['linksEnabled'] as bool?   ?? false;
        _siteUrlCtrl.text = data['siteUrl'] as String? ?? 'aqualink-ph.com';
        for (final key in _tplCtrl.keys) {
          _tplCtrl[key]!.text =
              (templates[key] as String?) ?? _defaultTemplates[key]!;
        }
        _loaded = true;
        _dirty  = false;
      });
    });
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    _configSub?.cancel();
    _siteUrlCtrl.dispose();
    for (final c in _tplCtrl.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _onTheme() => setState(() {});

  void _markDirty() {
    if (!_dirty) setState(() => _dirty = true);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final templates = {
        for (final e in _tplCtrl.entries) e.key: e.value.text.trim(),
      };
      await FirebaseFirestore.instance.doc('config/sms').set({
        'enabled':      _enabled,
        'senderId':     _senderId.trim().isEmpty ? 'system' : _senderId.trim(),
        'linksEnabled': _linksEnabled && _linksAllowed,
        'siteUrl':      _siteUrlCtrl.text.trim().isEmpty
            ? 'aqualink-ph.com'
            : _siteUrlCtrl.text.trim(),
        'templates': templates,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      if (mounted) {
        setState(() { _saving = false; _dirty = false; });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('SMS settings saved.')),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _saving = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Save failed: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: !_loaded
          ? Center(child: CircularProgressIndicator(color: AppColors.accent))
          : SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ── Header ─────────────────────────────────────────
                  Row(children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.sms_outlined,
                          color: AppColors.accent, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('SMS Alerts',
                          style: AppTextStyles.heading2
                              .copyWith(color: AppColors.text)),
                      Text('Delivery status notifications via UniSMS',
                          style: AppTextStyles.bodySmall
                              .copyWith(color: AppColors.muted)),
                    ]),
                    const Spacer(),
                    if (_dirty)
                      ElevatedButton.icon(
                        onPressed: _saving ? null : _save,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.accent,
                          foregroundColor: Colors.white,
                        ),
                        icon: _saving
                            ? const SizedBox(
                                width: 14, height: 14,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.save_outlined, size: 16),
                        label: Text(_saving ? 'Saving…' : 'Save Changes'),
                      ),
                  ]),
                  const SizedBox(height: 16),

                  // ── Network info note ───────────────────────────────
                  _networkInfoNote(),
                  const SizedBox(height: 20),

                  // ── Enable / Disable toggle ──────────────────────────
                  _card(
                    child: Row(children: [
                      Expanded(child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text('SMS Notifications',
                            style: TextStyle(
                                color: AppColors.text,
                                fontWeight: FontWeight.w600,
                                fontSize: 14)),
                        const SizedBox(height: 4),
                        Text(
                          _enabled
                              ? 'Active — sending on status changes'
                              : 'Disabled — no SMS will be sent',
                          style: TextStyle(
                              color: AppColors.muted,
                              fontSize: 12),
                        ),
                      ])),
                      Switch(
                        value: _enabled,
                        activeThumbColor: AppColors.accent,
                        onChanged: (v) {
                          setState(() => _enabled = v);
                          _markDirty();
                        },
                      ),
                    ]),
                  ),
                  const SizedBox(height: 16),

                  // ── Sender ID ───────────────────────────────────────
                  _card(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      _fieldLabel('Sender ID'),
                      const SizedBox(height: 8),
                      TextField(
                        style: TextStyle(
                            fontSize: 13, color: AppColors.text),
                        decoration: _inputDec(
                            hint: 'e.g. Unisoft — registered with UniSMS'),
                        onChanged: (v) {
                          _senderId = v;
                          _markDirty();
                        },
                        controller: TextEditingController(text: _senderId),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Default is "Unisoft". '
                        'Custom IDs require registration with UniSMS.',
                        style: TextStyle(
                            fontSize: 11, color: AppColors.muted),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 16),

                  // ── Website link ────────────────────────────────────
                  _websiteLinkCard(),
                  const SizedBox(height: 16),

                  // ── Message templates ───────────────────────────────
                  _sectionLabel('Message Templates'),
                  const SizedBox(height: 4),
                  Text(
                    'Use {{firstName}} and {{orderId}} as placeholders. '
                    'A tracking reminder is appended automatically.',
                    style: TextStyle(fontSize: 12, color: AppColors.muted),
                  ),
                  const SizedBox(height: 12),
                  ..._tplCtrl.entries.map((entry) {
                    final key   = entry.key;
                    final label = _tplLabels[key] ?? key;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _card(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          _fieldLabel(label),
                          const SizedBox(height: 8),
                          TextField(
                            controller: entry.value,
                            maxLines: 3,
                            style: TextStyle(
                                fontSize: 13, color: AppColors.text),
                            decoration:
                                _inputDec(hint: _defaultTemplates[key]!),
                            onChanged: (_) => _markDirty(),
                          ),
                        ]),
                      ),
                    );
                  }),

                  const SizedBox(height: 24),

                  // ── Recent SMS log ──────────────────────────────────
                  _sectionLabel('Recent SMS Log'),
                  const SizedBox(height: 12),
                  StreamBuilder<QuerySnapshot>(
                    stream: _smsLogStream,
                    builder: (ctx, snap) {
                      if (snap.connectionState == ConnectionState.waiting) {
                        return Center(
                            child: CircularProgressIndicator(
                                color: AppColors.accent));
                      }
                      final docs = snap.data?.docs ?? [];
                      if (docs.isEmpty) {
                        return Container(
                          padding: const EdgeInsets.all(20),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            border: Border.all(color: AppColors.border),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Center(
                            child: Text('No SMS sent yet.',
                                style: TextStyle(
                                    color: AppColors.muted, fontSize: 13)),
                          ),
                        );
                      }
                      return _card(
                        child: Column(
                          children: docs.map((doc) {
                            final d           = doc.data() as Map<String, dynamic>;
                            final success     = d['success']      as bool?   ?? false;
                            final manual      = d['manual']       as bool?   ?? false;
                            final name        = d['customerName'] as String? ?? '—';
                            final phone       = d['phone']        as String? ?? '—';
                            final status      = d['status']       as String? ?? '—';
                            final errMsg      = d['errorMessage'] as String?;
                            final referenceId = d['referenceId']  as String?;
                            final sentAt      = (d['sentAt'] as Timestamp?)?.toDate();
                            return Container(
                              padding: const EdgeInsets.symmetric(
                                  vertical: 10),
                              decoration: BoxDecoration(
                                border: Border(
                                    bottom: BorderSide(
                                        color: AppColors.border,
                                        width: 0.5)),
                              ),
                              child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                Icon(
                                  success
                                      ? Icons.check_circle_outline
                                      : Icons.error_outline,
                                  size: 14,
                                  color: success
                                      ? AppColors.accent2
                                      : AppColors.danger,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '$name · $phone',
                                        style: TextStyle(
                                            fontSize: 12,
                                            color: AppColors.text,
                                            fontWeight: FontWeight.w500),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      Text(
                                        'Status: $status · ${manual ? "Manual" : "Auto"}',
                                        style: TextStyle(
                                            fontSize: 11,
                                            color: AppColors.muted),
                                      ),
                                      if (success && referenceId != null)
                                        Text(
                                          'Ref: $referenceId',
                                          style: TextStyle(
                                              fontSize: 11,
                                              color: AppColors.muted),
                                        ),
                                      if (!success && errMsg != null)
                                        Text(
                                          errMsg,
                                          style: TextStyle(
                                              fontSize: 11,
                                              color: AppColors.danger),
                                        ),
                                    ],
                                  ),
                                ),
                                if (sentAt != null)
                                  Text(
                                    _formatDate(sentAt),
                                    style: TextStyle(
                                        fontSize: 10,
                                        color: AppColors.muted,
                                        fontFeatures: const [FontFeature('tnum')]),
                                  ),
                              ]),
                            );
                          }).toList(),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
    );
  }

  // Returns true when the toggle should be interactive (custom sender ID set).
  bool get _linksAllowed {
    final s = _senderId.trim().toLowerCase();
    return s.isNotEmpty && s != 'system' && s != 'unisoft';
  }

  Widget _websiteLinkCard() {
    final toggle = Row(children: [
      Expanded(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Include website link',
            style: TextStyle(
                color: _linksAllowed ? AppColors.text : AppColors.muted,
                fontWeight: FontWeight.w600,
                fontSize: 14)),
        const SizedBox(height: 4),
        Text(
          'Appends "Track it here: <url>" instead of the default reminder.',
          style: TextStyle(color: AppColors.muted, fontSize: 12),
        ),
      ])),
      Switch(
        value: _linksEnabled && _linksAllowed,
        activeThumbColor: AppColors.accent,
        onChanged: _linksAllowed
            ? (v) {
                setState(() => _linksEnabled = v);
                _markDirty();
              }
            : null,
      ),
    ]);

    return _card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _linksAllowed
            ? toggle
            : Tooltip(
                message: 'Links require a registered Sender ID. '
                    'Change the Sender ID from "Unisoft" to enable.',
                child: toggle,
              ),
        if (_linksEnabled && _linksAllowed) ...[
          const SizedBox(height: 12),
          _fieldLabel('Website URL'),
          const SizedBox(height: 8),
          TextField(
            controller: _siteUrlCtrl,
            style: TextStyle(fontSize: 13, color: AppColors.text),
            decoration: _inputDec(hint: 'aqualink-ph.com'),
            onChanged: (_) => _markDirty(),
          ),
          const SizedBox(height: 6),
          Text(
            'No "https://" — just the domain. '
            'Included verbatim in every outgoing SMS.',
            style: TextStyle(fontSize: 11, color: AppColors.muted),
          ),
        ],
      ]),
    );
  }

  Widget _networkInfoNote() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.accent.withValues(alpha: 0.07),
          border: Border.all(color: AppColors.accent.withValues(alpha: 0.25)),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.info_outline_rounded,
              size: 16, color: AppColors.accent),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Delivers to Globe and DITO numbers. '
              'Smart, TNT, and Sun need a registered Sender ID.',
              style: TextStyle(
                  fontSize: 12,
                  color: AppColors.text2,
                  height: 1.5),
            ),
          ),
        ]),
      );

  Widget _card({required Widget child}) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(10),
        ),
        child: child,
      );

  Widget _sectionLabel(String label) => Text(
        label.toUpperCase(),
        style: TextStyle(
            fontSize: 10,
            color: AppColors.muted,
            fontWeight: FontWeight.w600,
            letterSpacing: 1.2),
      );

  Widget _fieldLabel(String label) => Text(
        label,
        style: TextStyle(
            fontSize: 12,
            color: AppColors.text2,
            fontWeight: FontWeight.w600),
      );

  InputDecoration _inputDec({required String hint}) => InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
        filled: true,
        fillColor: AppColors.surface2,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: AppColors.border)),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: AppColors.border)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: AppColors.accent, width: 1.5)),
      );

  String _formatDate(DateTime dt) {
    final y = dt.year;
    final mo = dt.month.toString().padLeft(2, '0');
    final d  = dt.day.toString().padLeft(2, '0');
    final h  = dt.hour.toString().padLeft(2, '0');
    final m  = dt.minute.toString().padLeft(2, '0');
    return '$y-$mo-$d $h:$m';
  }
}
