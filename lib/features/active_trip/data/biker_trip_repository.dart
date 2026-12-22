import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fud_core/fud_core.dart';

class BikerTripRepository {
  BikerTripRepository({required this.apiClient});

  final FudApiClient apiClient;

  Future<TripModel?> fetchActiveTrip() => apiClient.getActiveTrip();

  Future<TripModel> markArrived(String tripId) async {
    final res = await apiClient.rawDio.post<Map<String, dynamic>>('/trips/$tripId/arrived');
    return TripModel.fromJson(res.data!);
  }

  Future<TripModel> verifyPinAndStart(String tripId, String pinCode) async {
    final res = await apiClient.rawDio.post<Map<String, dynamic>>(
      '/trips/$tripId/verify-pin',
      data: {'pinCode': pinCode},
    );
    return TripModel.fromJson(res.data!);
  }

  Future<TripModel> completeTrip(String tripId) async {
    final res = await apiClient.rawDio.post<Map<String, dynamic>>('/trips/$tripId/complete');
    return TripModel.fromJson(res.data!);
  }

  Future<void> cancelTrip(String tripId, {String? reason}) async {
    await apiClient.rawDio.post<void>(
      '/trips/$tripId/cancel',
      data: {'reason': ?reason},
    );
  }
}

final bikerTripRepositoryProvider = Provider<BikerTripRepository>((ref) {
  return BikerTripRepository(apiClient: ref.watch(fudApiClientProvider));
});
