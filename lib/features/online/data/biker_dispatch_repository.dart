import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fud_core/fud_core.dart';

class BikerDispatchRepository {
  BikerDispatchRepository({required this.apiClient});

  final FudApiClient apiClient;

  Future<void> goOnline({
    required double lat,
    required double lng,
    double accuracyMeters = 8.0,
    double headingDeg = 0.0,
  }) async {
    await apiClient.rawDio.post<void>(
      '/biker/online',
      data: {
        'lat': double.parse(lat.toStringAsFixed(7)),
        'lng': double.parse(lng.toStringAsFixed(7)),
        'accuracyMeters': accuracyMeters,
        'headingDeg': headingDeg,
      },
    );
  }

  Future<void> goOffline({String reason = 'OFFLINE', String? note}) async {
    await apiClient.rawDio.post<void>(
      '/biker/offline',
      data: {
        'reason': reason,
        'note': ?note,
      },
    );
  }

  Future<List<CampusZone>> fetchCampusZones() => apiClient.listCampusZones();

  Future<List<DemandZone>> fetchDemandHeatmap() async {
    final res = await apiClient.rawDio.get<List<dynamic>>('/biker/demand-heatmap');
    return (res.data ?? const [])
        .map((e) => DemandZone.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<WalletSummary> fetchWalletSummary() => apiClient.getWalletSummary();

  Future<IncomingTripOffer?> fetchPendingOffer() => apiClient.getPendingTripOffer();

  Future<TripModel> acceptTrip(String tripId) async {
    final res = await apiClient.rawDio.post<Map<String, dynamic>>('/trips/$tripId/accept');
    return TripModel.fromJson(res.data!);
  }

  Future<void> declineTrip(String tripId) async {
    await apiClient.rawDio.post<void>('/trips/$tripId/decline');
  }

  Future<void> uploadMotionBatch(List<MotionSample> samples) {
    return apiClient.uploadMotionBatch(samples);
  }
}

final bikerDispatchRepositoryProvider = Provider<BikerDispatchRepository>((ref) {
  return BikerDispatchRepository(apiClient: ref.watch(fudApiClientProvider));
});
