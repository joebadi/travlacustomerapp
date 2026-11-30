import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:travla_customer_app/app/theme/app_theme.dart';
import 'package:travla_customer_app/features/journeys/data/journey_repository.dart';
import 'package:travla_customer_app/features/journeys/domain/journey_models.dart';
import 'package:travla_customer_app/features/journeys/presentation/drop_road_tag_sheet.dart';
import 'package:travla_customer_app/features/journeys/presentation/finish_journey_sheet.dart';

void main() {
  for (final hasTrail in [true, false]) {
    testWidgets('Finish sheet returns the correct actions, trail=$hasTrail', (
      tester,
    ) async {
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showFinishJourneySheet(
                    context,
                    hasTrail: hasTrail,
                    paused: false,
                    distance: '12.40 km',
                    duration: '24:30',
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      if (hasTrail) {
        expect(find.text('12.40 km'), findsOneWidget);
        expect(find.text('24:30'), findsOneWidget);
      } else {
        expect(find.text('No movement recorded yet'), findsOneWidget);
      }
      await tester.tap(find.text('Keep recording'));
      await tester.pumpAndSettle();
      expect(result, false);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(hasTrail ? 'Finish & save' : 'Discard journey'),
      );
      await tester.pumpAndSettle();
      expect(result, true);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Paused finish sheet fits a narrow screen with larger text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showFinishJourneySheet(
                context,
                hasTrail: true,
                paused: true,
                distance: '123.40 km',
                duration: '02:24:30',
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Stay paused'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Stay paused'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Drop pin requires a report type and fits above the keyboard', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          roadReportCatalogueProvider.overrideWith(
            (ref) async => const [
              RoadReportType(
                value: 'POTHOLE',
                label: 'Pothole',
                category: null,
                isDirectional: false,
              ),
              RoadReportType(
                value: 'TRAFFIC',
                label: 'Heavy traffic',
                category: null,
                isDirectional: false,
              ),
            ],
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDropRoadTagSheet(
                  context,
                  position: const LatLng(6.5, 3.4),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    // FilledButton.icon builds a private subclass, so match by `is`.
    final submit = find.ancestor(
      of: find.text('Drop pin'),
      matching: find.byWidgetPredicate((w) => w is FilledButton),
    );
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    await tester.tap(find.text('Pothole'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Pothole'))
          .selected,
      true,
    );
    expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.getBottomRight(submit).dy, lessThanOrEqualTo(480));
    expect(tester.takeException(), isNull);
  });
}
