import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travla_customer_app/core/auth/secure_token_store.dart';
import 'package:travla_customer_app/core/config/app_config.dart';
import 'package:travla_customer_app/core/network/api_client.dart';
import 'package:travla_customer_app/core/network/api_failure.dart';
import 'package:travla_customer_app/features/insurance/data/insurance_repository.dart';
import 'package:travla_customer_app/features/insurance/domain/insurance_models.dart';

class _Tokens implements SecureTokenStore {
  @override
  Future<String?> read() async => 'test-session';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Transport implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  Map<String, dynamic> response = {
    'data': {'outcome': 'FOUND', 'found': true, 'policies': []},
  };
  int status = 200;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      jsonEncode(response),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test(
    'Each plate check sends a fresh authenticated request through the insurance integration',
    () async {
      final transport = _Transport();
      final client = ApiClient(_Tokens())..dio.httpClientAdapter = transport;
      final repository = InsuranceRepository(client);
      addTearDown(() => client.dio.close());
      final result = await repository.verifyPlate('abc-123 xy');
      await repository.verifyPlate('abc-123 xy');
      expect(result.found, true);
      expect(result.plate, 'ABC123XY');
      expect(transport.requests, hasLength(2));
      final request = transport.requests.first;
      expect(request.baseUrl, AppConfig.apiBaseUrl);
      expect(request.path, '/claims/plate-check');
      expect(request.method, 'POST');
      expect(request.data, {'plate': 'ABC123XY'});
      expect(request.headers['Authorization'], 'Bearer test-session');
      expect(request.headers['Cache-Control'], 'no-cache');
    },
  );

  test(
    'Saved-vehicle verifier envelope is read without assuming an absent found flag means uninsured',
    () {
      final result = PlateInsuranceVerification.fromJson({
        'verification': {'outcome': 'FOUND'},
        'policies': [
          {'coverage_type': 'COMPREHENSIVE', 'coverage_label': 'Comprehensive'},
        ],
      }, requestedPlate: 'ABC123XY');
      expect(result.found, true);
      expect(result.policies.single.coverageLabel, 'Comprehensive');
      expect(PlateInsuranceVerification.fromJson({}).inconclusive, true);
      expect(
        PlateInsuranceVerification.fromJson({
          'verification': {'outcome': 'PENDING'},
        }).isPending,
        true,
      );
    },
  );

  test(
    'Verifier failures surface the server error instead of reporting no insurance',
    () async {
      final transport = _Transport()
        ..status = 503
        ..response = {
          'message': 'Insurance verification is temporarily unavailable',
        };
      final client = ApiClient(_Tokens())..dio.httpClientAdapter = transport;
      addTearDown(() => client.dio.close());
      await expectLater(
        InsuranceRepository(client).verifyPlate('ABC123XY'),
        throwsA(isA<ApiFailure>()),
      );
      expect(transport.requests, hasLength(1));
    },
  );
}
