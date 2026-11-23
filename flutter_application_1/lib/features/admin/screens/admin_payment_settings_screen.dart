import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'package:flutter_application_1/core/services/session_service.dart';
import 'package:flutter_application_1/core/session/session_guard.dart';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/services.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:web/web.dart' as web;
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/models/credit_limit_model.dart';
import 'package:flutter_application_1/core/models/pricing_model.dart';
import 'package:flutter_application_1/core/models/stamp_costs_model.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/core/utils/ph_phone.dart';
import 'package:flutter_application_1/core/widgets/phone_field.dart';

// JS interop for the canvas resize helper defined in web/index.html.
@JS('_resizeAndCompressQr')
external JSPromise<JSString> _resizeAndCompressQrJs(
    JSString dataUrl, int maxSide, double qualityHigh, double qualityLow,
    int maxKb);

class AdminPaymentSettingsScreen extends StatefulWidget {
  const AdminPaymentSettingsScreen({super.key});

  @override
  State<AdminPaymentSettingsScreen> createState() =>
      _AdminPaymentSettingsScreenState();
}

Uint8List _dataUrlBytes(String dataUrl) {
  final comma = dataUrl.indexOf(',');
  return base64Decode(dataUrl.substring(comma + 1));
}

class _AdminPaymentSettingsScreenState
    extends State<AdminPaymentSettingsScreen> {
  // ── Pricing state ──────────────────────────────────────────────────────────
  final _refillCtrl      = TextEditingController();
  final _halfRefillCtrl  = TextEditingController();
  final _newGallonCtrl   = TextEditingController();
  final _largeBottleCtrl = TextEditingController();
  final _smallBottleCtrl = TextEditingController();
  final _cap1Ctrl        = TextEditingController();
  final _cap2Ctrl        = TextEditingController();
  final _cap3Ctrl        = TextEditingController();
  bool    _pricingSaving = false;
  String? _pricingError;

  // ── Stamp rewards state ────────────────────────────────────────────────────
  final _stSmallBottleCtrl = TextEditingController();
  final _stLargeBottleCtrl = TextEditingController();
  final _stHalfRefillCtrl  = TextEditingController();
  final _stRefillCtrl      = TextEditingController();
  final _stNewGallonCtrl   = TextEditingController();
  bool    _stampsSaving = false;
  String? _stampsError;

  // ── Credit limit state ────────────────────────────────────────────────────
  final _creditOrdersCtrl = TextEditingController();
  final _creditAmountCtrl = TextEditingController();
  // Shown in both number fields while the limit is OFF.
  final _noLimitCtrl      = TextEditingController(text: 'No limit');
  bool    _creditEnabled = false;
  bool    _creditSaving = false;
  String? _creditError;

  // ── Reconcile state ────────────────────────────────────────────────────────
  bool _reconcileDryRunning   = false;
  bool _reconcileApplyRunning = false;
  List<Map<String, dynamic>>? _reconcileDryRunReport;

  // ── Reward orders backfill ────────────────────────────────────────────────
  bool _rewardFixRunning = false;
  Map<dynamic, dynamic>? _rewardFixResult; // last dry run (null = not run)

  Future<void> _runRewardFix({required bool dryRun}) async {
    setState(() => _rewardFixRunning = true);
    try {
      final res = await FirebaseFunctions.instanceFor(region: 'asia-southeast1')
          .httpsCallable('backfillRewardOrders')
          .call(SessionService.stamp({'dryRun': dryRun}));
      if (!mounted) return;
      final data = res.data as Map<dynamic, dynamic>;
      setState(() {
        _rewardFixRunning = false;
        _rewardFixResult  = dryRun ? data : null;
      });
      if (!dryRun) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Fixed ${data['toFix']} reward order(s).'),
          backgroundColor: AppColors.accent2,
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _rewardFixRunning = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(friendlyError(e)),
        backgroundColor: AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  Widget _rewardFixCard() {
    final r = _rewardFixResult;
    final wrong = (r?['wrongGallons'] as List<dynamic>? ?? []);
    return _card(children: [
      Row(children: [
        Icon(Icons.card_giftcard_rounded, size: 16, color: AppColors.warn),
        const SizedBox(width: 8),
        Expanded(child: Text('Fix reward orders',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
                color: AppColors.text))),
      ]),
      const SizedBox(height: 6),
      Text('Older reward redemptions were saved with the reward name as the '
          'category and showed as "New Gallon". This sets them to Reward · item '
          'with ₱0. Gallons wrongly registered for bottle rewards are listed, '
          'never deleted.',
          style: TextStyle(fontSize: 12, color: AppColors.muted)),
      if (r != null) ...[
        const SizedBox(height: 10),
        Text('Dry run: ${r['toFix']} of ${r['rewardOrders']} reward orders need fixing; '
            '${wrong.length} gallon(s) registered for bottle rewards.',
            style: TextStyle(fontSize: 12, color: AppColors.text)),
        ...wrong.take(10).map((w) {
          final m = w as Map<dynamic, dynamic>;
          return Text('${m['orderId']}: ${m['gallonCode']}',
              style: TextStyle(fontSize: 12, color: AppColors.text2));
        }),
      ],
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: SizedBox(height: 44, child: OutlinedButton(
          onPressed: _rewardFixRunning ? null : () => _runRewardFix(dryRun: true),
          child: Text(_rewardFixRunning ? 'Running…' : 'Dry Run'),
        ))),
        const SizedBox(width: 10),
        Expanded(child: SizedBox(height: 44, child: ElevatedButton(
          onPressed: (_rewardFixRunning || r == null || (r['toFix'] as num? ?? 0) == 0)
              ? null
              : () => _runRewardFix(dryRun: false),
          child: const Text('Apply'),
        ))),
      ]),
    ]);
  }

  // ── Duplicate gallon orders check ─────────────────────────────────────────
  bool _dupRunning = false;
  List<dynamic>? _dupResult; // null = not run

  Future<void> _findDuplicateGallonOrders() async {
    setState(() => _dupRunning = true);
    try {
      final res = await FirebaseFunctions.instanceFor(region: 'asia-southeast1')
          .httpsCallable('findDuplicateGallonOrders')
          .call(SessionService.stamp(<String, dynamic>{}));
      if (!mounted) return;
      setState(() {
        _dupRunning = false;
        _dupResult  = (res.data as Map<dynamic, dynamic>)['duplicates'] as List<dynamic>? ?? [];
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _dupRunning = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(friendlyError(e)),
        backgroundColor: AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  /// List only — never cancels anything; staff decide which order to cancel.
  Widget _duplicateGallonsCard() {
    final r = _dupResult;
    return _card(children: [
      Row(children: [
        Icon(Icons.content_copy_outlined, size: 16, color: AppColors.danger),
        const SizedBox(width: 8),
        Expanded(child: Text('Find duplicate gallon orders',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
                color: AppColors.text))),
      ]),
      const SizedBox(height: 6),
      Text('Lists gallons that appear in more than one in-progress refill order. '
          'Nothing is cancelled automatically.',
          style: TextStyle(fontSize: 12, color: AppColors.muted)),
      if (r != null) ...[
        const SizedBox(height: 10),
        if (r.isEmpty)
          Text('No duplicates found.',
              style: TextStyle(fontSize: 12, color: AppColors.accent2))
        else
          ...r.map((d) {
            final m = d as Map<dynamic, dynamic>;
            final orders = (m['orders'] as List<dynamic>? ?? [])
                .map((o) {
                  final om = o as Map<dynamic, dynamic>;
                  return '${om['orderId']} (${om['status']}, ${om['customerName']})';
                }).join(' · ');
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text('${m['gallonCode']}: $orders',
                  style: TextStyle(fontSize: 12, color: AppColors.text)),
            );
          }),
      ],
      const SizedBox(height: 12),
      SizedBox(height: 44, width: double.infinity, child: OutlinedButton(
        onPressed: _dupRunning ? null : _findDuplicateGallonOrders,
        child: Text(_dupRunning ? 'Checking…' : 'Check now'),
      )),
    ]);
  }

  // ── Recompute balances state ───────────────────────────────────────────────
  bool _recalcRunning = false;
  Map<dynamic, dynamic>? _recalcResult; // last dry-run result (null = not run)

  // ── Household gallon backfill state ────────────────────────────────────────
  bool   _backfillDryRunning  = false;
  bool   _backfillApplyRunning = false;
  int?   _backfillStamped;   // null = not yet run; set after dry run
  int?   _backfillSkipped;
  int?   _backfillOrders;    // active orders missing householdId

  // ── GCash / station contact state ─────────────────────────────────────────
  final _nameCtrl           = TextEditingController();
  final _numberCtrl         = TextEditingController();
  final _stationContactCtrl = TextEditingController();

  String? _qrDataUrl;   // currently saved QR (dataUrl from Firestore)
  String? _pendingQr;   // newly picked/processed QR (not yet saved)
  bool    _removeQr = false; // user requested removal

  bool    _loading  = true;
  bool    _saving   = false;
  String? _error;
  String? _qrError;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    FirestoreService.pricingNotifier.addListener(_onPricing);
    FirestoreService.stampsNotifier.addListener(_onStamps);
    FirestoreService.creditNotifier.addListener(_onCredit);
    _initPricingControllers();
    _initStampControllers();
    _initCreditControllers();
    _load();
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    FirestoreService.pricingNotifier.removeListener(_onPricing);
    FirestoreService.stampsNotifier.removeListener(_onStamps);
    FirestoreService.creditNotifier.removeListener(_onCredit);
    _creditOrdersCtrl.dispose();
    _creditAmountCtrl.dispose();
    _noLimitCtrl.dispose();
    _refillCtrl.dispose();
    _halfRefillCtrl.dispose();
    _newGallonCtrl.dispose();
    _largeBottleCtrl.dispose();
    _smallBottleCtrl.dispose();
    _cap1Ctrl.dispose();
    _cap2Ctrl.dispose();
    _cap3Ctrl.dispose();
    _nameCtrl.dispose();
    _numberCtrl.dispose();
    _stationContactCtrl.dispose();
    _stSmallBottleCtrl.dispose();
    _stLargeBottleCtrl.dispose();
    _stHalfRefillCtrl.dispose();
    _stRefillCtrl.dispose();
    _stNewGallonCtrl.dispose();
    super.dispose();
  }

  void _onTheme()   => setState(() {});
  void _onPricing() => setState(() {});
  void _onStamps()  => setState(() {});
  void _onCredit()  {
    _initCreditControllers();
    setState(() {});
  }

  void _initCreditControllers() {
    final c = FirestoreService.creditNotifier.value;
    _creditEnabled = c.enabled;
    _creditOrdersCtrl.text =
        (c.maxUnpaidOrders ?? CreditLimitModel.defaultMaxOrders).toString();
    _creditAmountCtrl.text =
        (c.maxUnpaidAmount ?? CreditLimitModel.defaultMaxAmount).toStringAsFixed(0);
  }

  bool get _creditValid {
    if (!_creditEnabled) return true; // "No limit" — numbers not needed
    final o = int.tryParse(_creditOrdersCtrl.text.trim());
    final a = double.tryParse(_creditAmountCtrl.text.trim());
    return o != null && o >= 1 && o <= 20 &&
           a != null && a >= 0 && a <= 5000;
  }

  Future<void> _saveCredit() async {
    if (!_creditValid) return;
    setState(() { _creditSaving = true; _creditError = null; });
    try {
      final uid  = FirebaseAuth.instance.currentUser?.uid ?? '';
      final name = FirebaseAuth.instance.currentUser?.displayName;
      // When OFF, keep any valid numbers so turning it back on restores them.
      await FirestoreService.saveCreditLimit(
        CreditLimitModel(
          enabled:         _creditEnabled,
          maxUnpaidOrders: int.tryParse(_creditOrdersCtrl.text.trim()),
          maxUnpaidAmount: double.tryParse(_creditAmountCtrl.text.trim()),
        ),
        uid, name,
      );
      if (mounted) {
        setState(() => _creditSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text('Credit limit updated.'),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (e) {
      if (mounted) {
        setState(() { _creditSaving = false; _creditError = 'Save failed: ${friendlyError(e)}'; });
      }
    }
  }

  void _initStampControllers() {
    final s = FirestoreService.stampsNotifier.value;
    _stSmallBottleCtrl.text = '${s.smallBottle500ml}';
    _stLargeBottleCtrl.text = '${s.largeBottle1L}';
    _stHalfRefillCtrl.text  = '${s.halfRefill}';
    _stRefillCtrl.text      = '${s.refill}';
    _stNewGallonCtrl.text   = '${s.newGallon}';
  }

  int? _parseStamps(String s) {
    final v = int.tryParse(s.trim());
    if (v == null || v < 1 || v > 1000) return null;
    return v;
  }

  bool get _stampsValid =>
      _parseStamps(_stSmallBottleCtrl.text) != null &&
      _parseStamps(_stLargeBottleCtrl.text) != null &&
      _parseStamps(_stHalfRefillCtrl.text) != null &&
      _parseStamps(_stRefillCtrl.text) != null &&
      _parseStamps(_stNewGallonCtrl.text) != null;

  Future<void> _saveStamps() async {
    if (!_stampsValid) return;
    setState(() { _stampsSaving = true; _stampsError = null; });
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
      await FirestoreService.saveStampCosts(
        StampCosts(
          smallBottle500ml: _parseStamps(_stSmallBottleCtrl.text)!,
          largeBottle1L:    _parseStamps(_stLargeBottleCtrl.text)!,
          halfRefill:       _parseStamps(_stHalfRefillCtrl.text)!,
          refill:           _parseStamps(_stRefillCtrl.text)!,
          newGallon:        _parseStamps(_stNewGallonCtrl.text)!,
        ),
        uid,
      );
      if (mounted) {
        setState(() => _stampsSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text('Stamp costs updated.'),
          backgroundColor: AppColors.accent2,
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (e) {
      if (mounted) {
        setState(() { _stampsSaving = false; _stampsError = 'Save failed: ${friendlyError(e)}'; });
      }
    }
  }

  Future<void> _runReconcileDryRun() async {
    setState(() => _reconcileDryRunning = true);
    try {
      final fn = FirebaseFunctions.instanceFor(region: 'asia-southeast1')
          .httpsCallable('reconcileStampBalances');
      final result = await fn.call(SessionService.stamp({'dryRun': true}));
      final data   = result.data as Map<dynamic, dynamic>;
      final report = (data['report'] as List<dynamic>)
          .cast<Map<dynamic, dynamic>>()
          .map((r) => {
                'name':    r['name']    as String? ?? '',
                'current': r['current'] as int?    ?? 0,
                'correct': r['correct'] as int?    ?? 0,
                'diff':    r['diff']    as int?    ?? 0,
              })
          .toList();
      if (!mounted) return;
      setState(() { _reconcileDryRunReport = report; _reconcileDryRunning = false; });
      await _showReconcileDialog(report);
    } catch (e) {
      if (!mounted) return;
      setState(() => _reconcileDryRunning = false);
      final msg = e is FirebaseFunctionsException
          ? (friendlyError(e))
          : 'Dry run failed: ${friendlyError(e)}';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(msg),
        backgroundColor: AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  Future<void> _showReconcileDialog(List<Map<String, dynamic>> report) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: AppColors.border),
        ),
        title: Row(children: [
          Icon(Icons.balance_rounded, size: 18, color: AppColors.warn),
          const SizedBox(width: 8),
          Expanded(child: Text(
            report.isEmpty
                ? 'Balances — all correct'
                : 'Reconcile — ${report.length} customer${report.length == 1 ? '' : 's'} differ',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700,
                color: AppColors.text))),
        ]),
        content: SizedBox(
          width: 480,
          child: report.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'All stamp balances match their stampLog. No fixes needed.',
                    style: TextStyle(fontSize: 13, color: AppColors.muted)),
                )
              : SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Balances that differ from stampLog sum.',
                          style: TextStyle(fontSize: 12, color: AppColors.muted)),
                      const SizedBox(height: 12),
                      _reconcileRow('Customer', 'Current', 'Correct', 'Diff',
                          isHeader: true),
                      Divider(color: AppColors.border, height: 8),
                      ...report.map((r) => _reconcileRow(
                        r['name'] as String,
                        '${r['current']}',
                        '${r['correct']}',
                        '${(r['diff'] as int) >= 0 ? '+' : ''}${r['diff']}',
                        diffColor: (r['diff'] as int) > 0
                            ? AppColors.accent2
                            : AppColors.danger,
                      )),
                    ],
                  ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            style: TextButton.styleFrom(foregroundColor: AppColors.muted),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _applyReconcile() async {
    final report = _reconcileDryRunReport!;
    final n = report.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: AppColors.border),
        ),
        title: Text('Apply Reconciliation?',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700,
                color: AppColors.text)),
        content: Text(
          'This will correct stamps for $n customer${n == 1 ? '' : 's'} '
          'to match their stampLog.\n\nContinue?',
          style: TextStyle(fontSize: 13, color: AppColors.text2),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel',
                style: TextStyle(color: AppColors.muted, fontSize: 12)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.warn,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: const StadiumBorder(),
            ),
            child: const Text('Apply', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _reconcileApplyRunning = true);
    try {
      final fn = FirebaseFunctions.instanceFor(region: 'asia-southeast1')
          .httpsCallable('reconcileStampBalances');
      final result = await fn.call(SessionService.stamp({'dryRun': false}));
      final data   = result.data as Map<dynamic, dynamic>;
      if (!mounted) return;
      setState(() { _reconcileApplyRunning = false; _reconcileDryRunReport = null; });
      final fixed = data['customersFixed'] as int? ?? n;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Reconcile applied — $fixed customer${fixed == 1 ? '' : 's'} corrected.'),
        backgroundColor: AppColors.accent2,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 5),
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() => _reconcileApplyRunning = false);
      final msg = e is FirebaseFunctionsException
          ? (friendlyError(e))
          : 'Reconcile failed: ${friendlyError(e)}';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(msg),
        backgroundColor: AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  Future<void> _runRecompute({required bool dryRun}) async {
    if (!dryRun) {
      final r = _recalcResult;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: Text('Apply recompute?',
              style: TextStyle(fontSize: 14, color: AppColors.text)),
          content: Text(
              'Update ${r?['customersChanged'] ?? 0} customer and '
              '${r?['householdsChanged'] ?? 0} household balances?',
              style: TextStyle(fontSize: 13, color: AppColors.text2)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Apply')),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() => _recalcRunning = true);
    try {
      final res = await FirebaseFunctions.instanceFor(region: 'asia-southeast1')
          .httpsCallable('recomputeAllBalances')
          .call(SessionService.stamp({'dryRun': dryRun}));
      if (!mounted) return;
      final data = res.data as Map<dynamic, dynamic>;
      setState(() {
        _recalcRunning = false;
        _recalcResult  = dryRun ? data : null;
      });
      if (!dryRun) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Balances updated — ${data['customersChanged']} customers, '
              '${data['householdsChanged']} households.'),
          backgroundColor: AppColors.accent2,
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _recalcRunning = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(friendlyError(e)),
        backgroundColor: AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  Widget _recomputeCard() {
    final r = _recalcResult;
    final customers = (r?['customers'] as List<dynamic>? ?? []);
    return _card(children: [
      Row(children: [
        Icon(Icons.calculate_outlined, size: 16, color: AppColors.danger),
        const SizedBox(width: 8),
        Expanded(child: Text('Recompute balances',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
                color: AppColors.text))),
      ]),
      const SizedBox(height: 6),
      Text('Rebuilds every customer and household unpaid balance from orders: '
          'only Unpaid orders that were delivered, picked up or completed count. '
          'Pending / in-progress cash orders (pay on delivery), cancelled orders '
          'and logbook records are excluded. Run a dry run first.',
          style: TextStyle(fontSize: 12, color: AppColors.muted)),
      if (r != null) ...[
        const SizedBox(height: 10),
        Text(
          'Dry run: ${r['customersChanged']} customer and '
          '${r['householdsChanged']} household balances would change. '
          'Logbook records excluded: ${r['historicalUnpaid']} unpaid '
          '(₱${((r['historicalAmount'] as num?) ?? 0).toStringAsFixed(0)}).',
          style: TextStyle(fontSize: 12, color: AppColors.text),
        ),
        const SizedBox(height: 6),
        ...customers.take(10).map((c) {
          final m = c as Map<dynamic, dynamic>;
          return Text(
            '${m['name']}: ₱${((m['from'] as num?) ?? 0).toStringAsFixed(0)} '
            '(${m['fromCount']}) → ₱${((m['to'] as num?) ?? 0).toStringAsFixed(0)} '
            '(${m['toCount']})',
            style: TextStyle(fontSize: 12, color: AppColors.text2));
        }),
      ],
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: SizedBox(height: 44, child: OutlinedButton(
          onPressed: _recalcRunning ? null : () => _runRecompute(dryRun: true),
          child: Text(_recalcRunning ? 'Running…' : 'Dry Run'),
        ))),
        const SizedBox(width: 10),
        Expanded(child: SizedBox(height: 44, child: ElevatedButton(
          onPressed: (_recalcRunning || r == null ||
                  ((r['customersChanged'] as num? ?? 0) == 0 &&
                   (r['householdsChanged'] as num? ?? 0) == 0))
              ? null
              : () => _runRecompute(dryRun: false),
          child: const Text('Apply'),
        ))),
      ]),
    ]);
  }

  Future<void> _runBackfillDryRun() async {
    setState(() => _backfillDryRunning = true);
    try {
      final fn = FirebaseFunctions.instanceFor(region: 'asia-southeast1')
          .httpsCallable('backfillGallonHouseholds');
      final result = await fn.call(SessionService.stamp({'dryRun': true}));
      final data   = result.data as Map<dynamic, dynamic>;
      if (!mounted) return;
      setState(() {
        _backfillDryRunning = false;
        _backfillStamped    = (data['stamped'] as num?)?.toInt() ?? 0;
        _backfillSkipped    = (data['skipped'] as num?)?.toInt() ?? 0;
        _backfillOrders     = (data['ordersChanged'] as num?)?.toInt() ?? 0;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _backfillDryRunning = false);
      final msg = e is FirebaseFunctionsException
          ? (friendlyError(e))
          : 'Backfill dry run failed: ${friendlyError(e)}';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(msg),
        backgroundColor: AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  Future<void> _applyBackfill() async {
    final stamped = _backfillStamped!;
    final orders  = _backfillOrders ?? 0;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: AppColors.border),
        ),
        title: Text('Apply Backfill?',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700,
                color: AppColors.text)),
        content: Text(
          'This will stamp householdId on $stamped gallon'
          '${stamped == 1 ? '' : 's'} and $orders active order'
          '${orders == 1 ? '' : 's'}.\n\nContinue?',
          style: TextStyle(fontSize: 13, color: AppColors.text2),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel',
                style: TextStyle(color: AppColors.muted, fontSize: 12)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.accent,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: const StadiumBorder(),
            ),
            child: const Text('Apply', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _backfillApplyRunning = true);
    try {
      final fn = FirebaseFunctions.instanceFor(region: 'asia-southeast1')
          .httpsCallable('backfillGallonHouseholds');
      final result = await fn.call(SessionService.stamp({'dryRun': false}));
      final data   = result.data as Map<dynamic, dynamic>;
      if (!mounted) return;
      final applied = (data['stamped'] as num?)?.toInt() ?? stamped;
      final appliedOrders = (data['ordersChanged'] as num?)?.toInt() ?? orders;
      setState(() {
        _backfillApplyRunning = false;
        _backfillStamped      = null;
        _backfillSkipped      = null;
        _backfillOrders       = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Backfill applied — $applied gallon'
            '${applied == 1 ? '' : 's'} and $appliedOrders order'
            '${appliedOrders == 1 ? '' : 's'} updated.'),
        backgroundColor: AppColors.accent2,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 5),
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() => _backfillApplyRunning = false);
      final msg = e is FirebaseFunctionsException
          ? (friendlyError(e))
          : 'Backfill failed: ${friendlyError(e)}';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(msg),
        backgroundColor: AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  Widget _reconcileRow(
    String name, String current, String correct, String diff, {
    bool isHeader = false,
    Color? diffColor,
  }) {
    final style = TextStyle(
      fontSize: 12,
      color: isHeader ? AppColors.muted : AppColors.text,
      fontWeight: isHeader ? FontWeight.w600 : FontWeight.normal,
      fontFeatures: isHeader ? null : const [FontFeature('tnum')],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(flex: 4, child: Text(name, style: style,
            maxLines: 1, overflow: TextOverflow.ellipsis)),
        SizedBox(width: 52, child: Text(current, style: style,
            textAlign: TextAlign.right)),
        SizedBox(width: 52, child: Text(correct, style: style,
            textAlign: TextAlign.right)),
        SizedBox(width: 44, child: Text(diff,
            style: style.copyWith(color: diffColor ?? style.color),
            textAlign: TextAlign.right)),
      ]),
    );
  }

  void _initPricingControllers() {
    final p = FirestoreService.pricingNotifier.value;
    _refillCtrl.text      = p.refillPrice.toStringAsFixed(2);
    _halfRefillCtrl.text  = p.halfRefillPrice.toStringAsFixed(2);
    _newGallonCtrl.text   = p.newGallonPrice.toStringAsFixed(2);
    _largeBottleCtrl.text = p.largeBottlePrice.toStringAsFixed(2);
    _smallBottleCtrl.text = p.smallBottlePrice.toStringAsFixed(2);
    _cap1Ctrl.text        = p.changeCap1.toStringAsFixed(0);
    _cap2Ctrl.text        = p.changeCap2.toStringAsFixed(0);
    _cap3Ctrl.text        = p.changeCap3.toStringAsFixed(0);
  }

  double? _parsePrice(String s) {
    final v = double.tryParse(s.trim());
    if (v == null || v <= 0 || v > 10000) return null;
    return v;
  }

  double? _parseCap(String s) {
    final v = double.tryParse(s.trim());
    if (v == null || v <= 0 || v > 99999) return null;
    return v;
  }

  bool get _pricingValid =>
      _parsePrice(_refillCtrl.text) != null &&
      _parsePrice(_halfRefillCtrl.text) != null &&
      _parsePrice(_newGallonCtrl.text) != null &&
      _parsePrice(_largeBottleCtrl.text) != null &&
      _parsePrice(_smallBottleCtrl.text) != null &&
      _parseCap(_cap1Ctrl.text) != null &&
      _parseCap(_cap2Ctrl.text) != null &&
      _parseCap(_cap3Ctrl.text) != null;

  Future<void> _savePricing() async {
    if (!_pricingValid) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: AppColors.border),
        ),
        title: Text('Update Prices?',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700,
                color: AppColors.text)),
        content: Text(
          'New prices apply to new orders only.\n'
          'Existing orders keep their recorded price.',
          style: TextStyle(fontSize: 13, color: AppColors.text2),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel',
                style: TextStyle(color: AppColors.muted, fontSize: 12)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.accent2,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: const StadiumBorder(),
            ),
            child: const Text('Save Prices',
                style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() { _pricingSaving = true; _pricingError = null; });
    try {
      final user = FirebaseAuth.instance.currentUser;
      final uid  = user?.uid ?? '';
      final name = user?.displayName ?? 'Admin';
      await FirestoreService.savePricing(
        PricingModel(
          refillPrice:      _parsePrice(_refillCtrl.text)!,
          halfRefillPrice:  _parsePrice(_halfRefillCtrl.text)!,
          newGallonPrice:   _parsePrice(_newGallonCtrl.text)!,
          largeBottlePrice: _parsePrice(_largeBottleCtrl.text)!,
          smallBottlePrice: _parsePrice(_smallBottleCtrl.text)!,
          changeCap1:       _parseCap(_cap1Ctrl.text)!,
          changeCap2:       _parseCap(_cap2Ctrl.text)!,
          changeCap3:       _parseCap(_cap3Ctrl.text)!,
        ),
        uid,
        name,
      );
      if (mounted) {
        setState(() => _pricingSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Prices updated.'),
            backgroundColor: AppColors.accent2,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _pricingSaving = false;
          _pricingError  = 'Save failed: ${friendlyError(e)}';
        });
      }
    }
  }

  String _formatPricingDate(DateTime dt) {
    final now  = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inDays == 0) return 'today';
    if (diff.inDays == 1) return 'yesterday';
    return '${dt.day}/${dt.month}/${dt.year}';
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        FirestoreService.getAppConfig(),
        FirestoreService.getGcashQr(),
      ]);
      final appData = results[0].data() as Map<String, dynamic>?;
      final qrData  = results[1].data() as Map<String, dynamic>?;
      if (mounted) {
        setState(() {
          _nameCtrl.text           = appData?['gcashAccountName']     as String? ?? '';
          _numberCtrl.text = phPhoneSuffixFormatted(
              appData?['gcashAccountNumber'] as String? ?? '');
          _stationContactCtrl.text = phPhoneSuffixFormatted(
              appData?['stationContactNumber'] as String? ?? '');
          _qrDataUrl       = qrData?['image']               as String?;
          _loading         = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = 'Failed to load settings.'; });
    }
  }

  Future<void> _pickQrImage() async {
    setState(() => _qrError = null);
    try {
      final dataUrl = await _pickFileAsDataUrl();
      if (dataUrl == null) return;

      // Resize + compress via JS canvas helper.
      final jsResult = await _resizeAndCompressQrJs(
        dataUrl.toJS, 800, 0.85, 0.55, 200,
      ).toDart;
      final processed = jsResult.toDart;

      // Final size guard: ~200 KB limit.
      if (processed.length * 0.75 / 1024 > 200) {
        setState(() => _qrError = 'Image is too large after compression. Please use a simpler QR image.');
        return;
      }
      // Verify the stored data URL is a PNG or JPEG.
      if (!processed.startsWith('data:image/png;base64,') &&
          !processed.startsWith('data:image/jpeg;base64,')) {
        setState(() => _qrError = 'Only PNG and JPEG images are accepted.');
        return;
      }
      setState(() { _pendingQr = processed; _removeQr = false; });
    } catch (e) {
      final msg = e.toString();
      setState(() => _qrError = msg.contains('too_large')
          ? 'Image is too large after compression. Please use a simpler QR image.'
          : 'Could not process image. Use a PNG or JPEG under 2 MB.');
    }
  }

  Future<String?> _pickFileAsDataUrl() async {
    final input = web.document.createElement('input') as web.HTMLInputElement
      ..type = 'file'
      ..accept = 'image/png,image/jpeg';
    web.document.body?.append(input);

    final completer = Completer<String?>();
    input.addEventListener('change', ((web.Event e) {
      final files = input.files;
      if (files == null || files.length == 0) {
        completer.complete(null);
        return;
      }
      final file = files.item(0);
      if (file == null) { completer.complete(null); return; }
      final reader = web.FileReader();
      reader.addEventListener('load', ((web.Event e) {
        final r = reader.result?.dartify();
        completer.complete(r is String ? r : null);
      }).toJS);
      reader.addEventListener('error', ((web.Event e) {
        completer.complete(null);
      }).toJS);
      reader.readAsDataURL(file);
    }).toJS);

    input.click();
    final result = await completer.future;
    try { input.remove(); } catch (_) {}
    return result;
  }

  bool get _nameValid =>
      _nameCtrl.text.trim().isNotEmpty &&
      _nameCtrl.text.trim().length <= 60;

  bool get _numberValid =>
      validatePHPhone(_numberCtrl.text, required: true) == null;

  bool get _stationContactValid {
    return validatePHPhone(_stationContactCtrl.text) == null;
  }

  bool get _canSave => !_saving && _nameValid && _numberValid && _stationContactValid;

  Future<void> _save() async {
    if (!_canSave) return;
    setState(() => _saving = true);
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
      await FirestoreService.saveGcashAccount(
        name:                 _nameCtrl.text.trim(),
        number:               normalizePHPhone(_numberCtrl.text),
        updatedBy:            uid,
        stationContactNumber: normalizePHPhone(_stationContactCtrl.text),
      );
      if (_removeQr) {
        await FirestoreService.removeGcashQr();
        if (mounted) setState(() { _qrDataUrl = null; _removeQr = false; _pendingQr = null; });
      } else if (_pendingQr != null) {
        await FirestoreService.saveGcashQr(_pendingQr!, uid);
        if (mounted) setState(() { _qrDataUrl = _pendingQr; _pendingQr = null; });
      }
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Payment settings saved.'),
            backgroundColor: AppColors.accent2,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Save failed: ${friendlyError(e)}'),
            backgroundColor: AppColors.danger,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Container(
        color: AppColors.bg,
        child: Center(
            child: CircularProgressIndicator(color: AppColors.accent)),
      );
    }

    final qrPreview = _removeQr ? null : (_pendingQr ?? _qrDataUrl);

    return Container(
      color: AppColors.bg,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Pricing header ───────────────────────────────────────────
            Row(children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.accent2.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(Icons.sell_outlined,
                    color: AppColors.accent2, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Product Pricing',
                    style: AppTextStyles.heading2.copyWith(color: AppColors.text)),
                Text('Unit prices for new orders — existing orders are unaffected',
                    style: TextStyle(fontSize: 12, color: AppColors.muted)),
              ])),
            ]),

            const SizedBox(height: 16),

            // ── Pricing card ─────────────────────────────────────────────
            _card(children: [
              _priceField('5-Gal Refill',       _refillCtrl),
              const SizedBox(height: 12),
              _priceField('Slim Refill (Half)',  _halfRefillCtrl),
              const SizedBox(height: 12),
              _priceField('5-Gal New Gallon',   _newGallonCtrl),
              const SizedBox(height: 12),
              _priceField('Large Bottle 1L',    _largeBottleCtrl),
              const SizedBox(height: 12),
              _priceField('Small Bottle 500ml', _smallBottleCtrl),
              const SizedBox(height: 16),
              const Divider(),
              const SizedBox(height: 12),
              _label('CASH CHANGE LIMITS'),
              const SizedBox(height: 4),
              Text('Maximum change the rider carries per order size',
                  style: TextStyle(fontSize: 11, color: AppColors.muted)),
              const SizedBox(height: 12),
              _priceField('Order < ₱100 — max change', _cap1Ctrl),
              const SizedBox(height: 10),
              _priceField('Order ₱100–₱999 — max change', _cap2Ctrl),
              const SizedBox(height: 10),
              _priceField('Order ₱1,000+ — max change', _cap3Ctrl),
              if (FirestoreService.pricingNotifier.value.updatedAt != null) ...[
                const SizedBox(height: 14),
                Row(children: [
                  Icon(Icons.history_rounded, size: 12, color: AppColors.muted),
                  const SizedBox(width: 4),
                  Expanded(child: Text(
                    'Last changed by '
                    '${FirestoreService.pricingNotifier.value.updatedByName ?? 'Admin'}'
                    ' · ${_formatPricingDate(FirestoreService.pricingNotifier.value.updatedAt!)}',
                    style: TextStyle(fontSize: 11, color: AppColors.muted),
                    overflow: TextOverflow.ellipsis,
                  )),
                ]),
              ],
              if (_pricingError != null) ...[
                const SizedBox(height: 8),
                Text(_pricingError!,
                    style: TextStyle(fontSize: 11, color: AppColors.danger)),
              ],
            ]),

            const SizedBox(height: 16),

            // ── Save Prices button ───────────────────────────────────────
            SizedBox(
              height: 44,
              child: ElevatedButton(
                onPressed: _pricingValid && !_pricingSaving ? _savePricing : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.accent2,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor:
                      AppColors.accent2.withValues(alpha: 0.4),
                  elevation: 0,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                ),
                child: _pricingSaving
                    ? const SizedBox(
                        width: 18, height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Text('Save Prices',
                        style: TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 13)),
              ),
            ),

            const SizedBox(height: 32),
            Divider(color: AppColors.border),
            const SizedBox(height: 24),

            // ── GCash header ─────────────────────────────────────────────
            Row(children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(Icons.phone_android_outlined,
                    color: AppColors.accent, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Station & Payment Settings',
                    style: AppTextStyles.heading2.copyWith(color: AppColors.text)),
                Text('GCash account details shown to customers at checkout',
                    style: TextStyle(fontSize: 12, color: AppColors.muted)),
              ])),
            ]),

            const SizedBox(height: 24),

            if (_error != null)
              Container(
                margin: const EdgeInsets.only(bottom: 16),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.danger.withValues(alpha: 0.08),
                  border: Border.all(
                      color: AppColors.danger.withValues(alpha: 0.3)),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(_error!,
                    style: TextStyle(fontSize: 13, color: AppColors.danger)),
              ),

            // ── Account details card ─────────────────────────────────────
            _card(children: [
              _label('GCash Account Name'),
              const SizedBox(height: 6),
              TextField(
                controller: _nameCtrl,
                maxLength: 60,
                style: TextStyle(fontSize: 14, color: AppColors.text),
                onChanged: (_) => setState(() {}),
                decoration: _inputDecor('e.g. Maria Santos'),
              ),
              const SizedBox(height: 14),
              _label('GCash Number'),
              const SizedBox(height: 6),
              PhoneField(
                controller: _numberCtrl,
                required: true,
                onChanged: (_) => setState(() {}),
              ),
              if (_numberCtrl.text.isNotEmpty && !_numberValid)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('Enter 10 digits after +63, starting with 9.',
                      style: TextStyle(fontSize: 11, color: AppColors.danger)),
                ),
              const SizedBox(height: 14),
              _label('Station Contact Number (optional)'),
              const SizedBox(height: 6),
              PhoneField(
                controller: _stationContactCtrl,
                onChanged: (_) => setState(() {}),
              ),
              if (_stationContactCtrl.text.isNotEmpty && !_stationContactValid)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('Enter 10 digits after +63, starting with 9.',
                      style: TextStyle(fontSize: 11, color: AppColors.danger)),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Shown to customers when ordering more than 10 gallons.',
                  style: TextStyle(fontSize: 11, color: AppColors.muted),
                ),
              ),
            ]),

            const SizedBox(height: 16),

            // ── QR image card ────────────────────────────────────────────
            _card(children: [
              Row(children: [
                Text('GCash QR Code',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600,
                        color: AppColors.text)),
                const Spacer(),
                if (qrPreview != null)
                  TextButton.icon(
                    onPressed: () => setState(() {
                      _removeQr = true;
                      _pendingQr = null;
                    }),
                    icon: Icon(Icons.delete_outline,
                        size: 14, color: AppColors.danger),
                    label: Text('Remove',
                        style: TextStyle(
                            fontSize: 12, color: AppColors.danger)),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                    ),
                  ),
              ]),
              const SizedBox(height: 10),
              if (qrPreview != null) ...[
                Center(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.memory(
                      _dataUrlBytes(qrPreview),
                      width: 200, height: 200,
                      fit: BoxFit.contain,
                      errorBuilder: (ctx4, err, st) =>
                          const Icon(Icons.broken_image,
                              size: 60, color: Colors.grey),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Center(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.refresh_rounded, size: 14),
                    label: const Text('Replace QR',
                        style: TextStyle(fontSize: 12)),
                    onPressed: _pickQrImage,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.text2,
                      side: BorderSide(color: AppColors.border),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 8),
                      shape: const StadiumBorder(),
                    ),
                  ),
                ),
              ] else ...[
                Center(
                  child: Container(
                    width: 200, height: 140,
                    decoration: BoxDecoration(
                      color: AppColors.surface2,
                      border: Border.all(
                          color: AppColors.border, style: BorderStyle.solid),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                      Icon(Icons.qr_code_2, size: 48, color: AppColors.muted),
                      const SizedBox(height: 8),
                      Text('No QR uploaded',
                          style: TextStyle(
                              fontSize: 12, color: AppColors.muted)),
                    ]),
                  ),
                ),
                const SizedBox(height: 12),
                Center(
                  child: ElevatedButton.icon(
                    icon: const Icon(Icons.upload_rounded, size: 14),
                    label: const Text('Upload QR Image',
                        style: TextStyle(fontSize: 12)),
                    onPressed: _pickQrImage,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 10),
                      shape: const StadiumBorder(),
                    ),
                  ),
                ),
              ],
              if (_qrError != null) ...[
                const SizedBox(height: 8),
                Text(_qrError!,
                    style: TextStyle(fontSize: 12, color: AppColors.danger)),
              ],
              const SizedBox(height: 6),
              Text('PNG or JPEG. Resized to 800 px and compressed to ≤200 KB.',
                  style: TextStyle(fontSize: 11, color: AppColors.muted)),
            ]),

            const SizedBox(height: 24),

            // ── Save button ──────────────────────────────────────────────
            SizedBox(
              height: 44,
              child: ElevatedButton(
                onPressed: _canSave ? _save : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.accent,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor:
                      AppColors.accent.withValues(alpha: 0.4),
                  elevation: 0,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                ),
                child: _saving
                    ? const SizedBox(
                        width: 18, height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Text('Save Settings',
                        style: TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 13)),
              ),
            ),

            const SizedBox(height: 32),
            Divider(color: AppColors.border),
            const SizedBox(height: 24),

            // ── Rewards header ───────────────────────────────────────────
            Row(children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.warn.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(Icons.star_rounded,
                    color: AppColors.warn, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Stamp Rewards',
                    style: AppTextStyles.heading2.copyWith(color: AppColors.text)),
                Text('Stamp costs for reward redemptions (1–1000)',
                    style: TextStyle(fontSize: 12, color: AppColors.muted)),
              ])),
            ]),

            const SizedBox(height: 16),

            // ── Rewards card ─────────────────────────────────────────────
            _card(children: [
              _stampField('Small Bottle 500ml', _stSmallBottleCtrl),
              const SizedBox(height: 12),
              _stampField('Large Bottle 1L',    _stLargeBottleCtrl),
              const SizedBox(height: 12),
              _stampField('Half Refill',        _stHalfRefillCtrl),
              const SizedBox(height: 12),
              _stampField('Refill (5-gal)',     _stRefillCtrl),
              const SizedBox(height: 12),
              _stampField('New Gallon (5-gal)', _stNewGallonCtrl),
              if (_stampsError != null) ...[
                const SizedBox(height: 8),
                Text(_stampsError!,
                    style: TextStyle(fontSize: 11, color: AppColors.danger)),
              ],
            ]),

            const SizedBox(height: 16),

            // ── Save Stamps button ───────────────────────────────────────
            SizedBox(
              height: 44,
              child: ElevatedButton(
                onPressed: _stampsValid && !_stampsSaving ? _saveStamps : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.warn,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor:
                      AppColors.warn.withValues(alpha: 0.4),
                  elevation: 0,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                ),
                child: _stampsSaving
                    ? const SizedBox(
                        width: 18, height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Text('Save Stamp Costs',
                        style: TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 13)),
              ),
            ),

            const SizedBox(height: 32),
            Divider(color: AppColors.border),
            const SizedBox(height: 24),

            // ── Credit Limit header ──────────────────────────────────────
            Row(children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.danger.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(Icons.credit_score_outlined,
                    color: AppColors.danger, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Credit Limit',
                      style: AppTextStyles.heading2.copyWith(color: AppColors.text)),
                  Text('Optionally block new orders once a customer reaches a '
                      'maximum of unpaid orders or balance',
                      style: TextStyle(fontSize: 12, color: AppColors.muted)),
                ],
              )),
            ]),

            const SizedBox(height: 16),

            _card(children: [
              // Transparent Material so the tile's ink shows on the card's
              // coloured background (Flutter warns otherwise).
              Material(type: MaterialType.transparency, child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Limit unpaid orders',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600,
                        color: AppColors.text)),
                subtitle: Text(
                    _creditEnabled
                        ? 'Customers at the limit cannot order or pay later.'
                        : 'No limit — customers can always order and pay later.',
                    style: TextStyle(fontSize: 12, color: AppColors.muted)),
                value: _creditEnabled,
                activeThumbColor: AppColors.danger,
                onChanged: (v) => setState(() => _creditEnabled = v),
              )),
              const SizedBox(height: 8),
              _label('MAX UNPAID ORDERS  (1–20)'),
              const SizedBox(height: 6),
              TextField(
                controller: _creditEnabled ? _creditOrdersCtrl : _noLimitCtrl,
                enabled: _creditEnabled,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  hintText: '2',
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8)),
                  enabledBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: AppColors.border),
                      borderRadius: BorderRadius.circular(8)),
                  focusedBorder: OutlineInputBorder(
                      borderSide: BorderSide(
                          color: AppColors.danger, width: 1.5),
                      borderRadius: BorderRadius.circular(8)),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 10),
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              _label('MAX UNPAID AMOUNT  (₱0–₱5,000)'),
              const SizedBox(height: 6),
              TextField(
                controller: _creditEnabled ? _creditAmountCtrl : _noLimitCtrl,
                enabled: _creditEnabled,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))
                ],
                decoration: InputDecoration(
                  hintText: '500',
                  prefixText: _creditEnabled ? '₱' : null,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8)),
                  enabledBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: AppColors.border),
                      borderRadius: BorderRadius.circular(8)),
                  focusedBorder: OutlineInputBorder(
                      borderSide: BorderSide(
                          color: AppColors.danger, width: 1.5),
                      borderRadius: BorderRadius.circular(8)),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 10),
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (_creditError != null) ...[
                const SizedBox(height: 8),
                Text(_creditError!,
                    style: TextStyle(fontSize: 11, color: AppColors.danger)),
              ],
            ]),

            const SizedBox(height: 16),

            SizedBox(
              height: 44,
              child: ElevatedButton(
                onPressed: _creditValid && !_creditSaving ? _saveCredit : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.danger,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor:
                      AppColors.danger.withValues(alpha: 0.4),
                  elevation: 0,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                ),
                child: _creditSaving
                    ? const SizedBox(
                        width: 18, height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Text('Save Credit Limit',
                        style: TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 13)),
              ),
            ),

            const SizedBox(height: 24),
            Divider(color: AppColors.border),
            const SizedBox(height: 16),

            // ── Reconcile stamp balances ─────────────────────────────────
            _card(children: [
              Row(children: [
                Icon(Icons.balance_rounded, size: 16, color: AppColors.warn),
                const SizedBox(width: 8),
                Expanded(child: Text('Reconcile Stamp Balances',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
                        color: AppColors.text))),
              ]),
              const SizedBox(height: 6),
              Text(
                'Recomputes each customer\'s correct stamp balance from their '
                'stampLog (earned + migrated − redeemed) and corrects any '
                'discrepancy. Idempotent — a second dry run shows no differences.',
                style: TextStyle(fontSize: 12, color: AppColors.muted),
              ),
              if (_reconcileDryRunReport != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: AppColors.warn.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                        color: AppColors.warn.withValues(alpha: 0.3)),
                  ),
                  child: Row(children: [
                    Icon(Icons.check_circle_outline,
                        size: 13, color: AppColors.warn),
                    const SizedBox(width: 6),
                    Expanded(child: Text(
                      _reconcileDryRunReport!.isEmpty
                          ? 'All balances correct — no fixes needed.'
                          : 'Dry run complete — ${_reconcileDryRunReport!.length} '
                            'customer${_reconcileDryRunReport!.length == 1 ? '' : 's'} '
                            'to fix. Apply to correct.',
                      style: TextStyle(fontSize: 12, color: AppColors.warn),
                    )),
                    if (_reconcileDryRunReport!.isNotEmpty)
                      GestureDetector(
                        onTap: () =>
                            _showReconcileDialog(_reconcileDryRunReport!),
                        child: Text('View',
                            style: TextStyle(fontSize: 12,
                                color: AppColors.accent,
                                decoration: TextDecoration.underline)),
                      ),
                  ]),
                ),
              ],
              const SizedBox(height: 14),
              Row(children: [
                Expanded(
                  child: SizedBox(
                    height: 40,
                    child: OutlinedButton.icon(
                      onPressed: _reconcileDryRunning || _reconcileApplyRunning
                          ? null : _runReconcileDryRun,
                      icon: _reconcileDryRunning
                          ? const SizedBox(width: 13, height: 13,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.balance_rounded, size: 15),
                      label: Text(
                          _reconcileDryRunning ? 'Running…' : 'Dry Run',
                          style: const TextStyle(fontSize: 12,
                              fontWeight: FontWeight.w600)),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.warn,
                        side: BorderSide(
                            color: AppColors.warn.withValues(alpha: 0.6)),
                        shape: const StadiumBorder(),
                        padding:
                            const EdgeInsets.symmetric(horizontal: 16),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SizedBox(
                    height: 40,
                    child: ElevatedButton.icon(
                      onPressed: (_reconcileDryRunReport != null &&
                                  _reconcileDryRunReport!.isNotEmpty &&
                                  !_reconcileApplyRunning &&
                                  !_reconcileDryRunning)
                          ? _applyReconcile
                          : null,
                      icon: _reconcileApplyRunning
                          ? const SizedBox(width: 13, height: 13,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.auto_fix_high_rounded, size: 15),
                      label: Text(
                          _reconcileApplyRunning ? 'Fixing…' : 'Apply Fix',
                          style: const TextStyle(fontSize: 12,
                              fontWeight: FontWeight.w600)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.warn,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: AppColors.border,
                        disabledForegroundColor: AppColors.muted,
                        elevation: 0,
                        shape: const StadiumBorder(),
                        padding:
                            const EdgeInsets.symmetric(horizontal: 16),
                      ),
                    ),
                  ),
                ),
              ]),
            ]),

            const SizedBox(height: 12),

            // ── Recompute balances ────────────────────────────────────────
            _recomputeCard(),
            const SizedBox(height: 16),
            _duplicateGallonsCard(),
            const SizedBox(height: 16),
            _rewardFixCard(),
            const SizedBox(height: 16),
            _AutoLogoutCard(card: _card),
            const SizedBox(height: 16),
            _StoreHoursCard(card: _card),
            const SizedBox(height: 16),
            _CapacityCard(card: _card),
            const SizedBox(height: 16),
            _ClosureCard(card: _card),
            const SizedBox(height: 16),

            // ── Household gallon backfill ─────────────────────────────────
            _card(children: [
              Row(children: [
                Icon(Icons.water_drop_rounded, size: 16, color: AppColors.accent),
                const SizedBox(width: 8),
                Expanded(child: Text('Household Gallons Backfill',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
                        color: AppColors.text))),
              ]),
              const SizedBox(height: 6),
              Text(
                'Stamps householdId onto gallons and active orders that belong to '
                'household members but are missing that field. Run a dry run first '
                'to preview the count, then Apply to write the changes.',
                style: TextStyle(fontSize: 12, color: AppColors.muted),
              ),
              if (_backfillStamped != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: AppColors.accent.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                        color: AppColors.accent.withValues(alpha: 0.3)),
                  ),
                  child: Row(children: [
                    Icon(Icons.check_circle_outline,
                        size: 13, color: AppColors.accent),
                    const SizedBox(width: 6),
                    Expanded(child: Text(
                      _backfillStamped == 0 && (_backfillOrders ?? 0) == 0
                          ? 'All gallons and active orders already have householdId — nothing to do.'
                          : 'Dry run: $_backfillStamped gallon'
                            '${_backfillStamped == 1 ? '' : 's'} to stamp, '
                            '${_backfillSkipped ?? 0} skipped; '
                            '${_backfillOrders ?? 0} active order'
                            '${_backfillOrders == 1 ? '' : 's'} to stamp.',
                      style: TextStyle(fontSize: 12, color: AppColors.accent),
                    )),
                  ]),
                ),
              ],
              const SizedBox(height: 14),
              Row(children: [
                Expanded(
                  child: SizedBox(
                    height: 40,
                    child: OutlinedButton.icon(
                      onPressed: _backfillDryRunning || _backfillApplyRunning
                          ? null : _runBackfillDryRun,
                      icon: _backfillDryRunning
                          ? const SizedBox(width: 13, height: 13,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.preview_rounded, size: 15),
                      label: Text(
                          _backfillDryRunning ? 'Running…' : 'Dry Run',
                          style: const TextStyle(fontSize: 12,
                              fontWeight: FontWeight.w600)),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.accent,
                        side: BorderSide(
                            color: AppColors.accent.withValues(alpha: 0.6)),
                        shape: const StadiumBorder(),
                        padding:
                            const EdgeInsets.symmetric(horizontal: 16),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SizedBox(
                    height: 40,
                    child: ElevatedButton.icon(
                      onPressed: (_backfillStamped != null &&
                                  (_backfillStamped! > 0 ||
                                   (_backfillOrders ?? 0) > 0) &&
                                  !_backfillApplyRunning &&
                                  !_backfillDryRunning)
                          ? _applyBackfill
                          : null,
                      icon: _backfillApplyRunning
                          ? const SizedBox(width: 13, height: 13,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.water_drop_rounded, size: 15),
                      label: Text(
                          _backfillApplyRunning ? 'Applying…' : 'Apply',
                          style: const TextStyle(fontSize: 12,
                              fontWeight: FontWeight.w600)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.accent,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: AppColors.border,
                        disabledForegroundColor: AppColors.muted,
                        elevation: 0,
                        shape: const StadiumBorder(),
                        padding:
                            const EdgeInsets.symmetric(horizontal: 16),
                      ),
                    ),
                  ),
                ),
              ]),
            ]),

            const SizedBox(height: 40),
          ],
        ),
      ),
    );
  }

  Widget _card({required List<Widget> children}) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.surface,
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
  );

  Widget _priceField(String label, TextEditingController ctrl) => Row(
    children: [
      Expanded(
        flex: 3,
        child: Text(label,
            style: TextStyle(fontSize: 12, color: AppColors.text2)),
      ),
      Expanded(
        flex: 2,
        child: TextField(
          controller: ctrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
          ],
          style: TextStyle(fontSize: 14, color: AppColors.text,
              fontFeatures: const [FontFeature('tnum')]),
          onChanged: (_) => setState(() {}),
          decoration: _inputDecor('0.00').copyWith(
            prefixText: '₱ ',
            prefixStyle: TextStyle(fontSize: 13, color: AppColors.muted),
          ),
        ),
      ),
    ],
  );

  Widget _stampField(String label, TextEditingController ctrl) => Row(
    children: [
      Expanded(
        flex: 3,
        child: Text(label,
            style: TextStyle(fontSize: 12, color: AppColors.text2)),
      ),
      Expanded(
        flex: 2,
        child: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          style: TextStyle(fontSize: 14, color: AppColors.text,
              fontFeatures: const [FontFeature('tnum')]),
          onChanged: (_) => setState(() {}),
          decoration: _inputDecor('1–1000').copyWith(
            suffixText: 'stamps',
            suffixStyle: TextStyle(fontSize: 11, color: AppColors.muted),
          ),
        ),
      ),
    ],
  );

  Widget _label(String text) => Text(text,
      style: TextStyle(fontSize: 11, color: AppColors.muted,
          fontWeight: FontWeight.w600, letterSpacing: 0.3));

  InputDecoration _inputDecor(String hint) => InputDecoration(
    hintText: hint,
    hintStyle: TextStyle(color: AppColors.muted, fontSize: 13),
    counterText: '',
    filled: true,
    fillColor: AppColors.surface2,
    border: OutlineInputBorder(
      borderSide: BorderSide(color: AppColors.border),
      borderRadius: BorderRadius.circular(8),
    ),
    enabledBorder: OutlineInputBorder(
      borderSide: BorderSide(color: AppColors.border),
      borderRadius: BorderRadius.circular(8),
    ),
    focusedBorder: OutlineInputBorder(
      borderSide: BorderSide(color: AppColors.accent, width: 1.5),
      borderRadius: BorderRadius.circular(8),
    ),
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
  );
}

