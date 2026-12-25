import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fud_core/fud_core.dart';
import 'package:geolocator/geolocator.dart';
import '../../auth/data/biker_auth_repository.dart';
import '../domain/biker_dispatch_controller.dart';

/// Matches Stitch screen: `Biker — Home & Incoming Request`
/// Includes:
/// - Clear GPS rationale dialog before requesting background location permission
/// - ONLINE / OFFLINE switch gated on Security Verified + >= ₦10 (1,000 kobo) Fee Wallet
/// - High-accuracy FudCampusMap with Demand Heatmap & recorded motion trail count
/// - 15s Incoming Request card displaying transparent biker-charged `-₦10` net payout
class BikerDispatchScreen extends ConsumerStatefulWidget {
  const BikerDispatchScreen({
    super.key,
    required this.onTripAccepted,
    this.onOpenFeeWallet,
    this.useNetworkMapTiles = true,
    this.skipPermissionPromptForTest = false,
  });

  final ValueChanged<TripModel> onTripAccepted;
  final VoidCallback? onOpenFeeWallet;
  final bool useNetworkMapTiles;
  final bool skipPermissionPromptForTest;

  @override
  ConsumerState<BikerDispatchScreen> createState() => _BikerDispatchScreenState();
}

class _BikerDispatchScreenState extends ConsumerState<BikerDispatchScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(bikerDispatchProvider.notifier).loadDashboard();
      ref.read(fudSocketClientProvider).requestWalletCheck();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(fudSocketClientProvider).requestWalletCheck();
      ref.read(bikerDispatchProvider.notifier).refreshWalletSilently();
      ref.read(bikerDispatchProvider.notifier).refreshCatalogSilently();
    }
  }

  Future<void> _showPauseOptionsSheet() async {
    final controller = ref.read(bikerDispatchProvider.notifier);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: FudColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(FudTheme.radiusMd)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Pause or Close Shift', style: FudTypography.headlineSm()),
              const SizedBox(height: 4),
              Text(
                'You will stop receiving ride requests until you tap Go Online again.',
                style: FudTypography.bodySm(),
              ),
              const SizedBox(height: 12),
              _PauseOptionTile(
                icon: Icons.coffee_outlined,
                title: 'Take a Break',
                subtitle: 'Pause incoming requests while you rest',
                onTap: () {
                  Navigator.of(ctx).pop();
                  controller.setAvailabilityPause(BikerAvailabilityStatus.onBreak);
                },
              ),
              _PauseOptionTile(
                icon: Icons.mosque_outlined,
                title: 'On Prayer',
                subtitle: 'Pause requests during Salah / Jumu\'ah',
                onTap: () {
                  Navigator.of(ctx).pop();
                  controller.setAvailabilityPause(BikerAvailabilityStatus.onPrayer);
                },
              ),
              _PauseOptionTile(
                icon: Icons.nightlight_round,
                title: 'Close for the Day',
                subtitle: 'End today\'s shift and go offline',
                onTap: () {
                  Navigator.of(ctx).pop();
                  controller.setAvailabilityPause(BikerAvailabilityStatus.closedDay);
                },
              ),
              _PauseOptionTile(
                icon: Icons.power_settings_new,
                title: 'Go Offline',
                subtitle: 'Disconnect from campus dispatch',
                onTap: () {
                  Navigator.of(ctx).pop();
                  controller.setAvailabilityPause(BikerAvailabilityStatus.offline);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _handleOnlineToggle() async {
    final dispatch = ref.read(bikerDispatchProvider);
    final controller = ref.read(bikerDispatchProvider.notifier);

    if (dispatch.isOnline) {
      if (widget.skipPermissionPromptForTest) {
        await controller.toggleOnline();
      } else {
        await _showPauseOptionsSheet();
      }
      return;
    }

    if (widget.skipPermissionPromptForTest) {
      await controller.toggleOnline();
      return;
    }

    // Section 10: explain WHY background GPS & foreground notification are needed before OS prompt
    final permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied && mounted) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Enable Campus GPS Tracking', style: FudTypography.titleMd()),
          content: Text(
            'FUD Bike records your live movement while online and during trips (even with your screen off) so nearby students can match with you quickly and FUD Security has an accurate trip record.',
            style: FudTypography.bodyMd(),
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Not Now'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Allow Location'),
            ),
          ],
        ),
      );
      if (proceed != true) return;
      await Geolocator.requestPermission();
    }

    await controller.toggleOnline();
  }

  @override
  Widget build(BuildContext context) {
    final dispatch = ref.watch(bikerDispatchProvider);
    final profileAsync = ref.watch(bikerProfileSnapshotProvider);
    final controller = ref.read(bikerDispatchProvider.notifier);

    final bikerName = profileAsync.valueOrNull?.fullName ?? 'Verified Biker';
    final plate = profileAsync.valueOrNull?.plateNumber ?? 'FUD-BIKE';
    final wallet = dispatch.wallet;
    final lowWallet = wallet != null && !wallet.canGoOnlineByWallet;

    return Column(
      children: [
        // Top Status, Online Switch & Today's Earnings / Fee Wallet Header
        Container(
          color: FudColors.surface,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: SafeArea(
            bottom: false,
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 18,
                            backgroundColor: FudColors.primaryContainer,
                            child: Text(
                              bikerName.substring(0, 1).toUpperCase(),
                              style: FudTypography.labelLg(
                                color: FudColors.onPrimaryContainer,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '$bikerName • $plate',
                                  style: FudTypography.labelMd(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  'Security Verified',
                                  style: FudTypography.bodySm(color: FudColors.primary),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    // ONLINE / PAUSE / OFFLINE Switch Button
                    FilledButton(
                      onPressed: dispatch.isTogglingOnline ? null : _handleOnlineToggle,
                      style: FilledButton.styleFrom(
                        backgroundColor: dispatch.isOnline
                            ? FudColors.primary
                            : (dispatch.availabilityStatus == BikerAvailabilityStatus.offline
                                ? FudColors.outline
                                : FudColors.warning),
                        foregroundColor: FudColors.onPrimary,
                        minimumSize: const Size(104, 38),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(FudTheme.radiusMd),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: dispatch.isOnline ? FudColors.accent : FudColors.surface,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            dispatch.isOnline
                                ? 'ONLINE'
                                : switch (dispatch.availabilityStatus) {
                                    BikerAvailabilityStatus.onBreak => 'ON BREAK',
                                    BikerAvailabilityStatus.onPrayer => 'ON PRAYER',
                                    BikerAvailabilityStatus.closedDay => 'CLOSED DAY',
                                    _ => 'OFFLINE',
                                  },
                            style: FudTypography.labelMd(color: FudColors.onPrimary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Today's Earnings + Fee Wallet
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: FudColors.background,
                          borderRadius: BorderRadius.circular(FudTheme.radiusMd),
                          border: Border.all(color: FudColors.outlineVariant),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text("Today's Earnings", style: FudTypography.labelSm()),
                            NairaText(
                              kobo: wallet?.todayWalletEarningsKobo ?? 0,
                              style: FudTypography.metricMd(),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(FudTheme.radiusMd),
                        onTap: () {
                          ref.read(fudSocketClientProvider).requestWalletCheck();
                          controller.refreshWalletSilently();
                        },
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: lowWallet ? FudColors.warningContainer : FudColors.background,
                            borderRadius: BorderRadius.circular(FudTheme.radiusMd),
                            border: Border.all(
                              color: lowWallet ? FudColors.warning : FudColors.outlineVariant,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                lowWallet ? 'Fee Wallet (< ₦10)' : 'Fee Wallet',
                                style: FudTypography.labelSm(
                                  color: lowWallet
                                      ? FudColors.onWarningContainer
                                      : FudColors.onSurfaceVariant,
                                ),
                              ),
                              NairaText(
                                kobo: wallet?.balanceKobo ?? 0,
                                style: FudTypography.metricMd(
                                  color: lowWallet ? FudColors.warning : FudColors.primary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),

                if (dispatch.isOnline) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _QuickPauseChip(
                          label: 'Break',
                          icon: Icons.coffee_outlined,
                          onTap: () => controller
                              .setAvailabilityPause(BikerAvailabilityStatus.onBreak),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: _QuickPauseChip(
                          label: 'On Prayer',
                          icon: Icons.mosque_outlined,
                          onTap: () => controller
                              .setAvailabilityPause(BikerAvailabilityStatus.onPrayer),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: _QuickPauseChip(
                          label: 'Close Day',
                          icon: Icons.nightlight_round,
                          onTap: () => controller
                              .setAvailabilityPause(BikerAvailabilityStatus.closedDay),
                        ),
                      ),
                    ],
                  ),
                ] else if (dispatch.availabilityStatus != BikerAvailabilityStatus.offline &&
                    dispatch.availabilityStatus != BikerAvailabilityStatus.online) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: FudColors.warningContainer,
                      borderRadius: BorderRadius.circular(FudTheme.radiusSm),
                      border: Border.all(color: FudColors.warning),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          switch (dispatch.availabilityStatus) {
                            BikerAvailabilityStatus.onPrayer => Icons.mosque_outlined,
                            BikerAvailabilityStatus.closedDay => Icons.nightlight_round,
                            _ => Icons.coffee_outlined,
                          },
                          size: 16,
                          color: FudColors.onWarningContainer,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${dispatch.availabilityStatus.label} — Ride requests paused',
                            style: FudTypography.bodySm(color: FudColors.onWarningContainer),
                          ),
                        ),
                        TextButton(
                          onPressed: dispatch.isTogglingOnline ? null : _handleOnlineToggle,
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            'Resume',
                            style: FudTypography.labelSm(color: FudColors.primary),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                if (lowWallet) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: FudColors.warningContainer,
                      borderRadius: BorderRadius.circular(FudTheme.radiusSm),
                      border: Border.all(color: FudColors.warning),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Keep Fee Wallet at ₦10+ to go online and accept rides.',
                            style: FudTypography.bodySm(color: FudColors.onWarningContainer),
                          ),
                        ),
                        if (widget.onOpenFeeWallet != null) ...[
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: widget.onOpenFeeWallet,
                            style: FilledButton.styleFrom(
                              backgroundColor: FudColors.accent,
                              foregroundColor: FudColors.onAccent,
                              minimumSize: const Size(0, 32),
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                            ),
                            child: const Text('Top Up'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],

                if (dispatch.errorMessage != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: FudColors.dangerContainer,
                      borderRadius: BorderRadius.circular(FudTheme.radiusSm),
                      border: Border.all(color: FudColors.danger),
                    ),
                    child: Text(
                      dispatch.errorMessage!,
                      style: FudTypography.bodySm(color: FudColors.onDangerContainer),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const Divider(height: 1, color: FudColors.outlineVariant),

        // Campus Demand Heatmap + Live Motion Telemetry Overlay
        Expanded(
          child: Stack(
            children: [
              FudCampusMap(
                useNetworkTiles: widget.useNetworkMapTiles,
                showUserAsBike: true,
                initialCenter: dispatch.userLocation ?? dispatch.bikerPosition,
                zones: dispatch.zones,
                demandZones: dispatch.demandZones,
                userLocation: dispatch.userLocation,
                userAccuracyMeters: dispatch.userAccuracyMeters,
                isLocatingUser: dispatch.isLocatingUser,
                onRequestCurrentLocation: controller.refreshCurrentLocation,
                pickupPoint: dispatch.userLocation == null ? dispatch.bikerPosition : null,
                motionTrail: dispatch.recordedTrail,
              ),
              Positioned(
                top: 12,
                left: 12,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GestureDetector(
                      onTap: controller.refreshCurrentLocation,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: dispatch.locationStatusMessage != null
                              ? FudColors.warningContainer
                              : FudColors.surface,
                          borderRadius: BorderRadius.circular(FudTheme.radiusSm),
                          border: Border.all(
                            color: dispatch.locationStatusMessage != null
                                ? FudColors.warning
                                : FudColors.outlineVariant,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              dispatch.locationStatusMessage != null
                                  ? Icons.location_disabled
                                  : Icons.gps_fixed,
                              size: 14,
                              color: dispatch.locationStatusMessage != null
                                  ? FudColors.onWarningContainer
                                  : const Color(0xFF1A73E8),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              dispatch.locationStatusMessage ??
                                  (dispatch.userAccuracyMeters != null
                                      ? (dispatch.userAccuracyMeters! >= 1000
                                          ? 'Live Location ±${(dispatch.userAccuracyMeters! / 1000).toStringAsFixed(1)}km'
                                          : 'Live GPS ±${dispatch.userAccuracyMeters!.round()}m')
                                      : 'Locating GPS...'),
                              style: FudTypography.labelSm(
                                color: dispatch.locationStatusMessage != null
                                    ? FudColors.onWarningContainer
                                    : FudColors.onSurface,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (dispatch.isOnline) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: FudColors.surface,
                          borderRadius: BorderRadius.circular(FudTheme.radiusSm),
                          border: Border.all(color: FudColors.outlineVariant),
                        ),
                        child: Text(
                          'GPS Motion Log: ${dispatch.recordedTrail.length} pts',
                          style: FudTypography.labelSm(color: FudColors.primary),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),

        // Incoming Ride Request Action Card (or Waiting Bar)
        if (dispatch.incomingOffer != null)
          _IncomingRequestCard(
            offer: dispatch.incomingOffer!,
            secondsLeft: dispatch.offerSecondsLeft,
            isResponding: dispatch.isRespondingOffer,
            onDecline: controller.declineCurrentOffer,
            onAccept: () async {
              final trip = await controller.acceptCurrentOffer();
              if (trip != null) widget.onTripAccepted(trip);
            },
          )
        else
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: const BoxDecoration(
              color: FudColors.surface,
              border: Border(top: BorderSide(color: FudColors.outlineVariant)),
            ),
            child: Row(
              children: [
                Icon(
                  dispatch.isOnline ? Icons.radar : Icons.power_settings_new,
                  color: dispatch.isOnline ? FudColors.primary : FudColors.outline,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    dispatch.isOnline
                        ? 'Online & broadcasting GPS — waiting for campus & off-campus student requests.'
                        : 'Go ONLINE to appear on the map and receive campus & off-campus student trips.',
                    style: FudTypography.bodySm(),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _IncomingRequestCard extends StatelessWidget {
  const _IncomingRequestCard({
    required this.offer,
    required this.secondsLeft,
    required this.isResponding,
    required this.onDecline,
    required this.onAccept,
  });

  final IncomingTripOffer offer;
  final int secondsLeft;
  final bool isResponding;
  final VoidCallback onDecline;
  final VoidCallback onAccept;

  @override
  Widget build(BuildContext context) {
    final distKm = (offer.pickupDistanceMeters / 1000).toStringAsFixed(1);
    final payLabel =
        offer.paymentMethod == PaymentMethod.wallet ? 'Wallet payment' : 'Cash payment';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: const BoxDecoration(
        color: FudColors.surface,
        border: Border(top: BorderSide(color: FudColors.accent, width: 2.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FudStatusBadge(
                      label: 'Incoming Request • ${secondsLeft}s',
                      tone: FudBadgeTone.accent,
                      icon: Icons.notifications_active,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${offer.pickupLabel} → ${offer.dropoffLabel}',
                      style: FudTypography.headlineSm(),
                    ),
                    const SizedBox(height: 2),
                    Text('$distKm km pickup • $payLabel', style: FudTypography.bodySm()),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  NairaText(kobo: offer.fareKobo, style: FudTypography.metricLg()),
                  Text(
                    'Net ${NairaFormatter.formatKobo(offer.bikerNetWalletKobo)} (-₦10 fee)',
                    style: FudTypography.bodySm(color: FudColors.primary),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                flex: 1,
                child: SizedBox(
                  height: 48,
                  child: OutlinedButton(
                    onPressed: isResponding ? null : onDecline,
                    child: const Text('Decline'),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: FudPrimaryButton(
                  label: 'Accept Trip',
                  icon: Icons.check_circle,
                  isLoading: isResponding,
                  onPressed: onAccept,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _QuickPauseChip extends StatelessWidget {
  const _QuickPauseChip({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(FudTheme.radiusSm),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: FudColors.background,
          borderRadius: BorderRadius.circular(FudTheme.radiusSm),
          border: Border.all(color: FudColors.outlineVariant),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 14, color: FudColors.onSurfaceVariant),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: FudTypography.labelSm(color: FudColors.onSurface),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PauseOptionTile extends StatelessWidget {
  const _PauseOptionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      leading: CircleAvatar(
        radius: 18,
        backgroundColor: FudColors.surfaceVariant,
        child: Icon(icon, size: 18, color: FudColors.primary),
      ),
      title: Text(title, style: FudTypography.labelMd()),
      subtitle: Text(subtitle, style: FudTypography.bodySm()),
      trailing: const Icon(Icons.chevron_right, size: 18, color: FudColors.onSurfaceVariant),
      onTap: onTap,
    );
  }
}
