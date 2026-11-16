import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/widgets/station_identity.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('station identity keeps long configured branding responsive', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 180));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 150,
              child: StationIdentity(
                stationName:
                    'A Very Long Symposium Water Refilling Station Name',
                stationTagline: 'Clean Safe Reliable Water for Every Household',
                titleSize: 13,
                alignment: CrossAxisAlignment.start,
                subtitleColor: Color(0xFF3B3A9E),
                mutedColor: Colors.grey,
                accentColor: Colors.blue,
              ),
            ),
          ),
        ),
      ),
    );

    expect(
      find.text('A VERY LONG SYMPOSIUM WATER REFILLING STATION NAME'),
      findsOneWidget,
    );
    expect(find.textContaining('AquaLink PH'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
