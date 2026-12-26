import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fud_core/fud_core.dart';

final bikerTripHistoryProvider = FutureProvider<List<TripModel>>((ref) {
  return ref.watch(fudApiClientProvider).getTripHistory();
});

/// Matches Stitch screen: `Biker — Trip History`.
class BikerHistoryScreen extends ConsumerWidget {
  const BikerHistoryScreen({super.key});

  void _showReceipt(BuildContext context, TripModel trip) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: FudColors.background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => FudTripReceiptSheet(trip: trip, isBikerView: true),
    );
  }

  Future<void> _openRatePassenger(
    BuildContext context,
    WidgetRef ref,
    TripModel trip,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: FudColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(FudTheme.radiusMd)),
      ),
      builder: (_) => FudRateRiderSheet(
        target: FudRatingTarget.passenger,
        riderName: trip.studentName ?? trip.student?.fullName ?? 'FUD Passenger',
        routeLabel: '${trip.pickupLabel} → ${trip.dropoffLabel}',
        onSubmit: (rating, note) async {
          await ref.read(fudApiClientProvider).rateTrip(
                tripId: trip.id,
                rating: rating,
                note: note,
              );
          ref.invalidate(bikerTripHistoryProvider);
        },
      ),
    );
  }

  Future<void> _openReportPassenger(
    BuildContext context,
    WidgetRef ref,
    TripModel trip,
  ) async {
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
            'Report an issue from ${trip.pickupLabel} → ${trip.dropoffLabel} directly to FUD Security.',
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
                lat: trip.dropoffLat,
                lng: trip.dropoffLng,
              );
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Passenger report sent to FUD Campus Security.'),
              ),
            );
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final historyAsync = ref.watch(bikerTripHistoryProvider);

    return Scaffold(
      backgroundColor: FudColors.background,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Completed Trips', style: FudTypography.headlineSm()),
            Text('Campus dispatch & settlement log', style: FudTypography.bodySm()),
          ],
        ),
        actions: [
          historyAsync.maybeWhen(
            data: (trips) => Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Center(
                child: FudStatusBadge(
                  label: '${trips.length} Trips',
                  tone: FudBadgeTone.primary,
                ),
              ),
            ),
            orElse: () => const SizedBox.shrink(),
          ),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: FudColors.outlineVariant),
        ),
      ),
      body: historyAsync.when(
        loading: () => const FudStateView.loading(message: 'Loading completed trips...'),
        error: (_, _) => FudStateView.error(
          message: 'Could not load biker trip history.',
          onRetry: () => ref.invalidate(bikerTripHistoryProvider),
        ),
        data: (trips) {
          if (trips.isEmpty) {
            return const FudStateView.empty(
              title: 'No completed rides yet',
              message: 'Go ONLINE on the Dispatch tab to start accepting campus student trips.',
            );
          }

          return RefreshIndicator(
            onRefresh: () async => ref.invalidate(bikerTripHistoryProvider),
            child: ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: trips.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, idx) {
                final trip = trips[idx];
                final isCash = trip.paymentMethod == PaymentMethod.cash;
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${trip.createdAt.toLocal().toString().substring(11, 16)} • ${isCash ? 'Cash' : 'Wallet'}',
                                    style: FudTypography.labelSm(
                                      color: isCash
                                          ? FudColors.onWarningContainer
                                          : FudColors.primary,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${trip.pickupLabel} → ${trip.dropoffLabel}',
                                    style: FudTypography.titleMd(),
                                  ),
                                ],
                              ),
                            ),
                            NairaText(kobo: trip.fareKobo, style: FudTypography.metricMd()),
                          ],
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Divider(height: 1, color: FudColors.outlineVariant),
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'PIN verified • ${trip.estMinutes} min ride',
                              style: FudTypography.bodySm(),
                            ),
                            isCash
                                ? const FudStatusBadge(
                                    label: '₦10 fee deducted',
                                    tone: FudBadgeTone.warning,
                                  )
                                : Text(
                                    'Settled (${NairaFormatter.formatKobo(trip.bikerNetWalletKobo)} net)',
                                    style: FudTypography.labelSm(color: FudColors.primary),
                                  ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (trip.bikerRating != null)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.star_rounded,
                                      size: 16,
                                      color: FudColors.accent,
                                    ),
                                    const SizedBox(width: 2),
                                    Text(
                                      '${trip.bikerRating}/5',
                                      style: FudTypography.labelSm(color: FudColors.onSurface),
                                    ),
                                  ],
                                ),
                              )
                            else if (trip.status == TripStatus.completed)
                              TextButton(
                                onPressed: () => _openRatePassenger(context, ref, trip),
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  minimumSize: Size.zero,
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: Text(
                                  'Rate Passenger',
                                  style: FudTypography.labelSm(color: FudColors.accent),
                                ),
                              ),
                            TextButton(
                              onPressed: () => _showReceipt(context, trip),
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                'Receipt',
                                style: FudTypography.labelSm(color: FudColors.primary),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () => _openReportPassenger(context, ref, trip),
                              style: TextButton.styleFrom(
                                foregroundColor: FudColors.danger,
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              icon: const Icon(Icons.flag_outlined, size: 15),
                              label: Text(
                                'Report',
                                style: FudTypography.labelSm(color: FudColors.danger),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}
