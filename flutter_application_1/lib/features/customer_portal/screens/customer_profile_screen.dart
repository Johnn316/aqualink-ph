import 'dart:async';
import 'package:flutter_application_1/core/services/session_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/customer/customer_location_flow.dart';
import 'package:flutter_application_1/core/customer/customer_portal_state.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/legal/legal_text.dart';
import 'package:flutter_application_1/core/orders/order_debt.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/utils/geolocation_web.dart';
import 'package:flutter_application_1/core/utils/money_input.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/core/utils/ph_phone.dart';
import 'package:flutter_application_1/core/widgets/phone_field.dart';
import 'package:flutter_application_1/features/household/models/household_model.dart';
import 'package:flutter_application_1/core/services/household_service.dart';
import 'package:flutter_application_1/features/household/widgets/household_banners.dart';

class CustomerProfileScreen extends StatefulWidget {
  const CustomerProfileScreen({super.key});

  static bool _pendingFocusAddress = false;
  static void requestAddressFocus() => _pendingFocusAddress = true;

  /// Drives the badge on the Profile nav item in the drawer / avatar button.

  @override
  State<CustomerProfileScreen> createState() => _CustomerProfileScreenState();
}

class _CustomerProfileScreenState extends State<CustomerProfileScreen> {
  final _firstNameCtrl = TextEditingController();
  final _lastNameCtrl = TextEditingController();
  final _contactCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _landmarkCtrl = TextEditingController();
  final _addressFocus = FocusNode();
  final _draftGuard = CustomerProfileDraftGuard();
  bool _syncingProfileText = false;

  bool _loading = true;
  bool _saving = false;
  bool _geoLoading = false;
  bool _verified = false;
  bool _emailVerified = false;
  double _unpaidBalance = 0.0;
  int _unpaidCount = 0;
  bool _resending = false;
  String? _error;
  String? _success;
  String? _resendMsg;
  String _email = '';
  double? _savedLat;
  double? _savedLng;
  double? _savedAccuracy;

  DateTime? _lastResendAt;
  Timer? _resendTimer;

  StreamSubscription<DocumentSnapshot>? _sub;

  // Household state
  String _householdId = '';
  String _householdRole = '';
  HouseholdModel? _household;
  List<HouseholdRequestModel> _pendingRequests = [];

  @override
  void initState() {
    super.initState();
    for (final controller in [
      _firstNameCtrl,
      _lastNameCtrl,
      _contactCtrl,
      _addressCtrl,
      _landmarkCtrl,
    ]) {
      controller.addListener(_markProfileEdited);
    }
    themeNotifier.addListener(_onTheme);
    _loadProfile();
    _listenVerified();
    // Household doc + pending requests come from HouseholdService, which only
    // lists requests for the OWNER (members are denied by the rules).
    final svc = HouseholdService.instance;
    svc.init(AuthService.currentUser?.uid ?? '');
    svc.household.addListener(_onHousehold);
    svc.pendingRequests.addListener(_onHousehold);
    _onHousehold();
  }

  void _onHousehold() {
    if (!mounted) return;
    final svc = HouseholdService.instance;
    setState(() {
      _household = svc.household.value;
      _pendingRequests = svc.pendingRequests.value;
    });
  }

  void _markProfileEdited() {
    if (!_syncingProfileText) _draftGuard.markEdited();
  }

  void _syncProfileText(void Function() update) {
    _syncingProfileText = true;
    try {
      update();
      _draftGuard.markSynced();
    } finally {
      _syncingProfileText = false;
    }
  }

  void _listenVerified() {
    final user = AuthService.currentUser;
    if (user == null) return;
    _sub = FirebaseFirestore.instance
        .collection('customers')
        .doc(user.uid)
        .snapshots()
        .listen((snap) {
          if (!mounted) return;
          final data = snap.data() ?? {};
          final v = (data['verified'] as bool?) ?? false;
          final ub = (data['unpaidBalance'] as num?)?.toDouble() ?? 0.0;
          final uc = (data['unpaidCount'] as num?)?.toInt() ?? 0;
          final hid = (data['householdId'] as String?) ?? '';
          final hr = (data['householdRole'] as String?) ?? '';
          if (v != _verified ||
              ub != _unpaidBalance ||
              uc != _unpaidCount ||
              hid != _householdId ||
              hr != _householdRole) {
            setState(() {
              _verified = v;
              _unpaidBalance = ub;
              _unpaidCount = uc;
              _householdId = hid;
              _householdRole = hr;
            });
          }
          // Keep realtime account metadata fresh, but never replace an
          // unsaved local form draft (for example when saving a GPS pin emits
          // a customer-document snapshot).
          if (_draftGuard.shouldAcceptRemoteText) {
            final fn = (data['firstName'] ?? '') as String;
            final ln = (data['lastName'] ?? '') as String;
            final full = (data['fullName'] ?? data['name'] ?? '') as String;
            final incomingFirst = fn.isNotEmpty ? fn : _splitFirst(full);
            final incomingLast = ln.isNotEmpty ? ln : _splitLast(full);
            final raw = (data['contact'] ?? '') as String;
            final incomingContact = phPhoneSuffixFormatted(raw);
            final incomingAddress = (data['address'] ?? '') as String;
            final incomingLandmark = (data['landmark'] ?? '') as String;
            _syncProfileText(() {
              _firstNameCtrl.text = incomingFirst;
              _lastNameCtrl.text = incomingLast;
              _contactCtrl.text = incomingContact;
              _addressCtrl.text = incomingAddress;
              _landmarkCtrl.text = incomingLandmark;
            });
          }
          final lat = (data['lat'] as num?)?.toDouble();
          final lng = (data['lng'] as num?)?.toDouble();
          final acc = (data['locationAccuracy'] as num?)?.toDouble();
          if (lat != _savedLat || lng != _savedLng || acc != _savedAccuracy) {
            setState(() {
              _savedLat = lat;
              _savedLng = lng;
              _savedAccuracy = acc;
            });
          }
        });
  }

