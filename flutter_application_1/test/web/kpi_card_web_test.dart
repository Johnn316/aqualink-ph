@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/widgets/kpi_card.dart';
import 'package:flutter_test/flutter_test.dart';

/// Same structure the Dashboard KPI grid uses: an IntrinsicHeight row of
/// Expanded KpiCards stretched to one height.
Widget row(List<KpiCard> cards, double width) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: SizedBox(
        width: width,
        child: IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final c in cards) Expanded(child: c),
          ]),
        ),
      ),
    ),
  ),
);

void main() {
  const cards = [
    KpiCard(label: 'Sales today', value: '₱12,345', sub: 'orders placed today',
        info: 'Total of the orders placed today.'),
    KpiCard(label: 'Cash received today', value: '₱9,870', sub: 'including old balances',
        info: 'Money actually received today.'),
    KpiCard(label: 'Out for Delivery', value: '3', sub: 'Delivering now'),
  ];

  for (final (name, width, perRow) in [('phone', 360.0, 2), ('tablet', 768.0, 3)]) {
    testWidgets('$name: $perRow cards per row, equal heights, no overflow', (t) async {
      await t.binding.setSurfaceSize(Size(width, 800));
      await t.pumpWidget(row(cards.take(perRow).toList(), width - 40));
      expect(t.takeException(), isNull);
      final heights = t.widgetList(find.byType(KpiCard))
          .map((w) => t.getSize(find.byWidget(w)).height).toSet();
      expect(heights.length, 1, reason: 'all cards in a row share one height');
      await t.binding.setSurfaceSize(null);
    });
  }

  testWidgets('a word wider than the card is scaled, never split', (t) async {
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox(width: 60,
        child: NoMidWordText('Outstandingbalance today', style: TextStyle(fontSize: 14))))));
    expect(t.takeException(), isNull);
    // Each word is its own single-line Text — no mid-word wrap possible.
    expect(find.text('Outstandingbalance'), findsOneWidget);
    expect(find.text('today'), findsOneWidget);
  });

  testWidgets('info tooltip is shown from the (i) icon', (t) async {
    await t.pumpWidget(row([cards[0]], 300));
    expect(find.byIcon(Icons.info_outline), findsOneWidget);
    expect(find.byType(Tooltip), findsOneWidget);
  });
}
