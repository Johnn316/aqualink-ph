import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'core/constants/app_colors.dart';
import 'core/services/auth_service.dart';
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
        useMaterial3: false,
      ),
      darkTheme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: AppColors.bg,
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

  @override
  void initState() {
    super.initState();
    _authStream = AuthService.authStateChanges;
    // When registration finishes (registering → false), clear the role cache
    // so the StreamBuilder calls a fresh getRole() for the newly-written docs.
    // This listener fires synchronously before ValueListenableBuilder's own
    // setState, so _roleFuture is null by the time the builder runs.
    AuthService.registering.addListener(_onRegisteringChanged);
  }

  void _onRegisteringChanged() {
    if (!AuthService.registering.value) {
      _roleFuture = null;
      _cachedUid  = null;
      debugPrint('[_AuthGate] registering→false uid=${AuthService.currentUser?.uid ?? "null"} — role cache cleared');
    } else {
      debugPrint('[_AuthGate] registering→true uid=${AuthService.currentUser?.uid ?? "null"}');
    }
  }

  @override
  void dispose() {
    AuthService.registering.removeListener(_onRegisteringChanged);
    super.dispose();
  }

  Widget _splashScaffold({String? msg}) => Scaffold(
    backgroundColor: AppColors.bg,
    body: Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 64, height: 64,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [AppColors.accent, AppColors.accent.withValues(alpha: 0.7)],
              begin: Alignment.topLeft, end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(18),
          ),
          child: const Center(
            child: Icon(Icons.water_drop, color: Colors.white, size: 32),
          ),
        ),
        const SizedBox(height: 20),
        Text('AquaLink PH',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold,
                color: AppColors.text, fontFamily: 'monospace')),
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
  );

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: AuthService.registering,
      builder: (context, isRegistering, _) {
        if (isRegistering) {
          return _splashScaffold(msg: 'Account created — signing you in…');
        }
        return StreamBuilder<User?>(
          stream: _authStream,
          builder: (context, snapshot) {
            // Frame-timing safety: registering.value=true schedules a frame
            // rebuild but createUserWithEmailAndPassword fires authStateChanges
            // synchronously. This guard prevents getRole()/signOut() from
            // running on the brief event that arrives before the frame fires.
            if (AuthService.registering.value) {
              return _splashScaffold(msg: 'Account created — signing you in…');
            }

            debugPrint('[_AuthGate] auth event uid=${snapshot.data?.uid ?? "null"} '
                'state=${snapshot.connectionState.name} registering=${AuthService.registering.value} portal=${widget.portal}');

            if (snapshot.connectionState == ConnectionState.waiting) {
              return _splashScaffold();
            }
            if (snapshot.data == null) {
              // User logged out — clear cached role so next login re-fetches.
              _roleFuture = null;
              _cachedUid  = null;
              if (widget.portal == 'register') return const RegisterScreen();
              return LoginScreen(
                portal: widget.portal,
                initialError: AuthService.pendingRegistrationError,
              );
            }
            // Register portal is always shown regardless of auth state.
            if (widget.portal == 'register') return const RegisterScreen();

            // Only fetch role when the logged-in user changes, not on every rebuild.
            final uid = snapshot.data!.uid;
            if (_roleFuture == null || _cachedUid != uid) {
              _cachedUid  = uid;
              debugPrint('[_AuthGate] getRole() uid=$uid portal=${widget.portal}');
              _roleFuture = AuthService.getRole();
            }

            return FutureBuilder<String?>(
              future: _roleFuture,
              builder: (context, roleSnap) {
                if (roleSnap.connectionState == ConnectionState.waiting) {
                  return _splashScaffold();
                }
                final role = roleSnap.data ?? '';
                debugPrint('[_AuthGate] role="$role" uid=${snapshot.data?.uid} portal=${widget.portal}');

                // Security: role must match the portal the user is visiting.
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

                if (role == 'customer') return const CustomerLayout();
                return MainLayout(role: role);
              },
            );
          },
        );
      },
    );
  }
}
