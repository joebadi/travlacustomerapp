import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travla_customer_app/features/claims/data/claim_repository.dart';
import 'package:travla_customer_app/features/claims/domain/claim_models.dart';
import 'package:travla_customer_app/features/claims/presentation/claim_widgets.dart';
import 'package:travla_customer_app/features/insurance/domain/insurance_models.dart';
import 'package:travla_customer_app/features/claims/presentation/claims_screen.dart';
import 'package:travla_customer_app/features/claims/presentation/vehicle_claims_section.dart';

InsuranceClaim _claim(String id, String status, String vehicleId) =>
    InsuranceClaim.fromJson({
      'id': id,
      'claim_number': 'CLM-$id',
      'claim_type_label': 'Accident',
      'status': status,
      'status_label': status,
      'vehicle_id': vehicleId,
      'incident_date': '2026-11-20T10:00:00Z',
    });

final _claims = [
  _claim('1', 'DRAFT', 'car-a'),
  _claim('2', 'IN_REVIEW', 'car-a'),
  _claim('3', 'SETTLED', 'car-b'),
  _claim('4', 'PENDING_PAYMENT', 'car-b'),
];

Future<void> _pump(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(1080, 4000);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [claimsListProvider.overrideWith((ref) async => _claims)],
      child: MaterialApp(home: child),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the claims page puts claims waiting on you first', (
    tester,
  ) async {
    await _pump(tester, const ClaimsScreen());

    expect(find.text('NEEDS YOUR ACTION  ·  2'), findsOneWidget);
    expect(find.text('IN PROGRESS  ·  1'), findsOneWidget);
    expect(find.text('PAST CLAIMS  ·  1'), findsOneWidget);
    expect(
      find.text('Not submitted yet. Tap to finish and submit.'),
      findsOneWidget,
    );
    expect(
      find.text('Police-report fee unpaid. Tap to pay and submit.'),
      findsOneWidget,
    );

    // Groups appear in that order.
    final y = [
      'NEEDS YOUR ACTION  ·  2',
      'IN PROGRESS  ·  1',
      'PAST CLAIMS  ·  1',
    ].map((t) => tester.getTopLeft(find.text(t)).dy).toList();
    expect(y, orderedEquals([...y]..sort()));

    // Unmount and let the app bar's timers run out.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('a vehicle lists only its own claims', (tester) async {
    await _pump(
      tester,
      const Scaffold(
        body: SingleChildScrollView(
          child: VehicleClaimsSection(vehicleId: 'car-a'),
        ),
      ),
    );

    expect(find.text('CLM-1'), findsOneWidget);
    expect(find.text('CLM-2'), findsOneWidget);
    expect(find.text('CLM-3'), findsNothing);
    expect(find.text('CLM-4'), findsNothing);
    expect(find.text('File a claim'), findsOneWidget);
  });

  testWidgets('a vehicle with no claims says so', (tester) async {
    await _pump(
      tester,
      const Scaffold(body: VehicleClaimsSection(vehicleId: 'car-z')),
    );
    expect(find.textContaining('No claims on this vehicle'), findsOneWidget);
  });

  testWidgets('accounts without claims access see no section', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          claimsListProvider.overrideWith(
            (ref) async => throw const ClaimsUnavailable(),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: VehicleClaimsSection(vehicleId: 'car-a')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Claims'), findsNothing);
  });

  test('policy cards count their claims, open ones first', () {
    final claim = InsuranceClaim.fromJson({
      'id': 'x',
      'status': 'IN_REVIEW',
      'policy_ids': ['pol-1', 'pol-2'],
    });
    expect(claim.policyIds, ['pol-1', 'pol-2']);

    expect(claimCountLabel([]), isNull);
    expect(claimCountLabel([_claims[0]]), '1 open claim');
    expect(claimCountLabel([_claims[0], _claims[1]]), '2 open claims');
    expect(claimCountLabel([_claims[2]]), '1 past claim');
    expect(
      claimCountLabel([_claims[0], _claims[2], _claim('5', 'REJECTED', 'a')]),
      '1 open · 3 claims',
    );
  });

  test('the insurer named from a Brown Card code is marked likely', () {
    final check = PlateCheckResult.fromJson({
      'plate': 'KTU175GH',
      'outcome': 'FOUND',
      'found': true,
      'policies': [
        {
          'coverage_label': 'Third party',
          'insurer': 'AXA Mansard Insurance Plc',
          'insurer_confidence': 'LIKELY',
        },
      ],
    });
    expect(check.policies.single.insurer, 'AXA Mansard Insurance Plc');
    expect(check.policies.single.insurerLikely, isTrue);

    final policy = InsurancePolicy.fromJson({
      'id': 'p1',
      'provider': 'NPF Insurance Company Ltd',
      'insurer_confidence': 'LIKELY',
    });
    expect(policy.insurerLikely, isTrue);
    expect(
      InsurancePolicy.fromJson({
        'id': 'p2',
        'provider': 'Leadway',
      }).insurerLikely,
      isFalse,
    );
  });
}
