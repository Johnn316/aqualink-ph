import 'package:flutter/material.dart';
import 'package:flutter_application_1/features/analytics/widgets/analytics_explanations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('financial wording states the existing ledger definitions', () {
    expect(AnalyticsExplanations.financial, contains('eligible order value'));
    expect(AnalyticsExplanations.financial,
        contains('Collected minus Expenses'));
  });

  test('performance wording reacts to the selected period', () {
    expect(
      AnalyticsExplanations.performance('Oct 2026', dayView: false),
      contains('Oct 2026'),
    );
    expect(
      AnalyticsExplanations.performance('today', dayView: true),
      contains('Hourly order activity for today'),
    );
  });

  test('product wording handles empty, tie, and either leader', () {
    expect(AnalyticsExplanations.product(0, 0), contains('No eligible'));
    expect(AnalyticsExplanations.product(100, 100), contains('same sales'));
    expect(AnalyticsExplanations.product(120, 80), startsWith('Refill'));
    expect(AnalyticsExplanations.product(80, 120), startsWith('New Gallon'));
    expect(AnalyticsExplanations.product(80, 120), contains('not profitability'));
  });

  test('outstanding and forecast wording disclose their scope', () {
    expect(AnalyticsExplanations.outstanding,
        contains('selected period'));
    expect(AnalyticsExplanations.outstanding,
        contains('all-time customer balances'));
    expect(AnalyticsExplanations.forecast, contains('qualifying historical'));
    expect(AnalyticsExplanations.forecast, contains('not a guarantee'));
  });

  for (final width in [320.0, 768.0, 1366.0]) {
    testWidgets('section explanation fits at ${width.toInt()} px',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 500);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: EdgeInsets.all(16),
            child: AnalyticsSectionIntro(
              title: 'Financial Overview',
              explanation: AnalyticsExplanations.financial,
            ),
          ),
        ),
      ));
      expect(find.text('Financial Overview'), findsOneWidget);
      expect(find.text(AnalyticsExplanations.financial), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
