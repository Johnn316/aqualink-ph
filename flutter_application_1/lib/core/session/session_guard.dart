import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/services/session_service.dart';
import 'package:flutter_application_1/core/session/inactivity_timer.dart';
import 'package:flutter_application_1/core/session/inactivity_warning_dialog.dart';
import 'package:flutter_application_1/core/session/session_validity.dart';

/// Defaults; an admin can change them in Settings (config/security).
const kCustomerIdleMinutes = 30;
const kStaffIdleMinutes = 15;

/// Wraps a signed-in portal: joins/starts the device session (newest login
/// wins), watches for activity and signs out after inactivity, with a
/// "Stay signed in?" warning 60 seconds before.
class SessionGuard extends StatefulWidget {
  const SessionGuard({
    super.key,
    required this.uid,
    required this.role,
    required this.child,
  });
  final String uid;
  final String role;
  final Widget child;

  @override
  State<SessionGuard> createState() => _SessionGuardState();
}

class _SessionGuardState extends State<SessionGuard> {
  late final InactivityTimer _timer;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _cfgSub;
  StreamSubscription<User?>? _authSub;
  final _warnSeconds = ValueNotifier<int>(60);
  Timer? _countdown;
  bool _dialogOpen = false;
  bool _signingOut = false;
  bool _renewing = false;

  bool get _isCustomer => widget.role == 'customer';

  Duration _idleFor(Map<String, dynamic>? cfg) {
    final key = _isCustomer ? 'customerIdleMinutes' : 'staffIdleMinutes';
    final def = _isCustomer ? kCustomerIdleMinutes : kStaffIdleMinutes;
    final v = (cfg?[key] as num?)?.toInt() ?? def;
    return Duration(minutes: v.clamp(2, 24 * 60));
  }

  @override
  void initState() {
    super.initState();
    SessionService.onStale = (msg) => _signOut(msg);
    SessionService.attach(widget.uid).catchError((Object e) {
      debugPrint('[session] attach failed: $e');
    });
    _timer = InactivityTimer(
      timeout: _idleFor(null),
      onWarn: _warn,
      onWarnCancelled: _closeWarning,
      onTimeout: () => _signOut(
        'You were signed out after ${_timer.timeout.inMinutes} minutes of inactivity.',
      ),
    )..start();
    _cfgSub = FirebaseFirestore.instance
        .doc('config/security')
        .snapshots()
        .listen(
          (s) => _timer.timeout = _idleFor(s.data()),
          onError: (Object _) {},
        );
    _authSub = FirebaseAuth.instance.authStateChanges().listen((user) {
      if (user?.uid != widget.uid) {
        _timer.stop();
        unawaited(_dismissWarning());
      }
    });
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  bool _onKey(KeyEvent e) {
    _activity();
    return false;
  }

  void _activity() {
    if (_dialogOpen) return; // only "Stay signed in" counts while warning
    _timer.activity();
    SessionService.touch();
  }

  void _warn(Duration left) {
    if (!mounted || _dialogOpen) return;
    _dialogOpen = true;
    _warnSeconds.value = left.inSeconds;
    _countdown?.cancel();
    _countdown = Timer.periodic(const Duration(seconds: 1), (_) {
      _warnSeconds.value = _timer.remaining.inSeconds;
    });
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => InactivityWarningDialog(
        seconds: _warnSeconds,
        backgroundColor: AppColors.surface,
        secondaryTextColor: AppColors.text2,
        onSignOut: () => _signOut(null),
        onStaySignedIn: _staySignedIn,
      ),
    ).whenComplete(() {
      _countdown?.cancel();
      _dialogOpen = false;
    });
  }

  Future<void> _staySignedIn() async {
    if (_renewing || _signingOut || !_dialogOpen) return;
    _renewing = true;
    try {
      final localSessionId = SessionService.currentId;
      final user = FirebaseAuth.instance.currentUser;
      final snap = await FirebaseFirestore.instance
          .collection('users')
          .doc(widget.uid)
          .get(const GetOptions(source: Source.server));
      final serverSessionId = snap.data()?['activeSessionId'] as String?;
      if (!sessionCanBeRenewed(
            expectedUid: widget.uid,
            authenticatedUid: user?.uid,
            activeSessionId: localSessionId,
            serverActiveSessionId: serverSessionId,
          ) ||
          FirebaseAuth.instance.currentUser?.uid != widget.uid ||
          SessionService.currentId != localSessionId) {
        await _signOut('Session expired. Sign in again.');
        return;
      }
      if (!mounted || !_dialogOpen || _signingOut) return;
      _timer.activity();
      SessionService.touch();
    } catch (e) {
      debugPrint('[session] renewal validation failed: $e');
      await _signOut('Session expired. Sign in again.');
    } finally {
      _renewing = false;
    }
  }

  void _closeWarning() {
    unawaited(_dismissWarning());
  }

  Future<void> _dismissWarning() async {
    if (!_dialogOpen) return;
    _dialogOpen = false;
    _countdown?.cancel();
    if (mounted) {
      await Navigator.of(context, rootNavigator: true).maybePop();
    }
  }

  Future<void> _signOut(String? message) async {
    if (_signingOut) return;
    _signingOut = true;
    _timer.stop();
    await _dismissWarning();
    if (message != null) AuthService.setPendingMessage(message);
    await AuthService.signOut(
      forgetSession: message != SessionService.staleMessage,
    );
  }

  @override
  void dispose() {
    _timer.stop();
    _countdown?.cancel();
    _cfgSub?.cancel();
    _authSub?.cancel();
    HardwareKeyboard.instance.removeHandler(_onKey);
    if (SessionService.onStale != null) SessionService.onStale = null;
    _warnSeconds.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (_) => _activity(),
    onPointerSignal: (_) => _activity(),
    onPointerHover: (_) => _activity(),
    child: widget.child,
  );
}