/// Auto logout after inactivity (config/security). Customers default to
/// 30 minutes, staff/admin to 15; a warning shows 60 seconds before.
class _AutoLogoutCard extends StatefulWidget {
  const _AutoLogoutCard({required this.card});
  final Widget Function({required List<Widget> children}) card;
  @override
  State<_AutoLogoutCard> createState() => _AutoLogoutCardState();
}

class _AutoLogoutCardState extends State<_AutoLogoutCard> {
  final _cust = TextEditingController();
  final _staff = TextEditingController();
  bool _saving = false;
  String? _msg;

  @override
  void initState() {
    super.initState();
    FirebaseFirestore.instance.doc('config/security').get().then((s) {
      if (!mounted) return;
      final d = s.data() ?? {};
      _cust.text = '${(d['customerIdleMinutes'] as num?)?.toInt() ?? kCustomerIdleMinutes}';
      _staff.text = '${(d['staffIdleMinutes'] as num?)?.toInt() ?? kStaffIdleMinutes}';
      setState(() {});
    }).catchError((Object _) {});
  }

  @override
  void dispose() {
    _cust.dispose();
    _staff.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final c = int.tryParse(_cust.text.trim());
    final st = int.tryParse(_staff.text.trim());
    if (c == null || st == null || c < 2 || st < 2 || c > 1440 || st > 1440) {
      setState(() => _msg = 'Enter minutes between 2 and 1440.');
      return;
    }
    setState(() { _saving = true; _msg = null; });
    try {
      await FirestoreService.setConfigAudited('config/security', {
        'customerIdleMinutes': c, 'staffIdleMinutes': st,
        'updatedAt': FieldValue.serverTimestamp(),
      }, action: 'settings_change', what: 'auto logout', merge: true);
      if (mounted) setState(() => _msg = 'Saved. Applies on every open screen within seconds.');
    } catch (e) {
      if (mounted) setState(() => _msg = friendlyError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => widget.card(children: [
    Row(children: [
      Icon(Icons.timer_outlined, size: 16, color: AppColors.accent),
      const SizedBox(width: 8),
      Expanded(child: Text('Auto logout after inactivity',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.text))),
    ]),
    const SizedBox(height: 6),
    Text('Signed-in users who do nothing for this long are signed out. A "Stay signed in?" '
        'warning appears 60 seconds before.',
        style: TextStyle(fontSize: 12, color: AppColors.muted)),
    const SizedBox(height: 12),
    Wrap(spacing: 12, runSpacing: 12, children: [
      SizedBox(width: 200, child: TextField(
        controller: _cust,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: const InputDecoration(labelText: 'Customers (minutes)'),
      )),
      SizedBox(width: 200, child: TextField(
        controller: _staff,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: const InputDecoration(labelText: 'Staff and admin (minutes)'),
      )),
    ]),
    if (_msg != null) ...[
      const SizedBox(height: 8),
      Text(_msg!, style: TextStyle(fontSize: 12, color: AppColors.text2)),
    ],
    const SizedBox(height: 12),
    SizedBox(height: 44, child: ElevatedButton(
      onPressed: _saving ? null : _save,
      child: Text(_saving ? 'Saving…' : 'Save'),
    )),
  ]);
}

// ── Item 4: Store hours settings card ─────────────────────────────────────────
class _StoreHoursCard extends StatefulWidget {
  const _StoreHoursCard({required this.card});
  final Widget Function({required List<Widget> children}) card;
  @override
  State<_StoreHoursCard> createState() => _StoreHoursCardState();
}

class _StoreHoursCardState extends State<_StoreHoursCard> {
  bool _enabled = false;
  final _openCtrl  = TextEditingController(text: '06:00');
  final _closeCtrl = TextEditingController(text: '20:00');
  // Sun=0 … Sat=6; closedDays stored as list of ints
  final Set<int> _closedDays = {};
  bool _saving = false;
  String? _msg;

  static const _dayLabels = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

  @override
  void initState() {
    super.initState();
    FirebaseFirestore.instance.doc('settings/storeHours').get().then((s) {
      if (!mounted) return;
      final d = s.data() ?? {};
      setState(() {
        _enabled = d['enabled'] == true;
        _openCtrl.text  = (d['openTime']  as String?) ?? '06:00';
        _closeCtrl.text = (d['closeTime'] as String?) ?? '20:00';
        _closedDays
          ..clear()
          ..addAll(((d['closedDays'] as List<dynamic>?) ?? []).cast<int>());
      });
    }).catchError((Object _) {});
  }

  bool _validTime(String value) {
    final match = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(value.trim());
    if (match == null) return false;
    final hour = int.parse(match.group(1)!);
    final minute = int.parse(match.group(2)!);
    return hour <= 23 && minute <= 59;
  }

  int _minutes(String value) {
    final parts = value.trim().split(':');
    return int.parse(parts[0]) * 60 + int.parse(parts[1]);
  }

  @override
  void dispose() {
    _openCtrl.dispose();
    _closeCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_validTime(_openCtrl.text) || !_validTime(_closeCtrl.text)) {
      setState(() => _msg = 'Use valid 24-hour times (HH:MM).');
      return;
    }
    if (_minutes(_openCtrl.text) >= _minutes(_closeCtrl.text)) {
      setState(() => _msg = 'Closing time must be later than opening time. Overnight schedules are not supported.');
      return;
    }
    setState(() { _saving = true; _msg = null; });
    try {
      await FirebaseFunctions.instanceFor(region: 'asia-southeast1')
          .httpsCallable('setStoreHours')
          .call(SessionService.stamp({
        'enabled':    _enabled,
        'openTime':   _openCtrl.text.trim(),
        'closeTime':  _closeCtrl.text.trim(),
        'closedDays': _closedDays.toList()..sort(),
      }));
      if (mounted) setState(() => _msg = 'Saved.');
    } catch (e) {
      if (mounted) setState(() => _msg = friendlyError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => widget.card(children: [
    Row(children: [
      Icon(Icons.schedule_outlined, size: 16, color: AppColors.accent),
      const SizedBox(width: 8),
      Expanded(child: Text('Store Hours',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
              color: AppColors.text))),
      Switch(
        value: _enabled,
        onChanged: (v) => setState(() => _enabled = v),
        activeThumbColor: AppColors.accent,
      ),
    ]),
    const SizedBox(height: 4),
    Text('Blocks customer orders placed outside the window.',
        style: TextStyle(fontSize: 12, color: AppColors.muted)),
    if (_enabled) ...[
      const SizedBox(height: 12),
      Wrap(spacing: 12, runSpacing: 12, children: [
        SizedBox(width: 180, child: TextField(
          controller: _openCtrl,
          keyboardType: TextInputType.datetime,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9:]')),
            LengthLimitingTextInputFormatter(5),
          ],
          decoration: const InputDecoration(labelText: 'Open (HH:MM)'),
        )),
        SizedBox(width: 180, child: TextField(
          controller: _closeCtrl,
          keyboardType: TextInputType.datetime,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9:]')),
            LengthLimitingTextInputFormatter(5),
          ],
          decoration: const InputDecoration(labelText: 'Close (HH:MM)'),
        )),
      ]),
      const SizedBox(height: 12),
      Text('Closed on:', style: TextStyle(fontSize: 12, color: AppColors.muted)),
      const SizedBox(height: 6),
      Wrap(spacing: 6, runSpacing: 6, children: List.generate(7, (i) {
        final on = _closedDays.contains(i);
        return FilterChip(
          label: Text(_dayLabels[i]),
          selected: on,
          onSelected: (v) => setState(() => v ? _closedDays.add(i) : _closedDays.remove(i)),
          selectedColor: AppColors.accent.withValues(alpha: 0.15),
        );
      })),
    ],
    if (_msg != null) ...[
      const SizedBox(height: 8),
      Text(_msg!, style: TextStyle(fontSize: 12, color: AppColors.text2)),
    ],
    const SizedBox(height: 12),
    SizedBox(height: 44, child: ElevatedButton(
      onPressed: _saving ? null : _save,
      child: Text(_saving ? 'Saving…' : 'Save'),
    )),
  ]);
}

