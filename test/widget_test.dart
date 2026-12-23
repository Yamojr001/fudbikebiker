import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fud_biker_app/app/biker_app.dart';
import 'package:fud_biker_app/features/active_trip/data/biker_trip_repository.dart';
import 'package:fud_biker_app/features/active_trip/domain/biker_active_trip_controller.dart';
import 'package:fud_biker_app/features/active_trip/presentation/biker_active_trip_screen.dart';
import 'package:fud_biker_app/features/auth/data/biker_auth_repository.dart';
import 'package:fud_biker_app/features/auth/presentation/biker_status_gate_screen.dart';
import 'package:fud_biker_app/features/earnings/presentation/biker_earnings_screen.dart';
import 'package:fud_biker_app/features/online/data/biker_dispatch_repository.dart';
import 'package:fud_biker_app/features/online/domain/biker_dispatch_controller.dart';
import 'package:fud_biker_app/features/online/presentation/biker_dispatch_screen.dart';
import 'package:fud_core/fud_core.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:latlong2/latlong.dart';

class _FakeDispatchRepo extends BikerDispatchRepository {
  _FakeDispatchRepo(FudApiClient client, {required this.wallet}) : super(apiClient: client);

  final WalletSummary wallet;
  bool wentOnline = false;

  @override
  Future<WalletSummary> fetchWalletSummary() async => wallet;

  @override
  Future<List<DemandZone>> fetchDemandHeatmap() async => const [
        DemandZone(
          zoneId: 'z_edu',
          code: 'EDUCATION',
          name: 'Faculty of Education',
          lat: 11.7131,
          lng: 9.3852,
          ridesLastHour: 16,
          demandLevel: 'HIGH',
        ),
      ];

  @override
  Future<void> goOnline({
    required double lat,
    required double lng,
    double accuracyMeters = 8.0,
    double headingDeg = 0.0,
  }) async {
    wentOnline = true;
  }
}

class _FakeBikerTripRepo extends BikerTripRepository {
  _FakeBikerTripRepo(FudApiClient client) : super(apiClient: client);

  String? submittedPin;

  @override
  Future<TripModel> verifyPinAndStart(String tripId, String pinCode) async {
    submittedPin = pinCode;
    return TripModel(
      id: tripId,
      status: TripStatus.inProgress,
      pickupLabel: 'Gate 3',
      pickupLat: 11.7072,
      pickupLng: 9.3798,
      dropoffLabel: 'Faculty of Computing',
      dropoffLat: 11.7104,
      dropoffLng: 9.3826,
      originZoneId: 'z_gate3',
      destinationZoneId: 'z_comp',
      fareKobo: 15000,
      appFeeKobo: 1000,
      bikerNetWalletKobo: 14000,
      estMinutes: 3,
      paymentMethod: PaymentMethod.wallet,
      createdAt: DateTime.utc(2026, 12, 22, 6, 0),
      student: const TripParticipantStudent(
        id: 's_1',
        fullName: 'Yusuf Musa',
        verified: true,
      ),
    );
  }
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  final testConfig = AppConfig.forEnvironment(
    FudEnvironment.dev,
    baseAppName: 'FUD Bike Biker',
  );

