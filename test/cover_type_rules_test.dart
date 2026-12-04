import 'package:flutter_test/flutter_test.dart';
import 'package:travla_customer_app/features/insurance/domain/insurance_models.dart';

InsurancePolicy _policy(
  String id,
  String type, {
  bool expired = false,
  bool pending = false,
  String status = 'ACTIVE',
}) => InsurancePolicy.fromJson({
  'id': id,
  'coverage_type': type,
  'status': status,
  'is_expired': expired,
  'is_pending': pending,
});

void main() {
  test('live cover blocks only its own type', () {
    final blocked = blockedCoverTypes([_policy('a', 'THIRD_PARTY')]);
    expect(blocked.keys, ['THIRD_PARTY']);
    expect(blocked.containsKey('COMPREHENSIVE'), isFalse);
  });

  test('pending cover blocks its type; expired and cancelled never do', () {
    final blocked = blockedCoverTypes([
      _policy('a', 'COMPREHENSIVE', pending: true),
      _policy('b', 'THIRD_PARTY', expired: true),
      _policy('c', 'THIRD_PARTY_FIRE_THEFT', status: 'CANCELLED'),
    ]);
    expect(blocked, {'COMPREHENSIVE': 'Already being arranged'});
  });

  test('an expired policy is superseded only by live cover of its type', () {
    final expired = _policy('old', 'COMPREHENSIVE', expired: true);
    expect(
      expiredRenewalSuperseded(expired, [
        expired,
        _policy('tp', 'THIRD_PARTY'),
      ]),
      isFalse,
    );
    expect(
      expiredRenewalSuperseded(expired, [
        expired,
        _policy('new', 'COMPREHENSIVE'),
      ]),
      isTrue,
    );
  });
}
