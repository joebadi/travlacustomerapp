import 'package:flutter/material.dart';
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
  testWidgets(
    'theft skips the other-driver questions and asks about theft cover',
    (tester) async {
      final fake = await _pump(tester);

      expect(find.text('What happened'), findsOneWidget);
      await tester.tap(find.text('Theft'));
      await tester.pumpAndSettle();
      await _continue(tester);

      expect(find.text('PHOTOS (OPTIONAL)'), findsOneWidget);
      expect(find.text('Step 2 of 5'), findsOneWidget);
      await _continue(tester);

      // Straight to the verdict: no "Who else" step for a stolen car.
      expect(find.text('Eligibility'), findsOneWidget);
      expect(fake.eligibilityCalls.single, {
        'third_party_involved': false,
        'fault': null,
        'claim_type': 'THEFT',
      });
      await _dispose(tester);
    },
  );

  testWidgets(
    'an accident asks who else was involved, and fault only when someone was',
    (tester) async {
      final fake = await _pump(tester);

      await tester.tap(find.text('Accident'));
      await tester.pumpAndSettle();
      await _continue(tester);
      expect(find.text('Step 2 of 6'), findsOneWidget);
      await _continue(tester);

      expect(find.text('WHO ELSE WAS INVOLVED?'), findsOneWidget);
      expect(find.text('WHO WAS AT FAULT?'), findsNothing);

      await tester.tap(find.text('Someone\'s property or a person'));
      await tester.pumpAndSettle();
      expect(find.text('WHO WAS AT FAULT?'), findsOneWidget);

      await tester.tap(find.text('No one else'));
      await tester.pumpAndSettle();
      expect(find.text('WHO WAS AT FAULT?'), findsNothing);
      await _continue(tester);

      expect(fake.eligibilityCalls.single, {
        'third_party_involved': false,
        'fault': null,
        'claim_type': 'ACCIDENT',
      });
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
