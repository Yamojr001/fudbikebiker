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
/// Adjusted for confirmed biker-charged ₦10 app fee model with Paystack Fee Wallet top-up.
class BikerEarningsScreen extends ConsumerStatefulWidget {
  const BikerEarningsScreen({super.key});

  @override
  ConsumerState<BikerEarningsScreen> createState() => _BikerEarningsScreenState();
}

class _BikerEarningsScreenState extends ConsumerState<BikerEarningsScreen>
    with WidgetsBindingObserver {
  StreamSubscription<Map<String, dynamic>>? _walletSocketSub;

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

  Future<void> _openFeeWalletTopUp(BuildContext context, WidgetRef ref) async {
    const presets = [50000, 100000, 200000, 500000];
    int selected = 100000;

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
                'Keep your Fee Wallet at ₦10 or above so cash-trip ₦10 app fees settle smoothly and you stay online.',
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

    return Scaffold(
      backgroundColor: FudColors.background,
      appBar: AppBar(
        title: Text('Earnings & Fees', style: FudTypography.headlineSm()),
        actions: const [
          Padding(
            padding: EdgeInsets.only(right: 16),
            child: Center(
              child: FudStatusBadge(label: '₦10 App Fee / Ride', tone: FudBadgeTone.primary),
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
        error: (_, _) => FudStateView.error(
          message: 'Could not reach FUD earnings ledger.',
          onRetry: () => ref.invalidate(bikerWalletProvider),
        ),
        data: (wallet) {
          final todayCashFees = (wallet.todayCashFeeDeductionsCount ?? 0) * 1000;
          final lowBalance = !wallet.canGoOnlineByWallet;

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
                // Today & This Week Totals
                Row(
                  children: [
                    Expanded(
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Today (Wallet Net)', style: FudTypography.labelSm()),
                              const SizedBox(height: 4),
                              NairaText(
                                kobo: wallet.todayWalletEarningsKobo ?? 0,
                                style: FudTypography.metricMd(),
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
                              Text('This Week', style: FudTypography.labelSm()),
                              const SizedBox(height: 4),
                              NairaText(
                                kobo: wallet.weekWalletEarningsKobo ?? 0,
                                style: FudTypography.metricMd(color: FudColors.primary),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // 7-Day Activity Bar Chart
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
                            Text('Last 7 days', style: FudTypography.bodySm()),
                          ],
                        ),
                        const SizedBox(height: 14),
                        SizedBox(
                          height: 112,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              for (final (day, ratio, highlight) in const [
                                ('M', 0.45, false),
                                ('T', 0.62, false),
                                ('W', 0.54, false),
                                ('T', 0.78, false),
                                ('F', 0.70, false),
                                ('S', 0.40, false),
                                ('S', 0.88, true),
                              ])
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 4),
                                    child: Column(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      children: [
                                        Expanded(
                                          child: Align(
                                            alignment: Alignment.bottomCenter,
                                            child: FractionallySizedBox(
                                              heightFactor: ratio,
                                              child: Container(
                                                decoration: BoxDecoration(
                                                  color: highlight
                                                      ? FudColors.primary
                                                      : FudColors.primaryContainer,
                                                  borderRadius: BorderRadius.circular(
                                                    FudTheme.radiusSm,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          day,
                                          style: FudTypography.labelSm(
                                            color: highlight
                                                ? FudColors.primary
                                                : FudColors.onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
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
                                  '${wallet.todayCashFeeDeductionsCount ?? 0} cash rides today × ₦10 app fee. Keep wallet at ₦10 or above to stay online.',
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
                          Text(
                            'Fee Wallet Balance: ${NairaFormatter.formatKobo(wallet.balanceKobo)}',
                            style: FudTypography.labelMd(color: FudColors.onWarningContainer),
                          ),
                          FilledButton(
                            onPressed: () => _openFeeWalletTopUp(context, ref),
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
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: FudStateView.empty(
                        title: 'No ledger entries yet',
                        message: 'Wallet payouts and ₦10 cash-trip app fees appear here.',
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
