import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:travla_customer_app/features/driving/data/driving_repository.dart';
import 'package:travla_customer_app/features/driving/domain/driving_models.dart';
import 'package:travla_customer_app/features/driving/presentation/driving_home_card.dart';
import 'package:travla_customer_app/features/driving/presentation/driving_screen.dart';

DrivingOverview _overview({
  bool invite = false,
  String cardStatus = 'ACTIVE',
  Map<String, dynamic>? fuelRequest,
}) {
  final active = cardStatus == 'ACTIVE';
  return DrivingOverview.fromJson({
    'invites': [
      if (invite)
        {
          'id': 'd-invite',
          'organisation': {'id': 'o2', 'name': 'Swift Haulage'},
          'driver_name': 'Ada Obi',
          'region': 'Lagos',
        },
    ],
    'assignments': [
      {
        'id': 'd1',
        'organisation': {'id': 'o1', 'name': 'Umbrella Corp'},
        'driver_name': 'Ada Obi',
        'region': 'Lagos',
        'vehicles': [
          {
            'id': 'ov1',
            'vehicle_id': 'v1',
            'plate_number': 'ABC123DE',
            'make': 'Toyota',
            'model': 'Hiace',
            'year': 2021,
            'fuel_card': {
              'status': cardStatus,
              'last_four': '9012',
              'card_number': active ? 'TRVL-1234-5678-9012' : null,
              'qr_payload': active ? 'signed.qr.payload' : null,
            },
            'fuel_request': fuelRequest,
          },
        ],
      },
    ],
  });
}

Future<void> _pump(WidgetTester tester, Widget child, DrivingOverview data) {
  return tester.pumpWidget(
    ProviderScope(
      overrides: [drivingOverviewProvider.overrideWith((ref) async => data)],
      child: MaterialApp(home: Scaffold(body: child)),
    ),
  );
}

void main() {
  test('parses invites, assignments and the fuel card', () {
    final data = _overview(invite: true);
    expect(data.invites.single.organisationName, 'Swift Haulage');
    final vehicle = data.assignments.single.vehicles.single;
    expect(vehicle.title, 'Toyota Hiace');
    expect(vehicle.fuelCard!.isActive, isTrue);
    expect(vehicle.vehicleId, 'v1');
    expect(
      _overview(
        cardStatus: 'SUSPENDED',
      ).assignments.single.vehicles.single.fuelCard!.isActive,
      isFalse,
    );
  });

  test('a card blocked by an unpaid Fleet plan is not presentable', () {
    final card = DrivingFuelCard.fromJson({
      'status': 'ACTIVE',
      'last_four': '9012',
      'card_number': null,
      'qr_payload': null,
      'blocked': true,
    });
    expect(card.blocked, isTrue);
    expect(card.isActive, isFalse);
  });

  testWidgets('shows the invitation and the assigned vehicle', (tester) async {
    await _pump(tester, const DrivingScreen(), _overview(invite: true));
    await tester.pumpAndSettle();

    expect(find.text('Swift Haulage wants you as a driver'), findsOneWidget);
    expect(find.text('Accept'), findsOneWidget);
    expect(find.text('Umbrella Corp'), findsOneWidget);
    expect(find.text('ABC123DE'), findsOneWidget);
    expect(find.text('Buy fuel'), findsOneWidget);
    expect(find.text('Show fuel card •••• 9012 instead'), findsOneWidget);
    expect(find.text('Record a trip', skipOffstage: false), findsOneWidget);
    expect(
      find.text(
        'Trips you record in this vehicle are shared with Umbrella Corp.',
        skipOffstage: false,
      ),
      findsOneWidget,
    );
  });

  testWidgets('the fuel card opens as a scannable QR with its number', (
    tester,
  ) async {
    await _pump(tester, const DrivingScreen(), _overview());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Show fuel card •••• 9012 instead'));
    await tester.pumpAndSettle();

    final qr = tester.widget<QrImageView>(find.byType(QrImageView));
    expect(qr, isNotNull);
    expect(find.text('TRVL-1234-5678-9012'), findsOneWidget);
    expect(find.text('Let the attendant scan this code'), findsOneWidget);
  });

  testWidgets('a suspended card cannot be shown at the pump', (tester) async {
    await _pump(
      tester,
      const DrivingScreen(),
      _overview(cardStatus: 'SUSPENDED'),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Show fuel card'), findsNothing);
    expect(find.text('Buy fuel'), findsNothing);
    expect(find.textContaining('9012 is suspended'), findsOneWidget);
  });

  testWidgets(
    'a requested purchase shows the pump code until a station accepts',
    (tester) async {
      await _pump(
        tester,
        const DrivingScreen(),
        _overview(
          fuelRequest: {
            'id': 'f1',
            'status': 'BLOCKED',
            'requested_naira': '10,000.00',
            'authorised_naira': '10,000.00',
            'pump_code': 'AB3K-9XQ2',
            'expires_at': null,
            'can_withdraw': true,
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Give this code to the attendant'), findsOneWidget);
      expect(find.text('AB3K-9XQ2'), findsOneWidget);
      expect(find.text('Cancel request', skipOffstage: false), findsOneWidget);
      expect(find.text('Buy fuel'), findsNothing);
    },
  );

  testWidgets('once pumping, the driver sees the station and cannot cancel', (
    tester,
  ) async {
    await _pump(
      tester,
      const DrivingScreen(),
      _overview(
        fuelRequest: {
          'id': 'f1',
          'status': 'DISPENSING',
          'requested_naira': '10,000.00',
          'authorised_naira': '10,000.00',
          'pump_code': null,
          'can_withdraw': false,
          'station': 'Pump One',
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Pumping at Pump One'), findsOneWidget);
    expect(find.text('Cancel request', skipOffstage: false), findsNothing);
  });

  testWidgets('buying fuel asks for an amount of at least ₦500', (
    tester,
  ) async {
    await _pump(tester, const DrivingScreen(), _overview());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buy fuel'));
    await tester.pumpAndSettle();

    final button = find.widgetWithText(FilledButton, 'Get pump code');
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await tester.tap(find.text('₦10,000'));
    await tester.pump();
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    await tester.enterText(find.byType(TextField), '200');
    await tester.pump();
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
  });

  testWidgets('home card stays hidden for people who do not drive', (
    tester,
  ) async {
    await _pump(
      tester,
      const DrivingHomeCard(),
      DrivingOverview.fromJson({'invites': [], 'assignments': []}),
    );
    await tester.pumpAndSettle();
    expect(find.byType(InkWell), findsNothing);
  });

  testWidgets('home card surfaces a driver invitation', (tester) async {
    await _pump(tester, const DrivingHomeCard(), _overview(invite: true));
    await tester.pumpAndSettle();
    expect(find.text('Swift Haulage invited you to drive'), findsOneWidget);
  });
}
