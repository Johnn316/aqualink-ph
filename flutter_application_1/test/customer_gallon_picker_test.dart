import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/features/customer_portal/widgets/customer_gallon_picker.dart';
import 'package:flutter_test/flutter_test.dart';

List<CustomerGallonChoice> _choices(int count, {Set<int> busy = const {}}) => [
  for (var index = 1; index <= count; index++)
    CustomerGallonChoice(
      id: 'g$index',
      code: 'Gallon $index',
      status: busy.contains(index) ? 'In Use' : 'Available',
      fillCount: index,
      price: 35,
      busyLabel: busy.contains(index) ? 'Active order' : null,
    ),
];

Widget _host({
  required ValueListenable<List<CustomerGallonChoice>> choices,
  Set<String> initialSelection = const {},
  VoidCallback? onCancel,
  ValueChanged<Set<String>>? onConfirm,
}) => MaterialApp(
  home: Scaffold(
    body: CustomerGallonPicker(
      choices: choices,
      initialSelection: initialSelection,
      onCancel: onCancel ?? () {},
      onConfirm: onConfirm ?? (_) {},
    ),
  ),
);

void main() {
  testWidgets('paginates five at a time and preserves draft selections', (
    tester,
  ) async {
    final choices = ValueNotifier(_choices(6));
    addTearDown(choices.dispose);
    Set<String>? confirmed;
    await tester.pumpWidget(
      _host(choices: choices, onConfirm: (value) => confirmed = value),
    );

    expect(find.text('Gallon 1'), findsOneWidget);
    expect(find.text('Page 1 of 2'), findsOneWidget);
    expect(find.text('Gallon 6'), findsNothing);
    await tester.tap(find.text('Gallon 2'));
    await tester.tap(find.text('Next'));
    await tester.pump();
    expect(find.text('Gallon 1'), findsNothing);
    expect(find.text('Gallon 6'), findsOneWidget);
    await tester.tap(find.text('Gallon 6'));
    await tester.tap(find.text('Confirm Selection'));

    expect(confirmed, {'g2', 'g6'});
  });

  testWidgets(
    'cancel discards edits and reopening starts from confirmed data',
    (tester) async {
      final choices = ValueNotifier(_choices(5));
      addTearDown(choices.dispose);
      var cancelled = false;
      Set<String>? confirmed;
      await tester.pumpWidget(
        _host(
          choices: choices,
          initialSelection: const {'g1'},
          onCancel: () => cancelled = true,
          onConfirm: (value) => confirmed = value,
        ),
      );

      await tester.tap(find.text('Gallon 2'));
      await tester.tap(find.text('Cancel'));
      expect(cancelled, isTrue);
      expect(confirmed, isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        _host(
          choices: choices,
          initialSelection: const {'g1'},
          onConfirm: (value) => confirmed = value,
        ),
      );
      await tester.tap(find.text('Confirm Selection'));
      expect(confirmed, {'g1'});
    },
  );

  testWidgets('Select All spans pages, skips Busy, and caps at ten', (
    tester,
  ) async {
    final choices = ValueNotifier(_choices(20, busy: const {2, 7}));
    addTearDown(choices.dispose);
    Set<String>? confirmed;
    await tester.pumpWidget(
      _host(choices: choices, onConfirm: (value) => confirmed = value),
    );

    await tester.tap(find.text('Select All'));
    await tester.tap(find.text('Confirm Selection'));
    expect(confirmed, hasLength(10));
    expect(confirmed, isNot(contains('g2')));
    expect(confirmed, isNot(contains('g7')));
  });

  testWidgets(
    'realtime availability removes stale selections and clamps page',
    (tester) async {
      final choices = ValueNotifier(_choices(10));
      addTearDown(choices.dispose);
      Set<String>? confirmed;
      await tester.pumpWidget(
        _host(
          choices: choices,
          initialSelection: const {'g1', 'g6'},
          onConfirm: (value) => confirmed = value,
        ),
      );
      await tester.tap(find.text('Next'));
      await tester.pump();
      expect(find.text('Page 2 of 2'), findsOneWidget);

      choices.value = _choices(5, busy: const {1});
      await tester.pump();
      expect(find.text('Page 2 of 2'), findsNothing);
      expect(find.text('Gallon 1'), findsOneWidget);
      await tester.tap(find.text('Confirm Selection'));
      expect(confirmed, isEmpty);
    },
  );

  testWidgets('picker remains overflow-free at required viewport widths', (
    tester,
  ) async {
    final choices = ValueNotifier(_choices(6));
    addTearDown(choices.dispose);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    for (final width in [320.0, 375.0, 390.0, 430.0, 1366.0]) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 900);
      await tester.pumpWidget(_host(choices: choices));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: '$width px overflowed');
    }
  });
}
