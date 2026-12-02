import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:travla_customer_app/app/theme/app_theme.dart';
import 'package:travla_customer_app/features/journeys/data/journey_repository.dart';
import 'package:travla_customer_app/features/journeys/domain/journey_models.dart';
import 'package:travla_customer_app/features/journeys/presentation/drop_road_tag_sheet.dart';
import 'package:travla_customer_app/features/journeys/presentation/finish_journey_sheet.dart';
import 'package:travla_customer_app/features/journeys/presentation/road_tag_sheet.dart';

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

  Future<void> openDropSheet(WidgetTester tester) async {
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
                category: 'CONDITION',
                isDirectional: false,
                group: 'ROAD_PROBLEM',
              ),
              RoadReportType(
                value: 'FLOODED',
                label: 'Flooded',
                category: 'CONDITION',
                isDirectional: false,
                group: 'ROAD_PROBLEM',
              ),
              RoadReportType(
                value: 'ESTATE_GATE',
                label: 'Estate gate',
                category: 'NAVIGATION',
                isDirectional: false,
                group: 'LANDMARK',
              ),
              RoadReportType(
                value: 'LANDMARK',
                label: 'Landmark',
                category: 'NAVIGATION',
                isDirectional: false,
                group: 'LANDMARK',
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
  }

  // FilledButton.icon builds a private subclass, so match by `is`.
  Finder saveButton() => find.byWidgetPredicate((w) => w is FilledButton);

  testWidgets('Drop pin goes one step at a time: group, type, then media', (
    tester,
  ) async {
    await openDropSheet(tester);

    // Step 1: only groups that have types; bad road and landmark apart.
    expect(find.text('What are you pinning?'), findsOneWidget);
    expect(find.text('Bad road'), findsOneWidget);
    expect(find.text('Landmark'), findsOneWidget);
    expect(find.text('Happening now'), findsNothing);
    expect(saveButton(), findsNothing);

    await tester.tap(find.text('Bad road'));
    await tester.pumpAndSettle();

    // Step 2: the bad-road options only.
    expect(find.text('What’s wrong with the road?'), findsOneWidget);
    expect(find.text('Estate gate'), findsNothing);
    await tester.tap(find.text('Pothole'));
    await tester.pumpAndSettle();

    // Step 3: media is optional, so it can be saved straight away.
    expect(find.text('Add a photo or voice note'), findsOneWidget);
    expect(find.text('Voice note'), findsOneWidget);
    expect(find.text('Save without media'), findsOneWidget);
    expect(tester.widget<FilledButton>(saveButton()).onPressed, isNotNull);

    // Back returns to the options, with the choice kept.
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('What’s wrong with the road?'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('A landmark needs a name and the sheet fits above the keyboard', (
    tester,
  ) async {
    await openDropSheet(tester);
    await tester.tap(find.text('Landmark'));
    await tester.pumpAndSettle();

    // Plain "Landmark" is listed first in its group.
    final landmark = tester.getTopLeft(find.text('Landmark').last).dy;
    final gate = tester.getTopLeft(find.text('Estate gate')).dy;
    expect(landmark, lessThan(gate));
    await tester.tap(find.text('Landmark').last);
    await tester.pumpAndSettle();

    expect(find.text('What’s it called?'), findsOneWidget);
    expect(tester.widget<FilledButton>(saveButton()).onPressed, isNull);
    await tester.enterText(find.byType(TextField), 'Shoprite Lekki');
    await tester.pump();
    expect(tester.widget<FilledButton>(saveButton()).onPressed, isNotNull);

    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.getBottomRight(saveButton()).dy, lessThanOrEqualTo(480));
    expect(tester.takeException(), isNull);
  });

  for (final mine in [true, false]) {
    testWidgets('Pin sheet offers Delete only on your own pin, mine=$mine', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showRoadTagSheet(
                    context,
                    report: NearbyRoadReport(
                      id: 'r1',
                      type: 'POTHOLE',
                      typeLabel: 'Pothole',
                      category: 'CONDITION',
                      isDirectional: false,
                      latitude: 6.5,
                      longitude: 3.4,
                      description: null,
                      verificationLabel: null,
                      media: const [],
                      isMine: mine,
                    ),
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
      expect(find.text('Delete pin'), mine ? findsOneWidget : findsNothing);
      expect(find.text('Your pin'), mine ? findsOneWidget : findsNothing);
      expect(find.text("It's here"), mine ? findsNothing : findsOneWidget);
      if (mine) {
        await tester.tap(find.text('Delete pin'));
        await tester.pumpAndSettle();
        expect(find.text('Delete this pin?'), findsOneWidget);
        await tester.tap(find.text('Keep'));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    });
  }
}
