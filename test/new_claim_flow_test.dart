import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:travla_customer_app/app/theme/app_theme.dart';
import 'package:travla_customer_app/core/network/api_failure.dart';
import 'package:travla_customer_app/features/claims/data/claim_repository.dart';
import 'package:travla_customer_app/features/claims/domain/claim_models.dart';
import 'package:travla_customer_app/features/insurance/domain/insurance_models.dart';
import 'package:travla_customer_app/features/insurance/data/insurance_repository.dart';
import 'package:travla_customer_app/features/claims/presentation/new_claim_screen.dart';
import 'package:travla_customer_app/features/vehicles/data/garage_repository.dart';
import 'package:travla_customer_app/features/vehicles/domain/garage_snapshot.dart';

PlateInsuranceVerification plateResult(String plate, String outcome) =>
    PlateInsuranceVerification(
      plate: plate,
      outcome: outcome,
      found: outcome == 'FOUND',
      policies: const [],
    );

ClaimEligibility verdict({bool liability = false}) => ClaimEligibility(
  verdict: 'PROCEED_OWN_DAMAGE',
  canBenefit: true,
  requiresLiability: liability,
  title: 'Coverage guidance returned',
  message: 'Your insurer will review the claim.',
  hasActivePolicy: true,
  coversOwnDamage: true,
  coversTheft: true,
  coverageLabel: 'Comprehensive',
);

class _Claims implements ClaimRepository {
  Future<PlateInsuranceVerification> Function(String)? lookup;
  Future<ClaimEligibility> Function()? assess;
  Map<String, dynamic>? eligibilityInputs;
  Map<String, dynamic>? draft;
  int draftCount = 0;
  int assessmentCount = 0;
  int lookupCount = 0;

  @override
  Future<ClaimEligibility> eligibility({
    required String vehicleId,
    required bool thirdPartyInvolved,
    String? fault,
    required bool otherPartyInsured,
    String? claimType,
  }) async {
    assessmentCount++;
    eligibilityInputs = {
      'vehicle': vehicleId,
      'thirdParty': thirdPartyInvolved,
      'insured': otherPartyInsured,
      'type': claimType,
    };
    return assess == null ? verdict() : await assess!();
  }

