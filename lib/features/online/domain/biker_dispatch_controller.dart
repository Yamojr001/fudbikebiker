import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fud_core/fud_core.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import '../data/biker_dispatch_repository.dart';
import 'biker_background_dispatch.dart';
import 'biker_motion_tracker.dart';

typedef CurrentPositionFetcher = Future<LatLng> Function();

enum BikerAvailabilityStatus {
  online('ONLINE', 'Online'),
  onBreak('ON_BREAK', 'On Break'),
  onPrayer('ON_PRAYER', 'On Prayer'),
  closedDay('CLOSED_DAY', 'Closed for the Day'),
  offline('OFFLINE', 'Offline');

  const BikerAvailabilityStatus(this.apiValue, this.label);
  final String apiValue;
  final String label;
}

class BikerDispatchState {
  const BikerDispatchState({
    this.isLoading = true,
    this.isOnline = false,
    this.availabilityStatus = BikerAvailabilityStatus.offline,
    this.isTogglingOnline = false,
    this.isRespondingOffer = false,
    this.isLocatingUser = false,
    this.wallet,
    this.zones = const [],
    this.demandZones = const [],
    this.userLocation,
    this.userAccuracyMeters,
    this.locationStatusMessage,
    this.bikerPosition = FudCampusMap.fudCampusCenter,
    this.recordedTrail = const [],
    this.incomingOffer,
    this.offerSecondsLeft = 0,
    this.errorMessage,
  });

  final bool isLoading;
  final bool isOnline;
  final BikerAvailabilityStatus availabilityStatus;
  final bool isTogglingOnline;
  final bool isRespondingOffer;
  final bool isLocatingUser;
  final WalletSummary? wallet;
  final List<CampusZone> zones;
  final List<DemandZone> demandZones;
  final LatLng? userLocation;
  final double? userAccuracyMeters;
  final String? locationStatusMessage;
  final LatLng bikerPosition;
  final List<LatLng> recordedTrail;
  final IncomingTripOffer? incomingOffer;
  final int offerSecondsLeft;
  final String? errorMessage;