  static String _splitFirst(String full) {
    final idx = full.lastIndexOf(' ');
    return idx >= 0 ? full.substring(0, idx).trim() : full.trim();
  }

  static String _splitLast(String full) {
    final idx = full.lastIndexOf(' ');
    return idx >= 0 ? full.substring(idx + 1).trim() : '';
  }

  static String _cap(String s) {
    return s
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .map((w) => w[0].toUpperCase() + w.substring(1))
        .join(' ');
  }

  Future<void> _callHousehold(String fn, Map<String, dynamic> data) async {
    try {
      await FirebaseFunctions.instanceFor(
        region: 'asia-southeast1',
      ).httpsCallable(fn).call(SessionService.stamp(data));
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(friendlyError(e)),
            backgroundColor: AppColors.danger,
          ),
        );
      }
      rethrow;
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    HouseholdService.instance.household.removeListener(_onHousehold);
    HouseholdService.instance.pendingRequests.removeListener(_onHousehold);
    _resendTimer?.cancel();
    themeNotifier.removeListener(_onTheme);
    _firstNameCtrl.dispose();
    _lastNameCtrl.dispose();
    _contactCtrl.dispose();
    _addressCtrl.dispose();
    _landmarkCtrl.dispose();
    _addressFocus.dispose();
    super.dispose();
  }

  void _onTheme() => setState(() {});

  Future<void> _loadProfile() async {
    setState(() => _loading = true);
    try {
      final user = AuthService.currentUser;
      if (user == null) return;
      // Refresh so emailVerified reflects any recent click of the link.
      try {
        await user.reload();
      } catch (_) {}
      _email = AuthService.currentUser?.email ?? user.email ?? '';
      _emailVerified =
          AuthService.currentUser?.emailVerified ?? user.emailVerified;
      final doc = await FirebaseFirestore.instance
          .collection('customers')
          .doc(user.uid)
          .get();
      if (mounted) {
        final data = doc.exists ? doc.data()! : <String, dynamic>{};
        final fn = (data['firstName'] ?? '') as String;
        final ln = (data['lastName'] ?? '') as String;
        final full = (data['fullName'] ?? data['name'] ?? '') as String;
        final savedContact = (data['contact'] ?? '') as String;
        _syncProfileText(() {
          _firstNameCtrl.text = fn.isNotEmpty ? fn : _splitFirst(full);
          _lastNameCtrl.text = ln.isNotEmpty ? ln : _splitLast(full);
          _contactCtrl.text = phPhoneSuffixFormatted(savedContact);
          _addressCtrl.text = (data['address'] ?? '') as String;
          _landmarkCtrl.text = (data['landmark'] ?? '') as String;
        });
        _savedLat = (data['lat'] as num?)?.toDouble();
        _savedLng = (data['lng'] as num?)?.toDouble();
        _savedAccuracy = (data['locationAccuracy'] as num?)?.toDouble();
        _verified = data['verified'] as bool? ?? false;
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    final firstName = _cap(_firstNameCtrl.text);
    final lastName = _cap(_lastNameCtrl.text);
    final address = _addressCtrl.text.trim();
    final landmark = _landmarkCtrl.text.trim();
    final fullName = '$firstName $lastName'.trim();

    if (firstName.isEmpty) {
      setState(() => _error = 'First name cannot be empty.');
      return;
    }

    // PhoneField shows "XXX XXX XXXX" (with spaces) — normalize before save.
    final rawContact = _contactCtrl.text.trim();
    if (rawContact.isNotEmpty) {
      final phoneErr = validatePHPhone(rawContact);
      if (phoneErr != null) {
        setState(() => _error = phoneErr);
        return;
      }
    }
    final newNorm = normalizePHPhone(rawContact);

    setState(() {
      _saving = true;
      _error = null;
      _success = null;
    });

    final db = FirebaseFirestore.instance;
    final user = AuthService.currentUser;
    if (user == null) {
      setState(() {
        _saving = false;
        _error = 'Not logged in.';
      });
      return;
    }

    bool contactChanged = false;

    try {
      await db.runTransaction((tx) async {
        // ── Read current state ──────────────────────────────────────────────
        final customerSnap = await tx.get(
          db.collection('customers').doc(user.uid),
        );
        final oldData = customerSnap.data() ?? {};
        final oldContact = (oldData['contact'] as String?) ?? '';
        final oldNorm = normalizePHPhone(oldContact);
        // Only mark changed if user actually entered a new number (non-empty).
        contactChanged = newNorm.isNotEmpty && newNorm != oldNorm;

        // ── Phone index swap (only when number actually changed) ────────────
        if (contactChanged) {
          // Check the new number isn't already owned by another account.
          final newIndexSnap = await tx.get(
            db.collection('phoneIndex').doc(newNorm),
          );
          final newIndexUid = newIndexSnap.data()?['uid'] as String?;
          if (newIndexSnap.exists && newIndexUid != user.uid) {
            throw Exception('__phone_taken__');
          }

          // Delete old entry ONLY if it exists AND belongs to this user.
          // For legacy accounts the index may be missing or use a different key
          // format — skip silently rather than blocking the number change.
          if (oldNorm.isNotEmpty) {
            final oldIndexSnap = await tx.get(
              db.collection('phoneIndex').doc(oldNorm),
            );
            final oldIndexUid = oldIndexSnap.data()?['uid'] as String?;
            if (oldIndexSnap.exists && oldIndexUid == user.uid) {
              tx.delete(db.collection('phoneIndex').doc(oldNorm));
            }
          }

          // Write the new phoneIndex entry.
          tx.set(db.collection('phoneIndex').doc(newNorm), {
            'uid': user.uid,
            'createdAt': FieldValue.serverTimestamp(),
          });
        }

        // ── Customers update — ONLY the fields that are actually changing ───
        // Do NOT send contact when unchanged: avoids triggering the contact-size
        // rule against any legacy format stored in the doc.
        // Do NOT send email: adding it to the diff triggers email-format check.
        final customerFields = <String, dynamic>{
          'fullName': fullName,
          'firstName': firstName,
          'lastName': lastName,
          'address': address,
          'landmark': landmark,
          'updatedAt': FieldValue.serverTimestamp(),
        };
        if (_savedLat != null) {
          customerFields['lat'] = _savedLat;
          customerFields['lng'] = _savedLng;
          customerFields['locationAccuracy'] = _savedAccuracy;
        }
        if (contactChanged) customerFields['contact'] = newNorm;
        tx.update(db.collection('customers').doc(user.uid), customerFields);

        // ── Users update — name always; contact only when it changed ─────────
        final usersFields = <String, dynamic>{
          'name': fullName,
          'updatedAt': FieldValue.serverTimestamp(),
        };
        if (contactChanged) usersFields['contact'] = newNorm;
        tx.update(db.collection('users').doc(user.uid), usersFields);
      });

      // ── Propagate new contact to active orders — NON-BLOCKING ─────────────
      // Runs after the profile save so a profile failure doesn't leave orders
      // with a stale number. SMS already reads from the customer doc anyway,
      // so failure here is non-critical and is only logged.
      if (contactChanged) {
        try {
          const notActive = {
            'Delivered',
            'Picked Up',
            'Completed',
            'Cancelled',
          };
          final activeSnap = await db
              .collection('orders')
              .where('customerId', isEqualTo: user.uid)
              .where('isHistorical', isEqualTo: false)
              .get();
          if (activeSnap.docs.isNotEmpty) {
            final batch = db.batch();
            for (final doc in activeSnap.docs) {
              final status = (doc.data()['status'] as String?) ?? '';
              if (!notActive.contains(status)) {
                batch.update(doc.reference, {
                  'sessionId': ?SessionService.currentId,
                  'customerContact': newNorm,
                  'updatedAt': FieldValue.serverTimestamp(),
                });
              }
            }
            await batch.commit();
          }
        } catch (e) {
          debugPrint('[_save:orders] contact propagation failed (ignored): $e');
        }
      }

      if (mounted) {
        _draftGuard.markSynced();
        final msg = contactChanged
            ? 'Number updated. SMS updates will go to +63 ${PhPhone.mask(newNorm)}.'
            : 'Profile updated successfully!';
        setState(() => _success = msg);
      }
    } catch (e) {
      if (mounted) {
        // Thrown inside a transaction — boxed on web, so unwrap first.
        if (unwrapError(e).toString().contains('__phone_taken__')) {
          setState(
            () => _error =
                'This number is already registered to another account.',
          );
        } else {
          setState(() => _error = friendlyError(e));
        }
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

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
          'AquaLink will read your device location once to help fill in your '
          'delivery details. Your coordinates are stored only in your account '
          'and used only for delivery.',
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
      final user = AuthService.currentUser;
      if (user == null) throw StateError('Please sign in again.');
      final ref = FirebaseFirestore.instance
          .collection('customers')
          .doc(user.uid);
      final result = await CustomerLocationFlow.capturePersistAndVerify(
        locate: getCurrentLocation,
        persist: (location) => ref.update({
          ...CustomerLocationFlow.profileFields(location),
          'updatedAt': FieldValue.serverTimestamp(),
        }),
        readBack: () async {
          final data = (await ref.get()).data() ?? {};
          final lat = (data['lat'] as num?)?.toDouble();
          final lng = (data['lng'] as num?)?.toDouble();
          final accuracy = (data['locationAccuracy'] as num?)?.toDouble();
          if (lat == null || lng == null || accuracy == null) return null;
          return (lat: lat, lng: lng, accuracy: accuracy);
        },
      );
      if (!mounted) return;
      setState(() {
        _savedLat = result.lat;
        _savedLng = result.lng;
        _savedAccuracy = result.accuracy;
        _geoLoading = false;
        _success =
            'Location saved. Your written delivery address was not changed.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _geoLoading = false;
        _error = friendlyError(e);
      });
    }
  }

  Future<void> _resendVerificationEmail() async {
    final user = AuthService.currentUser;
    if (user == null) return;
    setState(() {
      _resending = true;
      _resendMsg = null;
    });
    try {
      await user.sendEmailVerification();
      _lastResendAt = DateTime.now();
      _resendTimer?.cancel();
      _resendTimer = Timer(const Duration(seconds: 60), () {
        if (mounted) setState(() {});
      });
      if (mounted) {
        setState(() {
          _resending = false;
          _resendMsg =
              'Verification email sent! Check your inbox and spam folder.';
        });
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        setState(() {
          _resending = false;
          _resendMsg = friendlyError(e);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _resending = false;
          _resendMsg = friendlyError(e);
        });
      }
    }
  }

  Widget _emailVerifiedRow() {
    if (_emailVerified) {
      return Row(
        children: [
          const Icon(
            Icons.verified_outlined,
            size: 14,
            color: Color(0xFF10B981),
          ),
          const SizedBox(width: 6),
          Text(
            'Email verified',
            style: AppTextStyles.bodySmall.copyWith(
              color: const Color(0xFF10B981),
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      );
    }

    final canResend =
        _lastResendAt == null ||
        DateTime.now().difference(_lastResendAt!) >=
            const Duration(seconds: 60);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.warning_amber_outlined, size: 14, color: AppColors.warn),
            const SizedBox(width: 6),
            Text(
              'Email not verified',
              style: AppTextStyles.bodySmall.copyWith(
                color: AppColors.warn,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        GestureDetector(
          onTap: (canResend && !_resending) ? _resendVerificationEmail : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.warn.withValues(alpha: 0.08),
              border: Border.all(color: AppColors.warn.withValues(alpha: 0.3)),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_resending)
                  SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.5,
                      color: AppColors.warn,
                    ),
                  )
                else
                  Icon(Icons.send_outlined, size: 12, color: AppColors.warn),
                const SizedBox(width: 5),
                Text(
                  canResend
                      ? 'Resend verification email'
                      : 'Sent — wait 60 s to resend',
                  style: AppTextStyles.labelMd.copyWith(
                    color: AppColors.warn,
                    fontWeight: canResend ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_resendMsg != null) ...[
          const SizedBox(height: 6),
          Text(
            _resendMsg!,
            style: AppTextStyles.labelMd.copyWith(
              color: _resendMsg!.toLowerCase().contains('sent')
                  ? AppColors.accent2
                  : AppColors.danger,
            ),
          ),
        ],
      ],
    );
  }

  String get _initials {
    final fn = _firstNameCtrl.text.trim();
    final ln = _lastNameCtrl.text.trim();
    if (fn.isEmpty && ln.isEmpty) return 'C';
    if (ln.isNotEmpty) {
      return '${fn.isNotEmpty ? fn[0] : ''}${ln[0]}'.toUpperCase();
    }
    return fn[0].toUpperCase();
  }

  void _showLegalDialog(String title, String content) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 500,
            maxHeight: MediaQuery.of(ctx).size.height * 0.8,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 16, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: TextStyle(
                          color: AppColors.text,
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.close, color: AppColors.muted, size: 20),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
              const Divider(height: 16),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                  child: Text(
                    content,
                    style: TextStyle(
                      color: AppColors.text2,
                      fontSize: 12.5,
                      height: 1.6,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Close'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (CustomerProfileScreen._pendingFocusAddress) {
      CustomerProfileScreen._pendingFocusAddress = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _addressFocus.requestFocus();
      });
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('My Profile', style: AppTextStyles.heading1),
              const SizedBox(height: 4),
              Text(
                'Update your name, contact number, and delivery address.',
                style: AppTextStyles.bodySmall,
              ),
              const SizedBox(height: 28),

              if (_loading)
                const Center(child: CircularProgressIndicator())
              else ...[
                // ── Avatar + email ─────────────────────────────────────────
                Center(
                  child: Column(
                    children: [
                      Container(
                        width: 76,
                        height: 76,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [AppColors.accent, const Color(0xFF0B8CE0)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          shape: BoxShape.circle,
                        ),
                        child: Center(
                          child: Text(
                            _initials,
                            style: const TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(_email, style: AppTextStyles.bodySmall),
                      const SizedBox(height: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.accent.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: AppColors.accent.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Text(
                          'Customer',
                          style: AppTextStyles.labelMd.copyWith(
                            color: AppColors.accent,
                          ),
                        ),
                      ),
                      if (_verified) ...[
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(
                              0xFF10B981,
                            ).withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: const Color(
                                0xFF10B981,
                              ).withValues(alpha: 0.35),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.verified_user,
                                size: 12,
                                color: Color(0xFF10B981),
                              ),
                              const SizedBox(width: 5),
                              const Text(
                                'Verified customer',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF10B981),
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // ── Unpaid balance banner ──────────────────────────────────
                if (_unpaidBalance > 0) ...[
                  _RemainingBalanceCard(
                    balance: _unpaidBalance,
                    count: _unpaidCount,
                    customerId: AuthService.currentUser?.uid ?? '',
                  ),
                  const SizedBox(height: 12),
                ],

                // ── Form card ──────────────────────────────────────────────
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Personal Information',
                        style: AppTextStyles.heading2.copyWith(
                          color: AppColors.text2,
                        ),
                      ),
                      const SizedBox(height: 16),

                      // First + Last name side by side
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: _field(
                              controller: _firstNameCtrl,
                              label: 'First Name',
                              hint: 'e.g. Juan',
                              icon: Icons.person_outline,
                              maxLength: 50,
                              onChanged: (_) => setState(() {}),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _field(
                              controller: _lastNameCtrl,
                              label: 'Last Name',
                              hint: 'e.g. dela Cruz',
                              icon: Icons.person_outline,
                              maxLength: 50,
                              onChanged: (_) => setState(() {}),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Contact Number',
                            style: AppTextStyles.bodySmall.copyWith(
                              color: AppColors.text2,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 4),
                          PhoneField(controller: _contactCtrl, borderRadius: 6),
                        ],
                      ),
                      const SizedBox(height: 14),
                      _field(
                        controller: _addressCtrl,
                        focusNode: _addressFocus,
                        label: 'Default Delivery Address',
                        hint: 'House No., Street, Barangay, City',
                        icon: Icons.location_on_outlined,
                        maxLines: 2,
                        maxLength: 200,
                      ),
                      Text(
                        'Enter the address a rider can read. The GPS pin below is an optional map reference and does not replace it.',
                        style: TextStyle(fontSize: 11, color: AppColors.muted),
                      ),
                      const SizedBox(height: 10),
                      // Geolocation button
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
                            _savedLat != null
                                ? 'Location saved ✓ (update)'
                                : 'Use my current location',
                            style: TextStyle(
                              fontSize: 13,
                              color: AppColors.accent,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(
                              color: AppColors.accent.withValues(alpha: 0.5),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                        ),
                      ),
                      if (_savedLat != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Saved: ${_savedLat!.toStringAsFixed(5)}, '
                          '${_savedLng!.toStringAsFixed(5)} '
                          '(±${_savedAccuracy!.toStringAsFixed(0)} m)',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.muted,
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      _field(
                        controller: _landmarkCtrl,
                        label: 'Landmark (optional)',
                        hint: 'e.g. Near the blue gate, beside sari-sari store',
                        icon: Icons.place_outlined,
                        maxLength: 100,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // ── Info note ─────────────────────────────────────────────
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surface2,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.info_outline,
                        size: 13,
                        color: AppColors.muted,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Your delivery address is pre-filled when you place a new order.',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.muted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // ── Messages ──────────────────────────────────────────────
                if (_error != null) _msgBox(_error!, AppColors.danger),
                if (_success != null) _msgBox(_success!, AppColors.accent2),
                if (_error != null || _success != null)
                  const SizedBox(height: 12),

                // ── Save button ───────────────────────────────────────────
                GestureDetector(
                  onTap: _saving ? null : _save,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    decoration: BoxDecoration(
                      gradient: _saving
                          ? null
                          : LinearGradient(
                              colors: [
                                AppColors.accent,
                                const Color(0xFF0B8CE0),
                              ],
                            ),
                      color: _saving ? AppColors.surface2 : null,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: _saving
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
                        : Text(
                            'Save Changes',
                            textAlign: TextAlign.center,
                            style: AppTextStyles.bodyCustomer.copyWith(
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                  ),
                ),
                const SizedBox(height: 16),

                // ── Household card ────────────────────────────────────────
                _HouseholdCard(
                  householdId: _householdId,
                  householdRole: _householdRole,
                  household: _household,
                  pendingRequests: _pendingRequests,
                  onCall: _callHousehold,
                ),
                const SizedBox(height: 16),

                // ── Terms & Privacy ───────────────────────────────────────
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
                      Text(
                        'Legal',
                        style: AppTextStyles.labelMd.copyWith(
                          color: AppColors.text2,
                        ),
                      ),
                      const SizedBox(height: 10),
                      _legalRow(
                        icon: Icons.description_outlined,
                        label: 'Terms and Conditions',
                        onTap: () => _showLegalDialog(
                          'Terms and Conditions',
                          LegalText.terms,
                        ),
                      ),
                      const SizedBox(height: 8),
                      _legalRow(
                        icon: Icons.privacy_tip_outlined,
                        label: 'Privacy Notice (RA 10173)',
                        onTap: () => _showLegalDialog(
                          'Privacy Notice',
                          LegalText.privacy,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // ── Danger zone ───────────────────────────────────────────
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border.all(
                      color: AppColors.danger.withValues(alpha: 0.3),
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Account',
                        style: AppTextStyles.labelMd.copyWith(
                          color: AppColors.text2,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Icon(
                            Icons.email_outlined,
                            size: 14,
                            color: AppColors.muted,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _email,
                              style: AppTextStyles.bodySmall.copyWith(
                                color: AppColors.text,
                              ),
                            ),
                          ),
                          Text(
                            'Email (cannot change)',
                            style: AppTextStyles.labelMd,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      _emailVerifiedRow(),
                      const SizedBox(height: 10),
                      GestureDetector(
                        onTap: () => _confirmLogout(context),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            color: AppColors.danger.withValues(alpha: 0.06),
                            border: Border.all(
                              color: AppColors.danger.withValues(alpha: 0.3),
                            ),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.logout,
                                size: 14,
                                color: AppColors.danger,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'Sign Out',
                                style: AppTextStyles.bodySmall.copyWith(
                                  color: AppColors.danger,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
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
      ),
    );
  }

  Widget _legalRow({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Row(
        children: [
          Icon(icon, size: 14, color: AppColors.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: AppTextStyles.bodySmall.copyWith(
                color: AppColors.accent,
                decoration: TextDecoration.underline,
              ),
            ),
          ),
          Icon(Icons.chevron_right, size: 16, color: AppColors.muted),
        ],
      ),
    );
  }

  void _confirmLogout(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        constraints: const BoxConstraints(maxWidth: 420),
        title: Text(
          'Sign Out?',
          style: TextStyle(
            color: AppColors.text,
            fontSize: 16,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          'You will be returned to the login screen.',
          style: TextStyle(color: AppColors.muted, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
              elevation: 0,
            ),
            onPressed: () {
              Navigator.pop(ctx);
              AuthService.signOut();
            },
            child: const Text('Sign Out'),
          ),
        ],
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
    FocusNode? focusNode,
    TextInputType inputType = TextInputType.text,
    int maxLines = 1,
    int? maxLength,
    ValueChanged<String>? onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: AppTextStyles.bodySmall.copyWith(
            color: AppColors.text2,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 4),
        TextField(
          controller: controller,
          focusNode: focusNode,
          keyboardType: inputType,
          maxLines: maxLines,
          maxLength: maxLength,
          style: AppTextStyles.bodyCustomer.copyWith(color: AppColors.text),
          onChanged: onChanged,
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
            prefixIcon: Icon(icon, size: 16, color: AppColors.muted),
            counterText: maxLength != null ? '' : null,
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
      ],
    );
  }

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
}

// ── Household Card ─────────────────────────────────────────────────────────────

class _HouseholdCard extends StatefulWidget {
  final String householdId;
  final String householdRole;
  final HouseholdModel? household;
  final List<HouseholdRequestModel> pendingRequests;
  final Future<void> Function(String fn, Map<String, dynamic> data) onCall;

  const _HouseholdCard({
    required this.householdId,
    required this.householdRole,
    required this.household,
    required this.pendingRequests,
    required this.onCall,
  });

  @override
  State<_HouseholdCard> createState() => _HouseholdCardState();
}

class _HouseholdCardState extends State<_HouseholdCard> {
  bool _busy = false;
  String? _inviteLink;
  final _nameCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty || name.length > 40) return;
    setState(() => _busy = true);
    try {
      await widget.onCall('createHousehold', {'name': name});
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rename() async {
    final ctrl = TextEditingController(text: widget.household?.name ?? '');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(
          'Rename Household',
          style: TextStyle(color: AppColors.text, fontSize: 15),
        ),
        content: TextField(
          controller: ctrl,
          maxLength: 40,
          decoration: InputDecoration(
            hintText: 'New name',
            counterText: '',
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
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),
          ),
          style: TextStyle(color: AppColors.text, fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final newName = ctrl.text.trim();
    if (newName.isEmpty) return;
    setState(() => _busy = true);
    try {
      await widget.onCall('renameHousehold', {'name': newName});
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createInvite() async {
    setState(() => _busy = true);
    try {
      final res = await FirebaseFunctions.instanceFor(
        region: 'asia-southeast1',
      ).httpsCallable('createInvite').call(SessionService.stamp({}));
      if (mounted) setState(() => _inviteLink = res.data['link'] as String?);
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(friendlyError(e)),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revokeInvite(String token) async {
    setState(() => _busy = true);
    try {
      await widget.onCall('revokeInvite', {'token': token});
      if (mounted) setState(() => _inviteLink = null);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(String uid, String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(
          'Remove Member?',
          style: TextStyle(color: AppColors.text, fontSize: 15),
        ),
        content: Text(
          'Remove $name from the household?',
          style: TextStyle(color: AppColors.text2, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await widget.onCall('removeMember', {'uid': uid});
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _leave() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(
          'Leave Household?',
          style: TextStyle(color: AppColors.text, fontSize: 15),
        ),
        content: Text(
          'You will be removed from the household.',
          style: TextStyle(color: AppColors.text2, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await widget.onCall('leaveHousehold', {});
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final noHousehold = widget.householdId.isEmpty;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.people_rounded, size: 15, color: AppColors.accent),
              const SizedBox(width: 8),
              Text(
                'Household',
                style: AppTextStyles.labelMd.copyWith(color: AppColors.text2),
              ),
              if (widget.householdRole == 'owner') ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.accent.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    'Owner',
                    style: TextStyle(
                      fontSize: 10,
                      color: AppColors.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),

          // "Kenzo Austria wants to join Albino House" + Approve / Decline.
          if (widget.householdRole == 'owner') const HouseholdRequestsBanner(),

          if (noHousehold) ...[
            Text(
              'Share orders and track deliveries with family.',
              style: TextStyle(fontSize: 12, color: AppColors.muted),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _nameCtrl,
                    maxLength: 40,
                    style: TextStyle(fontSize: 13, color: AppColors.text),
                    decoration: InputDecoration(
                      hintText: 'e.g. Rivera Family',
                      hintStyle: TextStyle(
                        color: AppColors.muted,
                        fontSize: 12,
                      ),
                      counterText: '',
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 10,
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
                      filled: true,
                      fillColor: AppColors.surface2,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: _busy ? null : _create,
                  child: _busy
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text('Create'),
                ),
              ],
            ),
          ] else if (widget.household != null) ...[
            // Household name + rename
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.household!.name,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppColors.text,
                    ),
                  ),
                ),
                if (widget.householdRole == 'owner')
                  TextButton.icon(
                    onPressed: _busy ? null : _rename,
                    icon: Icon(
                      Icons.edit_outlined,
                      size: 14,
                      color: AppColors.accent,
                    ),
                    label: Text(
                      'Rename',
                      style: TextStyle(fontSize: 12, color: AppColors.accent),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),

            // Invite section (owner only)
            if (widget.householdRole == 'owner') ...[
              if (_inviteLink == null)
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _createInvite,
                    icon: Icon(Icons.link_rounded, size: 15),
                    label: const Text('Invite Family'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.accent,
                      side: BorderSide(color: AppColors.accent),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                )
              else ...[
                Text(
                  'Invite Link',
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.muted,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 4),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surface2,
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _inviteLink!,
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.accent,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      InkWell(
                        onTap: () {
                          final messenger = ScaffoldMessenger.of(context);
                          Clipboard.setData(
                            ClipboardData(text: _inviteLink!),
                          ).then((_) {
                            messenger.showSnackBar(
                              const SnackBar(content: Text('Link copied!')),
                            );
                          });
                        },
                        child: Icon(
                          Icons.copy_rounded,
                          size: 15,
                          color: AppColors.muted,
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: _busy
                            ? null
                            : () {
                                final token = _inviteLink!.split('/').last;
                                _revokeInvite(token);
                              },
                        child: Icon(
                          Icons.link_off_rounded,
                          size: 15,
                          color: AppColors.danger,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
            ] else
              Text(
                'Only the owner can invite family members.',
                style: TextStyle(fontSize: 12, color: AppColors.muted),
              ),
            const SizedBox(height: 12),

            // Members list
            Text(
              'Members (${widget.household!.memberUids.length}/6)',
              style: TextStyle(
                fontSize: 11,
                color: AppColors.muted,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 6),
            _MembersList(
              household: widget.household!,
              currentRole: widget.householdRole,
              busy: _busy,
              onRemove: _remove,
            ),
            const SizedBox(height: 10),

            // Leave button (member only)
            if (widget.householdRole == 'member')
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _leave,
                  icon: Icon(
                    Icons.exit_to_app_rounded,
                    size: 15,
                    color: AppColors.danger,
                  ),
                  label: Text(
                    'Leave Household',
                    style: TextStyle(fontSize: 13, color: AppColors.danger),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(
                      color: AppColors.danger.withValues(alpha: 0.5),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

// Member rows from households/{hid}.members (members cannot read each other's
// customer docs). Missing entries — households created before the map
// existed — are filled once via refreshHouseholdMembers.
class _MembersList extends StatefulWidget {
  final HouseholdModel household;
  final String currentRole;
  final bool busy;
  final Future<void> Function(String uid, String name) onRemove;

  const _MembersList({
    required this.household,
    required this.currentRole,
    required this.busy,
    required this.onRemove,
  });

  @override
  State<_MembersList> createState() => _MembersListState();
}

class _MembersListState extends State<_MembersList> {
  bool _refreshRequested = false;

  @override
  void initState() {
    super.initState();
    _fillMissing();
  }

  @override
  void didUpdateWidget(_MembersList old) {
    super.didUpdateWidget(old);
    _fillMissing();
  }

  void _fillMissing() {
    final h = widget.household;
    final missing = h.memberUids.any((u) => !h.members.containsKey(u));
    if (!missing || _refreshRequested) return;
    _refreshRequested = true;
    HouseholdService.call('refreshHouseholdMembers', {}).catchError((Object e) {
      debugPrint('[MembersList] refresh failed: ${friendlyError(e)}');
    });
  }

  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  @override
  Widget build(BuildContext context) {
    final currentUid = AuthService.currentUser?.uid ?? '';
    final h = widget.household;
    // Owner first, then members by join date.
    final uids = [...h.memberUids]
      ..sort((a, b) {
        if (a == h.ownerUid) return -1;
        if (b == h.ownerUid) return 1;
        final ja = h.members[a]?.joinedAt;
        final jb = h.members[b]?.joinedAt;
        if (ja == null || jb == null) return 0;
        return ja.compareTo(jb);
      });
    return Column(
      children: uids.map((uid) {
        final m = h.members[uid];
        final name = (m?.name.isNotEmpty ?? false) ? m!.name : 'Loading…';
        final isOwner = uid == h.ownerUid;
        final isMe = uid == currentUid;
        final joined = m?.joinedAt;
        final roleColor = isOwner ? AppColors.accent : AppColors.accent2;
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.08),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: AppColors.accent.withValues(alpha: 0.25),
                  ),
                ),
                child: Center(
                  child: Text(
                    name.isNotEmpty ? name[0].toUpperCase() : '?',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.accent,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            '$name${isMe ? ' (you)' : ''}',
                            style: TextStyle(
                              fontSize: 13,
                              color: AppColors.text,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: roleColor.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            isOwner ? 'Owner' : 'Member',
                            style: TextStyle(
                              fontSize: 12,
                              color: roleColor,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (joined != null)
                      Text(
                        'Joined ${_months[joined.month - 1]} ${joined.day}, ${joined.year}',
                        style: TextStyle(fontSize: 12, color: AppColors.muted),
                      ),
                  ],
                ),
              ),
              if (!isOwner && widget.currentRole == 'owner')
                SizedBox(
                  height: 44,
                  child: TextButton(
                    onPressed: widget.busy
                        ? null
                        : () => widget.onRemove(uid, name),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.danger,
                    ),
                    child: const Text(
                      'Remove',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      }).toList(),
    );
  }
}

/// "Remaining balance ₱X" with a per-order breakdown (amount, paid so far,
/// remaining). The total comes from customers/{uid}.unpaidBalance, which the
/// server keeps as the sum of amount − amountPaid over debt orders.
class _RemainingBalanceCard extends StatefulWidget {
  final double balance;
  final int count;
  final String customerId;
  const _RemainingBalanceCard({
    required this.balance,
    required this.count,
    required this.customerId,
  });

  @override
  State<_RemainingBalanceCard> createState() => _RemainingBalanceCardState();
}

class _RemainingBalanceCardState extends State<_RemainingBalanceCard> {
  bool _open = false;
  late final Stream<QuerySnapshot> _stream =
      FirestoreService.streamUnpaidOrders(widget.customerId);

  String _date(DateTime? d) =>
      d == null ? '—' : '${d.month}/${d.day}/${d.year}';

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColors.danger.withValues(alpha: 0.08),
        border: Border.all(color: AppColors.danger.withValues(alpha: 0.3)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _open = !_open),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.account_balance_wallet_outlined,
                      size: 16,
                      color: AppColors.danger,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Remaining balance ${pesoFmt(widget.balance)} '
                        '(${widget.count} order${widget.count == 1 ? '' : 's'}). '
                        'Please visit the station to settle.',
                        style: AppTextStyles.bodySmall.copyWith(
                          color: AppColors.danger,
                        ),
                      ),
                    ),
                    Icon(
                      _open
                          ? Icons.keyboard_arrow_up
                          : Icons.keyboard_arrow_down,
                      size: 18,
                      color: AppColors.danger,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_open)
            StreamBuilder<QuerySnapshot>(
              stream: _stream,
              builder: (context, snap) {
                if (!snap.hasData) {
                  return const Padding(
                    padding: EdgeInsets.all(12),
                    child: Center(
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  );
                }
                final list =
                    snap.data!.docs
                        .map(
                          (d) => OrderModel.fromMap(
                            d.id,
                            d.data() as Map<String, dynamic>,
                          ),
                        )
                        .where(isDebt)
                        .toList()
                      ..sort(
                        (a, b) => (a.createdAt ?? DateTime(0)).compareTo(
                          b.createdAt ?? DateTime(0),
                        ),
                      );
                return Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                  child: Column(
                    children: [
                      for (final o in list)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Text(
                                  '${o.displayId} · ${_date(o.createdAt)} · ${o.categoryLabel} ×${o.quantity}'
                                  '${o.amountPaid > 0 ? '\n${pesoFmt(o.amount)} − paid ${pesoFmt(o.amountPaid)}' : ''}',
                                  style: AppTextStyles.labelMd.copyWith(
                                    color: AppColors.text2,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                pesoFmt(o.balanceDue),
                                style: AppTextStyles.labelMd.copyWith(
                                  color: AppColors.danger,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}
