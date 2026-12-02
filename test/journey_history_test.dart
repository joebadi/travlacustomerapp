import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travla_customer_app/app/theme/app_theme.dart';
import 'package:travla_customer_app/features/journeys/domain/journey_labels.dart';
import 'package:travla_customer_app/features/journeys/domain/journey_models.dart';
import 'package:travla_customer_app/features/journeys/presentation/journey_history_list.dart';

Journey trip(String id, String? recorded, {String? created}) =>
    Journey.fromJson({
      'id': id,
      'title': 'Trip $id',
      'recorded_at': recorded,
      'created_at': created,
      'distance_km': 12.5,
      'duration_s': 900,
    });

void main() {
  test(
    'Local days group newest first, invalid recorded dates fall back to creation',
    () {
      final result = groupJourneysByDate([
        trip('old', '2026-12-01T20:00:00'),
        trip('early', '2026-12-02T08:00:00'),
        trip('unknown', null),
        trip('late', '2026-12-02T16:00:00'),
        trip('fallback', 'invalid', created: '2026-12-01T22:00:00'),
      ]);
      expect(result.map((g) => g.label), [
        'Wednesday, 2 Dec 2026',
        'Tuesday, 1 Dec 2026',
        'Date unavailable',
      ]);
      expect(result[0].journeys.map((j) => j.id), ['late', 'early']);
      expect(result[1].journeys.map((j) => j.id), ['fallback', 'old']);
    },
  );

  test('UTC timestamps use the device local calendar day', () {
    final source = DateTime.parse('2026-12-02T23:30:00Z');
    final result = groupJourneysByDate([trip('utc', source.toIso8601String())]);
    final local = source.toLocal();
    expect(result.single.date, DateTime(local.year, local.month, local.day));
  });

  test(
    'Default titles stay unique within one clock tick and include readable dates',
    () {
      // Future test date keeps this deterministic regardless of earlier defaults.
      final instant = DateTime(2100, 12, 2, 9, 5, 7);
      final titles = List.generate(1000, (_) => newJourneyTitle(now: instant));
      expect(titles.toSet().length, titles.length);
      expect(titles.first, startsWith('Journey · 2 Dec 2100, 09:05:07 · '));
      expect(
        newJourneyTitle(now: instant.subtract(const Duration(seconds: 1))),
        isNot(titles.last),
      );
    },
  );

  testWidgets(
    'Grouped overlay stays scrollable, accessible and opens the selected journey',
    (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final trips = [
        trip('old', '2026-12-01T20:00:00'),
        trip('early', '2026-12-02T08:00:00'),
        trip('late', '2026-12-02T16:00:00'),
      ];
      Journey? opened;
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
            body: Center(
              child: SizedBox(
                width: 296,
                height: 300,
                child: Material(
                  color: const Color(0xFF052C20),
                  child: JourneyHistoryList(
                    journeys: trips,
                    onOpen: (journey) => opened = journey,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('Wednesday, 2 Dec 2026'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Trip late')).dy,
        lessThan(tester.getTopLeft(find.text('Trip early')).dy),
      );
      await tester.tap(find.text('Trip late'));
      expect(opened?.id, 'late');
      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(find.text('Tuesday, 1 Dec 2026').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
