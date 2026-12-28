import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fud_core/fud_core.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../auth/data/biker_auth_repository.dart';
import '../../auth/domain/biker_auth_controller.dart';

/// Matches Stitch screen: `Biker — Profile & Documents`.
class BikerProfileScreen extends ConsumerWidget {
  const BikerProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profileAsync = ref.watch(bikerProfileSnapshotProvider);
    final auth = ref.watch(bikerAuthProvider);

    return Scaffold(
      backgroundColor: FudColors.background,
      appBar: AppBar(
        title: Text('Biker Profile', style: FudTypography.headlineSm()),
        actions: const [
          Padding(
            padding: EdgeInsets.only(right: 16),
            child: Center(
              child: FudStatusBadge(
                label: 'Approved',
                tone: FudBadgeTone.success,
                icon: Icons.verified,
              ),
            ),
          ),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: FudColors.outlineVariant),
        ),
      ),
      body: profileAsync.when(
        loading: () => const FudStateView.loading(message: 'Loading biker documents...'),
        error: (_, _) => FudStateView.error(
          message: 'Could not load biker profile.',
          onRetry: () => ref.invalidate(bikerProfileSnapshotProvider),
        ),
        data: (profile) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Biker Identity Card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 26,
                      backgroundColor: FudColors.primaryContainer,
                      child: Text(
                        (profile.fullName ?? 'B').substring(0, 1).toUpperCase(),
                        style: FudTypography.headlineSm(color: FudColors.onPrimaryContainer),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            profile.fullName ?? 'Verified FUD Biker',
                            style: FudTypography.titleMd(),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Plate: ${profile.plateNumber ?? 'Pending'} • ${profile.ratingAvg.toStringAsFixed(1)} ★ (${profile.completedTripsCount} rides)',
                            style: FudTypography.bodySm(),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),

            // Login PIN & Biometrics (Fingerprint / Face ID) Card
            FudSecurityLoginCard(
              hasPin: auth.user?.hasPin ?? false,
              onPinSaved: () => ref.read(bikerAuthProvider.notifier).markPinConfigured(),
            ),
            const SizedBox(height: 14),

            // Ringtone Alert Sound Toggle + Preview
            const FudRingtoneSettingsCard(
              subtitle: 'Ring continuously when a passenger selects you for a ride',
            ),
            const SizedBox(height: 14),

            // Security Verification Documents Checklist
            Card(
              child: Column(
                children: [
                  _DocumentRow(
                    title: 'FUD Security Clearance',
                    subtitle: 'Badge ${profile.securityBadgeNo ?? 'On file'}',
                    status: 'Verified',
                  ),
                  const Divider(height: 1, color: FudColors.outlineVariant),
                  const _DocumentRow(
                    title: 'National ID (NIN)',
                    subtitle: 'Photo & slip on file',
                    status: 'Verified',
                  ),
                  const Divider(height: 1, color: FudColors.outlineVariant),
                  _DocumentRow(
                    title: 'Bike Plate & Papers',
                    subtitle: profile.plateNumber ?? 'Registered',
                    status: 'Verified',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            const FudLegalLinksCard(),
            const SizedBox(height: 14),

            OutlinedButton.icon(
              onPressed: () async {
                final uri = Uri(scheme: 'tel', path: '+2348000000002');
                if (await canLaunchUrl(uri)) await launchUrl(uri);
              },
              icon: const Icon(Icons.support_agent, size: 18, color: FudColors.primary),
              label: Text('Contact FUD Dispatch Support', style: FudTypography.labelLg()),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 44,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: FudColors.dangerContainer,
                  foregroundColor: FudColors.onDangerContainer,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(FudTheme.radiusMd),
                  ),
                ),
                onPressed: () => ref.read(bikerAuthProvider.notifier).logout(),
                icon: const Icon(Icons.logout, size: 18),
                label: Text(
                  'Log Out',
                  style: FudTypography.labelLg(color: FudColors.onDangerContainer),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DocumentRow extends StatelessWidget {
  const _DocumentRow({
    required this.title,
    required this.subtitle,
    required this.status,
  });

  final String title;
  final String subtitle;
  final String status;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text(title, style: FudTypography.labelMd()),
      subtitle: Text(subtitle, style: FudTypography.bodySm()),
      trailing: Text(status, style: FudTypography.labelSm(color: FudColors.primary)),
    );
  }
}
