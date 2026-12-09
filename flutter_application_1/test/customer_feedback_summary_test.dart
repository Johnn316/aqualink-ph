import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/features/dashboard/widgets/customer_feedback_summary.dart';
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

void main() {
  test('counts valid ratings, averages them and sorts newest first', () {
    final summary = CustomerFeedbackSummary.fromOrders([
      feedbackOrder(
        name: 'Older Customer',
        rating: 3,
        at: DateTime(2026, 10, 20),
      ),
      feedbackOrder(
        name: 'Newest Customer',
        rating: 5,
        at: DateTime(2026, 10, 30),
        comment: 'Fast delivery',
      ),
      feedbackOrder(
        name: 'Invalid Legacy Rating',
        rating: 7,
        at: DateTime(2026, 10, 31),
      ),
    ]);

    expect(summary.totalRatings, 2);
    expect(summary.averageRating, 4);
    expect(summary.recent.first.customerName, 'Newest Customer');
    expect(summary.recent.first.comment, 'Fast delivery');
  });

  test('limits the dashboard list to three recent entries', () {
    final orders = List.generate(
      5,
      (index) => feedbackOrder(
        name: 'Customer $index',
        rating: 5,
        at: DateTime(2026, 10, 20 + index),
      ),
    );

    final summary = CustomerFeedbackSummary.fromOrders(orders);

    expect(summary.totalRatings, 5);
    expect(summary.recent, hasLength(3));
    expect(summary.recent.first.customerName, 'Customer 4');
  });
}