  BikerDispatchState copyWith({
    bool? isLoading,
    bool? isOnline,
    BikerAvailabilityStatus? availabilityStatus,
    bool? isTogglingOnline,
    bool? isRespondingOffer,
    bool? isLocatingUser,
    WalletSummary? wallet,
    List<CampusZone>? zones,
    List<DemandZone>? demandZones,
    LatLng? userLocation,
    double? userAccuracyMeters,
    String? locationStatusMessage,
    LatLng? bikerPosition,
    List<LatLng>? recordedTrail,
    IncomingTripOffer? incomingOffer,
    int? offerSecondsLeft,
    String? errorMessage,
    bool clearLocationStatus = false,
    bool clearOffer = false,
    bool clearError = false,
  }) {
    return BikerDispatchState(
      isLoading: isLoading ?? this.isLoading,
      isOnline: isOnline ?? this.isOnline,
      availabilityStatus: availabilityStatus ?? this.availabilityStatus,
      isTogglingOnline: isTogglingOnline ?? this.isTogglingOnline,
      isRespondingOffer: isRespondingOffer ?? this.isRespondingOffer,
      isLocatingUser: isLocatingUser ?? this.isLocatingUser,
      wallet: wallet ?? this.wallet,
      zones: zones ?? this.zones,
      demandZones: demandZones ?? this.demandZones,
      userLocation: userLocation ?? this.userLocation,
      userAccuracyMeters: userAccuracyMeters ?? this.userAccuracyMeters,
      locationStatusMessage:
          clearLocationStatus ? null : (locationStatusMessage ?? this.locationStatusMessage),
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
    this.alertService,
    this.positionFetcher,
    this.enableLocationStream = true,
  }) : super(const BikerDispatchState()) {
    _recorder = MotionRecorder(
      uploader: repository.uploadMotionBatch,
      realtimeEmitter: socketClient.emitLocationUpdate,
    );
    _tracker = BikerMotionTracker(
      recorder: _recorder,
      onRawPosition: (pos) {
        if (!mounted) return;
        final live = LatLng(pos.latitude, pos.longitude);
        state = state.copyWith(
          userLocation: live,
          userAccuracyMeters: pos.accuracy > 0 ? pos.accuracy : state.userAccuracyMeters,
          bikerPosition: live,
          clearLocationStatus: true,
        );
        _emitPresencePing(
          live,
          accuracyMeters: pos.accuracy > 0 ? pos.accuracy : state.userAccuracyMeters,
          speedMps: pos.speed,
          headingDeg: pos.heading,
        );
      },
      onSampleRecorded: (sample) {
        final nextPos = LatLng(sample.latitude, sample.longitude);
        state = state.copyWith(
          userLocation: nextPos,
          userAccuracyMeters: sample.accuracyMeters,
          bikerPosition: nextPos,
          recordedTrail: [...state.recordedTrail, nextPos],
          clearLocationStatus: true,
        );
      },
    );
    _offerSub = socketClient.tripOfferStream.listen(receiveOffer);
    _tripEventSub = socketClient.tripEventStream.listen((payload) {
      final event = payload['event'] as String?;
      final tripId = payload['tripId']?.toString();
      if ((event == 'trip:cancelled' || event == 'trip:assigned') &&
          state.incomingOffer != null &&
          (tripId == null || tripId == state.incomingOffer!.tripId)) {
        _offerCountdownTimer?.cancel();
        unawaited(alertService?.stopRing());
        unawaited(BikerBackgroundDispatch.stopCallAlert());
        state = state.copyWith(clearOffer: true);
      }
    });
    _walletSub = socketClient.walletUpdatedStream.listen(_handleWalletSocketUpdate);
    _catalogSub = socketClient.catalogUpdatedStream.listen((_) => refreshCatalogSilently());
    _socketStatusSub = socketClient.statusStream.listen((status) {
      if (status == SocketConnectionStatus.connected) {
        final pos = state.userLocation ?? state.bikerPosition;
        if (state.isOnline) {
          // Re-register online presence in server dispatch pool after any server reload or reconnect,
          // and immediately pull any pending ride offer that arrived while disconnected/backgrounded.
          unawaited(
            repository
                .goOnline(lat: pos.latitude, lng: pos.longitude)
                .then((_) => syncPendingOffer())
                .catchError((_) {}),
          );
        }
        if (state.userLocation != null) {
          _emitPresencePing(
            state.userLocation!,
            accuracyMeters: state.userAccuracyMeters,
            force: true,
          );
        }
      }
    });
    if (enableLocationStream) {
      _walletCheckTimer = Timer.periodic(const Duration(seconds: 15), (_) {
        if (!socketClient.requestWalletCheck()) {
          refreshWalletSilently();
        }
      });
      _catalogPollTimer = Timer.periodic(
        const Duration(seconds: 60),
        (_) => refreshCatalogSilently(),
      );
      _presenceHeartbeatTimer = Timer.periodic(const Duration(seconds: 30), (_) {
        if (mounted && state.userLocation != null) {
          _emitPresencePing(
            state.userLocation!,
            accuracyMeters: state.userAccuracyMeters,
            force: true,
          );
        }
      });
      _pendingOfferPollTimer = Timer.periodic(const Duration(seconds: 4), (_) {
        if (mounted && state.isOnline && state.incomingOffer == null) {
          unawaited(syncPendingOffer());
        }
      });
    }
  }

  final BikerDispatchRepository repository;
  final FudSocketClient socketClient;
  final FudAlertService? alertService;
  final CurrentPositionFetcher? positionFetcher;
  final bool enableLocationStream;

