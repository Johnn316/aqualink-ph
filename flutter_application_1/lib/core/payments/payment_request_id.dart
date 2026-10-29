import 'dart:math';

/// Generates an idempotency key that is safe on both Dart VM and web.
///
/// Keep each random bound below the JavaScript unsigned 32-bit boundary.
/// Passing `1 << 32` to Random.nextInt can be coerced to zero by the web
/// implementation and throw a RangeError before the payment dialog opens.
String newPaymentRequestId({DateTime? now, Random? random}) {
  final clock = now ?? DateTime.now();
  final source = random ?? Random.secure();
  final entropy = List.generate(
    4,
    (_) => source.nextInt(1 << 16).toRadixString(16).padLeft(4, '0'),
  ).join();
  return '${clock.microsecondsSinceEpoch}_$entropy';
}
