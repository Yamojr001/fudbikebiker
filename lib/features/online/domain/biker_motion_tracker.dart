import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:fud_core/fud_core.dart';
import 'package:geolocator/geolocator.dart';

/// Continuous high-accuracy background GPS + motion telemetry tracker for Bikers.
/// Uses Android Foreground Service (visible persistent notification + wake lock) and
/// iOS background location updates so tracking stays reliable with the screen locked.
class BikerMotionTracker {
  BikerMotionTracker({
    required this.recorder,
    this.onSampleRecorded,
    this.onRawPosition,
  });

  final MotionRecorder recorder;
  final ValueChanged<MotionSample>? onSampleRecorded;
  final ValueChanged<Position>? onRawPosition;

  StreamSubscription<Position>? _positionSub;
  Timer? _flushTimer;
  String? _activeTripId;
  bool _isTracking = false;

  bool get isTracking => _isTracking;

  void setActiveTripId(String? tripId) {
    _activeTripId = tripId;
  }

  LocationSettings _buildLocationSettings() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 0, // Let MotionRecorder's 15s stationary throttle keep parked presence fresh
        intervalDuration: const Duration(seconds: 5),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'FUD Bike Dispatch Active',
          notificationText:
              'Recording accurate campus GPS for student pickup and safety telemetry',
          enableWakeLock: true,
          setOngoing: true,
        ),
      );
    }

    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 3,
        activityType: ActivityType.automotiveNavigation,
        pauseLocationUpdatesAutomatically: false,
        allowBackgroundLocationUpdates: true,
        showBackgroundLocationIndicator: true,
      );
    }

    return const LocationSettings(
      accuracy: LocationAccuracy.bestForNavigation,
      distanceFilter: 3,
    );
  }

  Future<void> start() async {
    if (_isTracking) return;
    _isTracking = true;

    _positionSub = Geolocator.getPositionStream(
      locationSettings: _buildLocationSettings(),
    ).listen(
      (position) {
        // Always report raw position (even low/coarse accuracy indoors) so map dot stays live everywhere
        onRawPosition?.call(position);
        final recorded = recorder.ingestRawReading(
          latitude: position.latitude,
          longitude: position.longitude,
          accuracyMeters: position.accuracy,
          speedMps: position.speed < 0 ? 0.0 : position.speed,
          headingDeg: position.heading < 0 ? 0.0 : position.heading,
          altitudeMeters: position.altitude,
          recordedAt: position.timestamp,
          tripId: _activeTripId,
        );
        if (recorded != null) {
          onSampleRecorded?.call(recorded);
        }
      },
      onError: (_) {
        // Keep tracker resilient across temporary GPS signal drops indoors
      },
    );

    // Flush offline/queued motion batches to REST API every 10 seconds
    _flushTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      recorder.flush();
    });
  }

  Future<void> stop() async {
    _isTracking = false;
    await _positionSub?.cancel();
    _positionSub = null;
    _flushTimer?.cancel();
    _flushTimer = null;
    await recorder.flush();
  }
}
