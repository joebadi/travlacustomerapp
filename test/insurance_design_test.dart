import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:travla_customer_app/app/theme/app_theme.dart';
import 'package:travla_customer_app/features/claims/data/claim_repository.dart';
import 'package:travla_customer_app/features/insurance/data/insurance_repository.dart';
import 'package:travla_customer_app/features/insurance/domain/insurance_models.dart';
import 'package:travla_customer_app/features/insurance/presentation/vehicle_insurance_tab.dart';
import 'package:travla_customer_app/features/vehicles/data/document_file_repository.dart';

class _Files implements DocumentFileRepository {
  @override
  Future<DocumentFile> load(
    DocumentFileSource source, {
    CancelToken? cancelToken,
  }) async =>
      DocumentFile(bytes: Uint8List(0), kind: DocumentFileKind.unsupported);
  @override
  void dispose() {}
}

Future<void> _open(WidgetTester tester, {double scale = 1}) async {
  final policies = [
    for (final expired in [false, true])
      InsurancePolicy.fromJson({
        'id': expired ? 'past' : 'active',
        'vehicle_id': 'v1',
        'coverage_label': expired ? 'Third-Party, Fire & Theft' : 'Third-Party',
        'provider': 'AXA Mansard Insurance Plc',
        'insurer_confidence': 'LIKELY',
        'policy_number': expired ? 'MVP0145998248' : '0001410327',
        'status': expired ? 'EXPIRED' : 'ACTIVE',
        'status_label': expired ? 'Expired' : 'Active',
        'is_verified': true,
        'is_expired': expired,
        'start_date': expired ? '2025-09-01' : '2026-08-31',
        'end_date': expired ? '2026-08-31' : '2027-08-30',
        'has_document': true,
        'document_url': '/certificate/${expired ? 'past' : 'active'}',
        'document_mime': 'application/pdf',
      }),
  ];
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => const Scaffold(
          body: SafeArea(
            child: SingleChildScrollView(
              child: VehicleInsuranceTab(vehicleId: 'v1'),
            ),
          ),
        ),
      ),
      GoRoute(
        path: '/more/insurance/v1/add',
        builder: (_, _) => const Scaffold(body: Text('Add destination')),
      ),
      GoRoute(
        path: '/more/insurance/v1/buy',
        builder: (_, _) => const Scaffold(body: Text('Buy destination')),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        documentFileRepositoryProvider.overrideWithValue(_Files()),
        vehicleInsuranceProvider('v1').overrideWith(
          (ref) async => VehicleInsurance(
            verification: InsuranceVerification.fromJson({}),
            policies: policies,
          ),
        ),
        claimsListProvider.overrideWith((ref) async => []),
      ],
      child: MaterialApp.router(
        theme: AppTheme.light,
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: RepaintBoundary(
            key: const ValueKey('insurance-preview'),
            child: child!,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Compact screen keeps section order, full names and accessible certificate actions',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await _open(tester, scale: 1.4);
      expect(
        tester.getTopLeft(find.text('Active Policies')).dy,
        lessThan(tester.getTopLeft(find.text('Claims')).dy),
      );
      expect(
        tester.getTopLeft(find.text('Claims')).dy,
        lessThan(tester.getTopLeft(find.text('Expired Policies')).dy),
      );
      expect(find.text('Third-Party, Fire & Theft'), findsOneWidget);
      expect(find.text('View certificate'), findsNWidgets(2));
      expect(find.text('Replace'), findsNWidgets(2));
      final scroll = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      scroll.jumpTo(scroll.maxScrollExtent);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Expired Policies'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Expired Policies'));
      await tester.pumpAndSettle();
      expect(find.text('Third-Party, Fire & Theft'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Add existing is a single-tap action', (tester) async {
    await _open(tester);
    await tester.tap(find.text('Add existing'));
    await tester.pumpAndSettle();
    expect(find.text('Add destination'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  if (const bool.fromEnvironment('INSURANCE_PREVIEW')) {
    setUpAll(() async {
      final font = File('C:/Windows/Fonts/arial.ttf');
      if (await font.exists()) {
        final loader = FontLoader('Roboto')
          ..addFont(font.readAsBytes().then(ByteData.sublistView));
        await loader.load();
      }
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    });
    testWidgets('Render insurance redesign', (tester) async {
      tester.view.physicalSize = const Size(390, 1450);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await _open(tester);
      await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('insurance-preview')),
        );
        final image = await boundary.toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory('build/design-preview').create(recursive: true);
        await File(
          'build/design-preview/insurance.png',
        ).writeAsBytes(data!.buffer.asUint8List());
        image.dispose();
      });
    });
  }
}
