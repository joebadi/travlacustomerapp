import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:travla_customer_app/core/auth/auth_controller.dart';
import 'package:travla_customer_app/core/network/api_client.dart';
import 'package:travla_customer_app/core/network/api_failure.dart';
import 'package:travla_customer_app/features/driving/domain/driving_models.dart';

/// Client for the driver's own Fleet view (`/driving`). Every action returns
/// the refreshed overview so the screen can update in one step.
class DrivingRepository {
  const DrivingRepository(this._apiClient);

  final ApiClient _apiClient;

  Future<DrivingOverview> overview() =>
      _call(() => _apiClient.dio.get<Map<String, dynamic>>('/driving'));

  Future<DrivingOverview> accept(String driverId) => _call(
    () => _apiClient.dio.post<Map<String, dynamic>>(
      '/driving/invites/$driverId/accept',
    ),
  );

  Future<DrivingOverview> decline(String driverId) => _call(
    () => _apiClient.dio.post<Map<String, dynamic>>(
      '/driving/invites/$driverId/decline',
    ),
  );

  Future<DrivingOverview> leave(String driverId) => _call(
    () => _apiClient.dio.post<Map<String, dynamic>>('/driving/$driverId/leave'),
  );

  Future<DrivingOverview> _call(
    Future<Response<Map<String, dynamic>>> Function() request,
  ) async {
    try {
      final response = await request();
      final data = response.data?['data'];
      if (data is Map) {
        return DrivingOverview.fromJson(data.map((k, v) => MapEntry('$k', v)));
      }
      throw const ApiFailure('Travla returned an unexpected driving response.');
    } on DioException catch (exception) {
      throw ApiFailure.fromDio(exception);
    }
  }
}

final drivingRepositoryProvider = Provider<DrivingRepository>((ref) {
  return DrivingRepository(ref.watch(apiClientProvider));
});

/// The signed-in user's invitations and driving assignments.
final drivingOverviewProvider = FutureProvider.autoDispose<DrivingOverview>((
  ref,
) {
  return ref.watch(drivingRepositoryProvider).overview();
});
