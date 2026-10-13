import 'dart:async' show unawaited;
import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:web/web.dart' as web;
import 'core/constants/app_colors.dart';
import 'core/services/auth_service.dart';
import 'core/widgets/app_logo.dart';
import 'features/auth/screens/login_screen.dart';
import 'features/auth/screens/register_screen.dart';
import 'layout/main_layout.dart';
import 'layout/customer_layout.dart';

/// Reads the URL path and returns the portal: 'admin', 'staff', 'customer', or 'register'.
String _getPortal() {
  final path = Uri.base.path.toLowerCase();
  if (path.startsWith('/admin')) return 'admin';
  if (path.startsWith('/staff')) return 'staff';
  if (path.startsWith('/register')) return 'register';
  return 'customer';
}

// Injected at build time via --dart-define=BUILD_TIME=<timestamp>.
// Printed to the browser console on every app start so deployed builds
// can be identified without opening the source.
const _kBuildTime = String.fromEnvironment('BUILD_TIME', defaultValue: 'dev');

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  debugPrint('AquaLink build: $_kBuildTime');
  // Restore saved theme before the first frame so AppColors._current and
  // themeNotifier.value are both correct when _AuthGate / _splashScaffold build.
  themeNotifier.value = AppColors.loadSavedTheme();
  await Firebase.initializeApp(
    options: const FirebaseOptions(
      apiKey: 'AIzaSyAWp-t0KQsTN8uymRm_iiaADnFuOPuTaI0',
      authDomain: 'aqualink-ph.firebaseapp.com',
      projectId: 'aqualink-ph',
      storageBucket: 'aqualink-ph.firebasestorage.app',
      messagingSenderId: '128246091405',
      appId: '1:128246091405:web:30ce802a12500c807edcc4',
    ),
  );
  runApp(AquaLinkApp(portal: _getPortal()));
  // Remove the HTML splash only after BOTH Flutter's first frame AND the
  // bundled fonts are ready, so the handoff is always seamless.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(web.document.fonts.ready.toDart.whenComplete(() {
      web.document.getElementById('_al_splash')?.remove();
    }));
  });
}

class AquaLinkApp extends StatefulWidget {
  final String portal;
  const AquaLinkApp({super.key, required this.portal});
  @override
  State<AquaLinkApp> createState() => _AquaLinkAppState();
}

class _AquaLinkAppState extends State<AquaLinkApp> {
  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onThemeChange);
  }

  void _onThemeChange() {
    if (themeNotifier.value == ThemeMode.dark) {
      AppColors.setDark();
    } else {
      AppColors.setLight();
    }
    setState(() {});
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onThemeChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AquaLink PH',
      debugShowCheckedModeBanner: false,
      themeMode: themeNotifier.value,
      theme: ThemeData(
        brightness: Brightness.light,
        scaffoldBackgroundColor: AppColors.bg,
        fontFamily: 'Inter',
        useMaterial3: false,
      ),
      darkTheme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: AppColors.bg,
        fontFamily: 'Inter',
        useMaterial3: false,
      ),
      // No named routes — _AuthGate's StreamBuilder handles all routing.
      // Logout in any layout just calls AuthService.signOut() and the
      // StreamBuilder rebuilds automatically to show LoginScreen.
      home: _AuthGate(portal: widget.portal),
    );
  }
}

