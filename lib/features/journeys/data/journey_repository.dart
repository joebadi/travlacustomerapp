import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:travla_customer_app/core/auth/auth_controller.dart';
import 'package:travla_customer_app/core/network/api_client.dart';
import 'package:travla_customer_app/core/network/api_failure.dart';
import 'package:travla_customer_app/features/journeys/domain/journey_models.dart';

class JourneyRepository {
  const JourneyRepository(this._apiClient);

  final ApiClient _apiClient;

  Future<List<Journey>> list() async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/journeys',
      );
      final data = response.data?['data'];
      if (data is! List) return const [];
      return data
          .whereType<Map<String, dynamic>>()
          .map(Journey.fromJson)
          .toList(growable: false);
    } on DioException catch (exception) {
      throw ApiFailure.fromDio(exception);
    }
  }

  Future<Journey> show(String journeyId) async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/journeys/$journeyId',
      );
      return Journey.fromJson(_dataMap(response.data));
    } on DioException catch (exception) {
      throw ApiFailure.fromDio(exception);
    }
  }

  /// Starts a journey and returns its id.
  Future<String> create({
    required String title,
    String? transportMode,
    String? vehicleId,
  }) async {
    try {
      final response = await _apiClient.dio.post<Map<String, dynamic>>(
        '/journeys',
        data: {
          'title': title.trim(),
          'transport_mode': ?transportMode,
          if (vehicleId != null && vehicleId.isNotEmpty)
            'vehicle_id': vehicleId,
          'recorded_at': DateTime.now().toUtc().toIso8601String(),
        },
      );
      return _dataMap(response.data)['id']?.toString() ?? '';
    } on DioException catch (exception) {
      throw ApiFailure.fromDio(exception);
    }
  }

  Future<void> addPoints(
    String journeyId,
    List<Map<String, dynamic>> points,
  ) async {
    if (points.isEmpty) return;
    try {
      await _apiClient.dio.post<Map<String, dynamic>>(
        '/journeys/$journeyId/points',
        data: {'points': points},
      );
    } on DioException catch (exception) {
      throw ApiFailure.fromDio(exception);
    }
  }

  /// Ask the server to snap this journey to the road network (OSRM
  /// map-matching). Best-effort: returns the refreshed journey either way.
  Future<Journey> match(String journeyId) async {
    try {
      final response = await _apiClient.dio.post<Map<String, dynamic>>(
        '/journeys/$journeyId/match',
      );
      return Journey.fromJson(_dataMap(response.data));
    } on DioException catch (exception) {
      throw ApiFailure.fromDio(exception);
    }
  }

  /// Route health: age of the trail + active road reports along it.
  Future<JourneyHealth> health(String journeyId) async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/journeys/$journeyId/health',
      );
      return JourneyHealth.fromJson(_dataMap(response.data));
    } on DioException catch (exception) {
      throw ApiFailure.fromDio(exception);
    }
  }

  /// Create/refresh a share link (optionally expiring after [expiresInDays]).
  /// Sets visibility to LINK if the journey was private.
  Future<Journey> share(String journeyId, {int? expiresInDays}) async {
    try {
      final response = await _apiClient.dio.post<Map<String, dynamic>>(
        '/journeys/$journeyId/share',
        data: {'expires_in_days': ?expiresInDays},
      );
      return Journey.fromJson(_dataMap(response.data));
    } on DioException catch (exception) {
      throw ApiFailure.fromDio(exception);
    }
  }

  /// Set visibility: PRIVATE | LINK | ORGANISATION | PUBLIC.
  Future<Journey> setVisibility(String journeyId, String visibility) async {
    try {
      final response = await _apiClient.dio.patch<Map<String, dynamic>>(
        '/journeys/$journeyId/visibility',
        data: {'visibility': visibility},
      );
      return Journey.fromJson(_dataMap(response.data));
    } on DioException catch (exception) {
      throw ApiFailure.fromDio(exception);
    }
  }

  /// Clone a shared journey into the signed-in user's list; returns the copy.
  Future<Journey> importJourney(String journeyId) async {
    try {
      final response = await _apiClient.dio.post<Map<String, dynamic>>(
        '/journeys/$journeyId/import',
      );
      return Journey.fromJson(_dataMap(response.data));
    } on DioException catch (exception) {
      throw ApiFailure.fromDio(exception);
    }
  }

  Future<void> delete(String journeyId) async {
    try {
      await _apiClient.dio.delete<Map<String, dynamic>>('/journeys/$journeyId');
    } on DioException catch (exception) {
      throw ApiFailure.fromDio(exception);
    }
  }

  Future<List<RoadReportType>> roadReportCatalogue() async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/road-reports/catalogue',
      );
      final data = response.data?['data'];
      if (data is! List) return const [];
      return data
          .whereType<Map<String, dynamic>>()
          .map(RoadReportType.fromJson)
          .toList(growable: false);
    } on DioException catch (exception) {
      throw ApiFailure.fromDio(exception);
    }
  }

  Future<List<NearbyRoadReport>> nearbyReports({
    required double lat,
    required double lng,
    double radius = 3,
  }) async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/road-reports/nearby',
        queryParameters: {'lat': lat, 'lng': lng, 'radius': radius},
      );
      final data = response.data?['data'];
      if (data is! List) return const [];
      return data
          .whereType<Map<String, dynamic>>()
          .map(NearbyRoadReport.fromJson)
          .toList(growable: false);
    } on DioException catch (exception) {
      throw ApiFailure.fromDio(exception);
    }
  }

  /// Drop a road-report tag with optional photo/audio/video attachments.
  /// Sent as multipart so the media rides along.
  /// Drops a road report; [journeyId] links it to the journey being recorded
  /// so it shows on that journey's map. Returns the created pin.
  Future<NearbyRoadReport?> createRoadReport({
    required String type,
    String? journeyId,
    required double latitude,
    required double longitude,
    double? heading,
    String? description,
    double? gpsAccuracy,
    bool physicallyTravelled = true,
    String? photoPath,
    String? audioPath,
    String? videoPath,
  }) async {
    try {
      final form = FormData.fromMap({
        'type': type,
        'latitude': latitude,
        'longitude': longitude,
        'heading': ?heading,
        if (description != null && description.isNotEmpty)
          'description': description,
        'gps_accuracy': ?gpsAccuracy,
        'physically_travelled': physicallyTravelled ? 1 : 0,
        if (journeyId != null && journeyId.isNotEmpty) 'journey_id': journeyId,
        if (photoPath != null) 'photo': await MultipartFile.fromFile(photoPath),
        if (audioPath != null) 'audio': await MultipartFile.fromFile(audioPath),
        if (videoPath != null) 'video': await MultipartFile.fromFile(videoPath),
      });
      final response = await _apiClient.dio.post<Map<String, dynamic>>(
        '/road-reports',
        data: form,
      );
      final data = response.data?['data'];
      return data is Map<String, dynamic>
          ? NearbyRoadReport.fromJson(data)
          : null;
    } on DioException catch (exception) {
      throw ApiFailure.fromDio(exception);
    }
  }

  /// Delete a pin the signed-in user dropped. It leaves the map and the
  /// journey it was dropped on.
  Future<void> deleteRoadReport(String reportId) async {
    try {
      await _apiClient.dio.delete<Map<String, dynamic>>(
        '/road-reports/$reportId',
      );
    } on DioException catch (exception) {
      throw ApiFailure.fromDio(exception);
    }
  }

  /// The signed-in user's own road reports (their contributions).
  Future<List<MyRoadReport>> myRoadReports() async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/road-reports/mine',
      );
      final data = response.data?['data'];
      if (data is! List) return const [];
      return data
          .whereType<Map<String, dynamic>>()
          .map(MyRoadReport.fromJson)
          .toList(growable: false);
    } on DioException catch (exception) {
      throw ApiFailure.fromDio(exception);
    }
  }

  /// Confirm or dispute a road report. A DISPUTE ("it's been repaired / not
  /// there") requires photo or video evidence.
  Future<void> voteRoadReport(
    String reportId, {
    required String vote, // CONFIRM | DISPUTE
    bool travelled = true,
    String? evidencePath,
  }) async {
    try {
      final form = FormData.fromMap({
        'vote': vote,
        'travelled': travelled ? 1 : 0,
        if (evidencePath != null)
          'evidence': await MultipartFile.fromFile(evidencePath),
      });
      await _apiClient.dio.post<Map<String, dynamic>>(
        '/road-reports/$reportId/vote',
        data: form,
      );
    } on DioException catch (exception) {
      throw ApiFailure.fromDio(exception);
    }
  }

  Map<String, dynamic> _dataMap(Map<String, dynamic>? envelope) {
    final data = envelope?['data'];
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return data.map((k, v) => MapEntry('$k', v));
    throw const ApiFailure('Travla returned an unexpected journeys response.');
  }
}

final journeyRepositoryProvider = Provider<JourneyRepository>((ref) {
  return JourneyRepository(ref.watch(apiClientProvider));
});

final journeysProvider = FutureProvider.autoDispose<List<Journey>>((ref) {
  return ref.watch(journeyRepositoryProvider).list();
});

final journeyProvider = FutureProvider.autoDispose.family<Journey, String>((
  ref,
  id,
) {
  return ref.watch(journeyRepositoryProvider).show(id);
});

final roadReportCatalogueProvider =
    // Reference data: kept for the session so the pin sheet opens instantly.
    FutureProvider<List<RoadReportType>>((ref) {
      return ref.watch(journeyRepositoryProvider).roadReportCatalogue();
    });

final journeyHealthProvider = FutureProvider.autoDispose
    .family<JourneyHealth, String>((ref, id) {
      return ref.watch(journeyRepositoryProvider).health(id);
    });

final myRoadReportsProvider = FutureProvider.autoDispose<List<MyRoadReport>>((
  ref,
) {
  return ref.watch(journeyRepositoryProvider).myRoadReports();
});
