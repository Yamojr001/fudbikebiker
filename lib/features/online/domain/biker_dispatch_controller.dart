import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fud_core/fud_core.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import '../data/biker_dispatch_repository.dart';
import 'biker_motion_tracker.dart';

typedef CurrentPositionFetcher = Future<LatLng> Function();

class BikerDispatchState {
  const BikerDispatchState({
    this.isLoading = true,
    this.isOnline = false,
    this.isTogglingOnline = false,
    this.isRespondingOffer = false,
    this.wallet,
    this.zones = const [],
    this.demandZones = const [],
    this.bikerPosition = FudCampusMap.fudCampusCenter,
    this.recordedTrail = const [],
    this.incomingOffer,
    this.offerSecondsLeft = 0,
    this.errorMessage,
  });

  final bool isLoading;
  final bool isOnline;
  final bool isTogglingOnline;
  final bool isRespondingOffer;
  final WalletSummary? wallet;
  final List<CampusZone> zones;
  final List<DemandZone> demandZones;
  final LatLng bikerPosition;
  final List<LatLng> recordedTrail;
  final IncomingTripOffer? incomingOffer;
  final int offerSecondsLeft;
  final String? errorMessage;

  BikerDispatchState copyWith({
    bool? isLoading,
    bool? isOnline,
    bool? isTogglingOnline,
    bool? isRespondingOffer,
    WalletSummary? wallet,
    List<CampusZone>? zones,
    List<DemandZone>? demandZones,
    LatLng? bikerPosition,
    List<LatLng>? recordedTrail,
    IncomingTripOffer? incomingOffer,
    int? offerSecondsLeft,
    String? errorMessage,
    bool clearOffer = false,
    bool clearError = false,
  }) {
    return BikerDispatchState(
      isLoading: isLoading ?? this.isLoading,
      isOnline: isOnline ?? this.isOnline,
      isTogglingOnline: isTogglingOnline ?? this.isTogglingOnline,
      isRespondingOffer: isRespondingOffer ?? this.isRespondingOffer,
      wallet: wallet ?? this.wallet,
      zones: zones ?? this.zones,
      demandZones: demandZones ?? this.demandZones,
      bikerPosition: bikerPosition ?? this.bikerPosition,
      recordedTrail: recordedTrail ?? this.recordedTrail,
      incomingOffer: clearOffer ? null : (incomingOffer ?? this.incomingOffer),
      offerSecondsLeft: clearOffer ? 0 : (offerSecondsLeft ?? this.offerSecondsLeft),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class BikerDispatchController extends StateNotifier<BikerDispatchState> {
  BikerDispatchController({
    required this.repository,
    required this.socketClient,
    CurrentPositionFetcher? positionFetcher,
    this.enableLocationStream = true,
  })  : _positionFetcher = positionFetcher ?? _defaultPositionFetcher,
        super(const BikerDispatchState()) {
    _recorder = MotionRecorder(
      uploader: repository.uploadMotionBatch,
      realtimeEmitter: socketClient.emitLocationUpdate,
    );
    _tracker = BikerMotionTracker(
      recorder: _recorder,
      onSampleRecorded: (sample) {
        final nextPos = LatLng(sample.latitude, sample.longitude);
        state = state.copyWith(
          bikerPosition: nextPos,
          recordedTrail: [...state.recordedTrail, nextPos],
        );
      },
    );
    _offerSub = socketClient.tripOfferStream.listen(receiveOffer);
    _walletSub = socketClient.walletUpdatedStream.listen(_handleWalletSocketUpdate);
    if (enableLocationStream) {
      _walletCheckTimer = Timer.periodic(const Duration(seconds: 15), (_) {
        if (!socketClient.requestWalletCheck()) {
          refreshWalletSilently();
        }
      });
    }
  }

  final BikerDispatchRepository repository;
  final FudSocketClient socketClient;
  final CurrentPositionFetcher _positionFetcher;
  final bool enableLocationStream;

  late final MotionRecorder _recorder;
  late final BikerMotionTracker _tracker;
  StreamSubscription<IncomingTripOffer>? _offerSub;
  StreamSubscription<Map<String, dynamic>>? _walletSub;
  Timer? _offerCountdownTimer;
  Timer? _walletCheckTimer;

  static Future<LatLng> _defaultPositionFetcher() async {
    try {
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.bestForNavigation,
          timeLimit: Duration(seconds: 6),
        ),
      );
      return LatLng(pos.latitude, pos.longitude);
    } catch (_) {
      return FudCampusMap.fudCampusCenter;
    }
  }

  void bindActiveTripForTelemetry(String? tripId) {
    _tracker.setActiveTripId(tripId);
  }

  void _handleWalletSocketUpdate(Map<String, dynamic> payload) {
    final balanceKobo = (payload['balanceKobo'] as num?)?.toInt();
    final canGoOnline = payload['canGoOnlineByWallet'] as bool?;
    final minOnlineKobo = (payload['minOnlineBalanceKobo'] as num?)?.toInt() ?? 1000;
    final current = state.wallet;

    if (balanceKobo != null) {
      final updated = WalletSummary(
        accountId: current?.accountId ?? 'biker_wallet',
        accountType: current?.accountType ?? 'BIKER_WALLET',
        balanceKobo: balanceKobo,
        minOnlineBalanceKobo: minOnlineKobo,
        canGoOnlineByWallet: canGoOnline ?? (balanceKobo >= minOnlineKobo),
        appFeePerRideKobo: current?.appFeePerRideKobo ?? 1000,
        todayWalletEarningsKobo: current?.todayWalletEarningsKobo ?? 0,
        weekWalletEarningsKobo: current?.weekWalletEarningsKobo ?? 0,
        todayCashFeeDeductionsCount: current?.todayCashFeeDeductionsCount ?? 0,
        transactions: current?.transactions ?? const [],
      );
      state = state.copyWith(
        wallet: updated,
        clearError: updated.canGoOnlineByWallet,
      );
    }

    // Fetch full ledger summary silently so earnings & transaction history stay in sync too
    refreshWalletSilently();
  }

  Future<void> refreshWalletSilently() async {
    try {
      final fresh = await repository.fetchWalletSummary();
      state = state.copyWith(
        wallet: fresh,
        clearError: fresh.canGoOnlineByWallet && (state.errorMessage?.contains('Fee Wallet') ?? false),
      );
    } catch (_) {
      // Keep last known wallet state quietly on transient network hiccup
    }
  }

  Future<void> loadDashboard() async {
    state = state.copyWith(isLoading: true, clearError: true);
    WalletSummary? wallet;
    List<DemandZone>? demandZones;
    List<CampusZone>? zones;

    await Future.wait([
      () async {
        try {
          wallet = await repository.fetchWalletSummary();
        } catch (_) {}
      }(),
      () async {
        try {
          demandZones = await repository.fetchDemandHeatmap();
        } catch (_) {}
      }(),
      () async {
        try {
          zones = await repository.fetchCampusZones();
        } catch (_) {}
      }(),
    ]);

    if (wallet == null && demandZones == null) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Could not sync dispatch dashboard. Pull or tap Retry.',
      );
      return;
    }

