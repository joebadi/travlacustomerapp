import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:travla_customer_app/features/home/presentation/dashboard_quick_actions.dart';
import 'package:travla_customer_app/features/vehicles/domain/garage_snapshot.dart';

void main() {
  testWidgets('dashboard exposes exactly six primary quick actions', (
    tester,
  ) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: DashboardQuickActions(vehicles: []),
            ),
          ),
        ),
        GoRoute(
          path: '/more/drivers-license',
          builder: (context, state) =>
              const Scaffold(body: Text('Driver licence destination')),
        ),
        GoRoute(
          path: '/more/marketplace',
          builder: (context, state) =>
              const Scaffold(body: Text('Marketplace destination')),
        ),
        GoRoute(
          path: '/more/fleet',
          builder: (context, state) =>
              const Scaffold(body: Text('Fleet destination')),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    expect(find.text('Renew Vehicle papers'), findsOneWidget);
    expect(find.text('Vehicle Claims'), findsOneWidget);
    expect(find.text('Change ownership'), findsOneWidget);
    expect(find.text('Report a stolen vehicle'), findsOneWidget);
    expect(find.text("Manage Driver's license"), findsOneWidget);
    expect(find.text('Go to Marketplace'), findsOneWidget);
    expect(find.text('Explore Fleet →'), findsOneWidget);

    await tester.tap(find.text("Manage Driver's license"));
    await tester.pumpAndSettle();
    expect(find.text('Driver licence destination'), findsOneWidget);

    router.go('/');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Go to Marketplace'));
    await tester.pumpAndSettle();
    expect(find.text('Marketplace destination'), findsOneWidget);

    router.go('/');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Explore Fleet →'));
    await tester.pumpAndSettle();
    expect(find.text('Fleet destination'), findsOneWidget);
  });

  testWidgets('vehicle-bound action asks which vehicle when garage has many', (
    tester,
  ) async {
    final vehicles = [
      _vehicle(id: 'one', make: 'Honda', model: 'Pilot', plate: 'LAG-1'),
      _vehicle(id: 'two', make: 'Toyota', model: 'Camry', plate: 'ABJ-2'),
    ];
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: DashboardQuickActions(vehicles: vehicles),
            ),
          ),
        ),
        GoRoute(
          path: '/more/renewals/new',
          builder: (context, state) => Scaffold(
            body: Text('Selected ${state.uri.queryParameters['vehicle']}'),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Renew Vehicle papers'));
    await tester.pumpAndSettle();

    expect(find.text('Renew vehicle papers for'), findsOneWidget);
    expect(find.text('Honda Pilot'), findsOneWidget);
    expect(find.text('Toyota Camry'), findsOneWidget);

    await tester.tap(find.text('Honda Pilot'));
    await tester.pumpAndSettle();
    expect(find.text('Selected one'), findsOneWidget);
  });

  testWidgets('the claims tile shows how many claims need action', (
    tester,
  ) async {
    Future<void> pump(int count) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DashboardQuickActions(
              vehicles: const [],
              claimsNeedingAction: count,
            ),
          ),
        ),
      ),
    );

    await pump(0);
    expect(find.bySemanticsLabel(RegExp('need your action')), findsNothing);

    await pump(2);
    expect(find.text('2'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('^2 need your action')),
      findsOneWidget,
    );

    await pump(14);
    expect(find.text('9+'), findsOneWidget);
  });
}

VehicleSummary _vehicle({
  required String id,
  required String make,
  required String model,
  required String plate,
}) => VehicleSummary(
  id: id,
  make: make,
  model: model,
  year: 2024,
  color: 'Black',
  plateNumber: plate,
  status: 'VALID',
  statusLabel: 'Up to date',
  expiredDocumentsCount: 0,
  expiringSoonCount: 0,
  documentsCount: 4,
  images: const [],
);
