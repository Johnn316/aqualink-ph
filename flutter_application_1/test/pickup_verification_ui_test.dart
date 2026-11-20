@TestOn('browser')
library;

import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/services/pickup_verification_service.dart';
import 'package:flutter_application_1/core/widgets/pickup_verification_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

PickupOrderState pickupState({
  String status = 'On the Way to Pick Up',
  String verificationState = '',
  String? attemptId,
  List<String> expected = const [],
  List<PickupVerificationEntry> entries = const [],
  int quantity = 2,
  List<String> gallonIds = const ['gallon-1', 'gallon-2'],
  List<String> gallonCodes = const ['GAL-ONE', 'GAL-TWO'],
}) => PickupOrderState(
  orderId: 'order-123456',
  customerName: 'Customer With A Long Name',
  status: status,
  quantity: quantity,
  gallonIds: gallonIds,
  gallonCodes: gallonCodes,
  attemptId: attemptId,
  verificationState: verificationState,
  expectedGallonIds: expected,
  entries: entries,
);

class FakePickupGateway implements PickupVerificationGateway {
  final controller = StreamController<PickupOrderState?>.broadcast(sync: true);
  PickupOrderState current = pickupState();
  Object? beginError;
  Object? verifyErrorOnce;
  Object? finalizeError;
  Completer<void>? verifyGate;
  int beginCalls = 0;
  int verifyCalls = 0;
  int finalizeCalls = 0;
  final verifyRequestIds = <String>[];
  final qrValues = <String?>[];

  void emit([PickupOrderState? value]) {
    current = value ?? current;
    controller.add(value ?? current);
  }

  @override
  Stream<PickupOrderState?> watchOrder(String orderId) => controller.stream;

  @override
  Future<PickupBeginResult> begin({
    required String orderId,
    required String requestId,
  }) async {
    beginCalls++;
    if (beginError != null) throw beginError!;
    current = pickupState(
      verificationState: 'draft',
      attemptId: 'attempt-1',
      expected: const ['gallon-1', 'gallon-2'],
    );
    emit();
    return const PickupBeginResult(
      attemptId: 'attempt-1',
      duplicate: false,
      expectedGallonIds: ['gallon-1', 'gallon-2'],
    );
  }

  @override
  Future<PickupVerifyResult> verify({
    required String orderId,
    required String attemptId,
    required String gallonId,
    required String method,
    required String requestId,
    String? qrValue,
    String? manualReason,
  }) async {
    verifyCalls++;
    verifyRequestIds.add(requestId);
    qrValues.add(qrValue);
    if (verifyErrorOnce != null) {
      final error = verifyErrorOnce!;
      verifyErrorOnce = null;
      throw error;
    }
    await verifyGate?.future;
    final entries = [
      ...current.entries.where((entry) => entry.gallonId != gallonId),
      PickupVerificationEntry(
        gallonId: gallonId,
        method: method,
        verifiedByName: 'Test Staff',
        manualReason: manualReason,
      ),
    ];
    current = pickupState(
      verificationState: 'draft',
      attemptId: 'attempt-1',
      expected: const ['gallon-1', 'gallon-2'],
      entries: entries,
    );
    emit();
    return PickupVerifyResult(
      duplicate: false,
      verifiedGallonIds: entries.map((entry) => entry.gallonId).toList(),
      complete: entries.length == 2,
    );
  }

  @override
  Future<bool> finalize({
    required String orderId,
    required String attemptId,
    required String requestId,
  }) async {
    finalizeCalls++;
    if (finalizeError != null) throw finalizeError!;
    current = pickupState(
      status: 'Gallons Collected',
      verificationState: 'finalized',
      attemptId: 'attempt-1',
      expected: const ['gallon-1', 'gallon-2'],
      entries: current.entries,
    );
    emit();
    return false;
  }

  Future<void> close() => controller.close();
}

Widget pickupLauncher(
  FakePickupGateway gateway, {
  Future<String?> Function(BuildContext)? scanner,
  Stream<String?>? authUidChanges,
  String? signedInUid,
  bool allowFinalize = true,
}) => MaterialApp(
  home: Scaffold(
    body: Builder(
      builder: (context) => ElevatedButton(
        onPressed: () => showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) => PickupVerificationDialog(
            orderId: 'order-123456',
            gateway: gateway,
            scannerLauncher: scanner,
            authUidChanges: authUidChanges ?? const Stream<String?>.empty(),
            signedInUid: signedInUid ?? 'staff-1',
            allowFinalize: allowFinalize,
          ),
        ),
        child: const Text('Open verification'),
      ),
    ),
  ),
);

