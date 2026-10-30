import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/features/customer_portal/widgets/customer_faq_sheet.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('published FAQ parser exposes only complete public items', () {
    final items = publishedFaqItems({
      'items': [
        {'q': 'How do I order?', 'a': 'Open the Order page.'},
        {'q': 'Private draft', 'a': ''},
      ],
      'updatedBy': 'admin-secret',
    });

    expect(items, hasLength(1));
    expect(items.single.question, 'How do I order?');
    expect(items.single.answer, 'Open the Order page.');
  });

  testWidgets('Messages FAQ button opens readable expandable content', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 780);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomerFaqButton(
            faqStream: Stream.value({
              'items': [
                {'q': 'How do I order?', 'a': 'Open the Order page.'},
              ],
            }),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('customer-messages-faq')));
    await tester.pumpAndSettle();
    expect(find.text('Frequently Asked Questions'), findsOneWidget);
    expect(find.text('How do I order?'), findsOneWidget);
    await tester.tap(find.text('How do I order?'));
    await tester.pumpAndSettle();
    expect(find.text('Open the Order page.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('FAQ sheet reports loading and empty states', (tester) async {
    final pending = StreamController<Map<String, dynamic>>();
    addTearDown(pending.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PublishedFaqSheet(faqStream: pending.stream)),
      ),
    );
    expect(find.byKey(const Key('customer-faq-loading')), findsOneWidget);

    pending.add(const {});
    await tester.pump();
    expect(find.byKey(const Key('customer-faq-empty')), findsOneWidget);
    expect(find.text('No FAQs have been published yet.'), findsOneWidget);
  });

  testWidgets('FAQ sheet reports permission denial without raw SDK text', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PublishedFaqSheet(
            faqStream: Stream.error(
              FirebaseException(
                plugin: 'cloud_firestore',
                code: 'permission-denied',
                message: 'Missing or insufficient permissions.',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('customer-faq-error')), findsOneWidget);
    expect(
      find.text('FAQs are not available for this account.'),
      findsOneWidget,
    );
    expect(find.textContaining('Missing or insufficient'), findsNothing);
  });
}
