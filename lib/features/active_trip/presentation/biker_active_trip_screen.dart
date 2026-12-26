import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fud_core/fud_core.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../online/domain/biker_dispatch_controller.dart';
import '../domain/biker_active_trip_controller.dart';

/// Matches Stitch screen: `Biker — Active Trip & PIN Entry`.
class BikerActiveTripScreen extends ConsumerStatefulWidget {
  const BikerActiveTripScreen({
    super.key,
    required this.onTripCompleted,
    this.onPromptRatePassenger,
    this.useNetworkMapTiles = true,
  });

  final VoidCallback onTripCompleted;
  final ValueChanged<TripModel>? onPromptRatePassenger;
  final bool useNetworkMapTiles;

  @override
  ConsumerState<BikerActiveTripScreen> createState() => _BikerActiveTripScreenState();
}

class _BikerActiveTripScreenState extends ConsumerState<BikerActiveTripScreen> {
  final _pinControllers = List.generate(4, (_) => TextEditingController());
  final _pinNodes = List.generate(4, (_) => FocusNode());

  @override
  void dispose() {
    for (final c in _pinControllers) {
      c.dispose();
    }
    for (final n in _pinNodes) {
      n.dispose();
    }
    super.dispose();
  }

  String get _enteredPin => _pinControllers.map((c) => c.text.trim()).join();

  Future<void> _callStudent(String phone) async {
    final uri = Uri(scheme: 'tel', path: phone);
    if (await canLaunchUrl(uri)) await launchUrl(uri);
  }

