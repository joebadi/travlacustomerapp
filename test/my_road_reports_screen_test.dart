import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:travla_customer_app/app/theme/app_theme.dart';
import 'package:travla_customer_app/core/network/api_failure.dart';
import 'package:travla_customer_app/features/journeys/data/journey_repository.dart';
import 'package:travla_customer_app/features/journeys/domain/journey_models.dart';
import 'package:travla_customer_app/features/journeys/presentation/my_road_reports_screen.dart';

MyRoadReport report(String id, String type, String status, String date) =>
    MyRoadReport(
      id: id,
      typeLabel: type,
      description: 'Road condition near the main junction',
      status: status,
      verificationLabel: 'Community confirmed',
      confirmations: 12,
      disputes: 2,
      createdAt: date,
      media: const [],
    );
final reports = [
  report('old', 'Flooding', 'EXPIRED', '2026-10-01T10:00:00Z'),
  report('new', 'Pothole', 'ACTIVE', '2026-11-30T10:00:00Z'),
  report('removed', 'Road closure', 'REMOVED', '2026-10-02T10:00:00Z'),
];

Future<void> showReports(
  WidgetTester tester,
  Future<List<MyRoadReport>> Function() load, {
  double scale = 1,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [myRoadReportsProvider.overrideWith((ref) => load())],
      child: MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: const MyRoadReportsScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Merged delete action can be cancelled and is hidden for removed pins',
    (tester) async {
      await showReports(tester, () async => reports);
      await tester.tap(find.text('Active 1'));
      await tester.pumpAndSettle();
      await reveal(tester, find.byTooltip('Delete pin'));
      await tester.tap(find.byTooltip('Delete pin'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Delete “Pothole”?'), findsOneWidget);
      await tester.tap(find.text('Keep'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Pothole'), findsOneWidget);
      await reveal(tester, find.text('Removed 1'), down: false);
      await tester.tap(find.text('Removed 1'));
      await tester.pumpAndSettle();
      expect(find.text('Road closure'), findsOneWidget);
      expect(find.byTooltip('Delete pin'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Search combines with status filters and resets empty results', (
    tester,
  ) async {
    await showReports(tester, () async => reports);
    await tester.tap(find.text('Active 1'));
    await tester.pumpAndSettle();
    expect(find.text('Pothole'), findsOneWidget);
    expect(find.text('Flooding'), findsNothing);
    await tester.enterText(find.byType(TextField), 'flood');
    await tester.pumpAndSettle();
    expect(find.text('No matching reports'), findsOneWidget);
    await reveal(tester, find.text('Clear filters'));
    await tester.tap(find.text('Clear filters'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'All 3'))
          .selected,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Newest report opens details without losing its identity after filtering',
    (tester) async {
      await showReports(tester, () async => reports);
      await reveal(tester, find.text('View details').first);
      expect(find.text('Pothole'), findsOneWidget);
      await tester.tap(find.text('View details').first);
      await tester.pumpAndSettle();
      expect(find.text('Hide details'), findsOneWidget);
      expect(find.textContaining('This report is active.'), findsOneWidget);
      await reveal(tester, find.text('Active 1'), down: false);
      await tester.tap(find.text('Active 1'));
      await tester.pumpAndSettle();
      expect(find.text('Hide details'), findsOneWidget);
      await reveal(tester, find.text('Hide details'));
      await tester.tap(find.text('Hide details'));
      await tester.pumpAndSettle();
      expect(find.textContaining('This report is active.'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Error can retry and refresh loads fresh reports', (
    tester,
  ) async {
    var calls = 0;
    await showReports(tester, () async {
      calls++;
      if (calls == 1) throw const ApiFailure('No connection');
      return calls == 2 ? reports : [reports[1]];
    });
    expect(find.text('No connection'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('All 3'), findsOneWidget);
    await tester.tap(find.byTooltip('Refresh reports'));
    await tester.pumpAndSettle();
    expect(find.text('All 1'), findsOneWidget);
    expect(calls, 3);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Empty page directs users to journeys', (tester) async {
    final router = GoRouter(
      initialLocation: '/reports',
      routes: [
        GoRoute(
          path: '/reports',
          builder: (_, _) => const MyRoadReportsScreen(),
        ),
        GoRoute(
          path: '/journeys',
          builder: (_, _) => const Scaffold(body: Text('Journey destination')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [myRoadReportsProvider.overrideWith((ref) async => [])],
        child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    await reveal(tester, find.text('Explore journeys'));
    await tester.tap(find.text('Explore journeys'));
    await tester.pumpAndSettle();
    expect(find.text('Journey destination'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Narrow screen with larger text supports long labels and feedback',
    (tester) async {
      tester.view.physicalSize = const Size(320, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await showReports(
        tester,
        () async => [
          report(
            'long',
            'Major roadworks and lane restrictions',
            'ACTIVE',
            'invalid',
          ),
        ],
        scale: 1.5,
      );
      await reveal(tester, find.text('View details'));
      await tester.tap(find.text('View details'));
      await tester.pumpAndSettle();
      await reveal(tester, find.text('Hide details'));
      expect(find.text('Date unavailable'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

Future<void> reveal(
  WidgetTester tester,
  Finder target, {
  bool down = true,
}) async {
  for (var i = 0; i < 15 && target.hitTestable().evaluate().isEmpty; i++) {
    await tester.drag(
      find.byType(CustomScrollView),
      Offset(0, down ? -180 : 180),
    );
    await tester.pumpAndSettle();
  }
  expect(target.hitTestable(), findsAtLeastNWidgets(1));
}
