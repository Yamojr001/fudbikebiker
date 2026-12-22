import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fud_core/fud_core.dart';
import '../domain/biker_auth_controller.dart';

class BikerStatusGateScreen extends ConsumerWidget {
  const BikerStatusGateScreen({
    super.key,
    required this.isSuspended,
    this.reason,
  });

  final bool isSuspended;
  final String? reason;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      backgroundColor: FudColors.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isSuspended ? Icons.block : Icons.schedule,
                      size: 44,
                      color: isSuspended ? FudColors.danger : FudColors.warning,
                    ),
                    const SizedBox(height: 12),
                    FudStatusBadge(
                      label: isSuspended ? 'Suspended' : 'Pending Security Review',
                      tone: isSuspended ? FudBadgeTone.danger : FudBadgeTone.warning,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      isSuspended
                          ? 'Dispatch Access Suspended'
                          : 'Documents Under FUD Security Review',
                      style: FudTypography.headlineSm(),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      isSuspended
                          ? (reason ??
                              'Your biker account has been suspended by the FUD Security Division. Contact dispatch support for review.')
                          : 'You cannot go online until FUD Security verifies your NIN, bike plate, and clearance badge.',
                      style: FudTypography.bodySm(),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    if (!isSuspended) ...[
                      FudSecondaryButton(
                        label: 'Refresh Verification Status',
                        icon: Icons.refresh,
                        onPressed: () => ref.read(bikerAuthProvider.notifier).bootstrap(),
                      ),
                      const SizedBox(height: 10),
                    ],
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: () => ref.read(bikerAuthProvider.notifier).logout(),
                        child: const Text('Log Out'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
