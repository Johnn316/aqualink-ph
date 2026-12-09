@TestOn('browser')
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/features/dashboard/widgets/customer_feedback_card.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

OrderModel feedbackOrder({
  required String name,
  required int rating,
  required DateTime at,
  String comment = '',
}) => OrderModel.fromMap('order-$name-$rating', {
  'customerId': 'customer-$name',
  'customerName': name,
  'customerContact': '+639123456789',
  'address': 'Private delivery address',
  'quantity': 1,
  'amount': 35,
  'type': 'Delivery',
  'paymentMethod': 'Cash',
  'paymentStatus': 'Paid',
  'status': 'Delivered',
  'isHistorical': false,
  'feedback': {
    'rating': rating,
    'comment': comment,
    'createdAt': Timestamp.fromDate(at),
  },
});

Widget testApp(Widget child, double width) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(size: Size(width, 800)),
    child: Scaffold(
      body: SizedBox(
        width: width,
        child: SingleChildScrollView(child: child),
      ),
    ),
  ),
);

void main() {
  testWidgets('shows loading, empty and error states', (tester) async {
    await tester.pumpWidget(
      testApp(const CustomerFeedbackCard(orders: [], isLoading: true), 390),
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.pumpWidget(
      testApp(const CustomerFeedbackCard(orders: []), 390),
    );
    expect(find.text('No customer feedback yet.'), findsOneWidget);

    await tester.pumpWidget(
      testApp(
        const CustomerFeedbackCard(
          orders: [],
          errorMessage: 'Check your connection and refresh.',
        ),
        390,
      ),
    );
    expect(find.text('Could not load customer feedback.'), findsOneWidget);
  });

  for (final width in [320.0, 390.0, 768.0, 820.0, 1366.0]) {
    testWidgets('feedback card is responsive at ${width.toInt()}px', (
      tester,
    ) async {
      final orders = [
        feedbackOrder(
          name: 'Ana Customer With A Long Name',
          rating: 5,
          at: DateTime(2026, 10, 30),
          comment: 'Clean water and a quick, friendly delivery.',
        ),
        feedbackOrder(
          name: 'Ben Customer',
          rating: 4,
          at: DateTime(2026, 10, 29),
        ),
      ];

      await tester.pumpWidget(
        testApp(CustomerFeedbackCard(orders: orders), width),
      );

      expect(find.text('Customer Feedback'), findsOneWidget);
      expect(find.text('4.5'), findsOneWidget);
      expect(find.text('2 eligible ratings'), findsOneWidget);
      expect(find.text('Private delivery address'), findsNothing);
      expect(find.text('+639123456789'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