  Future<void> _openReportPassengerSheet(TripModel trip, LatLng pos) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: FudColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(FudTheme.radiusMd)),
      ),
      builder: (_) => FudReportUserSheet(
        title: 'Report Passenger',
        subtitle:
            'Report ${trip.student?.fullName ?? 'this passenger'} to FUD Campus Security for review.',
        reasons: const [
          'Refused to pay agreed fare',
          'Unsafe or disruptive behavior',
          'Passenger no-show / wrong pickup',
          'Harassment or verbal abuse',
          'Other safety concern',
        ],
        onSubmit: (description) async {
          await ref.read(fudApiClientProvider).reportTripIncident(
                tripId: trip.id,
                description: description,
                lat: pos.latitude,
                lng: pos.longitude,
              );
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Passenger report submitted to FUD Campus Security.'),
              ),
            );
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tripState = ref.watch(bikerActiveTripProvider);
    final dispatchState = ref.watch(bikerDispatchProvider);
    final controller = ref.read(bikerActiveTripProvider.notifier);
    final trip = tripState.activeTrip;

    if (trip == null) return const SizedBox.shrink();

    final isInProgress = trip.status == TripStatus.inProgress;
    final bannerTitle = switch (trip.status) {
      TripStatus.assigned => 'Head to ${trip.pickupLabel}',
      TripStatus.arrived => 'Arrived at ${trip.pickupLabel}',
      TripStatus.inProgress => 'En route to ${trip.dropoffLabel}',
      _ => trip.pickupLabel,
    };

    return Scaffold(
      backgroundColor: FudColors.background,
      body: SafeArea(
        child: Column(
          children: [
            // Navigation Map + Floating Dark-Green Header Banner
            Expanded(
              flex: 5,
              child: Stack(
                children: [
                  FudCampusMap(
                    useNetworkTiles: widget.useNetworkMapTiles,
                    showUserAsBike: true,
                    userLocation: dispatchState.bikerPosition,
                    initialCenter: LatLng(trip.pickupLat, trip.pickupLng),
                    pickupPoint: LatLng(trip.pickupLat, trip.pickupLng),
                    dropoffPoint: LatLng(trip.dropoffLat, trip.dropoffLng),
                    motionTrail: dispatchState.recordedTrail,
                    routePhase: isInProgress
                        ? CampusRoutePhase.inProgressTrip
                        : CampusRoutePhase.approachingPickup,
                  ),
                  Positioned(
                    top: 12,
                    left: 12,
                    right: 12,
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: FudColors.primaryDark,
                        borderRadius: BorderRadius.circular(FudTheme.radiusMd),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.turn_right, color: FudColors.accent, size: 24),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  bannerTitle,
                                  style: FudTypography.labelLg(color: FudColors.onPrimaryDark),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  'Drop-off: ${trip.dropoffLabel}',
                                  style: FudTypography.bodySm(color: FudColors.primaryContainer),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          NairaText(
                            kobo: trip.fareKobo,
                            style: FudTypography.metricMd(color: FudColors.accent),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Bottom Sheet: Student Info + 4-Digit PIN Entry OR Complete Trip
            Expanded(
              flex: 6,
              child: Container(
                width: double.infinity,
                decoration: const BoxDecoration(
                  color: FudColors.surface,
                  border: Border(top: BorderSide(color: FudColors.outlineVariant)),
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Student Identity & Call Button
                      Row(
                        children: [
                          CircleAvatar(
                            radius: 22,
                            backgroundColor: FudColors.primaryContainer,
                            child: Text(
                              (trip.student?.fullName ?? 'S').substring(0, 1).toUpperCase(),
                              style: FudTypography.titleMd(
                                color: FudColors.onPrimaryContainer,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  trip.student?.fullName ?? 'Verified FUD Student',
                                  style: FudTypography.titleMd(),
                                ),
                                Text(
                                  '${trip.paymentMethod == PaymentMethod.wallet ? 'Wallet payment' : 'Cash payment'} • Verified student',
                                  style: FudTypography.bodySm(),
                                ),
                              ],
                            ),
                          ),
                          if (trip.student?.phone != null)
                            SizedBox(
                              width: 44,
                              height: 44,
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: FudColors.primary,
                                  foregroundColor: FudColors.onPrimary,
                                  padding: EdgeInsets.zero,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(FudTheme.radiusMd),
                                  ),
                                ),
                                onPressed: () => _callStudent(trip.student!.phone!),
                                child: const Icon(Icons.call, size: 20),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),

                      if (tripState.passengerReminderMessage != null) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: FudColors.accentContainer,
                            borderRadius: BorderRadius.circular(FudTheme.radiusMd),
                            border: Border.all(color: FudColors.accent),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(
                                Icons.notifications_active,
                                color: FudColors.onAccent,
                                size: 20,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Passenger Reminder',
                                      style: FudTypography.labelMd(color: FudColors.onAccent),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      tripState.passengerReminderMessage!,
                                      style: FudTypography.bodySm(color: FudColors.onAccent),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                                icon: const Icon(
                                  Icons.close,
                                  size: 18,
                                  color: FudColors.onAccent,
                                ),
                                onPressed: controller.dismissPassengerReminder,
                              ),
                            ],
                          ),
                        ),
                      ],

                      if (tripState.errorMessage != null) ...[
                        Container(
                          padding: const EdgeInsets.all(10),
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: FudColors.dangerContainer,
                            borderRadius: BorderRadius.circular(FudTheme.radiusSm),
                            border: Border.all(color: FudColors.danger),
                          ),
                          child: Text(
                            tripState.errorMessage!,
                            style: FudTypography.bodySm(color: FudColors.onDangerContainer),
                          ),
                        ),
                      ],

                      if (!isInProgress) ...[
                        if (trip.status == TripStatus.assigned) ...[
                          FudSecondaryButton(
                            label: "I've Arrived at Pickup",
                            icon: Icons.location_on,
                            onPressed: tripState.isSubmitting ? null : controller.markArrived,
                          ),
                          const SizedBox(height: 14),
                        ],

                        // 4-Digit Student PIN Entry Box
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: FudColors.background,
                            borderRadius: BorderRadius.circular(FudTheme.radiusMd),
                            border: Border.all(color: FudColors.outlineVariant),
                          ),
                          child: Column(
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    "Enter Student's 4-Digit PIN",
                                    style: FudTypography.labelMd(),
                                  ),
                                  Text(
                                    'Required to start',
                                    style: FudTypography.bodySm(color: FudColors.primary),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: List.generate(4, (idx) {
                                  return Expanded(
                                    child: Padding(
                                      padding: EdgeInsets.only(right: idx == 3 ? 0 : 8),
                                      child: TextField(
                                        key: Key('biker_pin_digit_$idx'),
                                        controller: _pinControllers[idx],
                                        focusNode: _pinNodes[idx],
                                        keyboardType: TextInputType.number,
                                        textAlign: TextAlign.center,
                                        maxLength: 1,
                                        style: FudTypography.metricMd(),
                                        decoration: const InputDecoration(
                                          counterText: '',
                                          fillColor: FudColors.surface,
                                        ),
                                        onChanged: (value) {
                                          if (value.isNotEmpty && idx < 3) {
                                            _pinNodes[idx + 1].requestFocus();
                                          }
                                        },
                                      ),
                                    ),
                                  );
                                }),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        FudPrimaryButton(
                          label: 'Verify PIN & Start Trip',
                          icon: Icons.play_arrow,
                          isLoading: tripState.isSubmitting,
                          onPressed: () => controller.verifyPinAndStart(_enteredPin),
                        ),
                      ] else ...[
                        // Active In-Progress Ride + Payout Breakdown + Complete Trip CTA
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: FudColors.surfaceVariant,
                            borderRadius: BorderRadius.circular(FudTheme.radiusMd),
                            border: Border.all(color: FudColors.primary),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const FudStatusBadge(
                                label: 'PIN Verified • Recording Motion Trail',
                                tone: FudBadgeTone.success,
                                icon: Icons.verified,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                trip.paymentMethod == PaymentMethod.cash
                                    ? 'Collect exact ${NairaFormatter.formatKobo(trip.fareKobo)} cash at drop-off. ₦10 app fee is deducted from your Fee Wallet.'
                                    : 'Wallet ride: ${NairaFormatter.formatKobo(trip.bikerNetWalletKobo)} net payout (${NairaFormatter.formatKobo(trip.fareKobo)} fare − ₦10 app fee) credits automatically on completion.',
                                style: FudTypography.bodySm(color: FudColors.onSurface),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        FudPrimaryButton(
                          label: 'Complete Trip',
                          icon: Icons.flag,
                          isLoading: tripState.isSubmitting,
                          onPressed: () async {
                            final completedTrip = trip;
                            final ok = await controller.completeTrip();
                            if (ok) {
                              widget.onTripCompleted();
                              widget.onPromptRatePassenger?.call(completedTrip);
                            }
                          },
                        ),
                      ],
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: () =>
                            _openReportPassengerSheet(trip, dispatchState.bikerPosition),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: FudColors.danger,
                          side: const BorderSide(color: FudColors.danger),
                        ),
                        icon: const Icon(Icons.flag_outlined, size: 18),
                        label: const Text('Report Passenger to FUD Security'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
