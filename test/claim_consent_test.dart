import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travla_customer_app/features/claims/data/claim_repository.dart';
import 'package:travla_customer_app/features/claims/domain/claim_models.dart';
import 'package:travla_customer_app/features/claims/presentation/claim_detail_screen.dart';

const _notice =
    'Travla will share this claim with AXA Mansard Insurance Plc, so they can process it.';

void main() {
  testWidgets('a draft can only be submitted after agreeing to share it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 6000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    final claim = InsuranceClaim.fromJson({
      'id': 'd1',
      'claim_number': 'CLM-D1',
      'claim_type_label': 'Accident',
      'status': 'DRAFT',
      'status_label': 'Draft',
      'incident_date': '2026-11-20T10:00:00Z',
      'sharing_notice': {
        'recipients': ['AXA Mansard Insurance Plc'],
        'text': _notice,
      },
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          claimDetailProvider('d1').overrideWith((ref) async => claim),
          claimThreadProvider('d1').overrideWith(
            (ref) async => const ClaimThread(alias: null, messages: []),
          ),
        ],
        child: const MaterialApp(home: ClaimDetailScreen(claimId: 'd1')),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Who sees your claim'), findsOneWidget);
    expect(find.text(_notice), findsOneWidget);

    FilledButton submit() => tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Submit claim'),
        matching: find.byWidgetPredicate((w) => w is FilledButton),
      ),
    );
    expect(submit().onPressed, isNull);

    await tester.ensureVisible(find.byType(CheckboxListTile));
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    expect(submit().onPressed, isNotNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('a submitted claim offers to withdraw consent', (tester) async {
    await _pumpClaim(tester, {
      'status': 'SUBMITTED',
      'status_label': 'Submitted',
      'sharing_consent_at': '2026-12-01T09:00:00Z',
      'can_withdraw_consent': true,
      'policies': [
        {'id': 'p1', 'provider': 'AXA Mansard Insurance Plc'},
      ],
    });

    expect(
      find.textContaining('to Travla sharing this claim with AXA Mansard'),
      findsOneWidget,
    );
    expect(find.text('Withdraw consent'), findsOneWidget);

    await tester.ensureVisible(find.text('Withdraw consent'));
    await tester.tap(find.text('Withdraw consent'));
    await tester.pumpAndSettle();
    expect(find.text('Stop sharing this claim?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await _unmount(tester);
  });

  testWidgets('a withdrawn claim can be shared again once agreed', (
    tester,
  ) async {
    await _pumpClaim(tester, {
      'status': 'SUBMITTED',
      'status_label': 'Submitted',
      'sharing_withdrawn_at': '2026-12-02T09:00:00Z',
      'sharing_notice': {
        'recipients': ['AXA Mansard Insurance Plc'],
        'text': _notice,
      },
    });

    expect(find.text('SHARING STOPPED'), findsOneWidget);
    expect(find.text('Withdraw consent'), findsNothing);

    FilledButton again() => tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Share again and continue'),
        matching: find.byWidgetPredicate((w) => w is FilledButton),
      ),
    );
    expect(again().onPressed, isNull);
    await tester.ensureVisible(find.byType(CheckboxListTile));
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    expect(again().onPressed, isNotNull);

    // No replying to the insurer while sharing is stopped.
    final reply = tester.widget<TextButton>(
      find.ancestor(
        of: find.text('Reply'),
        matching: find.byWidgetPredicate((w) => w is TextButton),
      ),
    );
    expect(reply.onPressed, isNull);

    await _unmount(tester);
  });
}

Future<void> _pumpClaim(WidgetTester tester, Map<String, dynamic> extra) async {
  tester.view.physicalSize = const Size(1080, 6000);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final claim = InsuranceClaim.fromJson({
    'id': 'c1',
    'claim_number': 'CLM-C1',
    'claim_type_label': 'Accident',
    'incident_date': '2026-11-20T10:00:00Z',
    ...extra,
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        claimDetailProvider('c1').overrideWith((ref) async => claim),
        claimThreadProvider('c1').overrideWith(
          (ref) async => const ClaimThread(alias: null, messages: []),
        ),
      ],
      child: const MaterialApp(home: ClaimDetailScreen(claimId: 'c1')),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(minutes: 1));
}
