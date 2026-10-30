import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/session/inactivity_warning_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Sign out invokes the session-ending action once', (
    tester,
  ) async {
    var calls = 0;
    final seconds = ValueNotifier<int>(60);
    addTearDown(seconds.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: InactivityWarningDialog(
          seconds: seconds,
          onSignOut: () => calls++,
          onStaySignedIn: () {},
          backgroundColor: Colors.white,
          secondaryTextColor: Colors.black54,
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('inactivity-sign-out')));
    expect(calls, 1);
  });

  testWidgets('Stay signed in invokes only the renewal action', (tester) async {
    var renewals = 0;
    var signOuts = 0;
    final seconds = ValueNotifier<int>(30);
    addTearDown(seconds.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: InactivityWarningDialog(
          seconds: seconds,
          onSignOut: () => signOuts++,
          onStaySignedIn: () => renewals++,
          backgroundColor: Colors.white,
          secondaryTextColor: Colors.black54,
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('inactivity-stay-signed-in')));
    expect(renewals, 1);
    expect(signOuts, 0);
  });

  testWidgets('countdown remains live without replacing the dialog', (
    tester,
  ) async {
    final seconds = ValueNotifier<int>(60);
    addTearDown(seconds.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: InactivityWarningDialog(
          seconds: seconds,
          onSignOut: () {},
          onStaySignedIn: () {},
          backgroundColor: Colors.white,
          secondaryTextColor: Colors.black54,
        ),
      ),
    );
    expect(find.textContaining('60 seconds'), findsOneWidget);
    seconds.value = 12;
    await tester.pump();
    expect(find.textContaining('12 seconds'), findsOneWidget);
    expect(find.byType(InactivityWarningDialog), findsOneWidget);
  });
}