  @override
  Future<InsuranceClaim> createDraft({
    required String vehicleId,
    required Map<String, dynamic> payload,
  }) async {
    draftCount++;
    draft = payload;
    return InsuranceClaim.fromJson({'id': 'draft-1', 'status': 'DRAFT'});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Insurance implements InsuranceRepository {
  _Insurance(this.claims);
  final _Claims claims;

  @override
  Future<PlateInsuranceVerification> verifyPlate(String plate) async {
    claims.lookupCount++;
    return claims.lookup == null
        ? plateResult(plate, 'FOUND')
        : await claims.lookup!(plate);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _openFlow(
  WidgetTester tester,
  _Claims repository, {
  double scale = 1,
}) async {
  final router = GoRouter(
    initialLocation: '/new',
    routes: [
      GoRoute(
        path: '/new',
        builder: (_, _) => const NewClaimScreen(vehicleId: 'vehicle-1'),
      ),
      GoRoute(
        path: '/more/claims/:id',
        builder: (_, _) =>
            const Scaffold(body: Text('Draft saved destination')),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        claimRepositoryProvider.overrideWithValue(repository),
        insuranceRepositoryProvider.overrideWithValue(_Insurance(repository)),
        claimMetaProvider.overrideWith(
          (ref) async => const ClaimMeta(
            types: [
              ClaimTypeOption(
                value: 'ACCIDENT',
                label: 'Accident',
                requiredDocuments: [],
              ),
            ],
            severities: ['MINOR'],
            policeReportFeeNaira: '1000.00',
          ),
        ),
        garageProvider.overrideWith(
          (ref) async => GarageSnapshot(
            vehicles: [
              VehicleSummary.fromJson({
                'id': 'vehicle-1',
                'make': 'Toyota',
                'model': 'Corolla',
                'plate_number': 'XYZ123AB',
              }),
            ],
            pendingTransfers: const [],
            incomingVehicles: const [],
          ),
        ),
      ],
      child: MaterialApp.router(
        theme: AppTheme.light,
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: RepaintBoundary(
            key: const ValueKey('claim-preview'),
            child: child!,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder action(String label) => find.ancestor(
  of: find.text(label),
  matching: find.byWidgetPredicate((w) => w is FilledButton),
);

Future<void> _continueToIncident(WidgetTester tester) async {
  final plate = find.byKey(const ValueKey('other-plate'));
  if (plate.evaluate().isNotEmpty &&
      tester.widget<TextField>(plate).controller!.text.isEmpty) {
    await tester.enterText(plate, 'ABC123XY');
    await tester.pump();
  }
  await tester.tap(find.text('Add incident details'));
  await tester.pumpAndSettle();
}

Future<void> fillIncident(WidgetTester tester) async {
  await _continueToIncident(tester);
  expect(tester.widget<FilledButton>(action('Review claim')).onPressed, isNull);
  await _reveal(tester, find.byKey(const ValueKey('claim-type')));
  await tester.tap(find.byKey(const ValueKey('claim-type')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Accident').last);
  await tester.pumpAndSettle();
  await _reveal(tester, find.byKey(const ValueKey('incident-description')));
  await tester.enterText(
    find.byKey(const ValueKey('incident-description')),
    'The rear bumper was damaged at the junction.',
  );
  await tester.pump();
}

void main() {
  testWidgets(
    'Continue requires a plate for another vehicle and automatically checks it once',
    (tester) async {
      final pending = Completer<PlateInsuranceVerification>();
      final repository = _Claims()..lookup = (_) => pending.future;
      await _openFlow(tester, repository);
      expect(
        tester.widget<FilledButton>(action('Add incident details')).onPressed,
        isNull,
      );
      await tester.enterText(
        find.byKey(const ValueKey('other-plate')),
        'ABC123XY',
      );
      await tester.pump();
      await tester.tap(find.text('Add incident details'));
      await tester.pump();
      expect(repository.lookupCount, 1);
      expect(find.byKey(const ValueKey('claim-type')), findsNothing);
      expect(
        tester
            .widget<FilledButton>(
              find.byWidgetPredicate((w) => w is FilledButton),
            )
            .onPressed,
        isNull,
      );
      pending.complete(plateResult('ABC123XY', 'FOUND'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('claim-type')), findsOneWidget);
      expect(
        find.textContaining('ABC123XY · Insurance record found'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final outcome in ['FOUND', 'NOT_FOUND']) {
    testWidgets('Manual $outcome check is reused by Continue', (tester) async {
      final repository = _Claims()
        ..lookup = (plate) async => plateResult(plate, outcome);
      await _openFlow(tester, repository);
      await tester.enterText(
        find.byKey(const ValueKey('other-plate')),
        'ABC123XY',
      );
      await tester.pump();
      await _reveal(tester, find.text('Check insurance'));
      await tester.tap(find.text('Check insurance'));
      await tester.pumpAndSettle();
      expect(repository.lookupCount, 1);
      await tester.tap(find.text('Add incident details'));
      await tester.pumpAndSettle();
      expect(repository.lookupCount, 1);
      expect(find.byKey(const ValueKey('claim-type')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final outcome in ['PENDING', 'ERROR', 'NETWORK_ERROR']) {
    testWidgets('$outcome never advances automatically and can retry', (
      tester,
    ) async {
      final repository = _Claims()
        ..lookup = (plate) async {
          if (outcome == 'NETWORK_ERROR') {
            throw const ApiFailure('Network unavailable');
          }
          return plateResult(plate, outcome);
        };
      await _openFlow(tester, repository);
      await tester.enterText(
        find.byKey(const ValueKey('other-plate')),
        'ABC123XY',
      );
      await tester.pump();
      await tester.tap(find.text('Add incident details'));
      await tester.pumpAndSettle();
      expect(repository.lookupCount, 1);
      expect(find.byKey(const ValueKey('claim-type')), findsNothing);
      repository.lookup = (plate) async => plateResult(plate, 'NOT_FOUND');
      await tester.tap(find.text('Add incident details'));
      await tester.pumpAndSettle();
      expect(repository.lookupCount, 2);
      expect(find.byKey(const ValueKey('claim-type')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'Evidence capture is directly after incident type and before the description',
    (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await _openFlow(tester, _Claims());
      await _continueToIncident(tester);
      await _reveal(tester, find.text('Photo'));
      final typeY = tester
          .getTopLeft(find.byKey(const ValueKey('claim-type')))
          .dy;
      final photoY = tester.getTopLeft(find.text('Photo')).dy;
      final descriptionY = tester
          .getTopLeft(find.byKey(const ValueKey('incident-description')))
          .dy;
      expect(typeY, lessThan(photoY));
      expect(photoY, lessThan(descriptionY));
      expect(find.text('Gallery').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  if (const bool.fromEnvironment('CLAIM_PREVIEWS')) {
    setUpAll(() async {
      final font = File('C:/Windows/Fonts/arial.ttf');
      if (await font.exists()) {
        final loader = FontLoader('Roboto')
          ..addFont(font.readAsBytes().then(ByteData.sublistView));
        await loader.load();
      }
      final icons = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
    });
  }

  testWidgets('Small-screen flow supports larger text and keyboard insets', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await _openFlow(tester, _Claims(), scale: 1.5);
    await _reveal(tester, find.byKey(const ValueKey('other-plate')));
    await tester.enterText(
      find.byKey(const ValueKey('other-plate')),
      'ABC123XY',
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    expect(
      tester.getBottomRight(action('Add incident details')).dy,
      lessThanOrEqualTo(460),
    );
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await fillIncident(tester);
    await tester.tap(find.text('Review claim'));
    await tester.pumpAndSettle();
    final scroll = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    scroll.jumpTo(scroll.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  if (const bool.fromEnvironment('CLAIM_PREVIEWS')) {
    testWidgets('Render claim flow previews', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await _openFlow(tester, _Claims());
      await _preview(tester, '01-check');
      await fillIncident(tester);
      await _preview(tester, '02-incident');
      await tester.tap(find.text('Review claim'));
      await tester.pumpAndSettle();
      await _preview(tester, '03-review');
    });
  }
  test('Unknown and pending plate outcomes are inconclusive', () {
    for (final value in ['PENDING', 'ERROR', 'CAPTCHA_BLOCKED', 'UNKNOWN']) {
      expect(plateResult('ABC123XY', value).inconclusive, isTrue);
    }
    expect(plateResult('ABC123XY', 'NOT_FOUND').inconclusive, isFalse);
  });

  testWidgets('Plate lookup is first, normalized and ignores stale responses', (
    tester,
  ) async {
    final pending = Completer<PlateInsuranceVerification>();
    final repository = _Claims()
      ..lookup = (plate) {
        expect(plate, 'ABC123XY');
        return pending.future;
      };
    await _openFlow(tester, repository);
    expect(find.byKey(const ValueKey('other-plate')), findsOneWidget);
    expect(find.text('1  Check cover'), findsOneWidget);
    expect(find.text('3  Review'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('other-plate')),
      'abc-123 xy',
    );
    await tester.pump();
    await _reveal(tester, find.text('Check insurance'));
    await tester.tap(find.text('Check insurance'));
    await tester.pump();
    expect(find.text('Checking insurance…'), findsNWidgets(2));
    await tester.enterText(
      find.byKey(const ValueKey('other-plate')),
      'NEW456XY',
    );
    pending.complete(plateResult('ABC123XY', 'FOUND'));
    await tester.pumpAndSettle();
    expect(find.text('Insurance record found'), findsNothing);
    repository.lookup = (plate) async => plateResult(plate, 'PENDING');
    await tester.tap(find.text('Check insurance'));
    await tester.pumpAndSettle();
    expect(find.text('Verification in progress'), findsOneWidget);
    expect(find.text('No matching record found'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Single-vehicle flow saves a draft in three stages with no invented location',
    (tester) async {
      final repository = _Claims();
      await _openFlow(tester, repository);
      await tester.tap(find.text('Just my vehicle'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('other-plate')), findsNothing);
      await fillIncident(tester);
      await tester.tap(find.text('Review claim'));
      await tester.pumpAndSettle();
      expect(repository.eligibilityInputs, {
        'vehicle': 'vehicle-1',
        'thirdParty': false,
        'insured': false,
        'type': 'ACCIDENT',
      });
      expect(repository.draftCount, 0);
      await tester.tap(find.text('Save claim draft'));
      await tester.pumpAndSettle();
      expect(repository.draftCount, 1);
      expect(repository.lookupCount, 0);
      expect(repository.draft!['third_party_involved'], false);
      expect(repository.draft!.containsKey('other_vehicle_plate'), false);
      expect(repository.draft!.containsKey('location_coordinates'), false);
      expect(repository.draft!['description'], contains('rear bumper'));
      expect(find.text('Draft saved destination'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Eligibility failures retry and revisiting details preserves input',
    (tester) async {
      final repository = _Claims()
        ..assess = () async => throw const ApiFailure('Check unavailable');
      await _openFlow(tester, repository);
      await fillIncident(tester);
      await tester.tap(find.text('Review claim'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(action('Save claim draft')).onPressed,
        isNull,
      );
      final scroll = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      scroll.jumpTo(scroll.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('Check unavailable'), findsOneWidget);
      repository.assess = () async => verdict();
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(action('Save claim draft')).onPressed,
        isNotNull,
      );
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await _reveal(tester, find.byKey(const ValueKey('incident-description')));
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('incident-description')),
            )
            .controller!
            .text,
        contains('rear bumper'),
      );
      await tester.tap(find.text('Review claim'));
      await tester.pumpAndSettle();
      expect(repository.assessmentCount, 3);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Required liability acknowledgment is never preselected', (
    tester,
  ) async {
    final repository = _Claims()..assess = () async => verdict(liability: true);
    await _openFlow(tester, repository);
    await fillIncident(tester);
    await tester.tap(find.text('Review claim'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(action('Save claim draft')).onPressed,
      isNull,
    );
    final label = find.textContaining('I accept I was at fault.');
    await _reveal(tester, label);
    await tester.tap(label);
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(action('Save claim draft')).onPressed,
      isNotNull,
    );
    expect(repository.draftCount, 0);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _preview(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('claim-preview')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final directory = Directory('build/claim_previews');
    await directory.create(recursive: true);
    await File(
      '${directory.path}/$name.png',
    ).writeAsBytes(png!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> _reveal(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 15 && target.hitTestable().evaluate().isEmpty; i++) {
    await tester.drag(find.byType(ListView).first, const Offset(0, -180));
    await tester.pumpAndSettle();
  }
  expect(target.hitTestable(), findsAtLeastNWidgets(1));
}