// ── Item 5: Daily capacity settings card ─────────────────────────────────────
class _CapacityCard extends StatefulWidget {
  const _CapacityCard({required this.card});
  final Widget Function({required List<Widget> children}) card;
  @override
  State<_CapacityCard> createState() => _CapacityCardState();
}

class _CapacityCardState extends State<_CapacityCard> {
  bool _enabled = false;
  final _limitCtrl = TextEditingController(text: '50');
  bool _saving = false;
  String? _msg;

  @override
  void initState() {
    super.initState();
    FirebaseFirestore.instance.doc('settings/capacity').get().then((s) {
      if (!mounted) return;
      final d = s.data() ?? {};
      setState(() {
        _enabled = d['enabled'] == true;
        _limitCtrl.text = '${(d['dailyLimit'] as num?)?.toInt() ?? 50}';
      });
    }).catchError((Object _) {});
  }

  @override
  void dispose() { _limitCtrl.dispose(); super.dispose(); }

  Future<void> _save() async {
    final limit = int.tryParse(_limitCtrl.text.trim());
    if (limit == null || limit < 1 || limit > 999) {
      setState(() => _msg = 'Enter a limit between 1 and 999.');
      return;
    }
    setState(() { _saving = true; _msg = null; });
    try {
      await FirebaseFirestore.instance.doc('settings/capacity').set({
        'enabled':    _enabled,
        'dailyLimit': limit,
        'updatedAt':  FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (mounted) setState(() => _msg = 'Saved.');
    } catch (e) {
      if (mounted) setState(() => _msg = friendlyError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => widget.card(children: [
    Row(children: [
      Icon(Icons.event_available_outlined, size: 16, color: AppColors.accent),
      const SizedBox(width: 8),
      Expanded(child: Text('Daily Capacity',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
              color: AppColors.text))),
      Switch(
        value: _enabled,
        onChanged: (v) => setState(() => _enabled = v),
        activeThumbColor: AppColors.accent,
      ),
    ]),
    const SizedBox(height: 4),
    Text('Blocks new customer orders when the daily order limit is reached.',
        style: TextStyle(fontSize: 12, color: AppColors.muted)),
    if (_enabled) ...[
      const SizedBox(height: 12),
      SizedBox(width: 180, child: TextField(
        controller: _limitCtrl,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: const InputDecoration(labelText: 'Max orders per day'),
      )),
    ],
    if (_msg != null) ...[
      const SizedBox(height: 8),
      Text(_msg!, style: TextStyle(fontSize: 12, color: AppColors.text2)),
    ],
    const SizedBox(height: 12),
    SizedBox(height: 44, child: ElevatedButton(
      onPressed: _saving ? null : _save,
      child: Text(_saving ? 'Saving…' : 'Save'),
    )),
  ]);
}

// ── Item 7: Closure announcement settings card ────────────────────────────────
class _ClosureCard extends StatefulWidget {
  const _ClosureCard({required this.card});
  final Widget Function({required List<Widget> children}) card;
  @override
  State<_ClosureCard> createState() => _ClosureCardState();
}

class _ClosureCardState extends State<_ClosureCard> {
  bool _active = false;
  final _msgCtrl = TextEditingController();
  bool _saving = false;
  String? _info;

  @override
  void initState() {
    super.initState();
    FirebaseFirestore.instance.doc('settings/closure').get().then((s) {
      if (!mounted) return;
      final d = s.data() ?? {};
      setState(() {
        _active = d['active'] == true;
        _msgCtrl.text = (d['message'] as String?) ?? '';
      });
    }).catchError((Object _) {});
  }

  @override
  void dispose() { _msgCtrl.dispose(); super.dispose(); }

  Future<void> _save() async {
    final msg = _msgCtrl.text.trim();
    if (_active && msg.isEmpty) {
      setState(() => _info = 'Enter a closure message first.');
      return;
    }
    setState(() { _saving = true; _info = null; });
    try {
      final fn = FirebaseFunctions.instanceFor(region: 'asia-southeast1');
      await fn.httpsCallable('setClosureStatus').call({
        'active': _active,
        'message': msg,
      });
      if (mounted) {
        setState(() => _info = _active
            ? 'Store marked as closed.'
            : 'Closure lifted — store is open.');
      }
    } catch (e) {
      if (mounted) setState(() => _info = friendlyError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => widget.card(children: [
    Row(children: [
      Icon(Icons.lock_outline, size: 16, color: AppColors.danger),
      const SizedBox(width: 8),
      Expanded(child: Text('Closure Announcement',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
              color: AppColors.text))),
      Switch(
        value: _active,
        onChanged: (v) => setState(() => _active = v),
        activeThumbColor: AppColors.danger,
      ),
    ]),
    const SizedBox(height: 4),
    Text('When active, customers cannot place orders and see this message.',
        style: TextStyle(fontSize: 12, color: AppColors.muted)),
    const SizedBox(height: 12),
    TextField(
      controller: _msgCtrl,
      maxLength: 200,
      decoration: const InputDecoration(
        labelText: 'Closure message (shown to customers)',
        hintText: 'e.g. Closed for the holiday. Back on Dec 26.',
      ),
    ),
    if (_info != null) ...[
      const SizedBox(height: 8),
      Text(_info!, style: TextStyle(fontSize: 12, color: AppColors.text2)),
    ],
    const SizedBox(height: 12),
    SizedBox(height: 44, child: ElevatedButton(
      onPressed: _saving ? null : _save,
      style: ElevatedButton.styleFrom(
        backgroundColor: _active ? AppColors.danger : null,
        foregroundColor: _active ? Colors.white : null,
      ),
      child: Text(_saving
          ? 'Saving…'
          : _active ? 'Close Store' : 'Reopen Store'),
    )),
  ]);
}
