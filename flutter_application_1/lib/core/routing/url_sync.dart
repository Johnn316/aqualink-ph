// Thin URL-sync layer for Flutter Web.
// Uses window.history pushState / replaceState so internal navigation
// appears in the browser history without triggering a page reload.
// A StreamController broadcasts path changes from the browser's own
// Back / Forward buttons (popstate events).
import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'url_sync_paths.dart';

// ── JS interop stubs ─────────────────────────────────────────────────────────

@JS('history.pushState')
external void _jsPush(JSAny? state, JSString title, JSString url);

@JS('history.replaceState')
external void _jsReplace(JSAny? state, JSString title, JSString url);

@JS('location.pathname')
external JSString get _jsPathname;

// ── UrlSync ──────────────────────────────────────────────────────────────────

class UrlSync {
  UrlSync._();

  static final StreamController<String> _ctrl =
      StreamController<String>.broadcast();

  // Stream of paths emitted when the user presses Back / Forward.
  static Stream<String> get pops => _ctrl.stream;

  static JSFunction? _popHandler;

  // Call once before using pops (idempotent).
  static void init() {
    if (_popHandler != null) return;
    _popHandler = _emitCurrentPath.toJS;
    globalContext.callMethod(
      'addEventListener'.toJS,
      'popstate'.toJS,
      _popHandler!,
    );
  }

  static void _emitCurrentPath() => _ctrl.add(currentPath);

  static void dispose() {
    if (_popHandler != null) {
      globalContext.callMethod(
        'removeEventListener'.toJS,
        'popstate'.toJS,
        _popHandler!,
      );
      _popHandler = null;
    }
  }

  // Current window.location.pathname — live read, reflects replaceState.
  static String get currentPath {
    final raw = _jsPathname.toDart;
    return raw.isEmpty ? '/' : raw;
  }

  // Push a new history entry (user can Back to the previous screen).
  static void push(String path) {
    if (UrlSyncPaths.shouldPush(currentPath, path)) {
      _jsPush(null, ''.toJS, path.toJS);
    }
  }

  // Replace the current history entry (no new Back step).
  static void replace(String path) => _jsReplace(null, ''.toJS, path.toJS);

  // ── Staff path ↔ nav-item id (delegates to UrlSyncPaths) ───────────────

  static String? staffIdFromPath(String path, {bool isAdmin = false}) =>
      UrlSyncPaths.staffIdFromPath(path, isAdmin: isAdmin);

  static String staffPathForId(String id, {bool isAdmin = false}) =>
      UrlSyncPaths.staffPathForId(id, isAdmin: isAdmin);

  static String staffPathForSettingsSection(
    String section, {
    bool isAdmin = false,
  }) => UrlSyncPaths.staffPathForSettingsSection(section, isAdmin: isAdmin);

  static String? settingsSectionFromPath(String path, {bool isAdmin = false}) =>
      UrlSyncPaths.settingsSectionFromPath(path, isAdmin: isAdmin);

  // ── Customer path ↔ screen index (delegates to UrlSyncPaths) ────────────

  static int? customerIndexFromPath(String path) =>
      UrlSyncPaths.customerIndexFromPath(path);

  static String customerPathForIndex(int index) =>
      UrlSyncPaths.customerPathForIndex(index);

  // ── Redirect-after-login (delegates to UrlSyncPaths) ────────────────────

  static String? get pendingRedirectPath => UrlSyncPaths.pendingRedirectPath;
  static set pendingRedirectPath(String? v) =>
      UrlSyncPaths.pendingRedirectPath = v;

  static void saveRedirectPath(String path) =>
      UrlSyncPaths.saveRedirectPath(path);

  static String? consumeRedirectPath() => UrlSyncPaths.consumeRedirectPath();
}