  late final MotionRecorder _recorder;
  late final BikerMotionTracker _tracker;
  StreamSubscription<IncomingTripOffer>? _offerSub;
  StreamSubscription<Map<String, dynamic>>? _tripEventSub;
  StreamSubscription<Map<String, dynamic>>? _walletSub;
  StreamSubscription<SocketConnectionStatus>? _socketStatusSub;
  StreamSubscription<Map<String, dynamic>>? _catalogSub;
  Timer? _catalogPollTimer;
  StreamSubscription<Position>? _previewGpsSub;
  Timer? _offerCountdownTimer;
  Timer? _walletCheckTimer;
  Timer? _presenceHeartbeatTimer;
  Timer? _pendingOfferPollTimer;
  DateTime? _lastPresencePingAt;

  /// Pulls any active pending ride offer from the backend so tapping a notification
  /// or returning from background ALWAYS displays the live Accept/Decline request.
  Future<void> syncPendingOffer() async {
    if (!mounted) return;
    try {
      final offer = await repository.fetchPendingOffer();
      if (!mounted) return;
      if (offer == null) {
        return;
      }
      if (!state.isOnline) {
        state = state.copyWith(
          isOnline: true,
          availabilityStatus: BikerAvailabilityStatus.online,
        );
      }
      if (state.incomingOffer?.tripId == offer.tripId) {
        return;
      }
      receiveOffer(offer);
    } catch (_) {}
  }

  void _emitPresencePing(
    LatLng point, {
    double? accuracyMeters,
    double speedMps = 0,
    double headingDeg = 0,
    bool force = false,
  }) {
    if (!enableLocationStream) return;
    final now = DateTime.now();
    if (!force &&
        _lastPresencePingAt != null &&
        now.difference(_lastPresencePingAt!) < const Duration(seconds: 8)) {
      return;
    }

    final safeAccuracy = (accuracyMeters ?? 25.0).clamp(1.0, 5000.0).toDouble();
    final safeSpeed = speedMps.isFinite ? speedMps.clamp(0.0, 60.0).toDouble() : 0.0;
    final safeHeading = headingDeg.isFinite ? headingDeg.clamp(0.0, 360.0).toDouble() : 0.0;

    final sample = MotionSample(
      latitude: point.latitude,
      longitude: point.longitude,
      accuracyMeters: safeAccuracy,
      speedMps: safeSpeed,
      headingDeg: safeHeading,
      motionState: safeSpeed >= 0.7 ? MotionState.moving : MotionState.stationary,
      recordedAt: now.toUtc(),
    );

    _lastPresencePingAt = now;
    if (!socketClient.emitLocationUpdate(sample)) {
      unawaited(repository.uploadMotionBatch([sample]).catchError((_) {}));
    }
  }

  Future<({LatLng point, double? accuracy})?> _acquireLiveDeviceGps({
    bool openSettingsIfBlocked = false,
  }) async {
    if (positionFetcher != null) {
      final point = await positionFetcher!();
      return (point: point, accuracy: 8.0);
    }

    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      state = state.copyWith(
        locationStatusMessage: 'GPS is off — tap to enable device Location.',
      );
      if (openSettingsIfBlocked) {
        await Geolocator.openLocationSettings();
      }
      return null;
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }

    if (permission == LocationPermission.denied) {
      state = state.copyWith(
        locationStatusMessage: 'Allow GPS permission to show your live location.',
      );
      return null;
    }

    if (permission == LocationPermission.deniedForever) {
      state = state.copyWith(
        locationStatusMessage: 'Location blocked — tap to open App Settings.',
      );
      if (openSettingsIfBlocked) {
        await Geolocator.openAppSettings();
      }
      return null;
    }

    state = state.copyWith(clearLocationStatus: true);

    ({LatLng point, double? accuracy})? bestFix;

    // Tier 0: instant last-known location (0ms, accepts any accuracy indoors or outdoors)
    try {
      final lastKnown = await Geolocator.getLastKnownPosition();
      if (lastKnown != null) {
        bestFix = (
          point: LatLng(lastKnown.latitude, lastKnown.longitude),
          accuracy: lastKnown.accuracy > 0 ? lastKnown.accuracy : null,
        );
        if (mounted) {
          state = state.copyWith(
            userLocation: bestFix.point,
            userAccuracyMeters: bestFix.accuracy,
            bikerPosition: bestFix.point,
          );
          _emitPresencePing(bestFix.point, accuracyMeters: bestFix.accuracy, force: true);
        }
      }
    } catch (_) {}

