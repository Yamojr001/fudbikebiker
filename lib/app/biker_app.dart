import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fud_core/fud_core.dart';
import '../features/active_trip/domain/biker_active_trip_controller.dart';
import '../features/active_trip/presentation/biker_active_trip_screen.dart';
import '../features/auth/domain/biker_auth_controller.dart';
import '../features/auth/presentation/biker_onboarding_screen.dart';
import '../features/auth/presentation/biker_sign_in_screen.dart';
import '../features/auth/presentation/biker_status_gate_screen.dart';
import '../features/earnings/presentation/biker_earnings_screen.dart';
import '../features/history/presentation/biker_history_screen.dart';
import '../features/online/domain/biker_background_dispatch.dart';
import '../features/online/domain/biker_dispatch_controller.dart';
import '../features/online/presentation/biker_dispatch_screen.dart';
import '../features/profile/presentation/biker_profile_screen.dart';

class FudBikerApp extends StatelessWidget {
  const FudBikerApp({
    super.key,
    required this.config,
    this.useNetworkMapTiles = true,
  });

  final AppConfig config;
  final bool useNetworkMapTiles;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: config.appName,
      debugShowCheckedModeBanner: false,
      theme: FudTheme.light(),
      home: _BikerRootRouter(useNetworkMapTiles: useNetworkMapTiles),
    );
  }
}

class _BikerRootRouter extends ConsumerStatefulWidget {
  const _BikerRootRouter({required this.useNetworkMapTiles});

  final bool useNetworkMapTiles;

  @override
  ConsumerState<_BikerRootRouter> createState() => _BikerRootRouterState();
}

