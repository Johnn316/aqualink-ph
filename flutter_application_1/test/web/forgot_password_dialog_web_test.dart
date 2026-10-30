@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_application_1/features/auth/screens/login_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> openDialog(
    WidgetTester tester, {
    required double width,
    double height = 800,
    double keyboard = 0,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, height);
    tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home: LoginScreen(portal: 'customer'),
    ));
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
  }

  for (final width in [320.0, 390.0, 768.0, 1366.0]) {
    testWidgets('reset dialog is bounded without overflow at ${width.toInt()} px',
        (tester) async {
      await openDialog(tester, width: width);
      expect(find.text('Reset Password'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
      expect(find.text('Send Link'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final dialogWidth = tester.getSize(find.byType(AlertDialog)).width;
      expect(dialogWidth, lessThanOrEqualTo(420));
      expect(dialogWidth, lessThanOrEqualTo(width - 32));
    });
  }

  testWidgets('mobile keyboard keeps reset controls accessible', (tester) async {
    await openDialog(tester, width: 390, height: 780, keyboard: 300);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Send Link'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
