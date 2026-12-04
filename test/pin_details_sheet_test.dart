import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travla_customer_app/app/theme/app_theme.dart';
import 'package:travla_customer_app/core/network/api_failure.dart';
import 'package:travla_customer_app/features/journeys/data/journey_repository.dart';
import 'package:travla_customer_app/features/journeys/domain/journey_models.dart';
import 'package:travla_customer_app/features/journeys/presentation/road_tag_sheet.dart';

class _Repository implements JourneyRepository {
  Future<void> Function()? onVote;
  String? deletedId;
  int votes = 0;

  @override
  Future<void> voteRoadReport(
    String id, {
    required String vote,
    bool travelled = true,
    String? evidencePath,
  }) async {
    expect(vote, 'CONFIRM');
    votes++;
    await onVote?.call();
  }

  @override
  Future<void> deleteRoadReport(String id) async {
    deletedId = id;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _open(
  WidgetTester tester,
  _Repository repository, {
  bool mine = false,
  bool longContent = false,
  VoidCallback? onVoted,
  ValueChanged<String>? onDeleted,
  double scale = 1,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [journeyRepositoryProvider.overrideWithValue(repository)],
      child: MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showRoadTagSheet(
                context,
                report: NearbyRoadReport(
                  id: 'pin-1',
                  type: 'POTHOLE',
                  typeLabel: 'Pothole',
                  category: 'CONDITION',
                  isDirectional: false,
                  latitude: 6.5,
                  longitude: 3.4,
                  isMine: mine,
                  description: longContent
                      ? List.filled(
                          12,
                          'Deep pothole in the right lane near the junction.',
                        ).join(' ')
                      : null,
                  verificationLabel: longContent
                      ? 'Confirmed by the community along this route'
                      : null,
                  media: longContent
                      ? const [
                          ReportMedia(
                            kind: 'VIDEO',
                            url: 'https://example.com/video.mp4',
                          ),
                        ]
                      : const [],
                ),
                onVoted: onVoted,
                onDeleted: onDeleted,
              ),
              child: const Text('Open pin'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open pin'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Confirm displays busy feedback, closes and notifies the journey',
    (tester) async {
      final pending = Completer<void>();
      final repository = _Repository()..onVote = () => pending.future;
      var notified = false;
      await _open(tester, repository, onVoted: () => notified = true);
      expect(
        find.text('No extra details were added to this pin.'),
        findsOneWidget,
      );
      await tester.tap(find.text("It's here"));
      await tester.pump();
      expect(find.text('Confirming pin…'), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (w) => w is IconButton && w.tooltip == 'Close',
              ),
            )
            .onPressed,
        isNull,
      );
      expect(repository.votes, 1);
      pending.complete();
      await tester.pumpAndSettle();
      expect(notified, isTrue);
      expect(find.text('About this pin'), findsNothing);
      expect(find.text('Thanks — confirmed.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Vote errors stay in the sheet and can be retried', (
    tester,
  ) async {
    final repository = _Repository()
      ..onVote = () async => throw const ApiFailure('Connection unavailable');
    await _open(tester, repository);
    await tester.tap(find.text("It's here"));
    await tester.pumpAndSettle();
    expect(find.text('Connection unavailable'), findsOneWidget);
    expect(find.text("It's here"), findsOneWidget);
    repository.onVote = () async {};
    await tester.tap(find.text("It's here"));
    await tester.pumpAndSettle();
    expect(repository.votes, 2);
    expect(find.text('About this pin'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Deleting an owned pin requires confirmation and notifies its id',
    (tester) async {
      final repository = _Repository();
      String? deleted;
      await _open(
        tester,
        repository,
        mine: true,
        onDeleted: (id) => deleted = id,
      );
      expect(find.text("It's here"), findsNothing);
      await tester.tap(find.text('Delete pin'));
      await tester.pumpAndSettle();
      expect(repository.deletedId, isNull);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(repository.deletedId, 'pin-1');
      expect(deleted, 'pin-1');
      expect(find.text('Pin deleted.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Large text and long details scroll while actions stay in view', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _open(tester, _Repository(), longContent: true, scale: 1.5);
    final actionY = tester.getCenter(find.text("It's here")).dy;
    expect(actionY, lessThan(740));
    expect(find.text('Not there').hitTestable(), findsOneWidget);
    final scroll = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    scroll.jumpTo(scroll.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('Video clip').hitTestable(), findsOneWidget);
    expect(tester.getCenter(find.text("It's here")).dy, actionY);
    await tester.tap(find.text('Not there'));
    await tester.pumpAndSettle();
    expect(find.text('Show what’s changed'), findsOneWidget);
    expect(find.text('Take a photo'), findsOneWidget);
    expect(find.text('Record a video'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