  testWidgets('FudBikerApp routes unauthenticated users to Google + Email OTP sign-in',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appConfigProvider.overrideWithValue(testConfig),
          tokenStorageProvider.overrideWithValue(InMemoryTokenStorage()),
        ],
        child: FudBikerApp(config: testConfig, useNetworkMapTiles: false),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Continue with Google'), findsOneWidget);
    expect(find.text('Continue with Email / PIN'), findsOneWidget);
  });

  testWidgets('BikerDispatchScreen blocks ONLINE when Fee Wallet < ₦10 and displays -₦10 net offer card',
      (tester) async {
    final storage = InMemoryTokenStorage();
    final api = FudApiClient(config: testConfig, tokenStorage: storage);
    final socket = FudSocketClient(config: testConfig, tokenStorage: storage);
    final lowWalletRepo = _FakeDispatchRepo(
      api,
      wallet: const WalletSummary(
        accountId: 'acc_b',
        accountType: 'BIKER_WALLET',
        balanceKobo: 500, // ₦5 < ₦10
        minOnlineBalanceKobo: 1000,
        canGoOnlineByWallet: false,
        appFeePerRideKobo: 1000,
        todayWalletEarningsKobo: 345000,
      ),
    );
    final dispatchCtrl = BikerDispatchController(
      repository: lowWalletRepo,
      socketClient: socket,
      positionFetcher: () async => const LatLng(11.7104, 9.3826),
      enableLocationStream: false,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appConfigProvider.overrideWithValue(testConfig),
          tokenStorageProvider.overrideWithValue(storage),
          bikerDispatchProvider.overrideWith((_) => dispatchCtrl),
          bikerProfileSnapshotProvider.overrideWith(
            (_) async => const BikerProfileSnapshot(
              id: 'b_1',
              email: 'sadiq@fud.edu.ng',
              fullName: 'Sadiq Abubakar',
              plateNumber: 'JGW-412-QA',
              status: 'ACTIVE',
              verificationStatus: 'VERIFIED',
            ),
          ),
        ],
        child: MaterialApp(
          theme: FudTheme.light(),
          home: Scaffold(
            body: BikerDispatchScreen(
              useNetworkMapTiles: false,
              skipPermissionPromptForTest: true,
              onTripAccepted: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Attempt to go online with ₦5 wallet -> refreshes silently then blocks client-side
    await tester.tap(find.text('OFFLINE'));
    await tester.pumpAndSettle();
    expect(lowWalletRepo.wentOnline, isFalse);
    expect(find.textContaining('Fee Wallet must be at least ₦10'), findsOneWidget);

    // Simulate incoming ride offer with transparent biker-charged -₦10 net payout
    dispatchCtrl.receiveOffer(
      const IncomingTripOffer(
        tripId: 'trip_offer_1',
        pickupLabel: 'Gate 3',
        dropoffLabel: 'Computing',
        pickupLat: 11.7072,
        pickupLng: 9.3798,
        pickupDistanceMeters: 1200,
        fareKobo: 15000,
        appFeeKobo: 1000,
        bikerNetWalletKobo: 14000,
        paymentMethod: PaymentMethod.wallet,
        offerExpiresInSeconds: 14,
      ),
    );
    await tester.pump();

    expect(find.text('Gate 3 → Computing'), findsOneWidget);
    expect(find.text('Net ₦140 (-₦10 fee)'), findsOneWidget);
    expect(find.text('Accept Trip'), findsOneWidget);

    socket.dispose();
  });

  testWidgets('BikerActiveTripScreen enters 4-digit Student PIN and starts trip', (tester) async {
    final storage = InMemoryTokenStorage();
    final api = FudApiClient(config: testConfig, tokenStorage: storage);
    final socket = FudSocketClient(config: testConfig, tokenStorage: storage);
    final fakeRepo = _FakeBikerTripRepo(api);
    final tripCtrl = BikerActiveTripController(
      repository: fakeRepo,
      socketClient: socket,
    );
    final dispatchCtrl = BikerDispatchController(
      repository: _FakeDispatchRepo(
        api,
        wallet: const WalletSummary(
          accountId: 'acc_b',
          accountType: 'BIKER_WALLET',
          balanceKobo: 42000,
          minOnlineBalanceKobo: 1000,
          canGoOnlineByWallet: true,
          appFeePerRideKobo: 1000,
        ),
      ),
      socketClient: socket,
      positionFetcher: () async => const LatLng(11.7104, 9.3826),
      enableLocationStream: false,
    );

    tripCtrl.setActiveTrip(
      TripModel(
        id: 'trip_pin_1',
        status: TripStatus.arrived,
        pickupLabel: 'Gate 3',
        pickupLat: 11.7072,
        pickupLng: 9.3798,
        dropoffLabel: 'Faculty of Computing',
        dropoffLat: 11.7104,
        dropoffLng: 9.3826,
        originZoneId: 'z_gate3',
        destinationZoneId: 'z_comp',
        fareKobo: 15000,
        appFeeKobo: 1000,
        bikerNetWalletKobo: 14000,
        estMinutes: 3,
        paymentMethod: PaymentMethod.wallet,
        createdAt: DateTime.utc(2026, 12, 22, 6, 0),
        student: const TripParticipantStudent(
          id: 's_1',
          fullName: 'Yusuf Musa',
          verified: true,
        ),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appConfigProvider.overrideWithValue(testConfig),
          tokenStorageProvider.overrideWithValue(storage),
          bikerDispatchProvider.overrideWith((_) => dispatchCtrl),
          bikerActiveTripProvider.overrideWith((_) => tripCtrl),
        ],
        child: MaterialApp(
          theme: FudTheme.light(),
          home: BikerActiveTripScreen(
            useNetworkMapTiles: false,
            onTripCompleted: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Yusuf Musa'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('biker_pin_digit_0')), '4');
    await tester.enterText(find.byKey(const Key('biker_pin_digit_1')), '8');
    await tester.enterText(find.byKey(const Key('biker_pin_digit_2')), '2');
    await tester.enterText(find.byKey(const Key('biker_pin_digit_3')), '9');

    await tester.tap(find.text('Verify PIN & Start Trip'));
    await tester.pumpAndSettle();

    expect(fakeRepo.submittedPin, '4829');
    expect(find.text('Complete Trip'), findsOneWidget);

    socket.dispose();
  });

  testWidgets('BikerStatusGateScreen clearly displays Pending and Suspended locks', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appConfigProvider.overrideWithValue(testConfig),
          tokenStorageProvider.overrideWithValue(InMemoryTokenStorage()),
        ],
        child: MaterialApp(
          theme: FudTheme.light(),
          home: const BikerStatusGateScreen(
            isSuspended: true,
            reason: 'Suspended pending security inquiry',
          ),
        ),
      ),
    );

    expect(find.text('Dispatch Access Suspended'), findsOneWidget);
    expect(find.text('Suspended pending security inquiry'), findsOneWidget);
  });

  testWidgets('BikerEarningsScreen renders live 7-day data bars and updates breakdown on tap',
      (tester) async {
    final storage = InMemoryTokenStorage();
    final socket = FudSocketClient(config: testConfig, tokenStorage: storage);

    const liveSummary = WalletSummary(
      accountId: 'acc_b',
      accountType: 'BIKER_WALLET',
      balanceKobo: 100000,
      minOnlineBalanceKobo: 1000,
      canGoOnlineByWallet: true,
      appFeePerRideKobo: 1000,
      todayWalletEarningsKobo: 19000,
      todayCashEarningsKobo: 14000,
      todayTotalEarningsKobo: 33000,
      todayTripsCount: 2,
      weekWalletEarningsKobo: 33000,
      weekCashEarningsKobo: 14000,
      weekTotalEarningsKobo: 47000,
      weekTripsCount: 3,
      weekAppFeesKobo: 3000,
      todayCashFeeDeductionsCount: 1,
      dailyEarnings: [
        DailyEarningsPoint(
          date: '2026-12-17',
          dayLabel: 'Thu',
          shortLabel: 'T',
          walletNetKobo: 0,
          cashNetKobo: 0,
          totalNetKobo: 0,
          appFeesKobo: 0,
          tripsCount: 0,
        ),
        DailyEarningsPoint(
          date: '2026-12-18',
          dayLabel: 'Fri',
          shortLabel: 'F',
          walletNetKobo: 0,
          cashNetKobo: 0,
          totalNetKobo: 0,
          appFeesKobo: 0,
          tripsCount: 0,
        ),
        DailyEarningsPoint(
          date: '2026-12-19',
          dayLabel: 'Sat',
          shortLabel: 'S',
          walletNetKobo: 0,
          cashNetKobo: 0,
          totalNetKobo: 0,
          appFeesKobo: 0,
          tripsCount: 0,
        ),
        DailyEarningsPoint(
          date: '2026-12-20',
          dayLabel: 'Sun',
          shortLabel: 'S',
          walletNetKobo: 0,
          cashNetKobo: 0,
          totalNetKobo: 0,
          appFeesKobo: 0,
          tripsCount: 0,
        ),
        DailyEarningsPoint(
          date: '2026-12-21',
          dayLabel: 'Mon',
          shortLabel: 'M',
          walletNetKobo: 14000,
          cashNetKobo: 0,
          totalNetKobo: 14000,
          appFeesKobo: 1000,
          tripsCount: 1,
        ),
        DailyEarningsPoint(
          date: '2026-12-22',
          dayLabel: 'Tue',
          shortLabel: 'T',
          walletNetKobo: 0,
          cashNetKobo: 0,
          totalNetKobo: 0,
          appFeesKobo: 0,
          tripsCount: 0,
        ),
        DailyEarningsPoint(
          date: '2026-12-23',
          dayLabel: 'Wed',
          shortLabel: 'W',
          walletNetKobo: 19000,
          cashNetKobo: 14000,
          totalNetKobo: 33000,
          appFeesKobo: 2000,
          tripsCount: 2,
          isToday: true,
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appConfigProvider.overrideWithValue(testConfig),
          tokenStorageProvider.overrideWithValue(storage),
          fudSocketClientProvider.overrideWithValue(socket),
          bikerWalletProvider.overrideWith((_) async => liveSummary),
        ],
        child: MaterialApp(
          theme: FudTheme.light(),
          home: const BikerEarningsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Today's combined net (Wallet ₦190 + Cash ₦140 = ₦330) and 7-day net (₦470)
    expect(find.text('Today (Wed)'), findsOneWidget);
    expect(find.text('₦470'), findsOneWidget);
    expect(find.text('2 completed rides'), findsOneWidget);

    // Tap Monday bar (index 4) and verify dynamic breakdown updates to ₦140 / 1 ride
    await tester.tap(find.byKey(const Key('earnings_bar_4')));
    await tester.pumpAndSettle();
    expect(find.text('Mon · 2026-12-21'), findsOneWidget);
    expect(find.text('1 completed ride'), findsOneWidget);

    socket.dispose();
  });
}
