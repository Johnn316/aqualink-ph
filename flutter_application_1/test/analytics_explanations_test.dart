import 'package:flutter/material.dart';
import 'package:flutter_application_1/features/analytics/widgets/analytics_explanations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('financial wording states the existing ledger definitions', () {
    final text = AnalyticsExplanations.financial(
      sales: 100,
      collected: 80,
      expenses: 20,
      net: 60,
    );
    expect(text, contains('eligible order value'));
    expect(text, contains('Collected minus Expenses'));
    expect(text, contains('outstanding orders'));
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
    expect(AnalyticsExplanations.product(100, 100), contains('50%'));
    expect(AnalyticsExplanations.product(120, 80), contains('60%'));
    expect(AnalyticsExplanations.product(80, 120), startsWith('New Gallon'));
    expect(
      AnalyticsExplanations.product(80, 120),
      contains('not profitability'),
    );
  });

  test('outstanding and forecast wording disclose their scope', () {
    expect(AnalyticsExplanations.outstanding(100), contains('selected period'));
    expect(
      AnalyticsExplanations.outstanding(100),
      contains('all-time customer or household balances'),
    );
    expect(
      AnalyticsExplanations.forecast(hasData: true, sampleCount: 3),
      contains('qualifying historical'),
    );
    expect(
      AnalyticsExplanations.forecast(hasData: true, sampleCount: 3),
      contains('not a guarantee'),
    );
    expect(
      AnalyticsExplanations.forecast(hasData: false, sampleCount: 0),
      contains('sample requirement was not met'),
    );
  });

  test('forecast labels the next calendar month and disclaims its range', () {
    expect(
      AnalyticsExplanations.forecastMonthLabel(DateTime(2026, 10, 31)),
      'November 2026',
    );
    expect(
      AnalyticsExplanations.forecastMonthLabel(DateTime(2026, 12, 15)),
      'January 2027',
    );
    expect(
      AnalyticsExplanations.forecastRangeCaveat,
      contains('not a guaranteed'),
    );
  });

  for (final width in [320.0, 375.0, 768.0, 1024.0, 1366.0]) {
    testWidgets('section explanation fits at ${width.toInt()} px', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 500);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: EdgeInsets.all(16),
              child: AnalyticsSectionIntro(
                title: 'Financial Overview',
                explanation: 'Sales, Collected, Expenses, and Net cash result.',
              ),
            ),
          ),
        ),
      );
      expect(find.text('Financial Overview'), findsOneWidget);
      expect(
        find.text('Sales, Collected, Expenses, and Net cash result.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }
}
