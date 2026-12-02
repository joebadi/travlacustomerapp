import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travla_customer_app/core/auth/auth_controller.dart';
import 'package:travla_customer_app/features/auth/domain/app_user.dart';
import 'package:travla_customer_app/features/fleet/presentation/fleet_rollout_gate.dart';

class _FakeAuth extends AuthController {
  _FakeAuth(this.user);
  final AppUser user;
  int refreshes = 0;

  @override
  AuthSessionState build() =>
      AuthSessionState(phase: AuthPhase.authenticated, user: user);

  @override
  Future<void> refreshUser() async => refreshes++;
}

AppUser _user({required bool fleetMobile}) => AppUser.fromJson({
  'id': 'u1',
  'full_name': 'Ada Owner',
  'email': 'ada@example.com',
  'phone': '+2348000000000',
  'system_role': 'USER',
  'has_fleet': true,
  'fleet_mobile_available': fleetMobile,
});

Future<_FakeAuth> _pump(
  WidgetTester tester, {
  required bool fleetMobile,
}) async {
  final auth = _FakeAuth(_user(fleetMobile: fleetMobile));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [authControllerProvider.overrideWith(() => auth)],
      child: const MaterialApp(
        home: FleetRolloutGate(child: Text('FLEET WORKSPACE')),
      ),
    ),
  );
  await tester.pump();
  return auth;
}

void main() {
  test('fleet_mobile_available is read from the user payload', () {
    expect(_user(fleetMobile: true).fleetMobileAvailable, isTrue);
    expect(AppUser.fromJson({'id': 'u1'}).fleetMobileAvailable, isFalse);
  });

  testWidgets('Beta without early access points to the web and re-checks', (
    tester,
  ) async {
    final auth = await _pump(tester, fleetMobile: false);
    expect(find.text('FLEET WORKSPACE'), findsNothing);
    expect(find.text('Fleet is on the web for now'), findsOneWidget);
    expect(find.text('Open Fleet on the web'), findsOneWidget);
    // The owner consent inbox stays reachable.
    expect(find.text('Requests to add my vehicles'), findsOneWidget);
    expect(auth.refreshes, 1);
  });

  testWidgets('early access / live shows the Fleet workspace', (tester) async {
    final auth = await _pump(tester, fleetMobile: true);
    expect(find.text('FLEET WORKSPACE'), findsOneWidget);
    expect(find.text('Fleet is on the web for now'), findsNothing);
    expect(auth.refreshes, 0);
  });
}