    // Tier 1: coarse/low-power fix (works indoors, on cell towers/Wi-Fi, and Approximate permission)
    try {
      final lowPos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.low,
          timeLimit: Duration(seconds: 6),
        ),
      );
      bestFix = (
        point: LatLng(lowPos.latitude, lowPos.longitude),
        accuracy: lowPos.accuracy > 0 ? lowPos.accuracy : null,
      );
      if (mounted) {
        state = state.copyWith(
          userLocation: bestFix.point,
          userAccuracyMeters: bestFix.accuracy,
          bikerPosition: bestFix.point,
        );
        _emitPresencePing(bestFix.point, accuracyMeters: bestFix.accuracy);
      }
    } catch (_) {
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        try {
          final lmPos = await Geolocator.getCurrentPosition(
            locationSettings: AndroidSettings(
              accuracy: LocationAccuracy.low,
              forceLocationManager: true,
              timeLimit: const Duration(seconds: 6),
            ),
          );
          bestFix = (
            point: LatLng(lmPos.latitude, lmPos.longitude),
            accuracy: lmPos.accuracy > 0 ? lmPos.accuracy : null,
          );
        } catch (_) {}
      }
    }

    // Tier 2: background high-accuracy GPS refinement without discarding coarse fix
    unawaited(_refineToHighAccuracyGps());

    return bestFix;
  }

  Future<void> _refineToHighAccuracyGps() async {
    try {
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
      if (!mounted) return;
      final refined = LatLng(pos.latitude, pos.longitude);
      state = state.copyWith(
        userLocation: refined,
        userAccuracyMeters: pos.accuracy > 0 ? pos.accuracy : state.userAccuracyMeters,
        bikerPosition: refined,
        clearLocationStatus: true,
      );
    } catch (_) {
      // Keep the coarse/network location already shown on the map
    }
  }

  void _startPreviewLocationStream() {
    if (!enableLocationStream || positionFetcher != null || _previewGpsSub != null) return;
    final LocationSettings settings = !kIsWeb && defaultTargetPlatform == TargetPlatform.android
        ? AndroidSettings(
            accuracy: LocationAccuracy.medium,
            distanceFilter: 0,
            intervalDuration: const Duration(seconds: 4),
          )
        : const LocationSettings(
            accuracy: LocationAccuracy.medium,
            distanceFilter: 0,
          );

    _previewGpsSub = Geolocator.getPositionStream(locationSettings: settings).listen(
      (pos) {
        if (!mounted) return;
        final live = LatLng(pos.latitude, pos.longitude);
        state = state.copyWith(
          userLocation: live,
          userAccuracyMeters: pos.accuracy > 0 ? pos.accuracy : state.userAccuracyMeters,
          bikerPosition: live,
          clearLocationStatus: true,
        );
        _emitPresencePing(
          live,
          accuracyMeters: pos.accuracy > 0 ? pos.accuracy : state.userAccuracyMeters,
          speedMps: pos.speed,
          headingDeg: pos.heading,
        );
      },
      onError: (_) {},
    );
  }

  Future<void> refreshCurrentLocation({bool openSettingsIfBlocked = true}) async {
    state = state.copyWith(isLocatingUser: true);
    try {
      final fix = await _acquireLiveDeviceGps(openSettingsIfBlocked: openSettingsIfBlocked);
      if (fix != null && mounted) {
        state = state.copyWith(
          isLocatingUser: false,
          userLocation: fix.point,
          userAccuracyMeters: fix.accuracy,
          bikerPosition: fix.point,
          clearLocationStatus: true,
        );
        _startPreviewLocationStream();
      } else if (mounted) {
        state = state.copyWith(isLocatingUser: false);
      }
    } catch (_) {
      if (mounted) {
        state = state.copyWith(
          isLocatingUser: false,
          locationStatusMessage: 'Waiting for GPS signal — tap to retry.',
        );
      }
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

    refreshWalletSilently();
  }

  /// Pulls the latest zones and demand heatmap after Super Admin edits the campus map.
  Future<void> refreshCatalogSilently() async {
    try {
      final results = await Future.wait([
        repository.fetchCampusZones(),
        repository.fetchDemandHeatmap(),
      ]);
      if (!mounted) return;
      state = state.copyWith(
        zones: results[0] as List<CampusZone>,
        demandZones: results[1] as List<DemandZone>,
      );
    } catch (_) {
      // Keep the last known map quietly on a transient network error
    }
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

    // Immediately lock onto the biker's live GPS location on startup (even before going online)
    if (enableLocationStream) {
      unawaited(refreshCurrentLocation(openSettingsIfBlocked: false));
      // Default to ONLINE unless the biker explicitly paused or went offline
      await ensureAutoOnlineIfPreferred();
    }
  }

  /// Automatically keeps verified bikers ONLINE by default across app restarts and
  /// 2+ hour background kills unless the biker explicitly tapped Offline / Break / Prayer / Closed.
  Future<void> ensureAutoOnlineIfPreferred() async {
    if (!mounted || !enableLocationStream) return;
    final saved = await repository.apiClient.tokenStorage.readBikerAvailability();
    final preferredStatus = BikerAvailabilityStatus.values.firstWhere(
      (s) => s.apiValue == saved,
      orElse: () => BikerAvailabilityStatus.online,
    );

    if (preferredStatus != BikerAvailabilityStatus.online) {
      if (mounted && state.availabilityStatus != preferredStatus && !state.isOnline) {
        state = state.copyWith(availabilityStatus: preferredStatus);
      }
      return;
    }

    if (state.wallet == null || !state.wallet!.canGoOnlineByWallet) {
      await refreshWalletSilently();
    }
    if (state.wallet != null && !state.wallet!.canGoOnlineByWallet) {
      return;
    }

    try {
      final fix = await _acquireLiveDeviceGps(openSettingsIfBlocked: false);
      final pos = fix?.point ?? state.userLocation ?? state.bikerPosition;
      await repository.goOnline(
        lat: pos.latitude,
        lng: pos.longitude,
        accuracyMeters: fix?.accuracy ?? state.userAccuracyMeters ?? 12.0,
      );
      if (!state.isOnline) {
        await _tracker.start();
      }
      if (!mounted) return;
      state = state.copyWith(
        isOnline: true,
        availabilityStatus: BikerAvailabilityStatus.online,
        userLocation: fix?.point ?? state.userLocation,
        userAccuracyMeters: fix?.accuracy ?? state.userAccuracyMeters,
        bikerPosition: pos,
        clearError: true,
      );
      unawaited(
        BikerBackgroundDispatch.startOnlineWatch(
          apiBaseUrl: repository.apiClient.config.apiBaseUrl,
          tokenStorage: repository.apiClient.tokenStorage,
          soundEnabled: alertService?.soundEnabled ?? true,
        ),
      );
      await syncPendingOffer();
    } catch (_) {
      // Non-fatal: biker can still tap Go Online manually if network/verification wasn't ready
    }
  }

  Future<void> setAvailabilityPause(BikerAvailabilityStatus status, {String? note}) async {
    state = state.copyWith(isTogglingOnline: true, clearError: true);
    try {
      await _tracker.stop();
      await BikerBackgroundDispatch.stopOnlineWatch();
      await repository.goOffline(reason: status.apiValue, note: note);
      await repository.apiClient.tokenStorage.saveBikerAvailability(status.apiValue);
      state = state.copyWith(
        isOnline: false,
        availabilityStatus: status,
        isTogglingOnline: false,
        clearOffer: true,
      );
    } catch (_) {
      state = state.copyWith(
        isTogglingOnline: false,
        errorMessage: 'Failed to update status to ${status.label}.',
      );
    }
  }

  Future<void> toggleOnline() async {
    if (state.isOnline) {
      await setAvailabilityPause(BikerAvailabilityStatus.offline);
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
      final fix = await _acquireLiveDeviceGps(openSettingsIfBlocked: false);
      final pos = fix?.point ?? state.userLocation ?? FudCampusMap.fudCampusCenter;
      await repository.goOnline(
        lat: pos.latitude,
        lng: pos.longitude,
        accuracyMeters: fix?.accuracy ?? state.userAccuracyMeters ?? 8.0,
      );
      await repository.apiClient.tokenStorage.saveBikerAvailability(
        BikerAvailabilityStatus.online.apiValue,
      );
      if (enableLocationStream) {
        await _tracker.start();
        unawaited(
          BikerBackgroundDispatch.startOnlineWatch(
            apiBaseUrl: repository.apiClient.config.apiBaseUrl,
            tokenStorage: repository.apiClient.tokenStorage,
            soundEnabled: alertService?.soundEnabled ?? true,
          ),
        );
      }
      state = state.copyWith(
        isOnline: true,
        availabilityStatus: BikerAvailabilityStatus.online,
        isTogglingOnline: false,
        userLocation: fix?.point ?? state.userLocation,
        userAccuracyMeters: fix?.accuracy ?? state.userAccuracyMeters,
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
    final durationSeconds = offer.offerExpiresInSeconds < 45 ? 45 : offer.offerExpiresInSeconds;
    unawaited(BikerBackgroundDispatch.startCallVibration());
    unawaited(
      alertService?.ringAlert(
        title: 'New FUD Bike Request — ${NairaFormatter.formatKobo(offer.fareKobo)}',
        body: '${offer.pickupLabel} → ${offer.dropoffLabel} (${offer.pickupDistanceMeters}m away)',
        looping: true,
        autoStopAfter: Duration(seconds: durationSeconds),
      ),
    );
    state = state.copyWith(
      incomingOffer: offer,
      offerSecondsLeft: durationSeconds,
      clearError: true,
    );
    _offerCountdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (state.offerSecondsLeft <= 1) {
        timer.cancel();
        unawaited(alertService?.stopRing());
        unawaited(BikerBackgroundDispatch.stopCallAlert());
        state = state.copyWith(clearOffer: true);
      } else {
        state = state.copyWith(offerSecondsLeft: state.offerSecondsLeft - 1);
      }
    });
  }

  Future<TripModel?> acceptCurrentOffer() async {
    final offer = state.incomingOffer;
    if (offer == null) return null;

    _offerCountdownTimer?.cancel();
    unawaited(alertService?.stopRing());
    unawaited(BikerBackgroundDispatch.stopCallAlert());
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
    unawaited(alertService?.stopRing());
    unawaited(BikerBackgroundDispatch.stopCallAlert());
    state = state.copyWith(clearOffer: true);
    try {
      await repository.declineTrip(offer.tripId);
    } catch (_) {}
  }

  @override
  void dispose() {
    unawaited(alertService?.stopRing());
    unawaited(BikerBackgroundDispatch.stopCallAlert());
    _offerCountdownTimer?.cancel();
    _walletCheckTimer?.cancel();
    _presenceHeartbeatTimer?.cancel();
    _pendingOfferPollTimer?.cancel();
    _offerSub?.cancel();
    _tripEventSub?.cancel();
    _walletSub?.cancel();
    _socketStatusSub?.cancel();
    _catalogSub?.cancel();
    _catalogPollTimer?.cancel();
    _previewGpsSub?.cancel();
    _tracker.stop();
    super.dispose();
  }
}

final bikerDispatchProvider =
    StateNotifierProvider<BikerDispatchController, BikerDispatchState>((ref) {
  return BikerDispatchController(
    repository: ref.watch(bikerDispatchRepositoryProvider),
    socketClient: ref.watch(fudSocketClientProvider),
    alertService: ref.watch(fudAlertServiceProvider),
  );
});
