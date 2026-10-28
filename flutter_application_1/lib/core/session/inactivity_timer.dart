import 'dart:async';

/// Signs a user out after [timeout] without activity, warning [warning]
/// before (customers 30 min, staff/admin 15 min by default; admin-configurable
/// in config/security). Pure Dart with an injectable clock so it is unit
/// tested without waiting.
class InactivityTimer {
  InactivityTimer({
    required this.timeout,
    this.warning = const Duration(seconds: 60),
    required this.onWarn,
    required this.onTimeout,
    this.onWarnCancelled,
    DateTime Function()? now,
    this.tick = const Duration(seconds: 1),
  }) : _now = now ?? DateTime.now;

  Duration timeout;
  final Duration warning;
  final void Function(Duration remaining) onWarn;
  final void Function() onTimeout;
  final void Function()? onWarnCancelled;
  final Duration tick;
  final DateTime Function() _now;

  DateTime? _last;
  Timer? _timer;
  bool _warned = false;
  bool _done = false;

  bool get isWarning => _warned;
  bool get isRunning => _timer != null;

  void start() {
    _last = _now();
    _warned = false;
    _done = false;
    _timer?.cancel();
    _timer = Timer.periodic(tick, (_) => check());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// Any user activity (pointer, key, scroll, "Stay signed in").
  void activity() {
    if (_done) return;
    _last = _now();
    if (_warned) {
      _warned = false;
      onWarnCancelled?.call();
    }
  }

  Duration get remaining {
    final last = _last;
    if (last == null) return timeout;
    final left = timeout - _now().difference(last);
    return left.isNegative ? Duration.zero : left;
  }

  /// Runs every [tick]; public for tests.
  void check() {
    if (_done || _last == null) return;
    final left = remaining;
    if (left == Duration.zero) {
      _done = true;
      stop();
      onTimeout();
    } else if (left <= warning && !_warned) {
      _warned = true;
      onWarn(left);
    }
  }
}
