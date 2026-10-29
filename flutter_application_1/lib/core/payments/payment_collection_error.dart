import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_application_1/core/utils/errors.dart';

enum PaymentCollectionFailureKind { staleBalance, internal, other }

class PaymentCollectionFailure {
  final PaymentCollectionFailureKind kind;
  final String message;

  const PaymentCollectionFailure(this.kind, this.message);
}

/// Classifies collection failures without exposing raw callable internals.
/// Only stale/eligibility failures trigger an authoritative balance refresh.
PaymentCollectionFailure classifyPaymentCollectionFailure(Object error) {
  final unwrapped = unwrapError(error);
  String? code;
  String message = '';

  if (unwrapped is FirebaseException) {
    code = unwrapped.code.split('/').last;
    message = unwrapped.message ?? '';
  } else if (unwrapped is Map) {
    code = unwrapped['code']?.toString().split('/').last;
    message = unwrapped['message']?.toString() ?? '';
  } else {
    final text = unwrapped.toString();
    final match = RegExp(
      r'(?:firebase_functions/)?(failed-precondition|internal|unavailable|permission-denied|invalid-argument|not-found)',
    ).firstMatch(text);
    code = match?.group(1);
    message = text;
  }

  final normalized = message.toLowerCase();
  final stale =
      code == 'failed-precondition' &&
      (normalized.contains('outstanding balance changed') ||
          normalized.contains('no longer eligible') ||
          normalized.contains('refresh collect payment'));

  if (stale) {
    debugPrint('[collectPayment] rejected: stale authoritative balance');
    return const PaymentCollectionFailure(
      PaymentCollectionFailureKind.staleBalance,
      'The outstanding balance has changed. Please review the updated amount before confirming.',
    );
  }

  if (code == 'internal' ||
      normalized == 'internal' ||
      normalized.contains('payment allocation did not reconcile') ||
      normalized.contains('saved payment result is incomplete')) {
    debugPrint('[collectPayment] failed: internal callable error');
    return const PaymentCollectionFailure(
      PaymentCollectionFailureKind.internal,
      'The payment could not be confirmed. Refresh the order to verify its balance, then try again with the same payment details.',
    );
  }

  debugPrint('[collectPayment] rejected: code=${code ?? 'unknown'}');
  return PaymentCollectionFailure(
    PaymentCollectionFailureKind.other,
    friendlyError(error),
  );
}
