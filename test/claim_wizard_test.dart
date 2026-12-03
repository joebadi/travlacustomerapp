import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travla_customer_app/features/claims/data/claim_repository.dart';
import 'package:travla_customer_app/features/claims/domain/claim_models.dart';
import 'package:travla_customer_app/features/claims/presentation/new_claim_screen.dart';
import 'package:travla_customer_app/features/vehicles/data/garage_repository.dart';
import 'package:travla_customer_app/features/vehicles/domain/garage_snapshot.dart';

/// Records what the wizard asks the server, answering with a fixed verdict.
class _FakeClaims implements ClaimRepository {
  final eligibilityCalls = <Map<String, Object?>>[];

  @override
  Future<ClaimEligibility> eligibility({
    required String vehicleId,
    required bool thirdPartyInvolved,
    String? fault,
    required bool otherPartyInsured,
    String? claimType,
    String? otherVehiclePlate,
  }) async {
    eligibilityCalls.add({
      'third_party_involved': thirdPartyInvolved,
      'fault': fault,
      'claim_type': claimType,
    });
    return ClaimEligibility.fromJson({
      'verdict': 'PROCEED_OWN_DAMAGE',
      'can_benefit': true,
      'title': 'You can claim on your comprehensive cover',
      'message': 'Your policy pays.',
      'coverage': {
        'has_active_policy': true,
        'covers_own_damage': true,
        'covers_theft': true,
        'label': 'Comprehensive',
      },
    });
  }

  final addressLookups = <String>[];

  @override
  Future<String?> addressFor(double lat, double lng) async {
    addressLookups.add('$lat,$lng');
    return '12 Admiralty Way, Lekki Phase 1, Lagos';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _car = VehicleSummary(
  id: 'veh-1',
  make: 'Toyota',
  model: 'Corolla',
  year: 2020,
  color: 'Black',
  plateNumber: 'LAG123AA',
  status: 'VALID',
  statusLabel: 'Valid',
  expiredDocumentsCount: 0,
  expiringSoonCount: 0,
  documentsCount: 3,
  images: [],
);

Future<_FakeClaims> _pump(WidgetTester tester) async {
  final fake = _FakeClaims();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        claimRepositoryProvider.overrideWithValue(fake),
        garageProvider.overrideWith(
          (ref) async => const GarageSnapshot(
            vehicles: [_car],
            pendingTransfers: [],
            incomingVehicles: [],
          ),
        ),
        claimMetaProvider.overrideWith(
          (ref) async => ClaimMeta.fromJson({
            'types': [],
            'severities': [],
            'police_report_fee_naira': '5,000.00',
          }),
        ),
      ],
      child: const MaterialApp(home: NewClaimScreen(vehicleId: 'veh-1')),
    ),
  );
  await tester.pumpAndSettle();
  return fake;
}

Future<void> _continue(WidgetTester tester) async {
  await tester.tap(find.text('Continue'));
  await tester.pumpAndSettle();
}

/// Unmount and let any app-bar/provider timers run out.
Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(minutes: 1));
}