Future<void> openDialog(
  WidgetTester tester,
  FakePickupGateway gateway, {
  Future<String?> Function(BuildContext)? scanner,
  Stream<String?>? authUidChanges,
  String? signedInUid,
  bool allowFinalize = true,
}) async {
  await tester.pumpWidget(
    pickupLauncher(
      gateway,
      scanner: scanner,
      authUidChanges: authUidChanges,
      signedInUid: signedInUid,
      allowFinalize: allowFinalize,
    ),
  );
  await tester.tap(find.text('Open verification'));
  await tester.pump();
  gateway.emit();
  await tester.pumpAndSettle();
}

void main() {
  test('pickup state parses saved progress without raw QR payloads', () {
    final state = PickupOrderState.fromMap('order-1', {
      'customerName': 'Customer',
      'status': 'On the Way to Pick Up',
      'quantity': 1,
      'gallonIds': ['g-1'],
      'gallonCodes': ['GAL-1'],
      'pickupVerification': {
        'state': 'draft',
        'attemptId': 'attempt-1',
        'expectedGallonIds': ['g-1'],
        'entries': [
          {
            'gallonId': 'g-1',
            'method': 'qr',
            'verifiedByName': 'Rider',
            'qrValue': 'must-not-be-modeled',
          },
        ],
      },
    });
    expect(state.isDraft, isTrue);
    expect(state.verifiedIds, {'g-1'});
    expect(state.entries.single.method, 'qr');
    expect(state.labelFor('g-1'), 'GAL-1');
  });

  test('request IDs are valid and unique', () {
    final ids = List.generate(20, (_) => newPickupRequestId());
    expect(ids.toSet(), hasLength(20));
    for (final id in ids) {
      expect(id, matches(RegExp(r'^[A-Za-z0-9_-]{8,128}$')));
    }
  });

  testWidgets('QR and manual verification complete the individual flow', (
    tester,
  ) async {
    final gateway = FakePickupGateway();
    addTearDown(gateway.close);
    await openDialog(
      tester,
      gateway,
      scanner: (_) async => 'AQUALINK:GAL-ONE:customer-1',
    );

    await tester.tap(find.byKey(const Key('pickup-start')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pickup-scan-gallon-1')));
    await tester.pumpAndSettle();
    expect(find.text('QR verified'), findsOneWidget);
    expect(gateway.qrValues.single, 'AQUALINK:GAL-ONE:customer-1');

    await tester.tap(find.byKey(const Key('pickup-manual-gallon-2')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('pickup-manual-reason')),
      'QR label damaged',
    );
    await tester.tap(find.byKey(const Key('pickup-manual-submit')));
    await tester.pumpAndSettle();
    expect(find.text('Manual'), findsOneWidget);
    expect(find.textContaining('QR label damaged'), findsOneWidget);

    await tester.tap(find.byKey(const Key('pickup-finalize')));
    await tester.pumpAndSettle();
    expect(gateway.beginCalls, 1);
    expect(gateway.verifyCalls, 2);
    expect(gateway.finalizeCalls, 1);
    expect(find.text('Verify Gallons Collected'), findsNothing);
  });

  testWidgets('batch mode verifies all gallons without finalizing', (
    tester,
  ) async {
    final gateway = FakePickupGateway()
      ..current = pickupState(
        verificationState: 'draft',
        attemptId: 'attempt-1',
        expected: const ['gallon-1', 'gallon-2'],
        entries: const [
          PickupVerificationEntry(
            gallonId: 'gallon-1',
            method: 'qr',
            verifiedByName: 'Rider One',
          ),
          PickupVerificationEntry(
            gallonId: 'gallon-2',
            method: 'manual',
            verifiedByName: 'Rider One',
            manualReason: 'Damaged label',
          ),
        ],
      );
    addTearDown(gateway.close);
    await openDialog(tester, gateway, allowFinalize: false);

    expect(find.byKey(const Key('pickup-finalize')), findsNothing);
    expect(find.byKey(const Key('pickup-verification-done')), findsOneWidget);
    await tester.tap(find.byKey(const Key('pickup-verification-done')));
    await tester.pumpAndSettle();
    expect(gateway.finalizeCalls, 0);
    expect(find.text('Verify Gallons Collected'), findsNothing);
  });

  testWidgets('saved progress resumes after reopening', (tester) async {
    final gateway = FakePickupGateway()
      ..current = pickupState(
        verificationState: 'draft',
        attemptId: 'attempt-1',
        expected: const ['gallon-1', 'gallon-2'],
        entries: const [
          PickupVerificationEntry(
            gallonId: 'gallon-1',
            method: 'qr',
            verifiedByName: 'Rider One',
          ),
        ],
      );
    addTearDown(gateway.close);
    await openDialog(tester, gateway);

    expect(find.textContaining('1 verified'), findsOneWidget);
    expect(find.text('Verified by Rider One'), findsOneWidget);
    expect(find.byKey(const Key('pickup-scan-gallon-1')), findsNothing);
    expect(find.byKey(const Key('pickup-scan-gallon-2')), findsOneWidget);
  });

  testWidgets('ambiguous QR failure retries the identical request once', (
    tester,
  ) async {
    final gateway = FakePickupGateway()
      ..current = pickupState(
        verificationState: 'draft',
        attemptId: 'attempt-1',
        expected: const ['gallon-1', 'gallon-2'],
      )
      ..verifyErrorOnce = FirebaseFunctionsException(
        code: 'unavailable',
        message: 'Network interrupted',
      );
    addTearDown(gateway.close);
    await openDialog(
      tester,
      gateway,
      scanner: (_) async => 'AQUALINK:GAL-ONE:customer-1',
    );

    await tester.tap(find.byKey(const Key('pickup-scan-gallon-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pickup-retry-verification')), findsOneWidget);
    final firstId = gateway.verifyRequestIds.single;
    await tester.tap(find.byKey(const Key('pickup-retry-verification')));
    await tester.pumpAndSettle();
    expect(gateway.verifyRequestIds, [firstId, firstId]);
    expect(find.text('QR verified'), findsOneWidget);
  });

  testWidgets('double tap cannot submit the same scan twice', (tester) async {
    final gate = Completer<void>();
    final gateway = FakePickupGateway()
      ..current = pickupState(
        verificationState: 'draft',
        attemptId: 'attempt-1',
        expected: const ['gallon-1', 'gallon-2'],
      )
      ..verifyGate = gate;
    addTearDown(gateway.close);
    await openDialog(
      tester,
      gateway,
      scanner: (_) async => 'AQUALINK:GAL-ONE:customer-1',
    );

    await tester.tap(find.byKey(const Key('pickup-scan-gallon-1')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('pickup-scan-gallon-1')));
    await tester.pump();
    expect(gateway.verifyCalls, 1);
    gate.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('missing and concurrently changed orders disable actions', (
    tester,
  ) async {
    final gateway = FakePickupGateway();
    addTearDown(gateway.close);
    await openDialog(tester, gateway);
    gateway.controller.add(null);
    await tester.pumpAndSettle();
    expect(find.text('This order is no longer available.'), findsOneWidget);

    gateway.current = pickupState(status: 'Refilling');
    gateway.emit();
    await tester.pumpAndSettle();
    expect(find.textContaining('changed to Refilling'), findsOneWidget);
    expect(find.byKey(const Key('pickup-finalize')), findsNothing);
  });

  testWidgets('stale session and concurrency errors remain visible', (
    tester,
  ) async {
    final gateway = FakePickupGateway()
      ..beginError = FirebaseFunctionsException(
        code: 'unauthenticated',
        message: 'Your account was signed in on another device.',
      );
    addTearDown(gateway.close);
    await openDialog(tester, gateway);
    await tester.tap(find.byKey(const Key('pickup-start')));
    await tester.pumpAndSettle();
    expect(find.textContaining('another device'), findsOneWidget);

    gateway.beginError = FirebaseFunctionsException(
      code: 'failed-precondition',
      message: 'Pickup verification is already in progress.',
    );
    await tester.tap(find.byKey(const Key('pickup-start')));
    await tester.pumpAndSettle();
    expect(find.textContaining('already in progress'), findsOneWidget);
  });

  testWidgets('sign-out closes verification and nested UI', (tester) async {
    final gateway = FakePickupGateway();
    final auth = StreamController<String?>.broadcast(sync: true);
    addTearDown(gateway.close);
    addTearDown(auth.close);
    await openDialog(
      tester,
      gateway,
      authUidChanges: auth.stream,
      signedInUid: 'staff-1',
    );
    expect(find.text('Verify Gallons Collected'), findsOneWidget);
    auth.add(null);
    await tester.pumpAndSettle();
    expect(find.text('Verify Gallons Collected'), findsNothing);
  });

  for (final size in const [Size(320, 700), Size(768, 900), Size(1366, 900)]) {
    testWidgets('verification dialog remains scrollable at ${size.width}px', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final ids = [for (var i = 0; i < 10; i++) 'gallon-$i'];
      final gateway = FakePickupGateway()
        ..current = pickupState(
          verificationState: 'draft',
          attemptId: 'attempt-1',
          expected: ids,
          gallonIds: ids,
          gallonCodes: [for (var i = 0; i < 10; i++) 'GAL-$i'],
          quantity: 10,
        );
      addTearDown(gateway.close);
      await openDialog(tester, gateway);
      expect(
        find.byKey(const Key('pickup-verification-scroll')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }
}
