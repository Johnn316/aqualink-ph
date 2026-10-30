import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/widgets/staff_header_theme_button.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('light mode shows an accessible moon shortcut', (tester) async {
    var tapped = false;
    final semantics = tester.ensureSemantics();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StaffHeaderThemeButton(
            mode: ThemeMode.light,
            onPressed: () => tapped = true,
            color: Colors.grey,
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.dark_mode_outlined), findsOneWidget);
    expect(find.byTooltip('Switch to Dark Mode'), findsOneWidget);
    expect(find.bySemanticsLabel('Switch to Dark Mode'), findsOneWidget);
    await tester.tap(find.byKey(const Key('staff-header-theme-toggle')));
    expect(tapped, isTrue);
    semantics.dispose();
  });

  testWidgets('dark mode shows a sun shortcut', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StaffHeaderThemeButton(
            mode: ThemeMode.dark,
            onPressed: () {},
            color: Colors.grey,
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.light_mode_outlined), findsOneWidget);
    expect(find.byTooltip('Switch to Light Mode'), findsOneWidget);
  });

  testWidgets('theme shortcut fits phone and desktop headers', (tester) async {
    for (final width in [320.0, 768.0, 1366.0]) {
      await tester.binding.setSurfaceSize(Size(width, 800));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 64,
              child: Row(
                children: [
                  const Expanded(child: Text('Dashboard')),
                  StaffHeaderThemeButton(
                    mode: ThemeMode.light,
                    onPressed: () {},
                    color: Colors.grey,
                  ),
                  const SizedBox(width: 4),
                  const CircleAvatar(radius: 16),
                ],
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    }
    await tester.binding.setSurfaceSize(null);
  });
}
