import 'dart:js_interop';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;
import 'package:flutter/material.dart';
import 'core/routing/url_sync.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'core/constants/app_colors.dart';
import 'core/services/auth_service.dart';
import 'core/services/branding_service.dart';
import 'core/services/firestore_service.dart';
import 'core/debug/test_hooks.dart';
import 'core/session/session_guard.dart';
import 'core/widgets/app_logo.dart';
import 'features/auth/screens/login_screen.dart';
import 'features/auth/screens/register_screen.dart';
import 'features/household/screens/join_household_screen.dart';
import 'layout/main_layout.dart';
import 'layout/customer_layout.dart';

/// Called from _AuthGate when the first real screen is painted.
/// Triggers the HTML splash fade-out in index.html.
@JS('_alReady')
external void _jsAlReady();

/// Triggers the Firestore-crash safety net: shows a reconnecting overlay
/// and reloads the page (at most once per 30 s, sessionStorage-guarded).
@JS('_alReload')
external void _jsAlReload();

bool _isFirestoreAssertion(String msg) =>
    msg.contains('INTERNAL ASSERTION FAILED') ||
    (msg.contains('Firestore') && msg.contains('terminated'));

void _scheduleReload() {
  if (!kIsWeb) return;
  try { _jsAlReload(); } catch (_) {}
}

/// Reads the URL path and returns the portal: 'admin', 'staff', 'customer', 'register', or 'join'.
String _getPortal() {
  final path = Uri.base.path.toLowerCase();
  if (path.startsWith('/admin'))    return 'admin';
  if (path.startsWith('/staff'))    return 'staff';
  if (path.startsWith('/register')) return 'register';
  if (path.startsWith('/join/'))    return 'join';
  return 'customer';
}

/// Extracts the invite token from a /join/{token} URL.
String _getJoinToken() {
  final path = Uri.base.path;
  if (!path.startsWith('/join/')) return '';
  return path.substring('/join/'.length).split('/').first;
}

// Injected at build time via --dart-define=BUILD_TIME=<timestamp>.
// Printed to the browser console on every app start so deployed builds
// can be identified without opening the source.
const _kBuildTime     = String.fromEnvironment('BUILD_TIME',  defaultValue: 'dev');
// Pass --dart-define=SHOW_BUILD=true to enable auth-gate diagnostic logs.
const _kShowBuildLogs = bool.fromEnvironment('SHOW_BUILD');

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (kDebugMode) debugPrint('AquaLink build: $_kBuildTime');
  // Restore saved theme before the first frame so AppColors._current and
  // themeNotifier.value are both correct when _AuthGate / _splashScaffold build.
  themeNotifier.value = AppColors.loadSavedTheme();
  await Firebase.initializeApp(
    options: const FirebaseOptions(
      apiKey: 'AIzaSyAWp-t0KQsTN8uymRm_iiaADnFuOPuTaI0',
      authDomain: 'aqualink-ph.firebaseapp.com',
      // Emulator builds (responsive audit) use the local demo project.
      projectId: kUseEmulators ? 'demo-aqualink' : 'aqualink-ph',
      storageBucket: 'aqualink-ph.firebasestorage.app',
      messagingSenderId: '128246091405',
      appId: '1:128246091405:web:30ce802a12500c807edcc4',
    ),
  );
  if (kIsWeb) {
    FirebaseFirestore.instance.settings = const Settings(
      persistenceEnabled: false,
      webExperimentalAutoDetectLongPolling: true,
    );
  }
  TestHooks.connectEmulators();
  final testLogin = TestHooks.loginEmail;
  if (testLogin != null && AuthService.currentUser == null) {
    try {
      await AuthService.signIn(testLogin, 'password123');
    } catch (e) {
      debugPrint('[test-hooks] login failed: $e');
    }
  }
  FirestoreService.initPricing();
  FirestoreService.initStamps();
  BrandingService.start();

  // Global error hooks: catch Firestore SDK assertion failures that slip past
  // the listener-churn fixes and trigger a guarded page reload (Part C).
  FlutterError.onError = (FlutterErrorDetails details) {
    final msg = details.toString();
    if (_isFirestoreAssertion(msg)) {
      _scheduleReload();
    } else {
      FlutterError.presentError(details);
    }
    debugPrint('[flutter-error] $msg');
  };
  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    final msg = error.toString();
    if (_isFirestoreAssertion(msg)) {
      _scheduleReload();
      return true;
    }
    debugPrint('[platform-error] $msg\n$stack');
    return false;
  };

  runApp(AquaLinkApp(portal: _getPortal(), joinToken: _getJoinToken()));
}

