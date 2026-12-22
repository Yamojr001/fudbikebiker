import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fud_core/fud_core.dart';
import '../domain/biker_auth_controller.dart';

class BikerSignInScreen extends ConsumerStatefulWidget {
  const BikerSignInScreen({super.key});

  @override
  ConsumerState<BikerSignInScreen> createState() => _BikerSignInScreenState();
}

class _BikerSignInScreenState extends ConsumerState<BikerSignInScreen> {
  final _emailController = TextEditingController();
  final _otpController = TextEditingController();

  @override
  void dispose() {
    _emailController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(bikerAuthProvider);
    final controller = ref.read(bikerAuthProvider.notifier);
    final awaitingOtp = auth.otpSentToEmail != null;

    return Scaffold(
      backgroundColor: FudColors.background,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: FudColors.primaryDark,
                          borderRadius: BorderRadius.circular(FudTheme.radiusMd),
                        ),
                        child: const Icon(Icons.two_wheeler, color: FudColors.accent, size: 20),
                      ),
                      const SizedBox(width: 8),
                      Text('FUD BIKE', style: FudTypography.labelLg()),
                    ],
                  ),
                  const FudStatusBadge(label: 'Biker Dispatch', tone: FudBadgeTone.accent),
                ],
              ),
              const SizedBox(height: 16),
              Text('Biker Sign In', style: FudTypography.headlineMd()),
              const SizedBox(height: 4),
              Text(
                'Sign in with Google or Email OTP. FUD Security verification and a ₦100 minimum Fee Wallet balance are required to go online.',
                style: FudTypography.bodySm(),
              ),
              const SizedBox(height: 20),

              if (auth.errorMessage != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: FudColors.dangerContainer,
                    borderRadius: BorderRadius.circular(FudTheme.radiusMd),
                    border: Border.all(color: FudColors.danger),
                  ),
                  child: Text(
                    auth.errorMessage!,
                    style: FudTypography.bodySm(color: FudColors.onDangerContainer),
                  ),
                ),
                const SizedBox(height: 14),
              ],

              SizedBox(
                height: 48,
                child: OutlinedButton.icon(
                  onPressed: auth.isSubmitting ? null : controller.signInWithGoogle,
                  icon: const Icon(Icons.g_mobiledata, size: 26, color: FudColors.primary),
                  label: Text('Continue with Google', style: FudTypography.labelLg()),
                ),
              ),
              const SizedBox(height: 16),

              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Email Address', style: FudTypography.labelMd()),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _emailController,
                        keyboardType: TextInputType.emailAddress,
                        decoration: const InputDecoration(hintText: 'biker@example.com'),
                      ),
                      if (awaitingOtp) ...[
                        const SizedBox(height: 12),
                        Text(
                          '6-Digit OTP sent to ${auth.otpSentToEmail}',
                          style: FudTypography.labelMd(color: FudColors.primary),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _otpController,
                          keyboardType: TextInputType.number,
                          maxLength: 6,
                          decoration: const InputDecoration(
                            hintText: 'Enter 6-digit code',
                            counterText: '',
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      FudPrimaryButton(
                        label: awaitingOtp ? 'Verify Code & Sign In' : 'Send Email OTP',
                        isLoading: auth.isSubmitting,
                        onPressed: () {
                          final email = _emailController.text.trim();
                          if (email.isEmpty) return;
                          if (awaitingOtp) {
                            controller.verifyEmailOtp(email, _otpController.text.trim());
                          } else {
                            controller.requestEmailOtp(email);
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
