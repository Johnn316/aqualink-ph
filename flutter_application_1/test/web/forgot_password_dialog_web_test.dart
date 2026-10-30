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
    double textScale = 1,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, height);
    tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: child!,
      ),
      home: const LoginScreen(portal: 'customer'),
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
      expect(dialogWidth, lessThanOrEqualTo(width - 24));
    });
  }

  testWidgets('mobile keyboard opening after focus keeps actions reachable',
      (tester) async {
    await openDialog(tester, width: 320, height: 568, textScale: 1.5);
    await tester.tap(find.byType(TextField));
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Send Link'), findsOneWidget);
    expect(find.byKey(const ValueKey('forgot-password-scroll')), findsOneWidget);
    final visibleBottom = tester.view.physicalSize.height - 280;
    expect(tester.getBottomRight(find.text('Cancel')).dy,
        lessThanOrEqualTo(visibleBottom));
    expect(tester.getBottomRight(find.text('Send Link')).dy,
        lessThanOrEqualTo(visibleBottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty submission keeps inline validation usable on phone',
      (tester) async {
    await openDialog(tester, width: 375, height: 667);
    await tester.tap(find.text('Send Link'));
    await tester.pump();
    expect(find.text('Please enter your email.'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Send Link'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