class AquaLinkApp extends StatefulWidget {
  final String portal;
  final String joinToken;
  const AquaLinkApp({super.key, required this.portal, this.joinToken = ''});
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
    BrandingService.stop();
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
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.accent,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: const StadiumBorder(),
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: 20),
            textStyle: const TextStyle(
                fontWeight: FontWeight.w600, fontSize: 14, fontFamily: 'Inter'),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            shape: const StadiumBorder(),
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: 20),
            textStyle: const TextStyle(
                fontWeight: FontWeight.w600, fontSize: 14, fontFamily: 'Inter'),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            shape: const StadiumBorder(),
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            textStyle: const TextStyle(
                fontWeight: FontWeight.w500, fontSize: 14, fontFamily: 'Inter'),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.accent,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: const StadiumBorder(),
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: 20),
            textStyle: const TextStyle(
                fontWeight: FontWeight.w600, fontSize: 14, fontFamily: 'Inter'),
          ),
        ),
      ),
      darkTheme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: AppColors.bg,
        fontFamily: 'Inter',
        useMaterial3: false,
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.accent,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: const StadiumBorder(),
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: 20),
            textStyle: const TextStyle(
                fontWeight: FontWeight.w600, fontSize: 14, fontFamily: 'Inter'),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            shape: const StadiumBorder(),
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: 20),
            textStyle: const TextStyle(
                fontWeight: FontWeight.w600, fontSize: 14, fontFamily: 'Inter'),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            shape: const StadiumBorder(),
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            textStyle: const TextStyle(
                fontWeight: FontWeight.w500, fontSize: 14, fontFamily: 'Inter'),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.accent,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: const StadiumBorder(),
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: 20),
            textStyle: const TextStyle(
                fontWeight: FontWeight.w600, fontSize: 14, fontFamily: 'Inter'),
          ),
        ),
      ),
      // No named routes — _AuthGate's StreamBuilder handles all routing.
      // Logout in any layout just calls AuthService.signOut() and the
      // StreamBuilder rebuilds automatically to show LoginScreen.
      home: _AuthGate(portal: widget.portal, joinToken: widget.joinToken),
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
  final String joinToken;
  const _AuthGate({required this.portal, this.joinToken = ''});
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
  // Guards _jsAlReady() so it fires exactly once per app launch.
  bool _splashDismissed = false;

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
      if (_kShowBuildLogs) debugPrint('[_AuthGate] registering→false uid=${cu?.uid ?? "null"} — role cache cleared');
    } else {
      if (_kShowBuildLogs) debugPrint('[_AuthGate] registering→true uid=${AuthService.currentUser?.uid ?? "null"}');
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
              Text(BrandingService.fullName,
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

  // Signals the HTML splash to fade out (once). Scheduled as a post-frame
  // callback so it fires after the real screen's first paint, not mid-build.
  void _notifyReady() {
    if (_splashDismissed) return;
    _splashDismissed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _jsAlReady();
    });
  }

  // Shown while auth/role is loading on initial launch — plain background,
  // no logo.  The HTML splash (z-index 9999) covers this entirely; it is
  // only revealed when _notifyReady() fades the HTML splash away.
  Widget _emptyScreen() => Scaffold(backgroundColor: AppColors.bg,
      body: const SizedBox.expand());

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

        if (_kShowBuildLogs) {
          debugPrint('[_AuthGate] build: uid=${snapshot.data?.uid ?? "null"} '
              'state=${snapshot.connectionState.name} '
              'registering=$isRegistering portal=${widget.portal} '
              'regSplash=$_registrationSplash');
        }

        // During registration the user has already seen the real screen once,
        // so the HTML splash is long gone.  Use the Flutter splash to bridge
        // the Firestore-write → role-fetch gap.
        if (isRegistering) {
          return _splashScaffold(context, msg: 'Account created — signing you in…');
        }

        if (snapshot.connectionState == ConnectionState.waiting) {
          // Keep the registration message visible during the stream warm-up.
          // For a cold initial load, show the empty screen — the HTML splash
          // is still covering, so the user sees nothing change.
          return _registrationSplash
              ? _splashScaffold(context, msg: 'Account created — signing you in…')
              : _emptyScreen();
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
          if (widget.portal == 'register') {
            _notifyReady();
            return const RegisterScreen();
          }
          if (widget.portal == 'join') {
            _notifyReady();
            return JoinHouseholdScreen(token: widget.joinToken);
          }
          // Save the URL the user requested, then replace with the portal
          // root so Back never exposes the login form in browser history.
          // saveRedirectPath uses ??= so subsequent rebuilds are no-ops.
          UrlSync.saveRedirectPath(UrlSync.currentPath);
          UrlSync.replace('/${widget.portal}');
          _notifyReady();
          return LoginScreen(
            portal: widget.portal,
            initialError: AuthService.pendingRegistrationError,
          );
        }

        if (widget.portal == 'register') {
          _notifyReady();
          return const RegisterScreen();
        }

        if (widget.portal == 'join') {
          _notifyReady();
          return JoinHouseholdScreen(token: widget.joinToken);
        }

        final uid = user.uid;
        if (_roleFuture == null || _cachedUid != uid) {
          _cachedUid  = uid;
          if (_kShowBuildLogs) {
            debugPrint('[_AuthGate] getRole() uid=$uid portal=${widget.portal}');
          }
          _roleFuture = AuthService.getRole();
        }

        return FutureBuilder<String?>(
          future: _roleFuture,
          builder: (context, roleSnap) {
            if (roleSnap.connectionState == ConnectionState.waiting) {
              return _registrationSplash
                  ? _splashScaffold(context, msg: 'Account created — signing you in…')
                  : _emptyScreen();
            }
            final role = roleSnap.data ?? '';
            if (_kShowBuildLogs) {
              debugPrint('[_AuthGate] role="$role" uid=${user.uid} '
                  'portal=${widget.portal}');
            }

            if (widget.portal == 'admin' && role != 'admin') {
              AuthService.signOut();
              _notifyReady();
              return LoginScreen(portal: widget.portal,
                  initialError: 'Access denied. This portal is for Admin only.');
            }
            if (widget.portal == 'staff' && role != 'staff') {
              AuthService.signOut();
              _notifyReady();
              return LoginScreen(portal: widget.portal,
                  initialError: 'Access denied. This portal is for Staff only.');
            }
            if (widget.portal == 'customer' && role != 'customer') {
              AuthService.signOut();
              _notifyReady();
              return LoginScreen(portal: widget.portal,
                  initialError: 'Access denied. Please use the correct portal.');
            }

            // Portal is about to show — clear the registration flag and signal
            // the HTML splash to fade out (first launch only; _notifyReady is
            // idempotent for subsequent navigations).
            _registrationSplash = false;
            _notifyReady();

            if (role == 'customer') {
              return SessionGuard(key: ValueKey('sg-${user.uid}'), uid: user.uid,
                  role: role, child: const CustomerLayout());
            }
            return SessionGuard(key: ValueKey('sg-${user.uid}'), uid: user.uid,
                role: role, child: MainLayout(role: role));
          },
        );
      },
    );
  }
}
