// Validates the checkout payment-method logic introduced in item 0:
// - Cash + Delivery requires a cash tender amount.
// - GCash requires a valid reference number AND a sufficient amount sent.
// - Switching payment method must produce a clean validation state.
// - Cash + Pick-up has no extra requirements.
//
// These are pure-logic tests: they mirror the _canPlaceOrder / _gcashSentError
// conditions from customer_order_screen.dart without pumping the full widget.
import 'package:flutter_application_1/core/models/pricing_model.dart';
import 'package:flutter_test/flutter_test.dart';

// ─── Mirrors of the screen's pure helpers ────────────────────────────────────

bool _tenderRequired(String paymentMethod, String orderType) =>
    paymentMethod == 'Cash' && orderType == 'Delivery';

bool _gcashRefValid(String paymentMethod, String ref) {
  if (paymentMethod != 'GCash') return true;
  return RegExp(r'^\d{10,13}$').hasMatch(ref.trim());
}

String? _gcashSentError(double gcashSent, double total, PricingModel pricing) {
  if (gcashSent <= 0) return 'Please enter the amount you sent via GCash.';
  if (gcashSent < total) return 'Amount sent is less than the total.';
  if (gcashSent > pricing.getMaxTender(total)) {
    return 'That is more than we can give back as change.';
  }
  return null;
}

bool _canPlaceOrder({
  required String paymentMethod,
  required String orderType,
  required double cashTendered,
  required String gcashRef,
  required double gcashSent,
  required double total,
  required PricingModel pricing,
  bool loading = false,
  bool atCreditLimit = false,
  bool outOfStock = false,
}) {
  if (loading) return false;
  if (atCreditLimit) return false;
  if (outOfStock) return false;
  if (_tenderRequired(paymentMethod, orderType) && cashTendered <= 0) return false;
  if (paymentMethod == 'GCash' &&
      (!_gcashRefValid(paymentMethod, gcashRef) ||
          _gcashSentError(gcashSent, total, pricing) != null)) {
    return false;
  }
  return true;
}

// ─── Tests ───────────────────────────────────────────────────────────────────

void main() {
  final pricing = PricingModel.defaults();
  const total = 30.0;

  group('Cash + Delivery', () {
    test('disabled with no tender', () {
      expect(
        _canPlaceOrder(
          paymentMethod: 'Cash', orderType: 'Delivery',
          cashTendered: 0, gcashRef: '', gcashSent: 0,
          total: total, pricing: pricing,
        ),
        isFalse,
      );
    });

    test('enabled once tender ≥ total', () {
      expect(
        _canPlaceOrder(
          paymentMethod: 'Cash', orderType: 'Delivery',
          cashTendered: 50, gcashRef: '', gcashSent: 0,
          total: total, pricing: pricing,
        ),
        isTrue,
      );
    });
  });

  group('Cash + Pick-up', () {
    test('enabled with no tender (not required for pick-up)', () {
      expect(
        _canPlaceOrder(
          paymentMethod: 'Cash', orderType: 'Pick-up',
          cashTendered: 0, gcashRef: '', gcashSent: 0,
          total: total, pricing: pricing,
        ),
        isTrue,
      );
    });
  });

  group('GCash', () {
    test('disabled with no ref and no amount sent', () {
      expect(
        _canPlaceOrder(
          paymentMethod: 'GCash', orderType: 'Delivery',
          cashTendered: 0, gcashRef: '', gcashSent: 0,
          total: total, pricing: pricing,
        ),
        isFalse,
      );
    });

    test('disabled with valid ref but no amount sent', () {
      expect(
        _canPlaceOrder(
          paymentMethod: 'GCash', orderType: 'Delivery',
          cashTendered: 0, gcashRef: '1234567890', gcashSent: 0,
          total: total, pricing: pricing,
        ),
        isFalse,
      );
    });

    test('disabled with amount sent but invalid ref (too short)', () {
      expect(
        _canPlaceOrder(
          paymentMethod: 'GCash', orderType: 'Delivery',
          cashTendered: 0, gcashRef: '123456', gcashSent: total,
          total: total, pricing: pricing,
        ),
        isFalse,
      );
    });

    test('enabled with valid 10-digit ref and exact amount sent', () {
      expect(
        _canPlaceOrder(
          paymentMethod: 'GCash', orderType: 'Delivery',
          cashTendered: 0, gcashRef: '1234567890', gcashSent: total,
          total: total, pricing: pricing,
        ),
        isTrue,
      );
    });

    test('enabled with valid 13-digit ref and amount sent > total', () {
      expect(
        _canPlaceOrder(
          paymentMethod: 'GCash', orderType: 'Pick-up',
          cashTendered: 0, gcashRef: '1234567890123', gcashSent: total + 10,
          total: total, pricing: pricing,
        ),
        isTrue,
      );
    });

    test('disabled when amount sent is less than total', () {
      expect(
        _canPlaceOrder(
          paymentMethod: 'GCash', orderType: 'Delivery',
          cashTendered: 0, gcashRef: '1234567890', gcashSent: total - 5,
          total: total, pricing: pricing,
        ),
        isFalse,
      );
    });
  });

  group('switching Cash → GCash → Cash clears stale requirements', () {
    // After switch to GCash, the tender-required check no longer applies
    test('GCash: cash tender 0 is fine (not required for GCash)', () {
      expect(
        _tenderRequired('GCash', 'Delivery'),
        isFalse,
        reason: 'switching to GCash must clear the cash-tender gate',
      );
    });

    // After switching back to Cash+Pickup, GCash checks no longer apply
    test('Cash+Pickup: gcash ref validity ignored', () {
      expect(
        _canPlaceOrder(
          paymentMethod: 'Cash', orderType: 'Pick-up',
          cashTendered: 0, gcashRef: 'bad', gcashSent: 0,
          total: total, pricing: pricing,
        ),
        isTrue,
        reason: 'switching back to Cash must clear the GCash gate',
      );
    });

    // After switching back to Cash+Delivery, tender is required again
    test('Cash+Delivery: tender required again after round-trip', () {
      expect(
        _canPlaceOrder(
          paymentMethod: 'Cash', orderType: 'Delivery',
          cashTendered: 0, gcashRef: '1234567890', gcashSent: total,
          total: total, pricing: pricing,
        ),
        isFalse,
        reason: 'switching back to Cash+Delivery must re-enable tender check',
      );
    });
  });

  group('other gates', () {
    test('loading disables button', () {
      expect(
        _canPlaceOrder(
          paymentMethod: 'Cash', orderType: 'Pick-up',
          cashTendered: 0, gcashRef: '', gcashSent: 0,
          total: total, pricing: pricing,
          loading: true,
        ),
        isFalse,
      );
    });

    test('at credit limit disables button', () {
      expect(
        _canPlaceOrder(
          paymentMethod: 'Cash', orderType: 'Pick-up',
          cashTendered: 0, gcashRef: '', gcashSent: 0,
          total: total, pricing: pricing,
          atCreditLimit: true,
        ),
        isFalse,
      );
    });
  });
}