void main() {
  // A tall screen so the whole first step is built without scrolling.
  void tall(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
  }

  testWidgets('theft goes straight to the cover verdict in three steps', (
    tester,
  ) async {
    tall(tester);
    final fake = await _pump(tester);

    expect(find.text('Step 1 of 3'), findsOneWidget);
    await tester.tap(find.text('Theft'));
    await tester.pumpAndSettle();
    // No "who else" questions for a stolen car.
    expect(find.text('WHO ELSE WAS INVOLVED?'), findsNothing);
    await _continue(tester);

    expect(find.text('Step 2 of 3'), findsOneWidget);
    expect(
      find.text('You can claim on your comprehensive cover'),
      findsOneWidget,
    );
    expect(fake.eligibilityCalls.single, {
      'third_party_involved': false,
      'fault': null,
      'claim_type': 'THEFT',
    });

    // The details map keeps loading tiles, so don't wait for it to settle.
    await tester.tap(find.text('Continue'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Step 3 of 3'), findsOneWidget);
    expect(find.text('PHOTOS (OPTIONAL)'), findsOneWidget);
    expect(find.text('File claim'), findsOneWidget);
    await _dispose(tester);
  });

  testWidgets(
    'an accident asks who else and fault on the first step, fault only when someone was involved',
    (tester) async {
      tall(tester);
      final fake = await _pump(tester);

      await tester.tap(find.text('Accident'));
      await tester.pumpAndSettle();
      expect(find.text('WHO ELSE WAS INVOLVED?'), findsOneWidget);
      expect(find.text('WHO WAS AT FAULT?'), findsNothing);

      // Can't move on until we know who else was involved.
      await _continue(tester);
      expect(find.text('Step 1 of 3'), findsOneWidget);

      await tester.tap(find.text('Someone\'s property or a person'));
      await tester.pumpAndSettle();
      expect(find.text('WHO WAS AT FAULT?'), findsOneWidget);

      await tester.tap(find.text('No one else'));
      await tester.pumpAndSettle();
      expect(find.text('WHO WAS AT FAULT?'), findsNothing);
      await _continue(tester);

      expect(find.text('Step 2 of 3'), findsOneWidget);
      expect(fake.eligibilityCalls.single, {
        'third_party_involved': false,
        'fault': null,
        'claim_type': 'ACCIDENT',
      });

      // Going back and forward without changing anything doesn't re-check.
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      await _continue(tester);
      expect(fake.eligibilityCalls, hasLength(1));
      await _dispose(tester);
    },
  );

  testWidgets(
    'details: the pin shows its address, costs get commas, witnesses need a name and phone',
    (tester) async {
      tall(tester);
      final fake = await _pump(tester);

      await tester.tap(find.text('Theft'));
      await tester.pumpAndSettle();
      await _continue(tester);
      await tester.tap(find.text('Continue'));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Step 3 of 3'), findsOneWidget);

      // Nothing is looked up for the default whole-country view…
      expect(fake.addressLookups, isEmpty);
      expect(find.textContaining('drag the map to the spot'), findsOneWidget);

      // …but dragging the map to the spot prints its address underneath.
      await tester.drag(find.byType(FlutterMap), const Offset(-60, 40));
      // A frame to report the pin, then the lookup once the map is still.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(fake.addressLookups, hasLength(1));
      expect(
        find.text('12 Admiralty Way, Lekki Phase 1, Lagos'),
        findsOneWidget,
      );

      final cost = find.widgetWithText(TextField, 'Estimated repair cost');
      await tester.enterText(cost, '1250000');
      await tester.pump();
      expect(tester.widget<TextField>(cost).controller!.text, '1,250,000');

      await tester.enterText(
        find.widgetWithText(TextField, 'What happened?'),
        'Stolen from outside the house overnight.',
      );
      await tester.pump();
      bool canFile() =>
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'File claim'),
              )
              .onPressed !=
          null;
      expect(canFile(), isTrue);

      // Turning witnesses on asks for a contactable person before filing.
      await tester.ensureVisible(find.byType(SwitchListTile));
      await tester.tap(find.byType(SwitchListTile));
      await tester.pump();
      expect(find.text('Witness 1'), findsOneWidget);
      expect(canFile(), isFalse);

      await tester.enterText(
        find.widgetWithText(TextField, 'Full name'),
        'Ada Obi',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Phone number'),
        '0803 000 1111',
      );
      await tester.pump();
      expect(canFile(), isTrue);

      await tester.tap(find.text('Add another witness'));
      await tester.pump();
      expect(find.text('Witness 2'), findsOneWidget);
      expect(canFile(), isFalse);
      await tester.tap(find.byTooltip('Remove witness').last);
      await tester.pump();
      expect(find.text('Witness 2'), findsNothing);
      expect(canFile(), isTrue);

      await _dispose(tester);
    },
  );

  test('the checklist reads the server\'s satisfied/need fields', () {
    final claim = InsuranceClaim.fromJson({
      'id': 'c1',
      'status': 'DRAFT',
      'police_report_fee_due': true,
      'accepts_evidence': true,
      'document_checklist': [
        {
          'slug': 'police_report',
          'label': 'Police report',
          'need': 'required',
          'required': true,
          'satisfied': false,
          'uploaded': false,
        },
        {
          'slug': 'photos',
          'label': 'Photos',
          'need': 'required',
          'required': true,
          'satisfied': true,
          'uploaded': true,
        },
        {
          'slug': 'witness_report',
          'label': 'Witness',
          'need': 'optional',
          'required': false,
          'satisfied': false,
          'uploaded': false,
        },
      ],
    });

    expect(claim.documentChecklist[1].uploaded, isTrue);
    expect(claim.documentChecklist[2].needLabel, 'Optional');
    // The police report never blocks submission: Travla gets it for the fee.
    expect(claim.missingDocuments, isEmpty);
    expect(claim.policeReportFeeDue, isTrue);
  });
}
