import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:web/web.dart' as web;
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/customer/customer_portal_state.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/core/utils/geolocation_web.dart';
import 'package:flutter_application_1/core/widgets/gcash_qr_dialog.dart';
import 'package:flutter_application_1/core/utils/money_input.dart';
import 'package:flutter_application_1/core/utils/peso_input_formatter.dart';
import 'package:flutter_application_1/features/messaging/screens/customer_messages_screen.dart';

class CustomerOrderScreen extends StatefulWidget {
  /// Called after "Track My Order" on the confirmation screen.
  final VoidCallback? onTrackOrder;

  /// Called after "Back to Home" on the confirmation screen.
  final VoidCallback? onGoHome;

  /// Called when the over-limit dialog routes the customer to Messages.
  final VoidCallback? onMessage;

  const CustomerOrderScreen({
    super.key,
    this.onTrackOrder,
    this.onGoHome,
    this.onMessage,
  });
  @override
  State<CustomerOrderScreen> createState() => _CustomerOrderScreenState();
}

Uint8List _dataUrlBytes(String dataUrl) {
  final comma = dataUrl.indexOf(',');
  return base64Decode(dataUrl.substring(comma + 1));
}

/// Formats [v] as a whole-peso string with a thousands comma for ≥ ₱1,000.
String _pesos(double v) {
  final n = v.toInt();
  if (n >= 1000) {
    return '₱${n ~/ 1000},${(n % 1000).toString().padLeft(3, '0')}';
  }
  return '₱$n';
}

class _CustomerOrderScreenState extends State<CustomerOrderScreen> {
  final _addressCtrl = TextEditingController();
  final _landmarkCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _billCtrl = TextEditingController();
  final _billFocus = FocusNode();
  final _gcashRefCtrl = TextEditingController();
  // GCash "Amount sent" — more than the total = overpaid, change at hand-over.
  final _gcashSentCtrl = TextEditingController();
  double _gcashSent = 0;

  // 'Refill' | 'New Gallon'
  String _orderCategory = 'Refill';
  int _quantity = 1;
  String _orderType = 'Delivery';
  String _paymentMethod = 'Cash';
  bool _loading = false;
  bool _geoLoading = false;
  String? _error;
  String? _success;
  double? _orderLat;
  double? _orderLng;
  double? _orderAccuracy;
  bool _profileLoading = true;
  Object? _profileLoadError;
  Object? _gallonsLoadError;
  Object? _stockLoadError;

  // Order confirmation state
  bool _showConfirmation = false;
  String? _confirmedOrderId;
  Map<String, dynamic>? _confirmedOrder;

  // Bill amount input (Cash only)
  bool _showBillInput = false;
  double _cashTendered = 0;

  // GCash account info and station contact (loaded from config/app)
  String _gcashAccountName = '';
  String _gcashAccountNumber = '';
  String _stationContactNumber = '';
  String? _gcashQrDataUrl; // loaded lazily on first GCash selection
  bool _gcashQrLoaded = false;

  String _customerName = '';
  String _customerContact = '';
  int _unpaidCount = 0;
  double _unpaidBalance = 0.0;
  String _householdId = '';

  // Inventory snapshot (used for New Gallon stock check)
  int _availableStock = -1;
  bool _stockLoading = true;

  // Refill — customer's registered gallons
  List<Map<String, dynamic>> _myGallons = [];
  Set<String> _selectedGallonIds = {};
  int _gallonPageIndex = 0;
  // Live gallon locks: gallons (own + household) and the status of the
  // order each lock points to, so busy gallons are disabled immediately.
  StreamSubscription<List<QueryDocumentSnapshot>>? _gallonsSub;
  StreamSubscription<List<QueryDocumentSnapshot>>? _activeOrdersSub;
  Map<String, String> _activeOrderStatus =
      {}; // in-progress orders: id → status
  final Map<String, String> _lockStatus =
      {}; // other lock ids: status, '' = gone
  // One idempotency key per checkout visit: a double tap or retry returns
  // the same order from placeRefillOrder instead of creating another.
  String _clientRequestId = _newRequestId();

  static String _newRequestId() {
    final r = Random.secure();
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return List.generate(24, (_) => chars[r.nextInt(chars.length)]).join();
  }

  static const _lockFreeStatuses = {
    'Delivered',
    'Picked Up',
    'Completed',
    'Cancelled',
  };

  /// "In order ORD-XXXX · Refilling" when the gallon is held by an in-progress
  /// order; null when it can be selected (no lock, or a stale lock).
  String? _busyLabel(Map<String, dynamic> g) {
    final aid = (g['activeOrderId'] as String?) ?? '';
    if (aid.isEmpty) return null;
    final code =
        'ORD-${aid.substring(0, aid.length < 6 ? aid.length : 6).toUpperCase()}';
    final live = _activeOrderStatus[aid];
    if (live != null) return 'In order $code · $live';
    final known = _lockStatus[aid];
    if (known == null || known == '?') return 'In order $code';
    if (known.isEmpty || _lockFreeStatuses.contains(known)) {
      return null; // stale
    }
    return 'In order $code · $known';
  }

  /// Looks up locks whose order is not in the live in-progress stream (e.g.
  /// already finished, or placed by another household member).
  Future<void> _resolveLocks() async {
    for (final g in _myGallons) {
      final aid = (g['activeOrderId'] as String?) ?? '';
      if (aid.isEmpty ||
          _activeOrderStatus.containsKey(aid) ||
          _lockStatus.containsKey(aid)) {
        continue;
      }
      _lockStatus[aid] = '?';
      try {
        final s = await FirestoreService.orders.doc(aid).get();
        _lockStatus[aid] = s.exists
            ? ((s.data() as Map<String, dynamic>?)?['status'] as String? ?? '')
            : '';
      } catch (_) {
        _lockStatus[aid] = '?'; // not readable — keep it disabled
      }
      if (mounted) setState(() {});
    }
  }

  bool _gallonsLoading = true;

  double get _refillPrice => FirestoreService.pricingNotifier.value.refillPrice;
  double get _newGallonPrice =>
      FirestoreService.pricingNotifier.value.newGallonPrice;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    FirestoreService.pricingNotifier.addListener(_onPricing);
    FirestoreService.creditNotifier.addListener(_onPricing);
    _loadProfile();
    _loadStock();
    _loadMyGallons();
    _loadAppConfig();

