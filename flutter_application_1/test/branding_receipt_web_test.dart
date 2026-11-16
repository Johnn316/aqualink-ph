@TestOn('browser')
library;

import 'dart:convert';

import 'package:flutter_application_1/core/widgets/receipt_dialog.dart';
import 'package:flutter_application_1/core/widgets/thermal_print.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';
import 'package:flutter_test/flutter_test.dart';

const _name = 'Symposium & Sons Water';
const _tagline = 'Pure <Daily> Water';

OrderModel _order() => OrderModel(
  id: 'order-123',
  customerId: 'customer-1',
  customerName: 'Pat Customer',
  customerContact: '+639171234567',
  address: '1 Test Street',
  quantity: 2,
  amount: 100,
  orderCategory: 'Refill',
  type: 'Delivery',
  paymentMethod: 'Cash',
  paymentStatus: 'Paid',
  status: 'Delivered',
  createdAt: DateTime(2026, 11, 16, 10, 30),
);

void main() {
  test(
    'standard receipt carries escaped branding and preserves receipt data',
    () {
      final html = ReceiptDialog.buildReceiptHtml(
        _order(),
        stationName: _name,
        stationTagline: _tagline,
      );

      expect(html, contains('SYMPOSIUM &amp; SONS WATER'));
      expect(html, contains('PURE &lt;DAILY&gt; WATER'));
      expect(html, contains('AquaLink PH'));
      expect(html, contains('order-123'));
      expect(html, contains('₱100.00'));
      expect(html, contains('Cash'));
    },
  );

  test('thermal HTML carries escaped branding and preserves receipt data', () {
    final html = buildThermalReceiptHtml(
      _order(),
      stationName: _name,
      stationTagline: _tagline,
    );

    expect(html, contains('SYMPOSIUM &amp; SONS WATER'));
    expect(html, contains('PURE &lt;DAILY&gt; WATER'));
    expect(html, contains('AquaLink PH'));
    expect(html, contains('order-123'));
    expect(html, contains('₱100.00'));
  });

  test('thermal PNG payload adds branding without changing order fields', () {
    final data =
        jsonDecode(
              buildThermalReceiptDataJson(
                _order(),
                stationName: _name,
                stationTagline: _tagline,
              ),
            )
            as Map<String, dynamic>;

    expect(data['stationName'], _name);
    expect(data['stationTagline'], _tagline);
    expect(data['orderId'], 'order-123');
    expect(data['total'], '100.00');
    expect(data['paymentMethod'], 'Cash');
    expect(data['isPaid'], isTrue);
  });
}