class _BikerRootRouterState extends ConsumerState<_BikerRootRouter>
    with WidgetsBindingObserver {
  int _tabIndex = 0;
  bool _splashHoldActive = false;
  StreamSubscription<List<String>>? _realtimeSub;
  StreamSubscription<Map<String, dynamic>>? _walletSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _splashHoldActive = widget.useNetworkMapTiles;
    final socket = ref.read(fudSocketClientProvider);
    _realtimeSub = socket.realtimeChangedStream.listen((topics) {
      if (!mounted) return;
      if (topics.contains('trips') || topics.contains('*')) {
        ref.invalidate(bikerTripHistoryProvider);
        ref.invalidate(bikerWalletProvider);
      }
      if (topics.contains('bikers') || topics.contains('overview') || topics.contains('*')) {
        ref.invalidate(bikerWalletProvider);
      }
    });
    _walletSub = socket.walletUpdatedStream.listen((_) {
      if (mounted) ref.invalidate(bikerWalletProvider);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      ref.read(fudAlertServiceProvider).ensureInitialized();
      final minSplash = _splashHoldActive
          ? Future<void>.delayed(const Duration(milliseconds: 1800))
          : Future<void>.value();
      await Future.wait([
        ref.read(bikerAuthProvider.notifier).bootstrap(),
        minSplash,
      ]);
      if (mounted && _splashHoldActive) {
        setState(() => _splashHoldActive = false);
      }
      if (ref.read(bikerAuthProvider).stage == BikerAuthStage.verifiedActive) {
        await ref.read(bikerActiveTripProvider.notifier).hydrate();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      final authStage = ref.read(bikerAuthProvider).stage;
      if (authStage == BikerAuthStage.verifiedActive) {
        unawaited(_resumeDispatchSync());
      }
    }
  }

  Future<void> _resumeDispatchSync() async {
    await BikerBackgroundDispatch.syncNativeRotatedTokens(
      ref.read(tokenStorageProvider),
    );
    if (!mounted) return;
    final socket = ref.read(fudSocketClientProvider);
    if (!socket.isConnected) {
      unawaited(socket.connect());
    }
    unawaited(ref.read(bikerDispatchProvider.notifier).ensureAutoOnlineIfPreferred());
    await ref.read(bikerDispatchProvider.notifier).syncPendingOffer();
    unawaited(ref.read(bikerActiveTripProvider.notifier).hydrate());
    if (mounted && ref.read(bikerDispatchProvider).incomingOffer != null && _tabIndex != 0) {
      setState(() => _tabIndex = 0);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _realtimeSub?.cancel();
    _walletSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(bikerAuthProvider);
    final tripState = ref.watch(bikerActiveTripProvider);

    // Whenever a passenger ride call arrives, immediately bring the biker to the Dispatch
    // tab and dismiss any open modal/sheet so the Accept / Decline card is ALWAYS visible.
    ref.listen<String?>(
      bikerDispatchProvider.select((s) => s.incomingOffer?.tripId),
      (previous, next) {
        if (next != null && next != previous && mounted) {
          if (_tabIndex != 0) {
            setState(() => _tabIndex = 0);
          }
          Navigator.of(context).popUntil((route) => route.isFirst);
        }
      },
    );

    if (_splashHoldActive || auth.stage == BikerAuthStage.loading) {
      return const FudSplashScreen(
        roleLabel: 'Biker Dispatch',
        statusMessage: 'Connecting to FUD Campus Dispatch...',
      );
    }

    return switch (auth.stage) {
      BikerAuthStage.loading => const FudSplashScreen(
          roleLabel: 'Biker Dispatch',
        ),
      BikerAuthStage.unauthenticated => const BikerSignInScreen(),
      BikerAuthStage.locked => FudQuickUnlockScreen(
          user: auth.user!,
          appRoleLabel: 'Biker',
          onUnlocked: () => ref.read(bikerAuthProvider.notifier).completeQuickUnlock(),
          onSwitchAccount: () => ref.read(bikerAuthProvider.notifier).logout(),
        ),
      BikerAuthStage.needsOnboarding => const BikerOnboardingScreen(),
      BikerAuthStage.pendingSecurityReview => const BikerStatusGateScreen(isSuspended: false),
      BikerAuthStage.suspended => BikerStatusGateScreen(
          isSuspended: true,
          reason: auth.suspensionReason,
        ),
      BikerAuthStage.verifiedActive => tripState.activeTrip != null
          ? BikerActiveTripScreen(
              useNetworkMapTiles: widget.useNetworkMapTiles,
              onTripCompleted: () {
                ref.read(bikerDispatchProvider.notifier).loadDashboard();
                ref.invalidate(bikerWalletProvider);
                ref.invalidate(bikerTripHistoryProvider);
              },
              onPromptRatePassenger: (completedTrip) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    backgroundColor: FudColors.surface,
                    shape: const RoundedRectangleBorder(
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(FudTheme.radiusMd),
                      ),
                    ),
                    builder: (_) => FudRateRiderSheet(
                      target: FudRatingTarget.passenger,
                      riderName: completedTrip.student?.fullName ?? 'FUD Passenger',
                      routeLabel:
                          '${completedTrip.pickupLabel} → ${completedTrip.dropoffLabel}',
                      onSubmit: (rating, note) async {
                        await ref.read(fudApiClientProvider).rateTrip(
                              tripId: completedTrip.id,
                              rating: rating,
                              note: note,
                            );
                        ref.invalidate(bikerTripHistoryProvider);
                      },
                    ),
                  );
                });
              },
            )
          : Scaffold(
              body: IndexedStack(
                index: _tabIndex,
                children: [
                  BikerDispatchScreen(
                    useNetworkMapTiles: widget.useNetworkMapTiles,
                    onOpenFeeWallet: () => setState(() => _tabIndex = 1),
                    onTripAccepted: (trip) {
                      ref.read(bikerActiveTripProvider.notifier).setActiveTrip(trip);
                    },
                  ),
                  const BikerEarningsScreen(),
                  const FudTransactionsScreen(
                    title: 'Transactions',
                    isBiker: true,
                  ),
                  const BikerHistoryScreen(),
                  const BikerProfileScreen(),
                ],
              ),
              bottomNavigationBar: NavigationBar(
                selectedIndex: _tabIndex,
                backgroundColor: FudColors.surface,
                indicatorColor: FudColors.primaryContainer,
                onDestinationSelected: (idx) {
                  setState(() => _tabIndex = idx);
                  if (idx == 0 || idx == 1 || idx == 2) {
                    ref.read(fudSocketClientProvider).requestWalletCheck();
                    ref.read(bikerDispatchProvider.notifier).refreshWalletSilently();
                    ref.invalidate(bikerWalletProvider);
                  }
                },
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.explore_outlined),
                    selectedIcon: Icon(Icons.explore, color: FudColors.primary),
                    label: 'Dispatch',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.payments_outlined),
                    selectedIcon: Icon(Icons.payments, color: FudColors.primary),
                    label: 'Earnings',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.receipt_long_outlined),
                    selectedIcon: Icon(Icons.receipt_long, color: FudColors.primary),
                    label: 'Txns',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.history_outlined),
                    selectedIcon: Icon(Icons.history, color: FudColors.primary),
                    label: 'Trips',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.badge_outlined),
                    selectedIcon: Icon(Icons.badge, color: FudColors.primary),
                    label: 'Profile',
                  ),
                ],
              ),
            ),
    };
  }
}