    _gcashSentCtrl.addListener(() {
      final v = PesoInputFormatter.parse(_gcashSentCtrl.text).toDouble();
      if (v != _gcashSent) setState(() => _gcashSent = v);
    });
    _billCtrl.addListener(() {
      final v = PesoInputFormatter.parse(_billCtrl.text).toDouble();
      if (v != _cashTendered) setState(() => _cashTendered = v);
    });
    _billFocus.addListener(() {
      if (!_billFocus.hasFocus) {
        final v = PesoInputFormatter.parse(_billCtrl.text);
        if (v > 0) _billCtrl.text = PesoInputFormatter.displayText(v);
      } else {
        final v = PesoInputFormatter.parse(_billCtrl.text);
        _billCtrl.text = PesoInputFormatter.editingText(v);
      }
    });
  }

  @override
  void dispose() {
    _gallonsSub?.cancel();
    _activeOrdersSub?.cancel();
    themeNotifier.removeListener(_onTheme);
    FirestoreService.pricingNotifier.removeListener(_onPricing);
    FirestoreService.creditNotifier.removeListener(_onPricing);
    _addressCtrl.dispose();
    _landmarkCtrl.dispose();
    _notesCtrl.dispose();
    _billCtrl.dispose();
    _billFocus.dispose();
    _gcashRefCtrl.dispose();
    _gcashSentCtrl.dispose();
    super.dispose();
  }

  void _onTheme() => setState(() {});
  void _onPricing() => setState(() {});

  // ── Load customer profile + saved address ─────────────────────────────────
  Future<void> _loadProfile() async {
    String? name;
    String? contact;
    try {
      name = await AuthService.getDisplayName();
      contact = await AuthService.getContact();
    } catch (error) {
      if (mounted) {
        setState(() {
          _profileLoadError = error;
          _profileLoading = false;
        });
      }
      return;
    }
    final user = AuthService.currentUser;
    if (!mounted) return;
    setState(() {
      _customerName = name ?? '';
      _customerContact = (contact != null && contact.isNotEmpty)
          ? contact
          : (user?.email ?? '');
    });

    if (user != null) {
      try {
        final doc = await FirestoreService.getCustomer(user.uid);
        if (doc.exists && mounted) {
          final data = doc.data() as Map<String, dynamic>?;
          final savedAddress = data?['address'] as String? ?? '';
          final savedLandmark = data?['landmark'] as String? ?? '';
          final savedLat = (data?['lat'] as num?)?.toDouble();
          final savedLng = (data?['lng'] as num?)?.toDouble();
          final savedAccuracy = (data?['locationAccuracy'] as num?)?.toDouble();
          final unpaidCount = (data?['unpaidCount'] as num?)?.toInt() ?? 0;
          final unpaidBalance =
              (data?['unpaidBalance'] as num?)?.toDouble() ?? 0.0;
          final householdId = data?['householdId'] as String? ?? '';
          String householdAddress = '';
          var effectiveUnpaidCount = unpaidCount;
          var effectiveUnpaidBalance = unpaidBalance;
          if (householdId.isNotEmpty) {
            try {
              final hSnap = await FirebaseFirestore.instance
                  .collection('households')
                  .doc(householdId)
                  .get();
              householdAddress = hSnap.data()?['address'] as String? ?? '';
              // Use household aggregate — mirrors isBelowCreditLimit() in rules.
              final hData = hSnap.data();
              if (hData != null) {
                effectiveUnpaidCount =
                    (hData['unpaidCount'] as num?)?.toInt() ?? 0;
                effectiveUnpaidBalance =
                    (hData['unpaidBalance'] as num?)?.toDouble() ?? 0.0;
              }
            } catch (_) {}
          }
          // The aggregates only count orders stamped with the household, so
          // a member's pre-join unpaid orders are missing. Count own +
          // household unpaid orders directly and show whichever is higher.
          try {
            final unpaid = await FirestoreService.getOwnAndHousehold(
              'orders',
              user.uid,
              householdId,
              refine: (q) => q
                  .where('paymentStatus', isEqualTo: 'Unpaid')
                  .where(
                    'status',
                    whereIn: ['Delivered', 'Picked Up', 'Completed'],
                  ),
            );
            final mergedBalance = unpaid.fold<double>(
              0,
              (s, d) =>
                  s +
                  (((d.data() as Map<String, dynamic>)['amount'] as num?)
                          ?.toDouble() ??
                      0),
            );
            if (unpaid.length > effectiveUnpaidCount) {
              effectiveUnpaidCount = unpaid.length;
            }
            if (mergedBalance > effectiveUnpaidBalance) {
              effectiveUnpaidBalance = mergedBalance;
            }
          } catch (_) {}
          if (!mounted) return;
          setState(() {
            if (savedAddress.isNotEmpty) {
              _addressCtrl.text = savedAddress;
            } else if (householdAddress.isNotEmpty) {
              _addressCtrl.text = householdAddress;
            }
            _unpaidCount = effectiveUnpaidCount;
            _unpaidBalance = effectiveUnpaidBalance;
            _householdId = householdId;
            _landmarkCtrl.text = savedLandmark;
            _orderLat = savedLat;
            _orderLng = savedLng;
            _orderAccuracy = savedAccuracy;
          });
        }
      } catch (error) {
        if (mounted) setState(() => _profileLoadError = error);
      }
    }
    if (mounted) setState(() => _profileLoading = false);
  }

  // ── Load current gallon stock (for New Gallon orders) ─────────────────────
  Future<void> _loadStock() async {
    try {
      final snap = await FirestoreService.inventory
          .where('name', isEqualTo: '5-Gallon Container')
          .limit(1)
          .get();
      if (mounted) {
        if (snap.docs.isEmpty) {
          setState(() {
            _availableStock = 999;
            _stockLoading = false;
          });
        } else {
          final data = snap.docs.first.data() as Map<String, dynamic>;
          setState(() {
            _availableStock = (data['available'] as int? ?? 0);
            _stockLoading = false;
          });
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _stockLoadError = 'Inventory could not be loaded.';
          _stockLoading = false;
        });
      }
    }
  }

  // ── Customer's registered gallons (for Refill orders), live ──────────────
  Future<void> _loadMyGallons() async {
    final user = AuthService.currentUser;
    if (user == null) {
      setState(() => _gallonsLoading = false);
      return;
    }
    try {
      // Determine household membership to include household-shared gallons.
      final custDoc = await FirestoreService.getCustomer(user.uid);
      final hid =
          (custDoc.data() as Map<String, dynamic>?)?['householdId']
              as String? ??
          '';
      if (!mounted) return;

      // Own + household gallons, live — activeOrderId flips the moment an
      // order is placed, so a gallon can't be picked twice.
      var first = true;
      _gallonsSub =
          FirestoreService.streamOwnAndHousehold(
            'gallons',
            user.uid,
            hid,
          ).listen(
            (docs) {
              if (!mounted) return;
              final gallons = docs
                  .map((d) => {'id': d.id, ...d.data() as Map<String, dynamic>})
                  .toList();
              setState(() {
                _myGallons = gallons;
                _gallonsLoading = false;
                if (first && gallons.isEmpty) _orderCategory = 'New Gallon';
                // Drop removed or newly busy gallons while preserving every
                // still-eligible selection across pagination pages.
                _selectedGallonIds =
                    CustomerGallonPagination.reconcileSelection(
                      selectedIds: _selectedGallonIds,
                      eligibleIds: gallons
                          .where((g) => _busyLabel(g) == null)
                          .map((g) => g['id'] as String),
                    );
                _gallonPageIndex = CustomerGallonPagination.clampPageIndex(
                  pageIndex: _gallonPageIndex,
                  itemCount: gallons.length,
                );
              });
              first = false;
              _resolveLocks();
            },
            onError: (Object error) {
              if (mounted) {
                setState(() {
                  _gallonsLoadError = error;
                  _gallonsLoading = false;
                });
              }
            },
          );
      _activeOrdersSub =
          FirestoreService.streamOwnAndHousehold(
            'orders',
            user.uid,
            hid,
            refine: (q) => q.where(
              'status',
              whereIn: const [
                'Pending',
                'Confirmed',
                'On the Way to Pick Up',
                'Gallons Collected',
                'Refilling',
                'In Transit',
                'Ready for Pickup',
              ],
            ),
          ).listen((docs) {
            if (!mounted) return;
            setState(() {
              _activeOrderStatus = {
                for (final d in docs)
                  d.id:
                      (d.data() as Map<String, dynamic>)['status'] as String? ??
                      '',
              };
              _selectedGallonIds = CustomerGallonPagination.reconcileSelection(
                selectedIds: _selectedGallonIds,
                eligibleIds: _myGallons
                    .where((g) => _busyLabel(g) == null)
                    .map((g) => g['id'] as String),
              );
            });
          }, onError: (_) {});
    } catch (error) {
      if (mounted) {
        setState(() {
          _gallonsLoadError = error;
          _gallonsLoading = false;
        });
      }
    }
  }

  // ── Load station GCash account info ──────────────────────────────────────
  Future<void> _loadAppConfig() async {
    try {
      final doc = await FirestoreService.getAppConfig();
      if (doc.exists && mounted) {
        final data = doc.data() as Map<String, dynamic>?;
        setState(() {
          _gcashAccountName = data?['gcashAccountName'] as String? ?? '';
          _gcashAccountNumber = data?['gcashAccountNumber'] as String? ?? '';
          _stationContactNumber =
              data?['stationContactNumber'] as String? ?? '';
        });
      }
    } catch (_) {}
  }

  // Lazy — called only when GCash is selected, not on every screen load.
  Future<void> _loadGcashQr() async {
    if (_gcashQrLoaded) return;
    _gcashQrLoaded = true;
    try {
      final doc = await FirestoreService.getGcashQr();
      if (mounted) {
        setState(() {
          _gcashQrDataUrl =
              (doc.data() as Map<String, dynamic>?)?['image'] as String?;
        });
      }
    } catch (_) {}
  }

  String _formatPhoneDisplay(String number) {
    if (number.length == 11) {
      return '${number.substring(0, 4)} ${number.substring(4, 7)} ${number.substring(7)}';
    }
    if (number.length == 10) {
      return '${number.substring(0, 3)} ${number.substring(3, 7)} ${number.substring(7)}';
    }
    return number;
  }

  void _showOverLimitDialog() {
    final contact = _stationContactNumber.trim();
    final formatted = _formatPhoneDisplay(contact);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: AppColors.border),
        ),
        title: Text(
          'Ordering more than 10 gallons?',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: AppColors.text,
          ),
        ),
        content: Text(
          'For orders of 11 gallons or more, please contact the station '
          'so we can prepare your order.',
          style: TextStyle(fontSize: 13, color: AppColors.text2),
        ),
        actions: [
          if (contact.isNotEmpty)
            TextButton.icon(
              icon: Icon(
                Icons.phone_outlined,
                size: 14,
                color: AppColors.accent,
              ),
              label: Text(
                'Call $formatted',
                style: TextStyle(fontSize: 12, color: AppColors.accent),
              ),
              onPressed: () {
                Navigator.pop(ctx);
                web.window.location.href = 'tel:$contact';
              },
            ),
          TextButton.icon(
            icon: Icon(
              Icons.chat_bubble_outline_rounded,
              size: 14,
              color: AppColors.accent,
            ),
            label: Text(
              'Message the station',
              style: TextStyle(fontSize: 12, color: AppColors.accent),
            ),
            onPressed: () {
              Navigator.pop(ctx);
              CustomerMessagesScreen.enqueueDraft(
                'Hi, I\'d like to order $_quantity gallons.',
              );
              widget.onMessage?.call();
            },
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              'OK',
              style: TextStyle(color: AppColors.muted, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  bool get _outOfStock =>
      _orderCategory == 'New Gallon' &&
      !_stockLoading &&
      _availableStock < _quantity;

  bool get _gcashConfigured =>
      _gcashAccountName.isNotEmpty && _gcashAccountNumber.isNotEmpty;

  bool get _gcashRefValid {
    if (_paymentMethod != 'GCash') return true;
    return RegExp(r'^\d{10,13}$').hasMatch(_gcashRefCtrl.text.trim());
  }

  bool get _atCreditLimit => FirestoreService.creditNotifier.value.isAtLimit(
    _unpaidCount,
    _unpaidBalance,
  );

  bool get _canPlaceOrder =>
      !_loading &&
      !_atCreditLimit &&
      !(_orderCategory == 'New Gallon' && _availableStock == 0) &&
      !(_tenderRequired && _cashTendered <= 0) &&
      !(_paymentMethod == 'GCash' &&
          (!_gcashRefValid || _gcashSentError(_currentTotal) != null));

  /// Cash + Delivery: the rider needs to know what bill to expect, so the
  /// amount is required. Optional for Pick-up and not asked for GCash.
  bool get _tenderRequired =>
      _paymentMethod == 'Cash' && _orderType == 'Delivery';
  bool get _billOpen => _tenderRequired || _showBillInput;

  /// GCash "Amount sent": at least the total; an overpayment is allowed up to
  /// the same change cap as cash (staff hand back the change).
  String? _gcashSentError(double total) {
    if (_gcashSent <= 0) return 'Please enter the amount you sent via GCash.';
    if (_gcashSent < total) {
      return 'Amount sent is less than the total (₱${total.toStringAsFixed(2)}). '
          'Please send the full amount.';
    }
    final pricing = FirestoreService.pricingNotifier.value;
    if (_gcashSent > pricing.getMaxTender(total)) {
      return 'That is more than we can give back as change '
          '(max ${_pesos(pricing.getChangeCap(total))}). Please message the station.';
    }
    return null;
  }

  bool get _lowStock =>
      _orderCategory == 'New Gallon' &&
      !_stockLoading &&
      _availableStock > 0 &&
      _availableStock <= 5;

  double get _currentTotal => _effectiveQty * _unitPrice;

  double get _unitPrice =>
      _orderCategory == 'Refill' ? _refillPrice : _newGallonPrice;

  int get _effectiveQty =>
      _orderCategory == 'Refill' ? _selectedGallonIds.length : _quantity;

  Future<void> _useCurrentLocation() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        constraints: const BoxConstraints(maxWidth: 420),
        title: Text(
          'Use Current Location?',
          style: TextStyle(
            color: AppColors.text,
            fontSize: 15,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          'AquaLink will read your device location once and attach the pin to '
          'this order when you submit it. It does not replace the written address.',
          style: TextStyle(color: AppColors.muted, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.accent,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Allow'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _geoLoading = true;
      _error = null;
    });
    try {
      final result = await getCurrentLocation();
      if (!mounted) return;
      setState(() {
        _orderLat = result.lat;
        _orderLng = result.lng;
        _orderAccuracy = result.accuracy;
        _geoLoading = false;
        _success =
            'Location pin added to this order. It will be saved when you place the order.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _geoLoading = false;
        _error = friendlyError(e);
      });
    }
  }

  // Save delivery address back to profile (best effort).
  Future<void> _saveAddress(String uid) async {
    if (_orderType != 'Delivery' || _addressCtrl.text.trim().isEmpty) return;
    try {
      await FirebaseFirestore.instance.collection('customers').doc(uid).set({
        'address': _addressCtrl.text.trim(),
      }, SetOptions(merge: true));
    } catch (_) {}
  }

  // ── Place order ───────────────────────────────────────────────────────────
  Future<void> _placeOrder() async {
    // A second tap before the button rebuilds must not submit again
    // (placeRefillOrder is idempotent too, via _clientRequestId).
    if (_loading) return;
    final qty = _effectiveQty;
    final total = qty * _unitPrice;

    if (_orderCategory == 'Refill' && _selectedGallonIds.isEmpty) {
      setState(() => _error = 'Please select at least one gallon to refill.');
      return;
    }
    if (_orderCategory == 'Refill' &&
        _selectedGallonIds.length > CustomerGallonPagination.maxSelection) {
      setState(
        () => _error =
            'You can select up to ${CustomerGallonPagination.maxSelection} gallons per online refill order.',
      );
      return;
    }
    if (_orderType == 'Delivery' && _addressCtrl.text.trim().isEmpty) {
      setState(() => _error = 'Please enter your delivery address.');
      return;
    }
    if (_outOfStock) {
      setState(
        () => _error =
            'Not enough gallons in stock. Please try a smaller quantity or check back later.',
      );
      return;
    }
    if (_tenderRequired && _cashTendered <= 0) {
      setState(
        () => _error =
            'Please enter how much you will pay with (tap "Exact amount" if you have the exact cash).',
      );
      return;
    }
    if (_paymentMethod == 'Cash' && _billOpen && _cashTendered > 0) {
      if (_cashTendered < total) {
        setState(
          () => _error =
              'Amount is less than the total (₱${total.toStringAsFixed(2)}).',
        );
        return;
      }
      final pricing = FirestoreService.pricingNotifier.value;
      if (_cashTendered > pricing.getMaxTender(total)) {
        final cap = pricing.getChangeCap(total);
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(color: AppColors.border),
            ),
            title: Text(
              'Bill Too Large',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AppColors.text,
              ),
            ),
            content: Text(
              '${_pesos(_cashTendered)} is too large for a '
              '₱${total.toStringAsFixed(2)} order. '
              'Our rider can only bring up to ${_pesos(cap)} in change. '
              'Please prepare a smaller bill.',
              style: TextStyle(fontSize: 13, color: AppColors.text2),
            ),
            actions: [
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.accent2,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: const StadiumBorder(),
                ),
                child: const Text('OK', style: TextStyle(fontSize: 13)),
              ),
            ],
          ),
        );
        return;
      }
    }

    if (_paymentMethod == 'GCash') {
      final ref = _gcashRefCtrl.text.trim();
      if (ref.isEmpty) {
        setState(() => _error = 'Please enter your GCash reference number.');
        return;
      }
      if (!RegExp(r'^\d{10,13}$').hasMatch(ref)) {
        setState(() => _error = 'GCash reference number must be 10–13 digits.');
        return;
      }
      final sentErr = _gcashSentError(total);
      if (sentErr != null) {
        setState(() => _error = sentErr);
        return;
      }
      // Scoped duplicate ref check — pass customerId so the query matches the
      // Firestore rule that requires customerId == uid on customer list queries.
      // Any permission error is treated as "no duplicate" to avoid blocking checkout.
      setState(() {
        _loading = true;
        _error = null;
        _success = null;
      });
      final uid = AuthService.currentUser?.uid ?? '';
      String? dup;
      try {
        dup = await FirestoreService.findOrderByGcashRef(ref, customerId: uid);
      } catch (_) {
        dup = null; // query failed — don't block the order
      }
      if (!mounted) return;
      if (dup != null) {
        setState(() {
          _loading = false;
          _error =
              'This reference number was already used. Please check your GCash receipt.';
        });
        return;
      }
    }

    setState(() {
      _loading = true;
      _error = null;
      _success = null;
    });
    try {
      final user = AuthService.currentUser;
      if (user == null) throw Exception('Not logged in. Please sign in again.');

      final change = (_paymentMethod == 'Cash' && _cashTendered >= total)
          ? _cashTendered - total
          : null;

      final orderData = <String, dynamic>{
        'customerId': user.uid,
        'customerName': _customerName.isNotEmpty ? _customerName : 'Customer',
        'customerContact': _customerContact,
        'address': _orderType == 'Delivery'
            ? _addressCtrl.text.trim()
            : 'Pick-up — Station',
        'quantity': qty,
        'amount': total,
        'orderCategory': _orderCategory,
        'type': _orderType,
        'paymentMethod': _paymentMethod,
        'paymentStatus': 'Unpaid',
        'status': 'Pending',
        'notes': _notesCtrl.text.trim(),
        if (_orderCategory == 'Refill' && _selectedGallonIds.isNotEmpty)
          'gallonIds': _selectedGallonIds.toList(),
        if (_orderCategory == 'New Gallon')
          'inventoryItemName': '5-Gallon Container',
        if (_householdId.isNotEmpty) 'householdId': _householdId,
        if (_orderType == 'Delivery' && _orderLat != null) ...{
          'lat': _orderLat,
          'lng': _orderLng,
          'locationAccuracy': _orderAccuracy,
        },
        if (_orderType == 'Delivery' && _landmarkCtrl.text.trim().isNotEmpty)
          'landmark': _landmarkCtrl.text.trim(),
      };

      if (_paymentMethod == 'Cash' && _cashTendered >= total) {
        orderData['cashTendered'] = _cashTendered.toInt();
        orderData['change'] = change!.toInt();
      }
      if (_paymentMethod == 'GCash') {
        orderData['gcashRefNumber'] = _gcashRefCtrl.text.trim();
        orderData['amountSent'] = _gcashSent.toInt();
        if (_gcashSent > total) {
          orderData['overpaid'] = true;
          orderData['changeDue'] = (_gcashSent - total).toInt();
        }
      }

      // Refill: server-side placement — gallon lock, price and idempotency
      // are enforced in one transaction by placeRefillOrder.
      if (_orderCategory == 'Refill') {
        await FirestoreService.placeRefillOrder(
          gallonIds: _selectedGallonIds.toList(),
          orderType: _orderType,
          paymentMethod: _paymentMethod,
          address: _addressCtrl.text.trim(),
          notes: _notesCtrl.text.trim(),
          gcashRefNumber: _gcashRefCtrl.text.trim(),
          clientRequestId: _clientRequestId,
          cashTendered: _paymentMethod == 'Cash' && _cashTendered >= total
              ? _cashTendered.toInt()
              : null,
          amountSent: _paymentMethod == 'GCash' ? _gcashSent.toInt() : null,
          landmark: _landmarkCtrl.text.trim(),
          lat: _orderLat,
          lng: _orderLng,
          locationAccuracy: _orderAccuracy,
        );
        await _saveAddress(user.uid);
        if (!mounted) return;
        setState(() {
          _clientRequestId = _newRequestId(); // next checkout = new order
          _selectedGallonIds = {};
          _notesCtrl.clear();
          _billCtrl.clear();
          _gcashRefCtrl.clear();
          _gcashSentCtrl.clear();
          _cashTendered = 0;
          _showBillInput = false;
          _error = null;
        });
        widget.onTrackOrder?.call();
        return;
      }

      // New Gallon: inventory deduction and order creation are a single transaction.
      final DocumentReference orderRef =
          await FirestoreService.deductInventoryAndAddOrder(
            inventoryItemName: '5-Gallon Container',
            quantity: qty,
            orderData: orderData,
          );

      await _saveAddress(user.uid);

      _loadStock();

      setState(() {
        _showConfirmation = true;
        _confirmedOrderId = orderRef.id;
        _confirmedOrder = Map<String, dynamic>.from(orderData)
          ..['amount'] = total
          ..['change'] = change;
        // Reset form for next order
        _quantity = 1;
        _selectedGallonIds = {};
        _notesCtrl.clear();
        _billCtrl.clear();
        _gcashRefCtrl.clear();
        _gcashSentCtrl.clear();
        _cashTendered = 0;
        _showBillInput = false;
        _error = null;
        _success = null;
      });
    } catch (e) {
      final s = e.toString();
      final msg =
          (s.contains('permission-denied') ||
              s.contains('Missing or insufficient permissions'))
          ? "Couldn't place your order. Please try again or contact the station."
          : friendlyError(e);
      setState(() => _error = msg);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _retryInitialization() async {
    await _gallonsSub?.cancel();
    await _activeOrdersSub?.cancel();
    _gallonsSub = null;
    _activeOrdersSub = null;
    if (!mounted) return;
    setState(() {
      _profileLoading = true;
      _gallonsLoading = true;
      _stockLoading = true;
      _profileLoadError = null;
      _gallonsLoadError = null;
      _stockLoadError = null;
    });
    _loadProfile();
    _loadStock();
    _loadMyGallons();
  }

  Widget _initializationLoading() => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 500),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: 110,
              decoration: BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.border),
              ),
            ),
            const SizedBox(height: 18),
            const CircularProgressIndicator(strokeWidth: 2.5),
            const SizedBox(height: 10),
            Text(
              'Preparing your order form…',
              style: AppTextStyles.bodySmall.copyWith(color: AppColors.muted),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _initializationError(Object error) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.cloud_off_outlined, size: 44, color: AppColors.warn),
          const SizedBox(height: 12),
          Text(
            'Couldn’t prepare the order form',
            style: AppTextStyles.heading2,
          ),
          const SizedBox(height: 6),
          Text(
            friendlyError(error),
            textAlign: TextAlign.center,
            style: AppTextStyles.bodySmall,
          ),
          const SizedBox(height: 14),
          ElevatedButton(
            onPressed: _retryInitialization,
            child: const Text('Retry'),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    // Show confirmation screen after a successful order.
    if (_showConfirmation &&
        _confirmedOrderId != null &&
        _confirmedOrder != null) {
      return _confirmationScreen(_confirmedOrderId!, _confirmedOrder!);
    }

    final ready = CustomerOrderReadiness.isReady(
      profileResolved: !_profileLoading,
      gallonsResolved: !_gallonsLoading,
      inventoryResolved: !_stockLoading,
    );
    final initError = _profileLoadError ?? _gallonsLoadError ?? _stockLoadError;
    if (initError != null) return _initializationError(initError);
    if (!ready) return _initializationLoading();
    final productLayout = CustomerOrderReadiness.productLayoutForViewport(
      MediaQuery.sizeOf(context).width,
    );

    final qty = _effectiveQty;
    final total = qty * _unitPrice;
    final change = (_cashTendered > 0 && _cashTendered >= total)
        ? _cashTendered - total
        : null;

    // Info banner: shown at top when the customer has no gallons yet.
    final bool showNoBannerYet = !_gallonsLoading && _myGallons.isEmpty;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Closure / store-hours / capacity banners ─────────────────
              _OperationalBanner(),

              // ── No-gallon info banner (first-timer) ──────────────────────
              if (showNoBannerYet) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.accent2.withValues(alpha: 0.08),
                    border: Border.all(
                      color: AppColors.accent2.withValues(alpha: 0.3),
                    ),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.info_outline,
                        size: 16,
                        color: AppColors.accent2,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'New here? Start with a New Gallon — once it\'s delivered, '
                          'you can order refills anytime.',
                          style: AppTextStyles.bodyCustomer.copyWith(
                            color: AppColors.accent2,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],

              // ── Over-limit banner ────────────────────────────────────────
              if (_atCreditLimit) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.danger.withValues(alpha: 0.08),
                    border: Border.all(
                      color: AppColors.danger.withValues(alpha: 0.3),
                    ),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Flex(
                    direction:
                        productLayout == CustomerOrderProductLayout.stacked
                        ? Axis.vertical
                        : Axis.horizontal,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.block_outlined,
                        size: 16,
                        color: AppColors.danger,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'You have $_unpaidCount unpaid '
                          'order${_unpaidCount == 1 ? '' : 's'} '
                          '(${_pesos(_unpaidBalance)}). '
                          'Please settle with staff to order again.',
                          style: AppTextStyles.bodyCustomer.copyWith(
                            color: AppColors.danger,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ] else if (FirestoreService.creditNotifier.value.enabled &&
                  _unpaidCount > 0) ...[
                // Limit on but not reached — informational only.
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.warn.withValues(alpha: 0.08),
                    border: Border.all(
                      color: AppColors.warn.withValues(alpha: 0.3),
                    ),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.info_outline, size: 16, color: AppColors.warn),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Unpaid balance: ${_pesos(_unpaidBalance)} '
                          '($_unpaidCount order${_unpaidCount == 1 ? '' : 's'}). '
                          'You can still order — please settle with staff soon.',
                          style: AppTextStyles.bodyCustomer.copyWith(
                            color: AppColors.text,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],

              // ── Order Category Toggle ────────────────────────────────────
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  children: ['Refill', 'New Gallon'].map((cat) {
                    final active = _orderCategory == cat;
                    final isRefill = cat == 'Refill';
                    return Expanded(
                      child: GestureDetector(
                        onTap: () => setState(() {
                          _orderCategory = cat;
                          _selectedGallonIds = {};
                          _error = null;
                        }),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            vertical: 14,
                            horizontal: 6,
                          ),
                          decoration: BoxDecoration(
                            color: active
                                ? (isRefill
                                      ? AppColors.accent2
                                      : AppColors.accent)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    isRefill
                                        ? Icons.recycling
                                        : Icons.add_circle_outline,
                                    size: 18,
                                    color: active
                                        ? Colors.white
                                        : AppColors.muted,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    cat,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: active
                                          ? Colors.white
                                          : AppColors.muted,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                isRefill
                                    ? '₱${_refillPrice.toStringAsFixed(0)}/gal'
                                    : '₱${_newGallonPrice.toStringAsFixed(0)}/gal',
                                style: AppTextStyles.price.copyWith(
                                  color: active ? Colors.white : AppColors.text,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 12),

              // ── Refill: gallon selector ──────────────────────────────────
              if (_orderCategory == 'Refill') ...[
                _label('Select Gallon(s) to Refill'),
                const SizedBox(height: 6),
                if (_gallonsLoading)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      border: Border.all(color: AppColors.border),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Center(
                      child: CircularProgressIndicator(
                        color: AppColors.accent2,
                      ),
                    ),
                  )
                else if (_myGallons.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      vertical: 36,
                      horizontal: 24,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      border: Border.all(color: AppColors.border),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      children: [
                        Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(
                            color: AppColors.accent.withValues(alpha: 0.08),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.water_drop_outlined,
                            size: 28,
                            color: AppColors.accent.withValues(alpha: 0.6),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'You don\'t have a gallon yet',
                          style: AppTextStyles.heading2.copyWith(
                            color: AppColors.text,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Order a New Gallon first — refills become available after delivery.',
                          textAlign: TextAlign.center,
                          style: AppTextStyles.bodySmall,
                        ),
                        const SizedBox(height: 20),
                        GestureDetector(
                          onTap: () => setState(() {
                            _orderCategory = 'New Gallon';
                            _error = null;
                          }),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 28,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  AppColors.accent,
                                  const Color(0xFF0B8CE0),
                                ],
                              ),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.add_circle_outline,
                                  size: 16,
                                  color: Colors.white,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  'Get a New Gallon',
                                  style: AppTextStyles.bodyCustomer.copyWith(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else ...[
                  // Selection summary + all-pages bulk action.
                  () {
                    final availIds = _myGallons
                        .where((g) => _busyLabel(g) == null)
                        .map((g) => g['id'] as String)
                        .toList();
                    final bulkIds = availIds
                        .take(CustomerGallonPagination.maxSelection)
                        .toList();
                    final allSelected =
                        bulkIds.isNotEmpty &&
                        bulkIds.every(_selectedGallonIds.contains);
                    return Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${_selectedGallonIds.length} selected · '
                            'Max ${CustomerGallonPagination.maxSelection} per order',
                            style: AppTextStyles.labelMd.copyWith(
                              color: AppColors.text2,
                            ),
                          ),
                        ),
                        if (availIds.isNotEmpty)
                          TextButton(
                            onPressed: () => setState(() {
                              _selectedGallonIds =
                                  CustomerGallonPagination.selectAcrossAllPages(
                                    selectedIds: _selectedGallonIds,
                                    eligibleIds: availIds,
                                  );
                            }),
                            style: TextButton.styleFrom(
                              foregroundColor: AppColors.accent2,
                              minimumSize: const Size(0, 36),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                            ),
                            child: Text(
                              allSelected
                                  ? 'Deselect all'
                                  : availIds.length >
                                        CustomerGallonPagination.maxSelection
                                  ? 'Select ${CustomerGallonPagination.maxSelection} · all pages'
                                  : 'Select all · all pages',
                              style: AppTextStyles.labelMd.copyWith(
                                color: AppColors.accent2,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    );
                  }(),
                  const SizedBox(height: 4),
                  // All-gallons-busy banner
                  if (_myGallons.isNotEmpty &&
                      _myGallons.every((g) => _busyLabel(g) != null)) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.warn.withValues(alpha: 0.08),
                        border: Border.all(
                          color: AppColors.warn.withValues(alpha: 0.3),
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.info_outline,
                            size: 15,
                            color: AppColors.warn,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'All your gallons are currently in an active order. '
                              'Wait for it to complete before placing a new refill.',
                              style: AppTextStyles.labelMd.copyWith(
                                color: AppColors.warn,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  Container(
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      border: Border.all(color: AppColors.border),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      children:
                          CustomerGallonPagination.pageItems(
                            _myGallons,
                            _gallonPageIndex,
                          ).asMap().entries.map((entry) {
                            final g = entry.value;
                            final id = g['id'] as String;
                            final code = g['gallonCode'] as String? ?? id;
                            final status =
                                g['status'] as String? ?? 'Available';
                            final fills = g['fillCount'] as int? ?? 0;
                            final location = (g['location'] as String?) ?? '';
                            final busyLabel = _busyLabel(g);
                            final isBusy = busyLabel != null;
                            final selected = _selectedGallonIds.contains(id);
                            final visibleCount =
                                CustomerGallonPagination.pageItems(
                                  _myGallons,
                                  _gallonPageIndex,
                                ).length;
                            final isLast = entry.key == visibleCount - 1;

                            return GestureDetector(
                              onTap: isBusy
                                  ? null
                                  : () => setState(() {
                                      if (selected) {
                                        _selectedGallonIds.remove(id);
                                      } else {
                                        final eligibleIds = _myGallons
                                            .where(
                                              (item) =>
                                                  _busyLabel(item) == null,
                                            )
                                            .map(
                                              (item) => item['id'] as String,
                                            );
                                        _selectedGallonIds =
                                            CustomerGallonPagination.toggleSelection(
                                              selectedIds: _selectedGallonIds,
                                              gallonId: id,
                                              eligibleIds: eligibleIds,
                                            );
                                      }
                                    }),
                              child: Opacity(
                                opacity: isBusy ? 0.45 : 1.0,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? AppColors.accent2.withValues(
                                            alpha: 0.07,
                                          )
                                        : Colors.transparent,
                                    border: !isLast
                                        ? Border(
                                            bottom: BorderSide(
                                              color: AppColors.border,
                                            ),
                                          )
                                        : null,
                                    borderRadius: isLast
                                        ? const BorderRadius.vertical(
                                            bottom: Radius.circular(10),
                                          )
                                        : null,
                                  ),
                                  child: Row(
                                    children: [
                                      // Checkbox
                                      Container(
                                        width: 20,
                                        height: 20,
                                        decoration: BoxDecoration(
                                          color: selected
                                              ? AppColors.accent2
                                              : AppColors.surface2,
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                          border: Border.all(
                                            color: selected
                                                ? AppColors.accent2
                                                : AppColors.border,
                                          ),
                                        ),
                                        child: selected
                                            ? const Icon(
                                                Icons.check,
                                                size: 13,
                                                color: Colors.white,
                                              )
                                            : null,
                                      ),
                                      const SizedBox(width: 12),
                                      // Gallon icon
                                      Container(
                                        width: 36,
                                        height: 36,
                                        decoration: BoxDecoration(
                                          color: AppColors.accent2.withValues(
                                            alpha: 0.1,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                        child: Icon(
                                          Icons.water_drop,
                                          size: 18,
                                          color: AppColors.accent2,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              code,
                                              style: AppTextStyles.bodySmall
                                                  .copyWith(
                                                    color: AppColors.text,
                                                    fontWeight: FontWeight.w600,
                                                    fontFeatures: const [
                                                      FontFeature('tnum'),
                                                    ],
                                                  ),
                                            ),
                                            Text(
                                              'Fills: $fills  ·  Status: $status',
                                              style: AppTextStyles.labelMd,
                                            ),
                                            if (isBusy)
                                              Text(
                                                location.isNotEmpty
                                                    ? '$busyLabel · $location'
                                                    : busyLabel,
                                                style: AppTextStyles.labelMd
                                                    .copyWith(
                                                      color: AppColors.warn,
                                                    ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      // Price chip or busy indicator
                                      if (isBusy)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: AppColors.warn.withValues(
                                              alpha: 0.1,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                          ),
                                          child: Text(
                                            'Busy',
                                            style: AppTextStyles.labelMd
                                                .copyWith(
                                                  color: AppColors.warn,
                                                ),
                                          ),
                                        )
                                      else
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: AppColors.accent2.withValues(
                                              alpha: 0.1,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                          ),
                                          child: Text(
                                            '₱${_refillPrice.toStringAsFixed(0)}',
                                            style: AppTextStyles.labelMd
                                                .copyWith(
                                                  color: AppColors.accent2,
                                                ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                    ),
                  ),
                  if (CustomerGallonPagination.shouldShowControls(
                    _myGallons.length,
                  )) ...[
                    const SizedBox(height: 8),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final pages = CustomerGallonPagination.totalPagesFor(
                          _myGallons.length,
                        );
                        final previous = OutlinedButton.icon(
                          onPressed: _gallonPageIndex == 0
                              ? null
                              : () => setState(() => _gallonPageIndex--),
                          icon: const Icon(Icons.chevron_left, size: 18),
                          label: const Text('Previous'),
                        );
                        final indicator = Text(
                          'Page ${_gallonPageIndex + 1} of $pages',
                          style: AppTextStyles.bodySmall.copyWith(
                            color: AppColors.text,
                            fontWeight: FontWeight.w600,
                          ),
                        );
                        final next = OutlinedButton.icon(
                          onPressed: _gallonPageIndex >= pages - 1
                              ? null
                              : () => setState(() => _gallonPageIndex++),
                          iconAlignment: IconAlignment.end,
                          icon: const Icon(Icons.chevron_right, size: 18),
                          label: const Text('Next'),
                        );
                        final layout =
                            CustomerGallonPagination.controlsLayoutForViewport(
                              constraints.maxWidth,
                            );
                        if (layout == CustomerGallonPaginationLayout.stacked) {
                          return Column(
                            children: [
                              indicator,
                              const SizedBox(height: 6),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [previous, next],
                              ),
                            ],
                          );
                        }
                        return Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [previous, indicator, next],
                        );
                      },
                    ),
                  ],
                ],

                if (_selectedGallonIds.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.accent2.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(
                        color: AppColors.accent2.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.check_circle_outline,
                          size: 14,
                          color: AppColors.accent2,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${_selectedGallonIds.length} gallon'
                          '${_selectedGallonIds.length > 1 ? 's' : ''} selected  '
                          '·  Total: ₱${CustomerGallonPagination.totalPrice(selectedCount: _selectedGallonIds.length, price: _refillPrice).toStringAsFixed(0)}',
                          style: AppTextStyles.bodySmall.copyWith(
                            color: AppColors.accent2,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),
              ],

              // ── New Gallon: product card + stock ─────────────────────────
              if (_orderCategory == 'New Gallon') ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Flex(
                    direction:
                        productLayout == CustomerOrderProductLayout.stacked
                        ? Axis.vertical
                        : Axis.horizontal,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 72,
                        height: 72,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              AppColors.accent.withValues(alpha: 0.15),
                              const Color(0xFF0B8CE0).withValues(alpha: 0.08),
                            ],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: AppColors.accent.withValues(alpha: 0.2),
                          ),
                        ),
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Icon(
                              Icons.water_drop_rounded,
                              size: 38,
                              color: AppColors.accent.withValues(alpha: 0.3),
                            ),
                            Icon(
                              Icons.water_drop,
                              size: 26,
                              color: AppColors.accent,
                            ),
                          ],
                        ),
                      ),
                      SizedBox(
                        width:
                            productLayout ==
                                CustomerOrderProductLayout.sideBySide
                            ? 14
                            : 0,
                        height:
                            productLayout == CustomerOrderProductLayout.stacked
                            ? 12
                            : 0,
                      ),
                      if (productLayout ==
                          CustomerOrderProductLayout.sideBySide)
                        Expanded(child: _newGallonDetails())
                      else
                        _newGallonDetails(),
                      if (productLayout == CustomerOrderProductLayout.stacked)
                        const SizedBox(height: 10),
                      if (!_stockLoading)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: _availableStock == 0
                                ? AppColors.danger.withValues(alpha: 0.1)
                                : _lowStock
                                ? AppColors.warn.withValues(alpha: 0.1)
                                : AppColors.accent2.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: _availableStock == 0
                                  ? AppColors.danger.withValues(alpha: 0.3)
                                  : _lowStock
                                  ? AppColors.warn.withValues(alpha: 0.3)
                                  : AppColors.accent2.withValues(alpha: 0.3),
                            ),
                          ),
                          child: Text(
                            _availableStock == 0
                                ? 'Out of stock'
                                : _lowStock
                                ? '$_availableStock left'
                                : '$_availableStock available',
                            textAlign: TextAlign.center,
                            style: AppTextStyles.labelMd.copyWith(
                              color: _availableStock == 0
                                  ? AppColors.danger
                                  : _lowStock
                                  ? AppColors.warn
                                  : AppColors.accent2,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                if (!_stockLoading) ...[
                  if (_availableStock == 0)
                    _infoBanner(
                      Icons.inventory_2_outlined,
                      'Out of stock',
                      'No new gallons currently available.',
                      AppColors.danger,
                    )
                  else if (_lowStock)
                    _infoBanner(
                      Icons.warning_amber_rounded,
                      'Almost sold out!',
                      'Only $_availableStock gallon${_availableStock > 1 ? "s" : ""} remaining.',
                      AppColors.warn,
                    ),
                  const SizedBox(height: 12),
                ],

                // Quantity stepper (New Gallon only)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _label('Quantity'),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          _qtyBtn(Icons.remove, () {
                            if (_quantity > 1) setState(() => _quantity--);
                          }),
                          const SizedBox(width: 16),
                          Text(
                            '$_quantity',
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              color: AppColors.text,
                            ),
                          ),
                          const SizedBox(width: 16),
                          _qtyBtn(Icons.add, () {
                            if (_quantity >= 10) {
                              _showOverLimitDialog();
                              return;
                            }
                            if (!_stockLoading && _quantity < _availableStock) {
                              setState(() => _quantity++);
                            } else if (_availableStock == 999) {
                              setState(() => _quantity++);
                            }
                          }),
                          const Spacer(),
                          Text(
                            '₱$total',
                            style: AppTextStyles.price.copyWith(
                              color: AppColors.accent,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '₱${_newGallonPrice.toStringAsFixed(0)} per gallon (container + fill)',
                        style: AppTextStyles.bodySmall,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Max 10 gallons per online order.',
                        style: AppTextStyles.bodySmall.copyWith(
                          color: AppColors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],

              // ── Order Type ───────────────────────────────────────────────
              _label('Order Type'),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  children: ['Delivery', 'Pick-up'].map((t) {
                    final active = _orderType == t;
                    return Expanded(
                      child: GestureDetector(
                        onTap: () => setState(() {
                          _orderType = t;
                          _error = null;
                        }),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          decoration: BoxDecoration(
                            color: active
                                ? AppColors.accent
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                t == 'Delivery'
                                    ? Icons.delivery_dining
                                    : Icons.shopping_bag_outlined,
                                size: 14,
                                color: active ? Colors.white : AppColors.muted,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                t,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: active
                                      ? Colors.white
                                      : AppColors.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 16),

              // ── Address (Delivery only) ──────────────────────────────────
              if (_orderType == 'Delivery') ...[
                _label('Delivery Address'),
                const SizedBox(height: 6),
                TextField(
                  controller: _addressCtrl,
                  maxLines: 2,
                  maxLength: 200,
                  style: TextStyle(fontSize: 13, color: AppColors.text),
                  decoration: _inputDeco(
                    'Enter your complete delivery address',
                  ).copyWith(counterText: ''),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 44,
                  child: OutlinedButton.icon(
                    onPressed: _geoLoading ? null : _useCurrentLocation,
                    icon: _geoLoading
                        ? SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.accent,
                            ),
                          )
                        : Icon(
                            Icons.my_location,
                            size: 16,
                            color: AppColors.accent,
                          ),
                    label: Text(
                      _orderLat != null
                          ? 'Location pin ready ✓ (update)'
                          : 'Use my current location',
                      style: TextStyle(fontSize: 12, color: AppColors.accent),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(
                        color: AppColors.accent.withValues(alpha: 0.4),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ),
                ),
                if (_orderLat != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Location: ${_orderLat!.toStringAsFixed(5)}, '
                    '${_orderLng!.toStringAsFixed(5)} '
                    '(±${_orderAccuracy!.toStringAsFixed(0)} m)',
                    style: TextStyle(fontSize: 11, color: AppColors.muted),
                  ),
                  Text(
                    'This pin is attached to this order only after you submit it. The written address remains required.',
                    style: TextStyle(fontSize: 11, color: AppColors.muted),
                  ),
                ],
                const SizedBox(height: 8),
                _label('Landmark (optional)'),
                const SizedBox(height: 6),
                TextField(
                  controller: _landmarkCtrl,
                  maxLength: 100,
                  style: TextStyle(fontSize: 13, color: AppColors.text),
                  decoration: _inputDeco(
                    'e.g. Near the blue gate, beside sari-sari store',
                  ).copyWith(counterText: ''),
                ),
                const SizedBox(height: 16),
              ],

              // ── Payment Method ───────────────────────────────────────────
              _label('Payment Method'),
              const SizedBox(height: 6),
              Row(
                children: [
                  _payBtn(
                    'Cash',
                    Icons.payments_outlined,
                    'Pay at station / on delivery',
                  ),
                  const SizedBox(width: 8),
                  _payBtn(
                    'GCash',
                    Icons.phone_android_outlined,
                    _gcashConfigured
                        ? 'Pay first, then enter the reference no.'
                        : 'GCash not available yet',
                    disabled: !_gcashConfigured,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              if (_paymentMethod == 'Cash')
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surface2,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.info_outline,
                        size: 12,
                        color: AppColors.muted,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Cash — pay at the station or upon delivery.',
                          style: AppTextStyles.bodySmall,
                        ),
                      ),
                    ],
                  ),
                )
              else if (_paymentMethod == 'GCash')
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _gcashInfoCard(),
                    const SizedBox(height: 12),
                    _label('GCash Reference Number'),
                    const SizedBox(height: 4),
                    TextField(
                      controller: _gcashRefCtrl,
                      style: TextStyle(fontSize: 13, color: AppColors.text),
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: _inputDeco('e.g. 1234567890123'),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 4),
                    if (_gcashRefCtrl.text.isNotEmpty && !_gcashRefValid)
                      Text(
                        'Must be 10–13 digits.',
                        style: AppTextStyles.labelMd.copyWith(
                          color: AppColors.danger,
                        ),
                      )
                    else
                      Text(
                        'Found in your GCash receipt after sending the payment. '
                        'Staff will verify it upon delivery.',
                        style: AppTextStyles.labelMd.copyWith(
                          color: AppColors.muted,
                        ),
                      ),
                    const SizedBox(height: 12),
                    _label('Amount sent'),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        GestureDetector(
                          onTap: () => _gcashSentCtrl.text =
                              PesoInputFormatter.editingText(
                                _currentTotal.toInt(),
                              ),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: _gcashSent == _currentTotal
                                  ? AppColors.accent
                                  : AppColors.surface2,
                              border: Border.all(
                                color: _gcashSent == _currentTotal
                                    ? AppColors.accent
                                    : AppColors.border,
                              ),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'Exact amount  ${_pesos(_currentTotal)}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: _gcashSent == _currentTotal
                                    ? Colors.white
                                    : AppColors.text2,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _gcashSentCtrl,
                      style: TextStyle(fontSize: 13, color: AppColors.text),
                      keyboardType: TextInputType.number,
                      inputFormatters: [const TenderInputFormatter()],
                      decoration: _inputDeco('How much did you send?'),
                    ),
                    const SizedBox(height: 4),
                    if (_gcashSent > 0 &&
                        _gcashSentError(_currentTotal) != null)
                      Text(
                        _gcashSentError(_currentTotal)!,
                        style: AppTextStyles.labelMd.copyWith(
                          color: AppColors.danger,
                        ),
                      )
                    else if (_gcashSent > _currentTotal)
                      Text(
                        'You sent ${_pesos(_gcashSent - _currentTotal)} more than the total. '
                        'Staff will verify it and give you the change on '
                        '${_orderType == 'Delivery' ? 'delivery' : 'pick-up'}.',
                        style: AppTextStyles.labelMd.copyWith(
                          color: AppColors.accent2,
                        ),
                      ),
                  ],
                ),
              const SizedBox(height: 12),

              // ── Bill Amount (Cash only) ───────────────────────────────────
              if (_paymentMethod == 'Cash') ...[
                if (!_tenderRequired)
                  GestureDetector(
                    onTap: () => setState(() {
                      _showBillInput = !_showBillInput;
                      if (!_showBillInput) {
                        _billCtrl.clear();
                        _cashTendered = 0;
                      }
                    }),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        vertical: 10,
                        horizontal: 14,
                      ),
                      decoration: BoxDecoration(
                        color: _showBillInput
                            ? AppColors.accent.withValues(alpha: 0.08)
                            : AppColors.surface2,
                        border: Border.all(
                          color: _showBillInput
                              ? AppColors.accent.withValues(alpha: 0.4)
                              : AppColors.border,
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.payments_outlined,
                            size: 15,
                            color: _showBillInput
                                ? AppColors.accent
                                : AppColors.muted,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Enter Bill Amount',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: _showBillInput
                                    ? AppColors.accent
                                    : AppColors.text2,
                              ),
                            ),
                          ),
                          Icon(
                            _showBillInput
                                ? Icons.keyboard_arrow_up
                                : Icons.keyboard_arrow_down,
                            size: 18,
                            color: _showBillInput
                                ? AppColors.accent
                                : AppColors.muted,
                          ),
                        ],
                      ),
                    ),
                  ),

                if (_billOpen) ...[
                  if (!_tenderRequired) const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      border: Border.all(
                        color: AppColors.accent.withValues(alpha: 0.25),
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _tenderRequired
                              ? 'HOW MUCH WILL YOU PAY WITH? (REQUIRED)'
                              : 'HOW MUCH WILL YOU PAY WITH?',
                          style: AppTextStyles.labelMd.copyWith(
                            letterSpacing: 0.7,
                          ),
                        ),
                        const SizedBox(height: 8),
                        _buildBillChips(total),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _billCtrl,
                          focusNode: _billFocus,
                          keyboardType: TextInputType.number,
                          inputFormatters: [const TenderInputFormatter()],
                          style: TextStyle(
                            fontSize: 22,
                            color: AppColors.text,
                            fontWeight: FontWeight.bold,
                            fontFeatures: const [FontFeature('tnum')],
                          ),
                          decoration: InputDecoration(
                            hintText: '0',
                            hintStyle: TextStyle(
                              fontSize: 22,
                              color: AppColors.border,
                            ),
                            helperText: 'Enter the cash you will hand over',
                            helperStyle: AppTextStyles.labelMd,
                            filled: true,
                            fillColor: AppColors.surface2,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 12,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(6),
                              borderSide: BorderSide(color: AppColors.border),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(6),
                              borderSide: BorderSide(color: AppColors.border),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(6),
                              borderSide: BorderSide(color: AppColors.accent),
                            ),
                          ),
                        ),
                        if (_cashTendered > 0) ...[
                          const SizedBox(height: 10),
                          if (_cashTendered < total)
                            _changeRow(
                              Icons.warning_amber_rounded,
                              'Amount is less than the total (₱${total.toStringAsFixed(2)})',
                              AppColors.warn,
                            )
                          else if (_cashTendered >
                              FirestoreService.pricingNotifier.value
                                  .getMaxTender(total))
                            _changeRow(
                              Icons.error_outline,
                              'Too large — max ${_pesos(FirestoreService.pricingNotifier.value.getChangeCap(total))} change',
                              AppColors.danger,
                            )
                          else
                            _changeRow(
                              Icons.check_circle_outline,
                              'Your change: ₱${change!.toStringAsFixed(2)}',
                              AppColors.accent2,
                            ),
                        ],
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),
              ] else
                const SizedBox(height: 4),

              // ── Notes ────────────────────────────────────────────────────
              _label('Notes (Optional)'),
              const SizedBox(height: 6),
              TextField(
                controller: _notesCtrl,
                style: TextStyle(fontSize: 13, color: AppColors.text),
                maxLength: 200,
                decoration: _inputDeco(
                  'e.g. Leave at the gate, call on arrival',
                ).copyWith(counterText: ''),
              ),
              const SizedBox(height: 16),

              // ── Summary banner ───────────────────────────────────────────
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.08),
                  border: Border.all(
                    color: AppColors.accent.withValues(alpha: 0.3),
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.receipt_long_outlined,
                      size: 16,
                      color: AppColors.accent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '$qty gallon${qty != 1 ? 's' : ''} · $_orderCategory · '
                        '$_orderType · $_paymentMethod · ₱$total'
                        '${change != null ? ' · Change ₱${change.toStringAsFixed(0)}' : ''}',
                        style: AppTextStyles.bodySmall.copyWith(
                          color: AppColors.accent,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              if (_error != null) _msgBox(_error!, AppColors.danger),
              if (_success != null) _msgBox(_success!, AppColors.accent2),
              if (_error != null || _success != null)
                const SizedBox(height: 12),

              // ── Submit button ─────────────────────────────────────────────
              GestureDetector(
                onTap: _canPlaceOrder ? _placeOrder : null,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  decoration: BoxDecoration(
                    gradient: _canPlaceOrder
                        ? LinearGradient(
                            colors: [AppColors.accent, const Color(0xFF0B8CE0)],
                          )
                        : null,
                    color: _canPlaceOrder ? null : AppColors.surface2,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: _loading
                      ? Center(
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.accent,
                            ),
                          ),
                        )
                      : (_orderCategory == 'New Gallon' && _availableStock == 0)
                      ? Text(
                          'Out of Stock',
                          textAlign: TextAlign.center,
                          style: AppTextStyles.bodyCustomer.copyWith(
                            fontWeight: FontWeight.bold,
                            color: AppColors.muted,
                          ),
                        )
                      : Text(
                          'Place Order',
                          textAlign: TextAlign.center,
                          style: AppTextStyles.bodyCustomer.copyWith(
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }

  // ── Widget helpers ────────────────────────────────────────────────────────

  Widget _newGallonDetails() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('New 5-Gallon Container', style: AppTextStyles.heading2),
      const SizedBox(height: 3),
      Text(
        'Includes container + first fill',
        style: AppTextStyles.bodySmall.copyWith(color: AppColors.text2),
      ),
      const SizedBox(height: 6),
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '₱${_newGallonPrice.toStringAsFixed(0)}',
            style: AppTextStyles.heading2.copyWith(color: AppColors.accent),
          ),
          const SizedBox(width: 6),
          Text(
            'per gallon',
            style: AppTextStyles.bodySmall.copyWith(color: AppColors.text2),
          ),
        ],
      ),
    ],
  );

  Widget _buildBillChips(double orderTotal) {
    final pricing = FirestoreService.pricingNotifier.value;
    final maxTend = pricing.getMaxTender(orderTotal);
    final bills = [
      50.0,
      100.0,
      500.0,
      1000.0,
    ].where((b) => b >= orderTotal && b <= maxTend).toList();
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        _billChip('Exact amount  ${_pesos(orderTotal)}', orderTotal),
        for (final b in bills) _billChip(_pesos(b), b),
      ],
    );
  }

  Widget _billChip(String label, double amount) {
    final active = _cashTendered == amount;
    return GestureDetector(
      onTap: () {
        final intVal = amount.toInt();
        _billCtrl.text = PesoInputFormatter.editingText(intVal);
        setState(() => _cashTendered = amount);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: active ? AppColors.accent : AppColors.surface2,
          border: Border.all(
            color: active ? AppColors.accent : AppColors.border,
          ),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: active ? Colors.white : AppColors.text2,
            fontFeatures: const [FontFeature('tnum')],
          ),
        ),
      ),
    );
  }

  Widget _changeRow(IconData icon, String msg, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.08),
      border: Border.all(color: color.withValues(alpha: 0.35)),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Row(
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            msg,
            style: AppTextStyles.bodySmall.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _gcashInfoCard() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF0D7A4E).withValues(alpha: 0.08),
        border: Border.all(
          color: const Color(0xFF0D7A4E).withValues(alpha: 0.3),
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // QR image (shown after lazy load; tap to enlarge)
          if (_gcashQrDataUrl != null) ...[
            Center(
              child: GestureDetector(
                onTap: () =>
                    showGcashQrDialog(context, customerInstruction: true),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.memory(
                    _dataUrlBytes(_gcashQrDataUrl!),
                    width: 160,
                    height: 160,
                    fit: BoxFit.contain,
                    errorBuilder: (ctx, err, st) => const Icon(
                      Icons.broken_image,
                      size: 60,
                      color: Colors.grey,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Center(
              child: OutlinedButton.icon(
                onPressed: () {
                  final anchor = web.HTMLAnchorElement()
                    ..href = _gcashQrDataUrl!
                    ..setAttribute('download', 'gcash_qr.jpg');
                  web.document.body?.append(anchor);
                  anchor.click();
                  try {
                    anchor.remove();
                  } catch (_) {}
                },
                icon: const Icon(Icons.download_rounded, size: 14),
                label: const Text('Save QR', style: TextStyle(fontSize: 12)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF0D7A4E),
                  side: const BorderSide(color: Color(0xFF0D7A4E)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  shape: const StadiumBorder(),
                  minimumSize: const Size(0, 36),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          // Account name + number row
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: const Color(0xFF0D7A4E),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: const Center(
                  child: Text(
                    'G',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w900,
                      fontSize: 14,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _gcashAccountName,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.text,
                      ),
                    ),
                    Text(
                      _gcashAccountNumber,
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.text2,
                        fontFeatures: const [FontFeature('tnum')],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Scan or upload this QR in GCash, pay, then enter the reference number below.',
            style: TextStyle(fontSize: 11, color: AppColors.muted),
          ),
        ],
      ),
    );
  }

  Widget _payBtn(
    String method,
    IconData icon,
    String sub, {
    bool disabled = false,
  }) {
    final active = !disabled && _paymentMethod == method;
    return Expanded(
      child: GestureDetector(
        onTap: disabled
            ? null
            : () {
                setState(() {
                  _paymentMethod = method;
                  _error = null;
                  if (method != 'Cash') {
                    _showBillInput = false;
                    _billCtrl.clear();
                    _cashTendered = 0;
                  }
                });
                if (method == 'GCash') _loadGcashQr();
              },
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          decoration: BoxDecoration(
            color: active
                ? AppColors.accent.withValues(alpha: 0.12)
                : AppColors.surface2,
            border: Border.all(
              color: active ? AppColors.accent : AppColors.border,
            ),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            children: [
              Icon(
                icon,
                size: 18,
                color: disabled
                    ? AppColors.muted
                    : active
                    ? AppColors.accent
                    : AppColors.muted,
              ),
              const SizedBox(height: 4),
              Text(
                method,
                style: AppTextStyles.bodySmall.copyWith(
                  fontWeight: FontWeight.w600,
                  color: disabled
                      ? AppColors.muted
                      : active
                      ? AppColors.accent
                      : AppColors.text,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                sub,
                style: AppTextStyles.labelMd,
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _infoBanner(IconData icon, String title, String body, Color color) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          border: Border.all(color: color.withValues(alpha: 0.35)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: RichText(
                text: TextSpan(
                  children: [
                    TextSpan(
                      text: '$title  ',
                      style: AppTextStyles.bodySmall.copyWith(
                        color: color,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    TextSpan(
                      text: body,
                      style: AppTextStyles.bodySmall.copyWith(
                        color: color.withValues(alpha: 0.8),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );

  Widget _qtyBtn(IconData icon, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    child: Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: AppColors.surface2,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(icon, size: 18, color: AppColors.text),
    ),
  );

  Widget _label(String text) => Text(
    text,
    style: TextStyle(
      fontSize: 14,
      color: AppColors.text2,
      fontWeight: FontWeight.w500,
    ),
  );

  InputDecoration _inputDeco(String hint) => InputDecoration(
    hintText: hint,
    hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
    filled: true,
    fillColor: AppColors.surface2,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(6),
      borderSide: BorderSide(color: AppColors.border),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(6),
      borderSide: BorderSide(color: AppColors.border),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(6),
      borderSide: BorderSide(color: AppColors.accent),
    ),
  );

  Widget _msgBox(String msg, Color color) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.1),
      border: Border.all(color: color.withValues(alpha: 0.4)),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(msg, style: AppTextStyles.bodySmall.copyWith(color: color)),
  );

  // ── Order Placed confirmation screen ─────────────────────────────────────
  Widget _confirmationScreen(String orderId, Map<String, dynamic> order) {
    final category = order['orderCategory'] as String? ?? 'Refill';
    final qty = order['quantity'] as int? ?? 1;
    final total = (order['amount'] as num? ?? 0).toDouble();
    final payment = order['paymentMethod'] as String? ?? 'Cash';
    final type = order['type'] as String? ?? 'Delivery';
    final gcashRef = order['gcashRefNumber'] as String? ?? '';
    final shortCode = 'ORD-${orderId.substring(0, 6).toUpperCase()}';

    final g = 'gallon${qty > 1 ? 's' : ''}';
    final nextSteps = category == 'Refill'
        ? (type == 'Delivery'
              ? [
                  'Station confirms your order',
                  'Our rider picks up your empty $g',
                  'Your $g are refilled at the station',
                  'Rider returns your refilled $g to you',
                ]
              : [
                  'Drop off your empty $g at the station',
                  'Staff refills your $g',
                  'Pick up your refilled $g when ready',
                ])
        : (type == 'Delivery'
              ? [
                  'Station confirms your order',
                  'Staff prepares your gallons',
                  'Rider delivers to your address',
                ]
              : [
                  'Station confirms your order',
                  'Staff prepares your gallons',
                  'Visit the station to pick up',
                ]);

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            children: [
              // ── Success icon ─────────────────────────────────────────
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: AppColors.accent2.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.check_circle_rounded,
                  size: 40,
                  color: AppColors.accent2,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Order Placed!',
                style: AppTextStyles.heading1.copyWith(color: AppColors.text),
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: AppColors.accent.withValues(alpha: 0.3),
                  ),
                ),
                child: Text(
                  shortCode,
                  style: AppTextStyles.bodySmall.copyWith(
                    color: AppColors.accent,
                    fontWeight: FontWeight.bold,
                    fontFeatures: const [FontFeature('tnum')],
                  ),
                ),
              ),
              const SizedBox(height: 24),

              // ── Order summary ────────────────────────────────────────
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  border: Border.all(color: AppColors.border),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  children: [
                    _summaryRow(
                      Icons.water_drop_outlined,
                      'Category',
                      category,
                    ),
                    const SizedBox(height: 10),
                    _summaryRow(
                      Icons.numbers_outlined,
                      'Quantity',
                      '$qty gallon${qty > 1 ? 's' : ''}',
                    ),
                    const SizedBox(height: 10),
                    _summaryRow(
                      Icons.payments_outlined,
                      'Total',
                      '₱${total.toStringAsFixed(0)}',
                    ),
                    const SizedBox(height: 10),
                    _summaryRow(
                      payment == 'GCash'
                          ? Icons.phone_android_outlined
                          : Icons.attach_money_outlined,
                      'Payment',
                      payment,
                    ),
                    const SizedBox(height: 10),
                    _summaryRow(
                      type == 'Delivery'
                          ? Icons.delivery_dining_outlined
                          : Icons.store_outlined,
                      'Method',
                      type,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // ── What happens next ────────────────────────────────────
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  border: Border.all(color: AppColors.border),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'What happens next',
                      style: AppTextStyles.bodyCustomer.copyWith(
                        fontWeight: FontWeight.w600,
                        color: AppColors.text,
                      ),
                    ),
                    const SizedBox(height: 14),
                    ...nextSteps.asMap().entries.map(
                      (e) => Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(
                                color: AppColors.accent.withValues(alpha: 0.1),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: AppColors.accent.withValues(
                                    alpha: 0.3,
                                  ),
                                ),
                              ),
                              child: Center(
                                child: Text(
                                  '${e.key + 1}',
                                  style: AppTextStyles.labelMd.copyWith(
                                    color: AppColors.accent,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                e.value,
                                style: AppTextStyles.bodySmall.copyWith(
                                  color: AppColors.text,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (payment == 'GCash') ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.warn.withValues(alpha: 0.08),
                          border: Border.all(
                            color: AppColors.warn.withValues(alpha: 0.3),
                          ),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.info_outline,
                              size: 14,
                              color: AppColors.warn,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                gcashRef.isNotEmpty
                                    ? 'GCash ref: $gcashRef — staff will verify your payment.'
                                    : 'Staff will verify your GCash payment before confirming.',
                                style: AppTextStyles.bodySmall.copyWith(
                                  color: AppColors.warn,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // ── Actions ──────────────────────────────────────────────
              GestureDetector(
                onTap: widget.onTrackOrder,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [AppColors.accent, const Color(0xFF0B8CE0)],
                    ),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(
                        Icons.local_shipping_outlined,
                        size: 18,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Track My Order',
                        style: AppTextStyles.bodyCustomer.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              GestureDetector(
                onTap: widget.onGoHome,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'Back to Home',
                    textAlign: TextAlign.center,
                    style: AppTextStyles.bodyCustomer.copyWith(
                      color: AppColors.text2,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }

  Widget _summaryRow(IconData icon, String label, String value) => Row(
    children: [
      Icon(icon, size: 14, color: AppColors.muted),
      const SizedBox(width: 8),
      Text(label, style: AppTextStyles.bodySmall),
      const Spacer(),
      Text(
        value,
        style: AppTextStyles.bodySmall.copyWith(
          color: AppColors.text,
          fontWeight: FontWeight.w600,
        ),
      ),
    ],
  );
}

// ── Items 4, 5, 7: operational banner shown above the order form ───────────────
// Shows a single-line orange/red banner when the store is closed, outside hours,
// or fully booked. Multiple conditions are concatenated.
class _OperationalBanner extends StatefulWidget {
  const _OperationalBanner();
  @override
  State<_OperationalBanner> createState() => _OperationalBannerState();
}

class _OperationalBannerState extends State<_OperationalBanner> {
  late final Stream<List<DocumentSnapshot>> _stream;

  @override
  void initState() {
    super.initState();
    _stream = _combinedStream();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<DocumentSnapshot>>(
      stream: _stream,
      builder: (ctx, snap) {
        if (!snap.hasData) return const SizedBox.shrink();
        final closure = snap.data![0];
        final storeHrs = snap.data![1];
        final capSettings = snap.data![2];
        final capCount = snap.data![3];

        final List<String> msgs = [];

        // Item 7: closure
        if (closure.exists && closure.data() != null) {
          final d = closure.data()! as Map<String, dynamic>;
          if (d['active'] == true) {
            msgs.add(
              (d['message'] as String?) ?? 'The store is temporarily closed.',
            );
          }
        }

        // Item 4: store hours
        if (msgs.isEmpty && storeHrs.exists && storeHrs.data() != null) {
          final d = storeHrs.data()! as Map<String, dynamic>;
          if (d['enabled'] == true) {
            final now = DateTime.now();
            final manila = now.toUtc().add(const Duration(hours: 8));
            final hhmm = manila.hour * 60 + manila.minute;
            final openTime = _parseHhmm(d['openTime'] as String? ?? '06:00');
            final closeTime = _parseHhmm(d['closeTime'] as String? ?? '20:00');
            final weekday = manila.weekday % 7; // Sun=0 … Sat=6
            final closedDays = ((d['closedDays'] as List<dynamic>?) ?? [])
                .cast<int>();
            if (closedDays.contains(weekday)) {
              msgs.add('The store is closed today.');
            } else if (hhmm < openTime || hhmm >= closeTime) {
              msgs.add(
                'Orders can be placed between '
                '${d['openTime'] ?? '06:00'} and ${d['closeTime'] ?? '20:00'}.',
              );
            }
          }
        }

        // Item 5: capacity
        if (capSettings.exists && capSettings.data() != null) {
          final d = capSettings.data()! as Map<String, dynamic>;
          if (d['enabled'] == true) {
            final count = (capCount.data() as Map<String, dynamic>?)?['count'];
            final cur = (count as num?)?.toInt() ?? 0;
            final limit = (d['dailyLimit'] as num?)?.toInt() ?? 50;
            if (cur >= limit) msgs.add('Fully booked for today.');
          }
        }

        if (msgs.isEmpty) return const SizedBox.shrink();

        return Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.danger.withValues(alpha: 0.08),
                border: Border.all(
                  color: AppColors.danger.withValues(alpha: 0.3),
                ),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline, size: 16, color: AppColors.danger),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      msgs.join(' '),
                      style: AppTextStyles.bodySmall.copyWith(
                        color: AppColors.danger,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
        );
      },
    );
  }

  static String _manilaDate() {
    final now = DateTime.now().toUtc().add(const Duration(hours: 8));
    return '${now.year}-${now.month.toString().padLeft(2, '0')}'
        '-${now.day.toString().padLeft(2, '0')}';
  }

  static int _parseHhmm(String s) {
    final parts = s.split(':');
    return (int.tryParse(parts[0]) ?? 0) * 60 +
        (parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0);
  }

  static Stream<List<DocumentSnapshot>> _combinedStream() {
    final db = FirebaseFirestore.instance;
    return db.collection('settings').snapshots().asyncMap((_) async {
      final today = _manilaDate();
      return Future.wait([
        db.doc('settings/closure').get(),
        db.doc('settings/storeHours').get(),
        db.doc('settings/capacity').get(),
        db.doc('stats/dailyCapacity_$today').get(),
      ]);
    });
  }
}