    state = state.copyWith(
      isLoading: false,
      wallet: wallet ?? state.wallet,
      zones: zones ?? state.zones,
      demandZones: demandZones ?? state.demandZones,
      clearError: wallet?.canGoOnlineByWallet ?? false,
    );
  }

  Future<void> toggleOnline() async {
    if (state.isOnline) {
      state = state.copyWith(isTogglingOnline: true, clearError: true);
      try {
        await _tracker.stop();
        await repository.goOffline();
        state = state.copyWith(isOnline: false, isTogglingOnline: false, clearOffer: true);
      } catch (_) {
        state = state.copyWith(
          isTogglingOnline: false,
          errorMessage: 'Failed to switch offline.',
        );
      }
      return;
    }

    // Refresh wallet before blocking so a freshly deposited Fee Wallet unlocks immediately
    if (state.wallet == null || !state.wallet!.canGoOnlineByWallet) {
      await refreshWalletSilently();
    }

    // Client-side pre-check matching backend ₦10 (1,000 kobo) minimum Fee Wallet rule
    final wallet = state.wallet;
    if (wallet != null && !wallet.canGoOnlineByWallet) {
      state = state.copyWith(
        errorMessage:
            'Fee Wallet must be at least ₦10 to go online. Top up in the Earnings tab.',
      );
      return;
    }

    state = state.copyWith(isTogglingOnline: true, clearError: true);
    try {
      final pos = await _positionFetcher();
      await repository.goOnline(lat: pos.latitude, lng: pos.longitude);
      if (enableLocationStream) {
        await _tracker.start();
      }
      state = state.copyWith(
        isOnline: true,
        isTogglingOnline: false,
        bikerPosition: pos,
      );
    } catch (_) {
      state = state.copyWith(
        isTogglingOnline: false,
        errorMessage:
            'Unable to go online. Confirm Security verification and ₦10+ Fee Wallet balance.',
      );
    }
  }

  void receiveOffer(IncomingTripOffer offer) {
    _offerCountdownTimer?.cancel();
    state = state.copyWith(
      incomingOffer: offer,
      offerSecondsLeft: offer.offerExpiresInSeconds,
      clearError: true,
    );
    _offerCountdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (state.offerSecondsLeft <= 1) {
        timer.cancel();
        // Notify backend immediately so the offer cascades to the next available biker
        declineCurrentOffer();
      } else {
        state = state.copyWith(offerSecondsLeft: state.offerSecondsLeft - 1);
      }
    });
  }

  Future<TripModel?> acceptCurrentOffer() async {
    final offer = state.incomingOffer;
    if (offer == null) return null;

    _offerCountdownTimer?.cancel();
    state = state.copyWith(isRespondingOffer: true, clearError: true);
    try {
      final trip = await repository.acceptTrip(offer.tripId);
      _tracker.setActiveTripId(trip.id);
      state = state.copyWith(isRespondingOffer: false, clearOffer: true);
      return trip;
    } catch (_) {
      state = state.copyWith(
        isRespondingOffer: false,
        clearOffer: true,
        errorMessage: 'Ride was already claimed by another biker or cancelled.',
      );
      return null;
    }
  }

  Future<void> declineCurrentOffer() async {
    final offer = state.incomingOffer;
    if (offer == null) return;
    _offerCountdownTimer?.cancel();
    state = state.copyWith(clearOffer: true);
    try {
      await repository.declineTrip(offer.tripId);
    } catch (_) {}
  }

  @override
  void dispose() {
    _offerCountdownTimer?.cancel();
    _walletCheckTimer?.cancel();
    _offerSub?.cancel();
    _walletSub?.cancel();
    _tracker.stop();
    super.dispose();
  }
}

final bikerDispatchProvider =
    StateNotifierProvider<BikerDispatchController, BikerDispatchState>((ref) {
  return BikerDispatchController(
    repository: ref.watch(bikerDispatchRepositoryProvider),
    socketClient: ref.watch(fudSocketClientProvider),
  );
});
