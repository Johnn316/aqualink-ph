import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/widgets/navigation_station_identity.dart';
import 'package:flutter_application_1/features/analytics/widgets/analytics_responsive_header.dart';
import 'package:flutter_test/flutter_test.dart';

const _longStationName =
    'AquaLink Symposium Purified Water Refilling Station and Delivery Center PH Brand';

void main() {
  group('Staff/Admin navigation identity', () {
    for (final themeMode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        'constrains 80-character branding in ${themeMode.name} mode',
        (tester) async {
          expect(_longStationName.length, 80);
          for (final width in [768.0, 820.0, 1024.0, 1366.0, 1440.0]) {
            await tester.binding.setSurfaceSize(Size(width, 900));
            final usesDrawer = width < 1100;
            final navigationWidth = usesDrawer ? 304.0 : 200.0;

            await tester.pumpWidget(
              MaterialApp(
                theme: ThemeData.light(),
                darkTheme: ThemeData.dark(),
                themeMode: themeMode,
                home: Scaffold(
                  body: MediaQuery(
                    data: MediaQueryData(
                      size: Size(width, 900),
                      textScaler: const TextScaler.linear(1.3),
                    ),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: SizedBox(
                        width: navigationWidth,
                        height: 64,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Row(
                            children: [
                              const SizedBox(width: 28, height: 28),
                              const SizedBox(width: 8),
                              const Expanded(
                                child: NavigationStationIdentity(
                                  stationName: _longStationName,
                                  stationTagline:
                                      'Clean water for every household',
                                  textColor: Colors.black,
                                  mutedColor: Colors.grey,
                                  accentColor: Colors.blue,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );

            expect(
              find.byWidgetPredicate(
                (widget) =>
                    widget is Semantics &&
                    widget.properties.label == 'Station: $_longStationName',
              ),
              findsOneWidget,
            );
            expect(find.byTooltip(_longStationName), findsOneWidget);
            expect(
              find.text('Clean water for every household'),
              findsOneWidget,
            );
            expect(find.textContaining('AquaLink PH'), findsOneWidget);
            expect(
              tester.takeException(),
              isNull,
              reason: '$width px ${themeMode.name} navigation overflowed',
            );
          }
        },
      );
    }
  });

  group('Analytics responsive header', () {
    for (final themeMode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('keeps every control reachable in ${themeMode.name} mode', (
        tester,
      ) async {
        for (final width in [375.0, 390.0, 768.0, 820.0, 1024.0, 1366.0]) {
          await tester.binding.setSurfaceSize(Size(width, 900));
          final compact = width < 1100;
          final padding = width < 700
              ? 16.0
              : width < 1100
              ? 20.0
              : 24.0;

          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData.light(),
              darkTheme: ThemeData.dark(),
              themeMode: themeMode,
              home: Scaffold(
                body: MediaQuery(
                  data: MediaQueryData(
                    size: Size(width, 900),
                    textScaler: const TextScaler.linear(1.2),
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(padding),
                    child: AnalyticsResponsiveHeader(
                      title: 'Sales Analytics & Profit Reports',
                      subtitle:
                          'Sales, collections, expenses, and operational performance',
                      titleStyle: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                      subtitleStyle: const TextStyle(fontSize: 12),
                      controls: [
                        AnalyticsPeriodSelector(
                          selectedPeriod: 'month',
                          onSelected: (_) {},
                          borderColor: Colors.grey,
                          selectedColor: Colors.blue,
                          unselectedColor: Colors.transparent,
                          selectedTextColor: Colors.white,
                          unselectedTextColor: Colors.black,
                        ),
                        FilterChip(
                          selected: true,
                          onSelected: (_) {},
                          label: const Text('Exclude test orders'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () {},
                          icon: const Icon(Icons.download_outlined, size: 14),
                          label: const Text('Export CSV'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );

          expect(
            find.byKey(
              Key(
                compact
                    ? 'analytics-header-stacked'
                    : 'analytics-header-horizontal',
              ),
            ),
            findsOneWidget,
          );
          for (final label in [
            'Day',
            'Week',
            'Month',
            'Year',
            'Custom',
            'Exclude test orders',
            'Export CSV',
          ]) {
            expect(find.text(label), findsOneWidget);
          }
          expect(
            tester.takeException(),
            isNull,
            reason: '$width px ${themeMode.name} analytics header overflowed',
          );
        }
      });
    }
  });
}