// StatefulWidget so both the auth stream and the role Future are cached and
// not recreated on every parent rebuild (e.g. theme toggle).
//
// Stream: AuthService.authStateChanges is a getter that calls
//   _auth.authStateChanges() on every access, returning a NEW stream object
//   each time. If build() passes a new stream to StreamBuilder, didUpdateWidget
//   cancels the old subscription and resubscribes — briefly hitting
//   ConnectionState.waiting — which makes the builder return _loadingScaffold(),
//   disposing MainLayout/CustomerLayout and resetting their selected-index state.
//   Caching the stream in initState() prevents this entirely.
//
// Future: same problem — calling AuthService.getRole() inline would create a
//   new Future on every build, resetting FutureBuilder to waiting each time.
class _AuthGate extends StatefulWidget {
  final String portal;
  const _AuthGate({required this.portal});
  @override
  State<_AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<_AuthGate> {
  late final Stream<User?> _authStream;
  Future<String?>? _roleFuture;
  String? _cachedUid;
  // Set true from registering→false (with user present) until the portal
  // renders, so the "Account created — signing you in…" message is shown
  // continuously through both registration and the role-loading phases.
  bool _registrationSplash = false;

  @override
  void initState() {
    super.initState();
    _authStream = AuthService.authStateChanges;
    AuthService.registering.addListener(_onRegisteringChanged);
  }

  void _onRegisteringChanged() {
    if (!AuthService.registering.value) {
      _roleFuture = null;
      _cachedUid  = null;
      final cu = AuthService.currentUser;
      if (cu != null) {
        // Registration succeeded. Pre-start the role fetch so it's already
        // in-flight when the StreamBuilder delivers the auth event.
        _registrationSplash = true;
        _cachedUid           = cu.uid;
        _roleFuture          = AuthService.getRole();
      }
      debugPrint('[_AuthGate] registering→false uid=${cu?.uid ?? "null"} — role cache cleared');
    } else {
      debugPrint('[_AuthGate] registering→true uid=${AuthService.currentUser?.uid ?? "null"}');
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    AuthService.registering.removeListener(_onRegisteringChanged);
    super.dispose();
  }

  // context is required so MediaQuery.removePadding can zero out any
  // system-overlay insets (status bar, PWA safe-area) before Scaffold sees
  // them.  Without this, Scaffold.body starts below the top inset and Center
  // positions the column lower than the HTML splash does, causing a visible
  // downward jump at handoff.
  Widget _splashScaffold(BuildContext context, {String? msg}) =>
      MediaQuery.removePadding(
        context: context,
        removeTop: true,
        removeBottom: true,
        child: Scaffold(
          backgroundColor: AppColors.bg,
          body: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const AppLogo(),
              const SizedBox(height: 20),
              Text('AquaLink PH',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold,
                      color: AppColors.text)),
              const SizedBox(height: 6),
              Text('Edelycalie Water Refilling Station',
                  style: TextStyle(fontSize: 12, color: AppColors.accent2,
                      fontWeight: FontWeight.w500)),
              const SizedBox(height: 28),
              SizedBox(width: 24, height: 24,
                  child: CircularProgressIndicator(
                      strokeWidth: 2.5, color: AppColors.accent)),
              if (msg != null) ...[
                const SizedBox(height: 16),
                Text(msg,
                    style: TextStyle(fontSize: 13, color: AppColors.text2)),
              ],
            ]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    // StreamBuilder is ALWAYS in the tree so its subscription is never dropped.
    // The auth event fired by createUserWithEmailAndPassword arrives while
    // registration is still in progress; keeping the subscription alive means
    // we hold that snapshot and act on it the moment registering→false.
    return StreamBuilder<User?>(
      stream: _authStream,
      builder: (context, snapshot) {
        // Read registering synchronously — _onRegisteringChanged calls setState
        // so this value is always current when the builder runs.
        final isRegistering = AuthService.registering.value;

        debugPrint('[_AuthGate] build: uid=${snapshot.data?.uid ?? "null"} '
            'state=${snapshot.connectionState.name} '
            'registering=$isRegistering portal=${widget.portal} '
            'regSplash=$_registrationSplash');

        // During registration: always splash. Firestore writes are not done yet.
        if (isRegistering) {
          return _splashScaffold(context, msg: 'Account created — signing you in…');
        }

        if (snapshot.connectionState == ConnectionState.waiting) {
          // Keep the registration message visible during the stream warm-up.
          return _splashScaffold(context,
            msg: _registrationSplash ? 'Account created — signing you in…' : null,
          );
        }

        // ROOT-CAUSE FIX: After registering→false, the authStateChanges stream
        // event may not have arrived yet (it fires as a JS microtask), so
        // snapshot.data can be null even though the user IS signed in.
        // currentUser is updated synchronously by the Firebase JS SDK the moment
        // createUserWithEmailAndPassword() resolves — use it as the fallback.
        final user = snapshot.data ?? AuthService.currentUser;

        if (user == null) {
          _roleFuture         = null;
          _cachedUid          = null;
          _registrationSplash = false;
          if (widget.portal == 'register') return const RegisterScreen();
          return LoginScreen(
            portal: widget.portal,
            initialError: AuthService.pendingRegistrationError,
          );
        }

        if (widget.portal == 'register') return const RegisterScreen();

        final uid = user.uid;
        if (_roleFuture == null || _cachedUid != uid) {
          _cachedUid  = uid;
          debugPrint('[_AuthGate] getRole() uid=$uid portal=${widget.portal}');
          _roleFuture = AuthService.getRole();
        }

        return FutureBuilder<String?>(
          future: _roleFuture,
          builder: (context, roleSnap) {
            if (roleSnap.connectionState == ConnectionState.waiting) {
              // Maintain the same splash+message while the role is being fetched.
              return _splashScaffold(context,
                msg: _registrationSplash ? 'Account created — signing you in…' : null,
              );
            }
            final role = roleSnap.data ?? '';
            debugPrint('[_AuthGate] role="$role" uid=${user.uid} '
                'portal=${widget.portal}');

            if (widget.portal == 'admin' && role != 'admin') {
              AuthService.signOut();
              return LoginScreen(portal: widget.portal,
                  initialError: 'Access denied. This portal is for Admin only.');
            }
            if (widget.portal == 'staff' && role != 'staff') {
              AuthService.signOut();
              return LoginScreen(portal: widget.portal,
                  initialError: 'Access denied. This portal is for Staff only.');
            }
            if (widget.portal == 'customer' && role != 'customer') {
              AuthService.signOut();
              return LoginScreen(portal: widget.portal,
                  initialError: 'Access denied. Please use the correct portal.');
            }

            // Portal is about to show — clear the registration flag.
            _registrationSplash = false;

            if (role == 'customer') return const CustomerLayout();
            return MainLayout(role: role);
          },
        );
      },
    );
  }
}
