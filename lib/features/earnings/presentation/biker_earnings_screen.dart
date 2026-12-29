import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fud_core/fud_core.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../online/domain/biker_dispatch_controller.dart';

final bikerWalletProvider = FutureProvider<WalletSummary>((ref) {
  return ref.watch(fudApiClientProvider).getWalletSummary();
});

/// Matches Stitch screen: `Biker — Earnings & Fee Wallet`
/// Live data-driven earnings summary, interactive 7-day chart, Fee Wallet top-up, and ledger.
class BikerEarningsScreen extends ConsumerStatefulWidget {
  const BikerEarningsScreen({super.key});

  @override
  ConsumerState<BikerEarningsScreen> createState() => _BikerEarningsScreenState();
}

class _BikerEarningsScreenState extends ConsumerState<BikerEarningsScreen>
    with WidgetsBindingObserver {
  StreamSubscription<Map<String, dynamic>>? _walletSocketSub;
  int? _selectedDayIndex;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final socket = ref.read(fudSocketClientProvider);
    _walletSocketSub = socket.walletUpdatedStream.listen((payload) {
      ref.invalidate(bikerWalletProvider);
      final deltaKobo = (payload['deltaKobo'] as num?)?.toInt() ?? 0;
      if (deltaKobo > 0 && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${NairaFormatter.formatKobo(deltaKobo)} received in your Fee Wallet.',
            ),
            backgroundColor: FudColors.primary,
          ),
        );
      }
    });
    socket.requestWalletCheck();
  }

  @override
  void dispose() {
    _walletSocketSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(fudSocketClientProvider).requestWalletCheck();
      ref.invalidate(bikerWalletProvider);
      ref.read(bikerDispatchProvider.notifier).refreshWalletSilently();
    }
  }

  List<DailyEarningsPoint> _resolveSevenDaySeries(WalletSummary wallet) {
    if (wallet.dailyEarnings.isNotEmpty) {
      return wallet.dailyEarnings;
    }
    // Fallback to 7 real calendar days ending today (all ₦0) when API has not returned buckets
    const dayLabels = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const shortLabels = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return List.generate(7, (idx) {
      final day = today.subtract(Duration(days: 6 - idx));
      final dateStr =
          '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
      return DailyEarningsPoint(
        date: dateStr,
        dayLabel: dayLabels[day.weekday - 1],
        shortLabel: shortLabels[day.weekday - 1],
        walletNetKobo: 0,
        cashNetKobo: 0,
        totalNetKobo: 0,
        appFeesKobo: 0,
        tripsCount: 0,
        isToday: idx == 6,
      );
    });
  }

  Future<void> _openFeeWalletTopUp(
    BuildContext context,
    WidgetRef ref,
    WalletSummary wallet,
  ) async {
    const presets = [50000, 100000, 200000, 500000];
    int selected = 100000;
    final minBalanceLabel = NairaFormatter.formatKobo(wallet.minOnlineBalanceKobo);
    final feeLabel = NairaFormatter.formatKobo(wallet.appFeePerRideKobo);

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: FudColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(FudTheme.radiusMd)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Top Up Fee Wallet', style: FudTypography.headlineSm()),
              const SizedBox(height: 4),
              Text(
                'Keep your Fee Wallet at $minBalanceLabel or above so cash-trip $feeLabel app fees settle smoothly and you stay online.',
                style: FudTypography.bodySm(),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: presets.map((amount) {
                  final active = selected == amount;
                  return ChoiceChip(
                    selected: active,
                    selectedColor: FudColors.primaryContainer,
                    label: Text(
                      NairaFormatter.formatKobo(amount),
                      style: FudTypography.labelMd(
                        color: active ? FudColors.onPrimaryContainer : FudColors.onSurface,
                      ),
                    ),
                    onSelected: (_) => setSheetState(() => selected = amount),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              FudPrimaryButton(
                label: 'Top Up ${NairaFormatter.formatKobo(selected)} via Paystack',
                icon: Icons.lock,
                onPressed: () async {
                  Navigator.of(ctx).pop();
                  try {
                    final init =
                        await ref.read(fudApiClientProvider).initWalletTopUp(selected);
                    final uri = Uri.parse(init.authorizationUrl);
                    if (await canLaunchUrl(uri)) {
                      await launchUrl(uri, mode: LaunchMode.externalApplication);
                    }
                    ref.invalidate(bikerWalletProvider);
                  } catch (_) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Could not initialize Paystack checkout.')),
                      );
                    }
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final walletAsync = ref.watch(bikerWalletProvider);
    final appFeeKobo = walletAsync.valueOrNull?.appFeePerRideKobo ?? 1000;

    return Scaffold(
      backgroundColor: FudColors.background,
      appBar: AppBar(
        title: Text('Earnings & Fees', style: FudTypography.headlineSm()),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: FudStatusBadge(
                label: '${NairaFormatter.formatKobo(appFeeKobo)} App Fee / Ride',
                tone: FudBadgeTone.primary,
              ),
            ),
          ),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: FudColors.outlineVariant),
        ),
      ),
      body: walletAsync.when(
        loading: () => const FudStateView.loading(message: 'Loading earnings & fee ledger...'),
        error: (err, _) {
          final detail = err.toString().contains('429')
              ? 'Server is busy right now. Tap Retry in a moment.'
              : 'Could not load your earnings & fee ledger right now. Tap Retry to refresh.';
          return FudStateView.error(
            message: detail,
            onRetry: () => ref.invalidate(bikerWalletProvider),
          );
        },
        data: (wallet) {
          final todayCashFees =
              (wallet.todayCashFeeDeductionsCount ?? 0) * wallet.appFeePerRideKobo;
          final lowBalance = !wallet.canGoOnlineByWallet;

          final todayWalletKobo = wallet.todayWalletEarningsKobo ?? 0;
          final todayCashKobo = wallet.todayCashEarningsKobo ?? 0;
          final todayTotalKobo =
              wallet.todayTotalEarningsKobo ?? (todayWalletKobo + todayCashKobo);
          final todayTrips = wallet.todayTripsCount ?? 0;

          final weekWalletKobo = wallet.weekWalletEarningsKobo ?? 0;
          final weekCashKobo = wallet.weekCashEarningsKobo ?? 0;
          final weekTotalKobo =
              wallet.weekTotalEarningsKobo ?? (weekWalletKobo + weekCashKobo);
          final weekTrips = wallet.weekTripsCount ?? 0;
          final weekAppFeesKobo = wallet.weekAppFeesKobo ?? 0;

          final days = _resolveSevenDaySeries(wallet);
          final selectedIdx =
              (_selectedDayIndex ?? (days.length - 1)).clamp(0, days.length - 1);
          final selectedDay = days[selectedIdx];
          final maxDailyNet = days.fold<int>(
            0,
            (best, day) => day.totalNetKobo > best ? day.totalNetKobo : best,
          );

          final minBalanceLabel = NairaFormatter.formatKobo(wallet.minOnlineBalanceKobo);
          final feeLabel = NairaFormatter.formatKobo(wallet.appFeePerRideKobo);

          return RefreshIndicator(
            onRefresh: () async {
              ref.read(fudSocketClientProvider).requestWalletCheck();
              await Future.wait([
                ref.refresh(bikerWalletProvider.future),
                ref.read(bikerDispatchProvider.notifier).refreshWalletSilently(),
              ]);
            },
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // Dedicated PalmPay Virtual Account (Aspfiy) for instant Fee Wallet funding
                const FudPalmPayFundingCard(walletLabel: 'Fee Wallet'),
                const SizedBox(height: 14),

                // Today & Last 7 Days Real Totals
                Row(
                  children: [
                    Expanded(
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Today (Net)', style: FudTypography.labelSm()),
                              const SizedBox(height: 4),
                              NairaText(
                                kobo: todayTotalKobo,
                                style: FudTypography.metricMd(),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '$todayTrips ${todayTrips == 1 ? 'trip' : 'trips'} • W ${NairaFormatter.formatKobo(todayWalletKobo)} · C ${NairaFormatter.formatKobo(todayCashKobo)}',
                                style: FudTypography.bodySm(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Last 7 Days', style: FudTypography.labelSm()),
                              const SizedBox(height: 4),
                              NairaText(
                                kobo: weekTotalKobo,
                                style: FudTypography.metricMd(color: FudColors.primary),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '$weekTrips ${weekTrips == 1 ? 'trip' : 'trips'} • Fees ${NairaFormatter.formatKobo(weekAppFeesKobo)}',
                                style: FudTypography.bodySm(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Live Interactive 7-Day Daily Earnings Chart
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('Daily Earnings', style: FudTypography.titleMd()),
                            Text(
                              selectedDay.isToday
                                  ? 'Today (${selectedDay.dayLabel})'
                                  : '${selectedDay.dayLabel} · ${selectedDay.date}',
                              style: FudTypography.labelSm(color: FudColors.primary),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: FudColors.background,
                            borderRadius: BorderRadius.circular(FudTheme.radiusSm),
                            border: Border.all(color: FudColors.outlineVariant),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  NairaText(
                                    kobo: selectedDay.totalNetKobo,
                                    style: FudTypography.metricMd(color: FudColors.onSurface),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${selectedDay.tripsCount} ${selectedDay.tripsCount == 1 ? 'completed ride' : 'completed rides'}',
                                    style: FudTypography.bodySm(),
                                  ),
                                ],
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    'Wallet ${NairaFormatter.formatKobo(selectedDay.walletNetKobo)} · Cash ${NairaFormatter.formatKobo(selectedDay.cashNetKobo)}',
                                    style: FudTypography.labelSm(color: FudColors.onSurface),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'App Fees: ${NairaFormatter.formatKobo(selectedDay.appFeesKobo)}',
                                    style: FudTypography.bodySm(),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        SizedBox(
                          height: 124,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              for (int i = 0; i < days.length; i++)
                                Expanded(
                                  child: _DailyEarningsBar(
                                    key: Key('earnings_bar_$i'),
                                    point: days[i],
                                    maxNetKobo: maxDailyNet,
                                    selected: i == selectedIdx,
                                    onTap: () => setState(() => _selectedDayIndex = i),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (maxDailyNet == 0) ...[
                          const SizedBox(height: 10),
                          Text(
                            'No completed ride earnings in the last 7 days yet. Go online to start earning.',
                            style: FudTypography.bodySm(),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                // Fee Wallet & Cash Trip App Fee Card
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: FudColors.warningContainer,
                    borderRadius: BorderRadius.circular(FudTheme.radiusMd),
                    border: Border.all(color: FudColors.warning),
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
                                Text(
                                  lowBalance
                                      ? 'Fee Wallet Low — Top Up Required'
                                      : 'Fee Wallet & Cash Trip App Fees',
                                  style: FudTypography.labelMd(
                                    color: FudColors.onWarningContainer,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${wallet.todayCashFeeDeductionsCount ?? 0} cash rides today × $feeLabel app fee. Keep wallet at $minBalanceLabel or above to stay online.',
                                  style: FudTypography.bodySm(
                                    color: FudColors.onWarningContainer,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          NairaText(
                            kobo: todayCashFees,
                            style: FudTypography.metricMd(color: FudColors.onWarningContainer),
                          ),
                        ],
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 10),
                        child: Divider(height: 1, color: FudColors.warning),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              'Fee Wallet Balance: ${NairaFormatter.formatKobo(wallet.balanceKobo)}',
                              style: FudTypography.labelMd(color: FudColors.onWarningContainer),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: () => _openFeeWalletTopUp(context, ref, wallet),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 38),
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              backgroundColor: FudColors.accent,
                              foregroundColor: FudColors.onAccent,
                            ),
                            child: const Text('Top Up'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Recent Ledger Entries', style: FudTypography.titleMd()),
                    TextButton(
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const FudTransactionsScreen(
                              title: 'Biker Transactions',
                              isBiker: true,
                            ),
                          ),
                        );
                      },
                      child: Text(
                        'View All',
                        style: FudTypography.labelSm(color: FudColors.primary),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (wallet.transactions.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: FudStateView.empty(
                        title: 'No ledger entries yet',
                        message: 'Wallet payouts and $feeLabel cash-trip app fees appear here.',
                      ),
                    ),
                  )
                else
                  Card(
                    child: ListView.separated(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: wallet.transactions.length,
                      separatorBuilder: (_, _) =>
                          const Divider(height: 1, color: FudColors.outlineVariant),
                      itemBuilder: (context, idx) {
                        final tx = wallet.transactions[idx];
                        final isCredit = tx.amountKobo >= 0;
                        return ListTile(
                          title: Text(
                            tx.description ?? tx.type,
                            style: FudTypography.labelMd(),
                          ),
                          subtitle: Text(
                            tx.createdAt.toLocal().toString().substring(0, 16),
                            style: FudTypography.bodySm(),
                          ),
                          trailing: NairaText(
                            kobo: tx.amountKobo,
                            showSign: true,
                            style: FudTypography.labelLg(
                              color: isCredit ? FudColors.primary : FudColors.warning,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _DailyEarningsBar extends StatelessWidget {
  const _DailyEarningsBar({
    super.key,
    required this.point,
    required this.maxNetKobo,
    required this.selected,
    required this.onTap,
  });

  final DailyEarningsPoint point;
  final int maxNetKobo;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final hasEarnings = point.totalNetKobo > 0 && maxNetKobo > 0;
    final ratio = hasEarnings ? (point.totalNetKobo / maxNetKobo).clamp(0.14, 1.0) : 0.0;

    return Semantics(
      button: true,
      selected: selected,
      label: '${point.dayLabel}: ${NairaFormatter.formatKobo(point.totalNetKobo)}',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(FudTheme.radiusSm),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              SizedBox(
                height: 16,
                child: hasEarnings && selected
                    ? FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          NairaFormatter.formatKobo(point.totalNetKobo),
                          style: FudTypography.labelSm(color: FudColors.primary),
                        ),
                      )
                    : null,
              ),
              const SizedBox(height: 4),
              Expanded(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: hasEarnings
                      ? FractionallySizedBox(
                          heightFactor: ratio,
                          widthFactor: 1,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            decoration: BoxDecoration(
                              color: selected
                                  ? FudColors.primary
                                  : FudColors.primaryContainer,
                              borderRadius: BorderRadius.circular(FudTheme.radiusSm),
                              border: selected
                                  ? Border.all(color: FudColors.primaryDark, width: 1)
                                  : null,
                            ),
                          ),
                        )
                      : Container(
                          height: 4,
                          width: double.infinity,
                          decoration: BoxDecoration(
                            color: selected
                                ? FudColors.primary
                                : FudColors.outlineVariant,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                point.dayLabel,
                style: FudTypography.labelSm(
                  color: selected ? FudColors.primary : FudColors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
