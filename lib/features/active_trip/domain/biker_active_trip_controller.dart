import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fud_core/fud_core.dart';
import '../../online/domain/biker_dispatch_controller.dart';
import '../data/biker_trip_repository.dart';

class BikerActiveTripState {
  const BikerActiveTripState({
    this.isLoading = false,
    this.isSubmitting = false,
    this.activeTrip,
    this.passengerReminderMessage,
    this.errorMessage,
  });

  final bool isLoading;
  final bool isSubmitting;
  final TripModel? activeTrip;
  final String? passengerReminderMessage;
  final String? errorMessage;

  BikerActiveTripState copyWith({
    bool? isLoading,
    bool? isSubmitting,
    TripModel? activeTrip,
    String? passengerReminderMessage,
    String? errorMessage,
    bool clearTrip = false,
    bool clearReminder = false,
    bool clearError = false,
  }) {
    return BikerActiveTripState(
      isLoading: isLoading ?? this.isLoading,
      isSubmitting: isSubmitting ?? this.isSubmitting,
      activeTrip: clearTrip ? null : (activeTrip ?? this.activeTrip),
      passengerReminderMessage: clearReminder
          ? null
          : (passengerReminderMessage ?? this.passengerReminderMessage),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class BikerActiveTripController extends StateNotifier<BikerActiveTripState> {
  BikerActiveTripController({
    required this.repository,
    required this.socketClient,
    this.alertService,
    this.onTripBoundForTelemetry,
  }) : super(const BikerActiveTripState()) {
    _tripSub = socketClient.tripEventStream.listen((payload) {
      final event = payload['event'] as String?;
      if (event == 'trip:cancelled' || event == 'trip:completed') {
        onTripBoundForTelemetry?.call(null);
        state = state.copyWith(clearTrip: true, clearReminder: true, clearError: true);
      } else {
        hydrate();
      }
    });
    _reminderSub = socketClient.bikerReminderStream.listen((payload) {
      final msg = payload['message']?.toString().trim();
      final display = (msg != null && msg.isNotEmpty)
          ? msg
          : 'Your passenger is waiting at pickup and sent a reminder.';
      state = state.copyWith(passengerReminderMessage: display);
      unawaited(
        alertService?.ringAlert(
          title: 'Passenger Reminder',
          body: display,
        ),
      );
    });
  }

  final BikerTripRepository repository;
  final FudSocketClient socketClient;
  final FudAlertService? alertService;
  final void Function(String? tripId)? onTripBoundForTelemetry;
  StreamSubscription<Map<String, dynamic>>? _tripSub;
  StreamSubscription<Map<String, dynamic>>? _reminderSub;

  void dismissPassengerReminder() {
    state = state.copyWith(clearReminder: true);
  }

  Future<void> hydrate() async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final trip = await repository.fetchActiveTrip();
      onTripBoundForTelemetry?.call(trip?.id);
      state = state.copyWith(
        isLoading: false,
        activeTrip: trip,
        clearTrip: trip == null,
      );
    } catch (_) {
      state = state.copyWith(isLoading: false, errorMessage: 'Could not sync active trip.');
    }
  }

  void setActiveTrip(TripModel trip) {
    onTripBoundForTelemetry?.call(trip.id);
    state = BikerActiveTripState(activeTrip: trip);
  }

  Future<void> markArrived() async {
    final trip = state.activeTrip;
    if (trip == null) return;
    state = state.copyWith(isSubmitting: true, clearError: true);
    try {
      final updated = await repository.markArrived(trip.id);
      state = state.copyWith(isSubmitting: false, activeTrip: updated);
    } catch (_) {
      state = state.copyWith(isSubmitting: false, errorMessage: 'Could not mark arrived.');
    }
  }

  Future<void> verifyPinAndStart(String pinCode) async {
    final trip = state.activeTrip;
    if (trip == null) return;
    if (!RegExp(r'^\d{4}$').hasMatch(pinCode)) {
      state = state.copyWith(errorMessage: 'Enter all 4 digits of the student Trip PIN.');
      return;
    }

    state = state.copyWith(isSubmitting: true, clearError: true);
    try {
      final started = await repository.verifyPinAndStart(trip.id, pinCode);
      state = state.copyWith(isSubmitting: false, activeTrip: started);
    } catch (_) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: 'Incorrect 4-digit PIN. Ask the student to read their Trip PIN again.',
      );
    }
  }

  Future<bool> completeTrip() async {
    final trip = state.activeTrip;
    if (trip == null) return false;
    state = state.copyWith(isSubmitting: true, clearError: true);
    try {
      await repository.completeTrip(trip.id);
      onTripBoundForTelemetry?.call(null);
      state = state.copyWith(isSubmitting: false, clearTrip: true);
      return true;
    } catch (_) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: 'Failed to complete trip. Retry once signal stabilizes.',
      );
      return false;
    }
  }

  @override
  void dispose() {
    _tripSub?.cancel();
    _reminderSub?.cancel();
    super.dispose();
  }
}

final bikerActiveTripProvider =
    StateNotifierProvider<BikerActiveTripController, BikerActiveTripState>((ref) {
  return BikerActiveTripController(
    repository: ref.watch(bikerTripRepositoryProvider),
    socketClient: ref.watch(fudSocketClientProvider),
    alertService: ref.watch(fudAlertServiceProvider),
    onTripBoundForTelemetry: (tripId) {
      ref.read(bikerDispatchProvider.notifier).bindActiveTripForTelemetry(tripId);
    },
  );
});
